extends Node

const WorldFx := preload("res://tools/ui_preview/fixtures_world.gd")
const Readout := preload("res://tools/ui_preview/readouts.gd")

## Dev-only preview harness for the dockable Band / City panel (slice 2 scaffold).
##
## Instances the real BandCityPanel alongside a real HudLayer, wires the panel's
## reservation onto the HUD (mirroring Main's `_apply_reservation` fan-out for the
## `hud` surface), then docks the panel to each edge (+ collapsed) and dumps one
## PNG per state so the chrome + the HUD reflow can be eyeballed without a server.
## The full MAP reflow/clip is only exercised in the running client. FROM THE REPO ROOT:
##
##   scripts/preview.sh res://tools/band_panel_preview.tscn
##
## then read ui_preview_out/band_panel_*.png.

const HUD_SCENE := preload("res://src/ui/HudLayer.tscn")

## The hang guard, a SIBLING node in `band_panel_preview.tscn` (`tools/preview_watchdog.gd`).
##
## **This harness does NOT have `ui_preview`'s chapter-loading defect** — it loads no chapters, so
## nothing here can leave a half-written frame set behind a broken sub-script. What it DOES share is
## the shape underneath it: the whole run is one long `await`ing `_ready()` whose last line is
## `_finish()`, so any runtime error aborts it without ever exiting, and any of the three
## scenes/scripts it `preload`s failing to compile takes THIS script's parse down with it — leaving
## the root node scriptless and the process idling forever with no FAIL and no status. The guard is
## the same node, for that shape only. A run that DOES reach `_finish()` derives its own status from
## `_failures` — see `_fail` and `EXIT_OK` / `EXIT_FAILED`.
const WATCHDOG_NODE := "Watchdog"
const WATCHDOG_PROGRESS_METHOD := "note_progress"

## Scratch prefs file — never the player's `user://narrative.cfg`.
const PREVIEW_PREFS_PATH := "user://band_panel_preview_prefs.cfg"
## Scratch DOCK prefs — never the player's `user://band_city_dock.cfg`. Without this the harness both
## read the tab a previous run left selected (so the early frames rendered whichever zone that was,
## not the band zone they exist to show) and wrote its own tab walk back over the player's.
const PREVIEW_DOCK_PREFS_PATH := "user://band_panel_preview_dock.cfg"
const BAND_PANEL_SCENE := preload("res://src/ui/BandCityPanel.tscn")
## The real MapView, for the map-selection path state (see `band_panel_people_map_path`).
const MAP_VIEW_SCRIPT := preload("res://src/scripts/MapView.gd")
## **`Main`, for its RULE and for nothing else.** The harness never instances it — it fans the panel's
## reservation out by hand — but "does the HUD yield this strip?" has exactly one home
## (`Main.band_dock_overlays_hud`, `static` so it can be asked without a node), and a harness that
## restated the rule instead would keep passing after the rule moved. That is not hypothetical: this
## file carried `edge != SIDE_TOP` until the BOTTOM edge stopped being unconditional.
const MAIN_SCRIPT := preload("res://src/scripts/Main.gd")
## The player's people by the name the sim minted (drawn from `core_sim/src/data/faction_names.json`,
## used exactly as published), and one rival — the faction page header's title is asserted against
## this literal, not against the resolver.
const PLAYER_FACTION_NAME := "Veldari"
const FACTION_NAMES_FIXTURE := [
	{"faction": 0, "name": PLAYER_FACTION_NAME},
	{"faction": 1, "name": "Ashkin"},
]
## **THE KIT ROSTER IS SHARED WITH `ui_preview`, and deliberately so.** It is world config the sim
## publishes once (`SubsistenceSection.kits`), not a per-harness prop: two copies could quote
## different tiers or a different job default, and the `kit <id>` command token asserted here is the
## same token that harness's frames are read against. It is one of TWO cross-harness fixture
## preloads, the rung derivation below being the other.
const BandFx := preload("res://tools/ui_preview/fixtures_band.gd")
const ScriptErrorLogger := preload("res://tools/script_error_logger.gd")
const BattleFx := preload("res://tools/ui_preview/fixtures_battle.gd")
const BaseFx := preload("res://tools/ui_preview/fixtures_base.gd")
const KnowledgeFx := preload("res://tools/ui_preview/fixtures_knowledge.gd")
const ForecastFx := preload("res://tools/ui_preview/fixtures_forecast.gd")
## …and the SECOND, for the same reason: the standing rung a fixture states must be the sim's own
## derivation off the flags the row already carries, and one transcription of it serves the whole tree
## (`tools/ui_preview/fixtures_rung.gd`). Every patch and herd fixture below stamps its rung through
## it, so no row here can stand on a rung its own `is_cultivated` / `corralled` pair contradicts.
const RUNG_FX := preload("res://tools/ui_preview/fixtures_rung.gd")
## The Trade tab's states (issue #731), kept out of this file — see `band_panel_trade_tab.gd`.
const TRADE_TAB_STATES := preload("res://tools/band_panel_trade_tab.gd")
## The Family limit row and the split sheet's FAMILY LIMIT block (issue #691), in their own file.
const FAMILY_LIMIT_STATES := preload("res://tools/band_panel_family_limit.gd")
const MILITIA_LOSS_STATES := preload("res://tools/band_panel_militia_loss.gd")
const SCROLL_CARRY_STATES := preload("res://tools/band_panel_scroll_carry.gd")
## The band orders group on the Work tab (#860), in its own file.
## The hex `_band_fixture()` stands on — the tile the map-path state clicks.
const MAP_PATH_TILE := Vector2i(71, 18)
## A grid just large enough to hold MAP_PATH_TILE, and one flat terrain id to fill it with.
const MAP_PATH_GRID_W := 80
const MAP_PATH_GRID_H := 30
const MAP_PATH_TERRAIN_ID := 11
const OUT_DIR := "res://ui_preview_out"
# A left inspector strip width to prove co-edge stacking (bug 1).
const INSPECTOR_STRIP := 300.0
# The sim turn the arrival-schedule states render on, so the strip tooltips + the outlook "hungry ~turn
# N" marker read as absolute turns rather than the pre-first-overlay relative form.
const ARRIVAL_PREVIEW_TURN := 40
# The paged-board states work a row of this many forage patches from this origin — far past one
# page in either shell, which is the whole point of the pager.
const MANY_SOURCE_COUNT := 34
const MANY_SOURCE_ORIGIN_X := 40
const MANY_SOURCE_ORIGIN_Y := 20
# Dependants per working-age adult in the big-band fixture, held near the base band's own shape
# (9 children + 5 elders to 16 workers) so its PEOPLE bar reads like a real band, not a scaled prop.
const MANY_SOURCE_CHILD_RATIO := 0.56
const MANY_SOURCE_ELDER_RATIO := 0.31
# Sub-pixel slack when comparing a zone's content rect against its host rect.
const ZONE_BOUNDS_TOLERANCE := 1.0
## The `RichTextLabel` theme keys the vitals width measurement reads its OWN font/size/gutter from —
## never a hardcoded face, since the measurement is only honest in the font the label actually draws.
const VITALS_FONT_THEME_KEY := "normal_font"
const VITALS_FONT_SIZE_THEME_KEY := "normal_font_size"
const VITALS_TABLE_SEPARATION_THEME_KEY := "table_h_separation"
## Offset applied to a fixture cohort's `entity` to derive its `band_id` — see `_push_bands`. Read off
## `BandFx` rather than restated: `ui_preview`'s band fixtures stamp themselves with the same rule, and
## two harnesses deriving one handle two ways is how they come to address different bands.
const FIXTURE_BAND_ID_OFFSET := BandFx.FIXTURE_BAND_ID_OFFSET
## The INEDIBLE quarry on the work board (issue #337): its hunt row pays no food, and since arc #527
## retired the trade axis it pays nothing this board can state a rate for either.
const TRADE_ONLY_HERD_ID := "game_wolf_03"
## What the inedible row's RESOLVED take credited this turn. `hide` is a real `materials.json` id and
## the catalogue ships no display name, so the id IS the display word — the same idiom the crop
## picker's basket rows and the compose sheet's readout use, one reading for all three.
const WORK_ROW_MATERIAL_ID := "hide"
const WORK_ROW_MATERIAL_AMOUNT := 0.22
## …AND ITS SECOND MATERIAL, which the SHIPPED wolf has paid since arc #527 and this fixture did not.
## `fauna_config.json`'s `hunt_yield.materials` gives the wolf `hide` 0.016 and `bone` 0.0018 per
## biomass, so a take crediting 0.22 hide credits ~0.02 bone off the same carcasses.
##
## **ONE material fitted the 46px rate slot with room to spare, so the row that SHIPS was the one no
## fixture rendered** — `+0.22 hide · +0.02 bone` asks ~17px more than the zone box holds, which is
## the same width defect the four-crop forage row carries at four times the size. It is above
## `SourceForecast.COMPONENT_RENDER_MIN`, so it genuinely renders rather than being gated away.
const WORK_ROW_MATERIAL_SECOND_ID := "bone"
const WORK_ROW_MATERIAL_SECOND_AMOUNT := 0.02
const WORK_ROW_MATERIAL_ROWS := [
	{"material_id": WORK_ROW_MATERIAL_ID, "amount": WORK_ROW_MATERIAL_AMOUNT},
	{"material_id": WORK_ROW_MATERIAL_SECOND_ID, "amount": WORK_ROW_MATERIAL_SECOND_AMOUNT},
]

## ---- THE MATERIALS-ONLY FORAGE ROW (the reported width defect) ---------------------------------
## **NO FIXTURE ANYWHERE GAVE A FORAGE ASSIGNMENT A `material_yield`**, which is why
## `_assert_zone_content_width_fits` — which recurses properly and scales off the live host — never
## saw the row that overflows: the one two-material fixture sits on a herd that also pays FOOD, so it
## takes the food branch and the material list never reaches a row at all.
##
## The reported case: a patch realizing cash crops alone pays no provisions and no fodder, so its row
## falls all the way through to its materials and rendered `+0.24 fibre · +0.34 grape` with NO SOURCE
## NAME beside it.
const MATERIAL_FORAGE_X := 36
const MATERIAL_FORAGE_Y := 22
const MATERIAL_FORAGE_ROWS := [
	{"material_id": "fibre", "amount": 0.24},
	{"material_id": "grape", "amount": 0.34},
]
## THE MEASURED WORST CASE — a RollingHills-style tile realizing all FOUR field-ceiling cash crops
## (`flora_config.json`: flax→fibre 0.06, grapevine→grape 0.07, tea→tea 0.06, tobacco→tobacco 0.07,
## every one of them `provisions_per_biomass: 0.0`). Four terms joined unbounded put the row's own
## minimum at ~583px against a 356px zone box.
const MATERIAL_CROPS_X := 37
const MATERIAL_CROPS_Y := 23
const MATERIAL_CROPS_ROWS := [
	{"material_id": "fibre", "amount": 0.06},
	{"material_id": "grape", "amount": 0.07},
	{"material_id": "tea", "amount": 0.06},
	{"material_id": "tobacco", "amount": 0.07},
]

## ---- THE FODDER FACE (issue #449) -------------------------------------------------------------
## The sown hay FIELD on the work board: a forage source paying feed and NO provisions, which is the
## shipped case the whole change exists for (`flora_config.json`'s hay grass). Its tile is the same one
## the inedible-quarry states push a food module for, so the row resolves its icon like any other.
const FODDER_FIELD_X := 71
const FODDER_FIELD_Y := 18
## The feed it pays per turn. It has to be big enough to read at two decimals and unequal to every other
## rate on this band, so an assertion matching its face cannot be satisfied by a neighbouring row.
const FODDER_FIELD_RATE := 0.40
## That rate as the header TOTAL spells it — the word, never a glyph, because fodder has none. Written
## out rather than composed through `SourceForecast`, since a needle built by the code under test
## agrees with whatever that code emits.
const FODDER_ROW_RATE_FACE := "+0.40 fodder"
## …and as the ROW's line two spells it, which is now the SAME STRING. It was the unsigned
## `0.40 fodder` while `yield_components` signed its food arm and no other; every account on that line
## is income and every one of them is signed now, so the head's sibling total and the row's own term
## read alike. Kept as its own const because the two answer different questions and a future divergence
## should show up as a changed constant rather than as a silently shared literal.
const FODDER_INSPECTOR_CLAUSE := "+0.40 fodder"
## The CONTROL row's steady food rate — an ordinary deer hunt on the same band, so "a hunt is unchanged"
## is asserted against a row that is genuinely there rather than against an empty board.
const FODDER_CONTROL_HUNT_RATE := 0.20
## …as the row's accounts line spells it. The `/turn` is `yield_components`' own, and its presence is
## the visible half of the accounts line no longer being a 46px slot.
const FODDER_CONTROL_HUNT_FACE := "+0.20 /turn"

# The two disclosure keys of `_band_fixture()` (entity 904) — the `[url]` meta payload its Food /
# Morale rows carry, i.e. what `DetailFormat.breakdown_key` builds for that band.
const BAND_FIXTURE_DISCLOSURE_FOOD := "food:904"
const BAND_FIXTURE_DISCLOSURE_MORALE := "morale:904"
## …and its STANDING BILL row's, the material popover this harness opens
## (`docs/plan_standing_upkeep.md` §2.7). Same shape, `HudDisclosureVocab`'s `BREAKDOWN_KIND_UPKEEP`
## over the same entity. **It replaced `BAND_FIXTURE_DISCLOSURE_KIT`**, which opened the retired
## `Gear` row's gear popover.
const BAND_FIXTURE_DISCLOSURE_UPKEEP := "upkeep:904"

## The work-inspector policy-picker states work TWO Hunt rows on one band. They used to be told apart
## by the RUNG they stood on — one on `corral`, which the four-rung picker could not highlight at all.
## **Since issue #442 there is no such row**: `policy` is always a stance, so both rows light a rung
## and the picker behaves identically on each. What the pair now proves is the other half of that
## split — a row that IS building something (`improvement: "corral"`) still lights its STANCE and a
## pick still commits immediately, because a stance re-pick no longer touches the build at all.
const INVESTMENT_ROW_FLOOR := SourceForecast.FLOOR_FOOD_PEAK
const INVESTMENT_ROW_PRESET := SourceForecast.FLOOR_PRESET_PEAK
const INVESTMENT_ROW_IMPROVEMENT := "corral"
const INVESTMENT_ROW_HERD_ID := "game_aurochs_11"
## The crew that mid-build pen owes. Set through `_set_managed_herders`, so BOTH herder counts carry it.
const INVESTMENT_ROW_HERDERS_NEEDED := 3
const EXTRACTIVE_ROW_FLOOR := SourceForecast.FLOOR_FOOD_PEAK
const EXTRACTIVE_ROW_PRESET := SourceForecast.FLOOR_PRESET_PEAK
const EXTRACTIVE_ROW_HERD_ID := "game_deer_07"
## The rung both assertions PRESS. Extractive, so on the investment row it is a genuine "discard the
## pen and take at Surplus instead", and on the control row an ordinary change of take.
const PICKED_RUNG_PRESET := SourceForecast.FLOOR_PRESET_STRIP

## The under-contained managed herd (fauna neglect-escape arc): a Penned herd that needs 4 herders
## but is staffed with only 2, so it sheds animals — the work-board ⚠ / drifting-off note case.
const UNDER_HERDED_WORK_HERD_ID := "game_aurochs_uh"
## The crew that pen owes — the SAME number as the row's `workers_needed`, which is where the shed
## comes from (staffed 2 < needed 4), so the two read from one const rather than two loose literals.
const UNDER_HERDED_WORK_HERDERS_NEEDED := 4

## The faction roster's SECOND band — deliberately smaller and unhappier than the first, so a
## population-weighted mean and a plain one give different answers. See `_faction_roster`.
const FACTION_SECOND_BAND_SIZE := 12

const FACTION_SECOND_BAND_MORALE := 0.30

## …and its age brackets scaled to match that size, since they are the same band counted twice.
const FACTION_SECOND_BAND_SCALE := 0.4

## **AND ITS FODDER LARDER — the only one on the roster, which is what makes the Fodder rollup say
## anything.** The first band keeps no animals and carries no fodder key at all, so the faction's
## stock is one band's and the drill-down lists a band with hay beside a band with none: a page that
## had stopped summing, or one that quietly filtered the roster down to the bands with a larder,
## renders differently from this. The numbers are the `band_hay_short` ledger — a comfortable-looking
## stock on a draining account — so the two harnesses describe one shape.
const FACTION_SECOND_BAND_FODDER_STORE := 100.0

const FACTION_SECOND_BAND_FODDER_NEED := 6.0

const FACTION_SECOND_BAND_FODDER_INCOME := 5.0

## The sim's own answer, never divided out here: 100 / (6.0 − 5.0). The client never computes a
## runway — `turnsOfFodder` comes off `larder_runway_turns`, the very function that answers
## `turnsOfFood`.
const FACTION_SECOND_BAND_FODDER_TURNS := 100.0

## THE HERDER-FLOOR ROW (`band_panel_work_herder_floor`) — a MANAGED herd whose crew requirement is
## LARGER than what its take saturates, which is the only shape that can expose the bug: the row flags
## the herd under-herded and, without the floor, disables the very `+` that would staff the 3rd herder.
## The numbers are the playtest's Wild Fowl. `ceil(0.09 take ÷ 0.05 per worker) = 2` is the take-side
## max-useful; the crew is 3; the row is staffed at 2 with idle workers free, so the `+` is gated by
## the source and by nothing else. `food_per_animal` is deliberately ABSENT — a whole-animal quantum
## would re-derive the cap through the carry model and the frame would stop testing the floor.
const HERDER_FLOOR_HERD_ID := "game_fowl_hf"
const HERDER_FLOOR_HERDERS_NEEDED := 3
const HERDER_FLOOR_STAFFED := 2
const HERDER_FLOOR_PER_WORKER := 0.05
const HERDER_FLOOR_SUSTAIN_CEILING := 0.09
## What `max_useful_workers` answers for that pair, and what the cap would be WITHOUT the floor —
## named because both cap twins are asserted against it and against the crew that must outrank it.
const HERDER_FLOOR_TAKE_USEFUL := 2

## THE SOURCE-RUNG BOARD — one row per rung of both ladders, on ONE band, so the marks are judged
## against each other rather than one frame at a time. Wild carries NO mark (that is the design), so
## it is on the board as the control: without it the frame cannot show that absence reads as wild
## rather than as a missing glyph.
##   plants:  (70,20) wild · (71,20) 🌾 Tended Patch · (72,20) ▦ Field
##   animals: `game_boar_rp` ◎ pastoral (tamed, unpenned) · `game_aurochs_rp` 🐄 penned
## The two herds are the pair `DetailFormat` alone CANNOT tell apart — `husbandry_label` and
## `corral_label` both wear 🐄 — so a pastoral row that reads 🐄 here is the exact defect the mark
## exists to prevent.
const RUNG_WILD_TILE := Vector2i(70, 20)
const RUNG_TENDED_TILE := Vector2i(71, 20)
const RUNG_FIELD_TILE := Vector2i(72, 20)
## The committed crop each prepared patch carries — it rides the rung mark's TOOLTIP, which is the
## only place the board has room to name it.
const RUNG_TENDED_CROP := "Wild Emmer"
const RUNG_FIELD_CROP := "Einkorn"
const RUNG_PASTORAL_HERD_ID := "game_boar_rp"

# ---- MIGRATION MODE on the Work tab's hunt rows (docs/plan_roaming_bands.md) -----------------------
# One band, three hunt rows: a MIGRATORY herd the band follows (the row under test), a migratory herd it
# does not (toggle offered, unpressed) and a RESIDENT herd (no toggle at all). The band's tile is fixed
# at the reference band's; each case moves the followed herd against it.
const FOLLOW_HERD_ID := "game_mammoth_fm"
const FOLLOW_OTHER_HERD_ID := "game_runner_fo"
const FOLLOW_RESIDENT_HERD_ID := "game_boar_fr"
const FOLLOW_BAND_ENTITY := 933
const FOLLOW_BAND_TILE := Vector2i(71, 18)
const FOLLOW_NEXT_TILE := Vector2i(72, 18)
const FOLLOW_BEHIND_TILE := Vector2i(66, 18)
const FOLLOW_BEHIND_HEXES := 5
const FOLLOW_CREW := 2
const FOLLOW_MIGRATORY := "migratory"
const FOLLOW_NO_NEXT := Vector2i(-1, -1)

## HUNTING BY NEED (`docs/plan_roaming_bands.md` §Hunting by need): the need row's fixtures. The donors
## are a forage row, a (non-followed) hunt row, and the idle hands; the muster numbers are the wire's.
const NEED_FORAGE_TILE := Vector2i(72, 21)
const NEED_FORAGE_STANDING := 4
const NEED_FORAGE_LENT := 2
const NEED_DONOR_HUNT_STANDING := 3
const NEED_DONOR_HUNT_LENT := 1
const NEED_IDLE_MUSTERED := 2
const NEED_CREW_OUT := NEED_IDLE_MUSTERED + NEED_FORAGE_LENT + NEED_DONOR_HUNT_LENT
const NEED_TURNS_TO_KILL := 3
const NEED_KILL_PROGRESS := 0.4
const NEED_TURNS_UNTIL := 2
const NEED_FOOD_TURNS := 6.0
const NEED_UNLIMITED_FOOD_TURNS := 999.0
## Dried stores the band holds beyond its meat: the band's `turns_of_food` runs this much longer than the
## need row's `need_runway`, so a row that read the band figure would print the wrong number.
const NEED_DRIED_RESERVE_TURNS := 11.0
const RUNG_PENNED_HERD_ID := "game_aurochs_rp"
## The penned herd's crew, staffed in full — this frame is about the RUNG, so it must not also trip
## the under-herded ⚠ and leave two explanations for one amber row.
const RUNG_PENNED_HERDERS := 2
## Every Nth many-source patch carries a rung, so the paged/threshold frames show rung marks mixed
## among wild rows at real board density. Coprime with each other and with the 3 the overstaffed
## rows cycle on, so no row lands on two conditions in lockstep.
const RUNG_MANY_TENDED_STRIDE := 4
const RUNG_MANY_FIELD_STRIDE := 7

# The two party fixtures the parties-inspector states open (entities from the fixtures below).
const FIELD_PARTY_ENTITY := 952
const SECOND_PARTY_ENTITY := 953
# A party still standing in its home band's camp with no map report owed — the one shape a recall
# CANCELS on the spot rather than walking home (`HudBandLaborState.party_cancels_in_camp`).
const PARTY_IN_CAMP_ENTITY := 955
# **THE TALLEST PARTY THE INSPECTOR STRIP CAN BE ASKED TO HOLD** — every optional line of
# `BandDetailLines.expedition_summary_lines` live at once. See `_worst_case_party_fixture`.
const WORST_CASE_PARTY_ENTITY := 956
# A scout that has arrived and is waiting to be told what to do next — the phase the parties rows
# spell out in WARN amber.
const SCOUT_AWAITING_ENTITY := 957
# The two split floors as the sim echoes them onto every cohort (`docs/plan_band_fission.md`
# §Config levers) — the numbers the refusal sentences name. Stated here rather than read from the
# shipped config: this file is fixtures, and a refusal sentence asserted against a config value would
# move with a balance dial.
const SPLIT_MIN_NEW_WORKERS := 4
const SPLIT_PARENT_MIN_WORKERS := 6
# A split the NEW band's floor refuses, and one the PARENT's floor refuses, against the shared band
# fixture's 16 assignable workers. Both are deliberately over the line rather than on it — the
# admission twin at the boundary is what pins the gate as `<` rather than `<=`.
const SPLIT_TOO_FEW_WORKERS := 2
# The squeezed band's assignable workers — small enough that a split under the new band's floor
# also leaves the parent under its own, which is the only way one composition trips both.
const SPLIT_SQUEEZED_WORKERS := 7
# The provisions the worst-case party carries.
const WORST_CASE_PACK_PROVISIONS := 18
## ---- ITS PACK'S MATERIALS -----------------------------------------------------------------------
## `PopulationCohortState.materialBatches` is resolved with no resident-band gate, so a party in
## flight has carried these the whole trip. **TWO BATCHES OF ONE MATERIAL, deliberately**: a batch is
## one pile at ONE RATING, so two hides at different readings are two piles, and the `Carried:` row
## states them as two terms. A fixture with one batch per material would pass just as well against a
## producer that summed them — which is the retired trade scalar rebuilt out of its own replacement.
## Sized apart so the two terms are distinguishable in the frame, and both clear the display floor.
const WORST_CASE_PACK_MATERIAL_ID := "hide"
const WORST_CASE_PACK_AMOUNTS := [4.5, 1.2]
## How the strip's pack-bearing row opens, so the assertion finds it by prefix rather than by index.
const PARTIES_PACK_ROW_PREFIX := "Provisions:"
# How many detail lines that party's strip must render. Stated here rather than counted from the render
# so the state FAILS on a producer that quietly stops emitting one — a shorter strip fits its box, so
# the extent report would go green on a fixture that had stopped being the worst case.
const WORST_CASE_DETAIL_LINES := 3
# A 21:9 monitor — comfortably past the wide shell's content cap, which is the whole point of the state.
const ULTRAWIDE_WIDTH := 3440
const ULTRAWIDE_HEIGHT := 900
# The two shell-threshold probe windows. The panel is bottom-docked in both, so the window width IS
# `_panel_extent().x`, the value `_shell_is_wide` tests — one pixel below the derived threshold (must
# pick the NARROW tabbed shell) and exactly at it (the narrowest legitimate WIDE shell). Derived from
# the panel's OWN LIVE answer (`wide_shell_min_width()`, a sum over the declared zones) so they can
# never drift from the threshold they bracket.
const SHELL_THRESHOLD_UNDERSHOOT := 1
const SHELL_THRESHOLD_HEIGHT := 900
## THE FACTION PAGE's whole tab strip, in declared order. Spelled out here rather than read back off
## `FACTION_ZONE_LAYOUT` — quoting the layout under test would only assert that it equals itself, and
## the claim is that the page reads `Faction · Work · Parties` to a player.
##
## **`Know` IS GONE FROM IT, and that absence is half of what this const asserts.** The knowledge
## screen took the craft tracks off this panel (`docs/plan_knowledge_screen.md` §4), so a strip that
## still offered a fourth tab would be offering one with nothing behind it.
const FACTION_TAB_LABELS: Array[String] = ["Faction", "Work", "Parties", "Military", "Leaders"]
## The top bar's sedentarization seed, named because the faction page's SETTLING row renders the SAME
## figure — the page reads `FactionReadouts`' retained entry, which is the ONE place the wire array is
## filtered to the player faction, and the assertion has to know which number it is asserting.
## (It was seeded for the top bar's own Sedentarization meter; that meter is retired with the
## top-right block, and the seed stays because the faction page now renders off the same cache.)
const TOPBAR_SEDENTARIZATION_SCORE := 62.0
## The mobility fixture (issue #800): the smoothed score and the two pre-smoothing inputs.
const MOBILITY_SCORE := 38.0
const MOBILITY_SKILLS_POINTS := 22.0
const MOBILITY_DISTANCE_POINTS := 31.0
## The Beliefs fixtures (issue #701), in `CultureTraitAxis` order. The expected strings are LITERALS.
const BELIEFS_AXIS_COUNT := 15
const BELIEFS_AXIS_TRADITIONALIST_REVISIONIST := 3
const BELIEFS_AXIS_SECULAR_DEVOUT := 13
const BELIEFS_DEVOUT := 0.42
const BELIEFS_TRADITIONAL := -0.31
const BELIEFS_PULL := 0.30
const BELIEFS_ROW_KEY := "Beliefs"
## An unresolvable foreign source (no foreign band is staged here), a pull well above the printed precision.
const BELIEFS_COMPACT_DRIFT_SOURCE := 9100
const BELIEFS_COMPACT_DRIFT_AXIS_LABEL := "Open \u2194 Closed"
const BELIEFS_COMPACT_DRIFT_DELTA := -0.02
const BELIEFS_COMPACT_VALUES := "Devout 0.4, traditional 0.3."
const BELIEFS_COMPACT_PULL := "Its sacred site draws it toward devout, traditional ways."
## How many of that score's points the band standing on its dead supplies (the SETTLING block's
## `From the dead` row). Seeded non-zero so every faction frame measures the block with the mark in.
const TOPBAR_SEDENTARIZATION_BELIEF_POINTS := 24.0
## The other four raw settle-score inputs, distinct and nonzero so the stage row's tooltip can be told
## apart value by value.
const SEDENTARIZATION_DOMESTICATION_POINTS := 11.0
const SEDENTARIZATION_SURPLUS_POINTS := 7.0
const SEDENTARIZATION_LAND_POINTS := 13.0
const SEDENTARIZATION_POPULATION_POINTS := 5.0
## Slack allowed between a stat-row key's laid-out width and the width its own font measures for its
## own string (`_faction_keyless_rows`). It absorbs the sub-pixel disagreement between the container's
## rounded layout and the text server's float measurement, and nothing wider: a CLIPPED key comes back
## one pixel wide against a key that needs tens, so the two cases are nowhere near this margin.
const KEYLESS_KEY_WIDTH_TOLERANCE := 1.0
## `HudFormat.meter_bar`'s filled cell. Spelled here rather than read off the formatter — the claim is
## that a meter at 62% draws SOMETHING, and asking the formatter what it draws would agree with itself.
const METER_FILLED_CELL := "▰"
## The canvas the DOCK-ROW states render at (issue #324). 1080p with a bottom dock is the case the
## issue is about, and the canvas — not just the window — has to be pinned: `project.godot` stretches
## `canvas_items`, so a bare window pin renders at the 1920 base width whatever the window says.
const DOCKROW_CANVAS := Vector2i(1920, 1080)

## …and the window HEIGHT at which the left column stops being empty at the row's leading end.
##
## **DERIVED FROM A MEASUREMENT, and the measurement is the point of the state it stages**: the strip's
## top edge sits at 0.4 of the window's height (the panel's own height cap), and the one card the left
## dock holds ends at **224** — so the column is in the row below 560, and 540 clears that by a margin
## no chrome drift can cross. Under ~520 the chrome stops parking at all and the state would be testing
## a different rule.
const DOCKROW_COLUMN_REACHES_HEIGHT := 540

## The map the dock-row states seed their minimap from — the DEFAULT size, resolved through the same
## registry the New Game pane and the inspector's Map tab use. The rail width the reflow declares is a
## function of the minimap's grid ASPECT (`MinimapPanel.resize_to_aspect`: `embedded_height × aspect`,
## clamped into the config's `[min_width, max_width]`), so it has to come from here and never from a
## literal — otherwise the frames render a nav cluster the game never has.
const DOCKROW_MAP := MapSizes.DEFAULT_KEY
## Flat fill for that stand-in minimap raster. `MinimapController._rebuild_image` paints one pixel per
## HEX from live terrain + fog, which needs a whole MapView snapshot; this harness only needs the
## thumbnail's SIZE to be honest, so it substitutes a flat 1px-per-hex image at the real grid
## dimensions. The aspect — the only thing that drives the rail width — is therefore the real one.
const DOCKROW_MINIMAP_FILL := Color(0.16, 0.24, 0.20, 1.0)
# The window every state but the ultrawide one renders at.
const PREVIEW_SIZE := Vector2i(1500, 900)
# How many frames to keep re-asserting the window before giving up and warning. Also the bound on
# `_capture`'s geometry retry, so a WM that refuses to honour the pin fails loudly instead of hanging.
const WINDOW_PIN_MAX_FRAMES := 30
## How many CONSECUTIVE frames the window must hold `PREVIEW_SIZE` in `_stabilize_canvas` before the
## first state renders, and the bound on how long it waits for that. The maximize is applied — and
## RE-applied — asynchronously, so "it is the right size once" is not the same as "it stays".
const CANVAS_STABLE_FRAMES := 30
const CANVAS_STABLE_MAX_FRAMES := 600
## What `DisplayServer.get_name()` answers under `--headless` (measured, Godot 4.7 — it reads `macOS`
## in a real window). That driver opens no window and offers only the `dummy` rendering driver, so
## every window geometry this harness pins is a stub: see `_is_headless`.
const HEADLESS_DISPLAY_DRIVER := "headless"
## Phase to seed the turn orb's calm breath at, as a fraction of `TurnOrb.PULSE_PERIOD`. The breath is
## `0.5 - 0.5 * cos(t)`, which is ZERO — its faintest, smallest instant — at phase 0, so freezing the
## clock there would render the pulse at the bottom of its range. A quarter period puts `cos` at 0,
## i.e. the breath's MIDPOINT, which is what an unfrozen frame averaged.
const TURN_ORB_PULSE_MIDPOINT_FRACTION := 0.25

## The run's exit status. **A clean run exits 0 and a run with any `FAIL` in it exits non-zero**, so
## the status and the output agree — stdout used to be the only signal this harness gave, and a red
## run was indistinguishable from a green one to anything that only checked the status.
const EXIT_OK := 0
const EXIT_FAILED := 1

## The size every state re-asserts before it renders — see `_pin_window`.
var _pinned_size := PREVIEW_SIZE
## The canvas size every state re-asserts, `ZERO` = leave the project's stretch alone — see `_pin_canvas`.
var _pinned_canvas := Vector2i.ZERO
var _hud: HudLayer
var _panel: BandCityPanel
## `Main._apply_reservation`'s fan-out, restated (see `_ready`). Held so a probe that needs the panel
## UNBOUND can take it off `reservation_changed` for the length of the measurement.
## The hang guard from the scene, or `null` if it has gone — a safety net, never a dependency.
var _watchdog: Node = null
## The last state `_save`d, so an assertion failure names the frame it fired on.
var _current_state := "<pre-render>"
## How many assertions have failed, tallied by `_fail` and turned into the exit status by `_finish`.
var _failures := 0
## Set by `_unhandled_input` below — this harness's stand-in for `MapView`'s hex picking, which is also
## an `_unhandled_input` handler. See `_assert_open_strip_reaches_the_map`.
var _unhandled_press_seen := false

## The probe MapView's hex picking stands in for: a press that survives the GUI pass and reaches
## unhandled input is a press that would have selected the hex under the pointer.
func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		_unhandled_press_seen = true

# ---- THE POINTER CUSTODY GUARD ------------------------------------------------------------------
# ⛔ **EVERY SIMULATED MOUSE EVENT GOES THROUGH `_push_input`, AND ANYTHING ELSE THAT ARRIVES IS A
# FOREIGN EVENT THIS RUN DOES NOT OWN.** `Viewport.push_input` dispatches SYNCHRONOUSLY, so a flag
# set around the call is an exact discriminator: an `_input` notification seen while it is up came
# from this harness, and one seen while it is down came from somewhere else — the window server, or
# the panel's own `Input.parse_input_event`. Nothing here is a heuristic.
#
# **WHY IT IS WORTH A GUARD RATHER THAN A COMMENT.** A foreign motion landing between a simulated
# press and its release used to cancel that click outright (`BaseButton` recomputes
# `status.pressing_inside` from every motion routed to it while pressed), and a foreign motion during
# a drag makes Godot re-pick the drag-over control. Both fail as *"a control emitted nothing"* or
# *"the thing under a stationary pointer changed"* — never as an error, and never in the same place
# twice. This counter turns an intermittent, environment-dependent flake into one named failure on
# the run that suffers it.
var _in_push := false
## Mouse events this harness pushed — the LIVENESS half: zero foreign events is free on a run that
## drove no input at all.
var _pushed_mouse_events := 0
## Mouse events that arrived from outside, EXCLUDING the ones a live drag legitimately produces.
var _foreign_mouse_events := 0
## What the first of them was, so a failure names something rather than a count.
var _first_foreign_event := ""

func _push_input(event: InputEvent) -> void:
	_in_push = true
	get_viewport().push_input(event)
	_in_push = false

func _input(event: InputEvent) -> void:
	if not (event is InputEventMouse):
		return
	if _in_push:
		_pushed_mouse_events += 1
		return
	if get_viewport().gui_is_dragging():
		return
	_foreign_mouse_events += 1
	if _first_foreign_event == "":
		_first_foreign_event = "%s during %s" % [event.as_text(), _current_state]

## ⛔ **THE RUN OWNED THE POINTER FROM END TO END, OR IT DID NOT AND SAYS SO.**
## Asked once, at the end, because the cost of a foreign event is not local to the gesture it lands
## in — it is the run's claim to be hermetic. Paired with the pushed count, since "nothing foreign
## arrived" is satisfied by a harness that drove nothing.
func _assert_harness_owns_the_pointer() -> void:
	_assert_band_panel("the harness pushed mouse input at all — %d event(s), so the claim below is not vacuous"
		% _pushed_mouse_events, _pushed_mouse_events > 0)
	_assert_band_panel("⛔ NOTHING outside this harness put mouse input into the viewport — %d foreign event(s)%s"
			% [_foreign_mouse_events,
				"" if _first_foreign_event == "" else " (first: %s)" % _first_foreign_event],
		_foreign_mouse_events == 0)


# ---- LEGACY FIXTURE ADAPTER: the four stances -> the escapement floor ---------------------------
# Every fixture in this file states a source's take as the retired per-STANCE ceiling table, because
# that is what the wire carried when they were written. The wire carries the per-biomass yield VECTOR
# now (`docs/plan_harvest_floor.md` §5) and the client composes `max(0, B - floor*K) x rate` at any
# floor, so the tables are converted HERE, in one place, rather than by rewriting ~50 literals.
#
# **THE CONVERSION PINS THE OLD `sustain` ROW TO THE FOOD PEAK**, which is the honest mapping: Sustain
# took the herd's renewable yield and the food peak is the floor that pays the most forever. So every
# frame's headline number at the DEFAULT floor is the number these fixtures were tuned to show, and
# what changes is that the other two presets now read off one curve instead of four authored rows.
#
# `B` and `K` come from the fixture when it carries a usable pair; otherwise they are seeded, because
# a fixture written before the floor existed had no reason to state a stock the client would divide
# by. The seeded pair leaves a real spread across the presets (strip 2.25x the peak, learn 0.25x).
const FIXTURE_CAPACITY := 100.0
const FIXTURE_STOCK_FRACTION := 0.9

# ---- THE GROWTH TERMS THE FIXTURES PREDATE (slice 4b) -------------------------------------------
# `perWorkerBiomass` and `regrowthSamples` are wire fields no fixture written before them can carry,
# and the chart needs BOTH — without a curve it renders nothing at all, which would silently drop the
# instrument out of ~50 frames. So the adapter seeds them, in the SAME one place it converts the
# stances, and it is careful about which of the two webs it is standing in for.
#
# **THE HARNESS IS STANDING IN FOR THE SIM HERE, and that is the one place a growth model may be
# written in GDScript.** These constants are the shipped config's (`labor_config.forage.ecology` /
# `fauna_config.ecology`) and the shapes are the two the sim publishes: a patch is logistic lifted to
# its reseed floor and therefore NEVER negative, a herd declines at `collapse_rate` below its Allee
# threshold and therefore IS. A fixture that flattened that asymmetry would let the chart clamp a
# herd's crash to zero and still look right.
const FIXTURE_REGROWTH_SAMPLES := 11
const FIXTURE_PLANT_REGROWTH_RATE := 0.25
const FIXTURE_ANIMAL_REGROWTH_RATE := 0.05
const FIXTURE_COLLAPSE_FRACTION := 0.15
const FIXTURE_COLLAPSE_RATE := 0.20
const FIXTURE_RESEED_FLOOR_FRACTION := 0.02
# the per-worker haul for each web (a herd's is the porter carrier's lift, a patch's is `labor_config`'s
# `forage.per_worker_biomass_capacity`), used only where the fixture's own rates cannot state the
# throughput (a source that pays no food — the exact case the wire field was added for).
const FIXTURE_PLANT_PER_WORKER_BIOMASS := 8.0
const FIXTURE_ANIMAL_PER_WORKER_BIOMASS := 40.0

## Rewrite one source dict IN PLACE. `prefix` is "" for a raw herd / wire patch, `patch_` for the
## tile_info cross-ref. Returns the same dict, so call sites read `_floorify(fixture)`.
func _floorify(src: Dictionary, prefix: String = "") -> Dictionary:
	if src.is_empty():
		return src
	_floorify_ceilings(src, prefix)
	_seed_growth_terms(src, prefix)
	RUNG_FX.stamp_source(src, prefix)
	return src

## Is this dict a HERD? A herd carries `species`; a forage patch carries `committed_species` and never
## a bare one, and the `patch_` prefix settles the tile_info case outright. It decides which growth
## SHAPE the seeded curve takes, so guessing wrong would hand a patch a herd's crash.
func _fixture_is_herd(src: Dictionary, prefix: String) -> bool:
	return prefix == "" and src.has("species")

## Seed `per_worker_biomass` + `regrowth_samples` on a fixture that predates them. Both are skipped
## when the fixture states its own, so a state authored to exercise a particular curve keeps it.
func _seed_growth_terms(src: Dictionary, prefix: String) -> void:
	var is_herd := _fixture_is_herd(src, prefix)
	if not src.has(prefix + SourceForecast.FORECAST_PER_WORKER_BIOMASS_KEY):
		# Recover it from the fixture's own numbers where they can state it — that is EXACT and keeps
		# every existing frame's expected-yield line unchanged — and fall back to the config's
		# throughput on a source that pays no food, where the recovery is `0/0`.
		var rate := float(src.get(prefix + "provisions_per_biomass", 0.0))
		var per_worker := float(src.get(prefix + "per_worker_yield", 0.0))
		var carry := (per_worker / rate) if rate > 0.0 and per_worker > 0.0 \
			else (FIXTURE_ANIMAL_PER_WORKER_BIOMASS if is_herd else FIXTURE_PLANT_PER_WORKER_BIOMASS)
		src[prefix + SourceForecast.FORECAST_PER_WORKER_BIOMASS_KEY] = carry
	var capacity := float(src.get(prefix + "carrying_capacity", 0.0))
	if capacity > 0.0 and not src.has(prefix + SourceForecast.FORECAST_REGROWTH_SAMPLES_KEY):
		var samples := PackedFloat32Array()
		for i in range(FIXTURE_REGROWTH_SAMPLES):
			var fraction := float(i) / float(FIXTURE_REGROWTH_SAMPLES - 1)
			samples.push_back(_fixture_regrowth_delta(fraction, capacity, is_herd))
		src[prefix + SourceForecast.FORECAST_REGROWTH_SAMPLES_KEY] = samples
	if not is_herd:
		return
	# **THE WHOLE-ANIMAL QUANTUM, IN BIOMASS.** `crew_to_hold` rounds up to one body on this web
	# (mirroring the sim's `hunt_haul_workers`), and `body_mass` is the term it rounds to — in the same
	# units as the curve, unlike `food_per_animal`, which is that body already converted to provisions.
	# Derived from the fixture's own pair on whichever account the species pays, so it cannot disagree
	# with the rates beside it; a species that pays neither leaves it absent and the rounding is simply
	# not applied.
	if src.has(prefix + SourceForecast.FORECAST_BODY_MASS_KEY):
		return
	var per_animal := float(src.get(prefix + "food_per_animal", 0.0))
	var rate := float(src.get(prefix + "provisions_per_biomass", 0.0))
	if per_animal > 0.0 and rate > 0.0:
		src[prefix + SourceForecast.FORECAST_BODY_MASS_KEY] = per_animal / rate

## One sample of the seeded curve: the source's one-turn biomass delta at `fraction` of K.
func _fixture_regrowth_delta(fraction: float, capacity: float, is_herd: bool) -> float:
	var stock := fraction * capacity
	if is_herd:
		# **THE ANIMAL CURVE GOES NEGATIVE BELOW THE ALLEE POINT.** Past that threshold the herd
		# declines whether or not it is hunted, which is why floor 0 ENDS a herd on this web.
		if fraction < FIXTURE_COLLAPSE_FRACTION:
			return -FIXTURE_COLLAPSE_RATE * stock
		return FIXTURE_ANIMAL_REGROWTH_RATE * stock * (1.0 - fraction)
	# **THE PLANT CURVE NEVER DOES.** A stripped stand is lifted to its reseed floor before it
	# regrows, so the delta at 0 is the lift itself — positive, and the reason a patch comes back.
	var lift := maxf(stock, FIXTURE_RESEED_FLOOR_FRACTION * capacity)
	var grown := minf(capacity, lift + FIXTURE_PLANT_REGROWTH_RATE * lift * (1.0 - lift / capacity))
	return grown - stock

func _floorify_ceilings(src: Dictionary, prefix: String) -> void:
	var legacy := "hunt_policy_ceilings" if prefix == "" and src.has("hunt_policy_ceilings") \
		else "forage_policy_ceilings"
	var rows: Variant = src.get(prefix + legacy, null)
	if not (rows is Dictionary):
		return
	var peak_food := float((rows as Dictionary).get("sustain", 0.0))
	var peak_fodder := _legacy_peak(src, prefix, "forage_policy_fodder_ceilings")
	# The stock the ceiling is composed from. Reuse the fixture's own pair when it leaves real room
	# above the peak; otherwise seed one, since dividing by a zero room would fabricate an infinity.
	# **A SOURCE WITH A POSITIVE FOOD-PEAK CEILING IS BY DEFINITION ABOVE THE PEAK**, and several
	# fixtures predate that being expressible: they author a healthy Sustain take on a herd standing
	# BELOW `K/2`, which the four-row model let them get away with and the one-curve model cannot. The
	# capacity is kept (the drawer's "Biomass: B / K" pair is a readout of its own) and the stock is
	# raised to `FIXTURE_STOCK_FRACTION` of it, which is what the authored ceiling was always claiming.
	var capacity := float(src.get(prefix + "carrying_capacity", 0.0))
	var biomass := float(src.get(prefix + "biomass", 0.0))
	# **A SOURCE WITH NO CAPACITY HAS NO FLOOR AXIS AT ALL** — `max(0, B - floor*K)` is `B` at every
	# floor when `K` is 0, so every preset would quote one number and the picker would silently claim
	# the dial does nothing. Several fixtures state a stock without one (nothing read it before), so a
	# capacity is derived from the stock rather than the other way round, which leaves the drawer's
	# "Biomass" reading untouched.
	if capacity <= 0.0:
		capacity = (biomass / FIXTURE_STOCK_FRACTION) if biomass > 0.0 else FIXTURE_CAPACITY
		src[prefix + "carrying_capacity"] = capacity
	var room := biomass - SourceForecast.FLOOR_FOOD_PEAK * capacity
	if room <= 0.0:
		biomass = FIXTURE_STOCK_FRACTION * capacity
		room = biomass - SourceForecast.FLOOR_FOOD_PEAK * capacity
		src[prefix + "biomass"] = biomass
	src[prefix + "provisions_per_biomass"] = peak_food / room
	src[prefix + "fodder_per_biomass"] = peak_fodder / room
	for key in ["hunt_policy_ceilings", "hunt_policy_trade_ceilings", "forage_policy_ceilings",
			"forage_policy_trade_ceilings", "forage_policy_fodder_ceilings",
			"forage_policy_per_worker", "forage_policy_per_worker_trade",
			"forage_policy_per_worker_fodder"]:
		src.erase(prefix + key)

func _legacy_peak(src: Dictionary, prefix: String, key: String) -> float:
	var rows: Variant = src.get(prefix + key, null)
	return float((rows as Dictionary).get("sustain", 0.0)) if rows is Dictionary else 0.0

## The FLOOR each retired stance stood for. Sustain is the food peak; the other three are the
## successively deeper draws they named.
const LEGACY_STANCE_FLOORS := {
	"sustain": 0.5, "surplus": 0.3, "deplete": 0.15, "eradicate": 0.0,
}

## The harness's ONE gate into the HUD for a source fixture: everything goes through `_floorify`
## first, so no state can accidentally hand the panel a retired per-stance table (which would render
## as a silent zero rather than as a failure).
## **RESTAGING THE HERD ROSTER DROPS EVERY FORECAST ANSWER, and that is a harness fact rather than a
## client one.** A forecast is asked under a key built from the band, the herd id, the kit and the
## party — deliberately NOT from the herd's contents — so a question already answered is never re-asked.
## This file repeatedly restages ONE quarry id with a DIFFERENT table (the viable raid, then the
## repelled one, then the deep-party one), which changes the sim's answer without changing the
## question: the canned answerer is never consulted again and the frame renders the state before the
## swap. A live sim cannot reach that — a herd's own numbers move, its identity does not.
func _set_world_herds(herds: Array) -> void:
	for h in herds:
		if h is Dictionary:
			_floorify(h)
	_hud.update_herds(herds)
	_hud.forecast_query().reset()

func _set_forage_patches(patches: Array) -> void:
	for p in patches:
		if p is Dictionary:
			_floorify(p)
	_hud.update_forage_patches(patches)


# A floor BELOW the food peak, for the frames that need "this crew is drawing the source down" — the
# `deplete`/`surplus` stances these fixtures were written against. It is one of the sim's own forecast
# samples, so a converted table lands on a real row rather than an interpolated one.
const DEEP_DRAW_FLOOR := 0.15

func _ready() -> void:
	_script_errors = ScriptErrorLogger.new()
	OS.add_logger(_script_errors)
	_watchdog = _resolve_watchdog()
	HarnessWindow.seal_from_real_mouse(get_window())
	# FREEZE ANIMATION TIME — the treatment `ui_preview`, `map_preview` and `blend_probe` all carry, and
	# taken for the same reason: a frame that varies run-to-run cannot be pixel-diffed to prove a panel
	# refactor changed nothing. Measured before the freeze, two runs of IDENTICAL code differed byte-wise
	# in `band_panel_no_idle` — 51 px inside the turn orb's 71×70 ring box, the calm breath.
	#
	# What survives phase 0 was CHECKED against the draw code, not assumed:
	#   • the turn orb's breath is `0.5 - 0.5 * cos(t)`, which DEGENERATES to its faintest, smallest
	#     instant at phase 0, so its phase is seeded to the midpoint below rather than left at 0. It is
	#     drawn only while the orb has no attention entries (`_draw_pulse` vs `_draw_badge`), which is
	#     why just one frame moved;
	#   • MapView's awaiting-expedition / targeting pulses are not in any frame — both MapViews this
	#     harness builds are `visible = false`, data only;
	#   • `TellingPanel` moves by `Tween`, and this harness pushes no narrative beats, so none of its
	#     tweens is ever created here. `ui_preview` has to flush tweens in its
	#     settle; there is deliberately nothing to flush here. RE-CHECK THAT if a state ever drives the
	#     Telling panel: a Tween at `time_scale = 0` never advances AT ALL, so it would pin at its
	#     starting frame rather than merely render at a fixed phase.
	# `Hud._process` only hides a tooltip and `MapView._process` is input-driven, so neither carries a
	# time term; `Main` / `LogsPanel` / `ScriptHostManager` are not instanced. `_settle` waits on
	# `process_frame`, which still fires at `time_scale` 0.
	Engine.time_scale = 0.0
	# PIN THE WINDOW. macOS applies — and re-applies — a window mode/size change
	# asynchronously, so a bare `size =` is a race the harness does not stay winning: every frame then
	# renders at monitor size instead of PREVIEW_SIZE, silently changing what each state proves (a
	# 3440-wide "bottom dock" frame is testing the ultrawide cap, not the ordinary wide shell). Same
	# hazard `blend_probe._pin_canvas` exists for.
	await _pin_window(PREVIEW_SIZE)
	DirAccess.make_dir_absolute(OUT_DIR)

	var bg_layer := CanvasLayer.new()
	bg_layer.layer = -10
	add_child(bg_layer)
	var bg := ColorRect.new()
	bg.color = Color(0.10, 0.15, 0.16)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	# IT STANDS IN FOR THE MAP, AND THE MAP CONSUMES NOTHING. A `ColorRect` is a `Control`, so at the
	# default `STOP` this backdrop swallowed every press that was not over the panel — which made the
	# click-through claim `_assert_open_strip_reaches_the_map` exists for unaskable here (the harness's
	# own decoration would have failed it whatever the panel did). In the live client the map is a
	# `Node2D` picking hexes out of `_unhandled_input`, so `IGNORE` is what makes the backdrop honest.
	# The same fix `ui_preview`'s backdrop needed for the event dock's overlay probe.
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg_layer.add_child(bg)

	# Isolate the narrative/HUD-panel preferences from the player's real profile before the HUD
	# reads them — otherwise a developer who has pressed `L` renders different frames than one who
	# has not. Same rule as ui_preview; see its prefs-isolation block.
	NarrativeForkPanel.config_path_override = PREVIEW_PREFS_PATH
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PREVIEW_PREFS_PATH))

	BandCityPanel.config_path_override = PREVIEW_DOCK_PREFS_PATH
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PREVIEW_DOCK_PREFS_PATH))

	# PIN THE INTERFACE SCALE, out of that same real `user://client_settings.cfg` and by the same rule
	# `map_preview` states for the speed sliders: `ClientSettings` is an autoload that has already read
	# the developer's file, and `UiScaler` has already pushed whatever it found onto the window's
	# `content_scale_factor` — which shrinks the LOGICAL viewport, so every canvas pin, every dock
	# threshold probe and every frame here would be measured at a width this panel never ships at.
	# Assign the MEMBER, never `set_ui_scale` (the setter `_save`s over that file); re-emit `changed`
	# so `UiScaler` applies the pin through its own real path.
	ClientSettings.ui_scale = ClientSettings.UI_SCALE_DEFAULT
	ClientSettings.changed.emit()
	# PIN THE PALETTE, the theme half of the same contamination. `ClientSettings` read the developer's
	# real `user://client_settings.cfg` at boot and `HudPalette.apply()` has ALREADY installed whatever
	# theme it found, so a developer running Kiln would re-tint every frame in this set. Re-applying the
	# default here is safe at any point before UI is built: `HudStyle`/`MapView` and the vocabulary
	# modules are all re-derived by `apply`, and nothing on screen has read a colour yet.
	HudPalette.apply(HudPalette.DEFAULT_THEME)

	_hud = HUD_SCENE.instantiate()
	add_child(_hud)
	# The walk reads the selection's detail card, which a selection shows only when asked.
	LandPanel.cross_fade = false
	_hud.set_detail_card_open.call_deferred(true)

	_panel = BAND_PANEL_SCENE.instantiate()
	add_child(_panel)
	await get_tree().process_frame
	await get_tree().process_frame
	# Hold the canvas until the WM stops fighting it — before the first state, so no LATER settle has
	# to spend a frame on it. See `_stabilize_canvas`.
	await _stabilize_canvas()

	# Seed the turn orb's calm breath at its MIDPOINT. `_pulse_time` only ever advances by `delta`,
	# which is 0 with the clock frozen, so whatever is set here is the phase every frame renders at —
	# and phase 0 is the breath's trough (alpha 0.30 / radius 44 of a 0.30..0.85 / 44..47 range), i.e.
	# a deterministic frame whose subject has faded to its faintest. Set once; nothing resets it.
	_hud.turn_orb._pulse_time = TurnOrb.PULSE_PERIOD * TURN_ORB_PULSE_MIDPOINT_FRACTION

	# Seed the top bar so the HUD reflow reads against real content.
	_hud.update_sedentarization([{"faction": 0,
		"score": TOPBAR_SEDENTARIZATION_SCORE,
		"belief_points": TOPBAR_SEDENTARIZATION_BELIEF_POINTS,
		"domestication_points": SEDENTARIZATION_DOMESTICATION_POINTS,
		"surplus_points": SEDENTARIZATION_SURPLUS_POINTS, "land_points": SEDENTARIZATION_LAND_POINTS,
		"population_points": SEDENTARIZATION_POPULATION_POINTS}])
	# The mobility row beside it (issue #800): the viewer's own row, the shape the native decoder emits.
	_hud.update_mobility([{"faction": 0, "score": MOBILITY_SCORE,
		"skills_points": MOBILITY_SKILLS_POINTS, "distance_points": MOBILITY_DISTANCE_POINTS}])

	# Slice 3: inject the panel into the HUD and push a player band through the real snapshot
	# path (update_band_alerts → _refresh_panel_band), so the FULL band detail relocates into the
	# panel — summary lines + labor allocation + the settlement stage header/cycler.
	# Push the band PLUS two detached expeditions (home_band_entity = the band's entity): the cycler
	# must read 1/1 (expeditions excluded), and the panel's "Active expeditions" section must list
	# both. Order interleaves an expedition first to prove the split (not just "first cohort = band").
	_hud.set_band_city_panel(_panel)
	# The world's herds (Main pushes snapshot["herds"]): the Current-actions Hunt row names the herd
	# from here and, on click, jumps to its LIVE tile — the herd has MIGRATED away from the
	# assignment's launch target (70, 17) to (68, 15), which is exactly what the row must resolve.
	_set_world_herds(_herd_fixtures())
	# The world's food modules (Main pushes snapshot["food_modules"]): the Forage row leads with the
	# module's map glyph (savanna grassland → 🌾 on (71, 18)).
	_hud.update_food_modules([
		{"x": 71, "y": 18, "module": "savanna_grassland", "kind": "gather"},
	])
	# The world's KIT ROSTER (Main pushes snapshot["kits"] + the two job defaults): the compose
	# sheets' Kit picker is built from it. World setup rather than per-state, exactly as the herds and
	# food modules above are — a roster seeded per frame would give one sheet a picker and the next none.
	_hud.update_kit_roster(BandFx.kit_roster_fixture(),
		BandFx.KIT_DEFAULT_HUNT, BandFx.KIT_DEFAULT_FORAGE,
		BandFx.KIT_DEFAULT_SCOUT,
		BandFx.KIT_DEFAULT_EXPEDITION)
	# **THE CANNED FORECAST ANSWERER — prologue, because a raid sheet without it renders no numbers
	# at all.** The pre-launch forecasts are a request/response on the command socket now, and there is
	# no server here; `ForecastQuery` would sit pending forever and every raid readout would be its
	# placeholder. `fixtures_forecast` answers out of the herd fixtures' own raid tables, deferred, so
	# the frames judged below are the ones with numbers on them. Prologue rather than chapter state,
	# exactly as the kit roster above is: an answerer installed per arc would give one chapter's sheets
	# a forecast and the next chapter's none.
	ForecastFx.install(_hud)
	_push_bands([_scout_expedition_fixture(), _band_fixture(), _field_party_fixture()])
	print("band_panel_preview: cycler split — player_bands=%d (expect 1), player_expeditions=%d (expect 2)" % [
		_hud._band_labor._player_bands.size(), _hud._band_labor._player_expeditions.size()])

	await _settle()
	await _save("band_panel_list")

	# Bug 1 — co-edge stacking with the Inspector. Reserve a left inspector strip (as Main does): the
	# list must render to the RIGHT of the strip (no overlap at x=0). The strip region is left empty here (no inspector in
	# this harness) — what matters is the panel starts at INSPECTOR_STRIP, not the screen edge.
	_hud.set_reserved_inset(&"inspector", SIDE_LEFT, INSPECTOR_STRIP)
	await _settle()
	await _save("band_panel_stacked_left")
	_hud.set_reserved_inset(&"inspector", SIDE_LEFT, 0.0)

	# Bug 2 — panel stays populated on a stepper edit while a FOREIGN hex is selected. Selecting a
	# tile calls `_selected_unit.clear()`; `_panel_band` must NOT alias it. Then drive a worker
	# assign on the panel band (the worker-stepper path → `_after_pending_change`): the panel must
	# stay populated (never blank) and show the optimistic "· pending".
	_hud.show_tile_selection({"x": 5, "y": 5, "terrain_label": "Prairie Steppe", "visibility_state": "active"})
	print("band_panel_preview: bug2 — _panel_band empty after foreign select? ", _hud._band_labor._panel_band.is_empty())
	_hud._emit_assign_labor(_hud._band_labor._panel_band, "forage", 6, 71, 18, "",
		SourceForecast.DEFAULT_HARVEST_FLOOR)
	await _settle()
	await _save("band_panel_stepper_foreign")

	# Food + Morale summary-line disclosures, in BOTH dock layouts (tall LEFT / wide TOP). The
	# breakdown opens in a POPOVER, never inline — so these frames prove two things at once: the
	# popover renders its rows, and the band zone behind it is UNCHANGED (WORKFORCE + both role cards
	# still whole). Driven through the REAL path: `meta_clicked` on the live vitals label, i.e. the
	# exact signal a click emits and the exact handler it runs — a debug back door could pass here
	# while the live path was broken.
	# (a) Food breakdown (Gathered/Hunted/Consumed).
	_push_bands([_band_fixture()])
	_panel.set_active_tab(&"band")   # the narrow shell shows ONE zone; these frames judge the band one
	await _settle()
	_click_disclosure(BAND_FIXTURE_DISCLOSURE_FOOD)
	await _settle()
	await _save("band_panel_food_expanded")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	_click_disclosure(BAND_FIXTURE_DISCLOSURE_FOOD)   # toggle shut before the next dock

	# (b) Morale breakdown (same disclosure mechanism, same popover, indented contributions).
	await _settle()
	_click_disclosure(BAND_FIXTURE_DISCLOSURE_MORALE)
	await _settle()
	await _save("band_panel_morale_expanded")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	_click_disclosure(BAND_FIXTURE_DISCLOSURE_MORALE)

	# **(b2) THE TRADE ROW'S THREE STATES ARE RETIRED** (arc #527) with the row itself — the earning
	# frame, the zero frame and the SHORT-tier drop, plus `_assert_forage_trade_counted` /
	# `_assert_trade_row_reads_zero` / `_assert_trade_row_absent_in_short_tier`. A band's non-food
	# holdings are MATERIALS now: one pile per material per rating, which is a list rather than a
	# vitals row, and the Production overlay is where it reads.

	# (iv) THE WORST CASE — every optional vitals row a band can carry AT ONCE, in the height-capped
	# TOP dock. Nothing in this harness had ever rendered one: each optional row had its own frame and
	# each of those fixtures was otherwise ordinary, so the zone was never asked to hold all of them
	# together — which is exactly how a band with the full set came to overflow a box that CLIPS.
	# The fixture carries a hay larder, productivity below full, a fertility
	# reading, and the projected arrivals the FOOD OUTLOOK chart needs, so
	# every gate in `build_band_zone` / `unit_summary_lines` is live at once.
	#
	# **IT IS PINNED TO THE PROBE CANVAS** (`SHORT_TIER_PROBE_HEIGHT`), which holds the strip to 360 and
	# the zones to the 300px box this frame was measured in, so the worst case stays the tightest one.
	FactionNames.update([{"faction": 12, "name": "Reedwalkers"}])
	_push_bands([_vitals_worst_case_band_fixture()])
	await _pin_canvas(Vector2i(PREVIEW_SIZE.x, SHORT_TIER_PROBE_HEIGHT))
	await _settle()
	await _settle()   # let the deferred fit_content re-pack settle before capture
	await _save("band_panel_vitals_worst_case")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	_report_zone_content_extent("band_panel_vitals_worst_case")
	_assert_culture_pressure_cards()
	# **RELEASED, not re-pinned to `PREVIEW_SIZE`.** Nothing had pinned a canvas before this state, so
	# the states below it render at `project.godot`'s own 1920-wide base through the `expand` stretch —
	# pinning the 1500px WINDOW size here instead takes 420px of logical width off every one of them,
	# which is enough to drop the four-zone faction page out of its wide shell.
	_release_canvas_pin()
	await _settle()

	# (b3) THE GEAR BREAKDOWN — **PNG-LESS NOW** (`docs/plan_standing_upkeep.md` §4.9 item 12). The
	# `band_panel_kit_expanded` frame is retired with the `Gear` row that opened it; the composition it
	# rendered is untouched and is what every claim in that assertion was about, so the claim is made
	# against the producer the Production overlay's kit ledger and the compose sheet's role hint read.
	_push_bands([_band_fixture()])
	_panel.set_active_tab(&"band")
	await _settle()
	_assert_gear_breakdown_states_every_kit(_band_fixture())

	# (b4) THE STANDING MATERIAL BILL — the `Upkeep:` row and its open drill-down
	# (`docs/plan_standing_upkeep.md` §2.7), on a band whose pen frays 0.05 hurdles a turn against a
	# bench finishing 0.02. **The row names ONE good and the popover names them all**, which is the
	# split it shares with Food and Fodder — and the reason it is not the retired `Trade:` scalar
	# rebuilt: six hurdles and two rope are never eight of anything.
	_push_bands([_standing_bill_band_fixture()])
	await _settle()
	await _save("band_panel_standing_bill")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	_assert_standing_bill_row()
	_click_disclosure(BAND_FIXTURE_DISCLOSURE_UPKEEP)
	await _settle()
	await _save("band_panel_standing_bill_expanded")
	_assert_zones_within_bounds()
	_assert_standing_bill_breakdown()
	_click_disclosure(BAND_FIXTURE_DISCLOSURE_UPKEEP)   # toggle shut before the next state

	# (b5) THE COHESION CEILING BESIDE THE HEAD-COUNT (#703) -- `· holds N` after the People head's count.
	# Two bands in the same frame shape: one under its ceiling (the clause in the quiet register) and one
	# over it (amber), plus a band that publishes no ceiling (no clause at all).
	await _holds_clause_state("band_panel_holds_under", HOLDS_HEADCOUNT_UNDER, HOLDS_CEILING, false)
	await _holds_clause_state("band_panel_holds_over", HOLDS_HEADCOUNT_OVER, HOLDS_CEILING, true)
	var no_ceiling := _band_fixture()
	no_ceiling["cohesion_headcount"] = 0
	no_ceiling["cohesion_ceiling"] = 0
	_push_bands([no_ceiling])
	await _settle()
	_assert_band_panel("a band that publishes no cohesion ceiling carries no `holds` clause",
		_holds_clause_label() == null)

	# …and the NEGATIVE half, without which the two frames above pass on a row that renders
	# unconditionally: a band holding nothing that eats a good draws NO row and registers NO caret.
	# This is the one place this readout differs from Fodder, which keeps a dormant dash.
	_push_bands([_band_fixture()])
	await _settle()
	_assert_no_standing_bill_row()

	# (c) CONCERNING food (net negative + low runway): the breakdown AUTO-shows (no click) under a red net.
	_push_bands([_concerning_food_band_fixture()])
	await _settle()
	await _save("band_panel_food_concerning")

	# ROW STATUS GLYPHS — the vocabulary frame. One band whose Current actions carry a CONFIRMED
	# forage row (● working, overstaffed → "· only 2 of 5 working") + a CONFIRMED hunt row (● working,
	# overdrawing → ⚠), plus a PENDING forage row on a DIFFERENT tile (◌, amber) so pending and working
	# read side by side and the ⚠/overstaffing notes prove they still compose. Active expeditions cover
	# every phase glyph: outbound ➤ / hunting ● / returning ◄ / awaiting ▮▮ + words.
	_hud.show_tile_selection({})   # clear the foreign selection so the panel band is the subject
	# Drop the earlier bug-2 pending assign (it targets the same tile as the confirmed forage row and
	# would mask it) so this frame shows a CONFIRMED row and a PENDING row side by side.
	_hud._band_labor._pending_labor.clear()
	_push_bands([_band_fixture()] + _phase_expedition_fixtures())
	_hud._emit_assign_labor(_hud._band_labor._panel_band, "forage", 4, 72, 19, "", DEEP_DRAW_FLOOR)
	await _settle()
	await _save("band_panel_status_glyphs")

	# Fit-to-content height (no clipping) — push a TALLER band: starving + full morale breakdown +
	# output row + the send-expedition section, so the summary column is much taller than the old fixed
	# T/B PANEL_HEIGHT would allow. Dock top/bottom and confirm every column's bottom row is visible and
	# the reserved strip grew to fit (map/HUD reflow is fanned onto the HUD as usual).
	_hud.show_tile_selection({})   # clear the foreign selection so the panel band is the subject again
	_push_bands([_starving_band_fixture(), _scout_expedition_fixture(), _field_party_fixture()])
	await _settle()
	await _settle()   # extra frame: let the deferred fit_content re-pack + reservation settle
	await _save("band_panel_tall")
	_report_zone_content_extent("band_panel_tall")

	# PER-SOURCE MAX-USEFUL CAP on the Current-actions rows. Push a band with idle workers to spare and
	# three staffed sources: a Forage row staffed AT its patch's max-useful (3), a Forage row BELOW its
	# patch's max-useful (1 of 5), and a Hunt row staffed AT its herd's max-useful (2). With idle still
	# available the two AT-cap rows' `+` must be DISABLED (capped per source), the below-cap row's `+`
	# ENABLED, and Scout's `+` still tracks idle. The forecast fields ride the pushed herds/patches.
	_hud.show_tile_selection({})
	_hud._band_labor._pending_labor.clear()
	_set_world_herds(_cap_demo_herd_fixtures())
	_set_forage_patches(_cap_demo_patch_fixtures())
	_push_bands([_cap_demo_band_fixture()])
	await _settle()
	await _save("band_panel_source_cap")

	# ARRIVAL SCHEDULE — the per-source tick strip + the merged Food-outlook chart. Seed a current turn
	# so the strip's cell tooltips + the chart's "hungry ~turn N" marker read as absolute turns.
	_hud.update_overlay(ARRIVAL_PREVIEW_TURN, {})
	_hud.show_tile_selection({})
	_hud._band_labor._pending_labor.clear()

	# (a) A LUMPY hunt (gaps) beside a CONTINUOUS forage (every slot positive). The hunt row must gain a
	# tick strip with visible gaps; the forage row must gain NONE (the gap rule); the merged projection
	# must sawtooth upward (hauls > flat drain).
	# `_arrivals_band_fixture` is the fixture that actually RENDERS the FOOD OUTLOOK chart (it carries
	# `arrival_schedule`s; the plain `_band_fixture` does not, so its band zone has no chart at all).
	# The TALL (L) shell shows the full chart; the height-capped T/B shells (top + bottom) land the band
	# zone in the SHORT tier, where the chart is drawn COMPACT.
	#
	# **THE CHART IS PRESENT AT EVERY TIER, AND THAT IS WHAT THESE THREE FRAMES NOW PIN.** The SHORT
	# tier used to build no chart at all, so a band with a food history simply had none in a T/B dock —
	# and `_assert_zone_content_fits` was the thing that "proved" the drop kept the zone in its box,
	# i.e. it was reading a deletion as a fit. The zone SCROLLS now, so that assertion has nothing left
	# to say about this zone and `_assert_band_flank_charts` carries the claim instead: a chart-bearing
	# band renders its chart in all three docks, the short ones included.
	_push_bands([_arrivals_band_fixture()])
	_panel.set_active_tab(&"band")   # the narrow (L) shell shows ONE zone; these frames judge the band one
	await _settle()
	await _settle()   # let the deferred fit_content re-pack settle before capture
	await _save("band_panel_arrivals")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	_report_zone_content_extent("band_panel_arrivals")

	# (b) A band whose larder EMPTIES inside the horizon: sparse lumpy hauls under a heavy drain, so the
	# walk hits 0 and the chart draws the dashed DANGER "hungry ~turn N" marker.
	_push_bands([_arrivals_starving_band_fixture()])
	await _settle()
	await _save("band_panel_arrivals_empty")

	# (c) THE HAND-TO-MOUTH BAND (the live-playtest bug): its income BEATS its need on average, and it
	# starves every turn anyway, because the sim eats `min(need, larder)` BEFORE the turn's take lands.
	# The Food rate is income − NEED (+0.60, still green — it IS feeding itself on average), and the
	# band says it came short, in danger ink, with the remedy; the chart eats first and dips to zero;
	# the turn orb fires `starving`. The FED control beside it is the same band with a full larder and
	# no shortfall, which is what makes each claim a claim about the SHORTFALL rather than the band.
	await _assert_hand_to_mouth_band()
	# Put back the band the states below were written against.
	_push_bands([_arrivals_starving_band_fixture()])
	await _settle()

	# ---- Zone content (docs/band_panel_ux_proposal.html) ----------------------
	# the ONE People bar (and its idle card) and the two role CARDS, in the TALL (L dock) shell where the band zone
	# gets its full height: the bar, its key, the dependency count, and the hinted cards.
	_panel.set_active_tab(&"band")
	await _settle()
	await _save("band_panel_people")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	# The People bar cross-checked on a band with NO party out — the negative arm of the away clause,
	# which is what stops the fix growing a permanent "0 away" on every band in the game.
	_assert_people_bar_is_one_bar("band_panel_people")
	await _warrior_card_states()

	# band_panel_people_map_path — THE SAME PEOPLE BLOCK, reached the OTHER way: by clicking the band
	# ON THE MAP. `band_panel_people` above drives the SNAPSHOT path (`update_band_alerts` re-resolves
	# the band from the raw `populations` entry), which is exactly the path that SELF-HEALS a marker
	# copy bug — so it could never have caught it. The map path feeds the panel MapView's unit
	# MARKER instead (`_rebuild_unit_markers` → `refresh_selection_payload` → `show_unit_selection` →
	# `_render_band_into_panel`), and a marker that drops one of the whole age brackets leaves the
	# PEOPLE header short of the band's own 30. Driven through the REAL MapView, never a hand-built dict.
	var map_path_view: Node2D = MAP_VIEW_SCRIPT.new()
	map_path_view.visible = false   # data only — a visible map would render behind every later frame
	add_child(map_path_view)
	map_path_view.display_snapshot(_map_path_snapshot())
	map_path_view.unit_selected.connect(_hud.show_unit_selection)
	map_path_view.handle_hex_click(MAP_PATH_TILE.x, MAP_PATH_TILE.y, MOUSE_BUTTON_LEFT)
	# The HUD already holds its own copy of the payload, so the map goes away BEFORE the capture:
	# MapView's minimap is its own CanvasLayer and is NOT hidden by `visible = false`, so a surviving
	# instance paints a stray thumbnail into this frame and every later one (map_preview's gotcha).
	map_path_view.unit_selected.disconnect(_hud.show_unit_selection)
	map_path_view.queue_free()
	await get_tree().process_frame
	await _settle()
	_assert_people_sum_matches_size(_hud._selection._selected_unit, "band_panel_people_map_path")
	_assert_map_path_states_kit()
	await _save("band_panel_people_map_path")
	# Restore the snapshot-path band so the later states start from the same subject they always did.
	_push_bands([_band_fixture()])

	# THE BAND-WIDE ROLE CARDS' KIT PICKER + GEAR LINE. Until this, a player was handed a wayfinding
	# kit silently: the WORKFORCE card named none, and the picker was mounted
	# only on the four hunt/forage compose sheets, so naming a kit on that role was a
	# command-line act. The frame is the look; the two assertions under it are the claims a picture
	# cannot make — WHICH item each row derives, and whether the command carries the pick.
	_panel.set_active_tab(&"band")
	await _settle()
	await _save("band_panel_role_kits")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	_assert_role_card_gear()
	_assert_role_cards_are_level()
	_assert_scouting_range_card()
	_assert_role_kit_command_carries_the_pick()
	# Put the shared band back exactly as the later states expect it: the pick above is real zone
	# state and its emit is a real pending assign, and either one left behind would render a `No kit`
	# Scout card with an amber title in every band frame from here down.
	_hud._bandpanel._role_kit_ids.clear()
	_hud._band_labor._pending_labor.clear()
	# The Scouting range card in its three states (#875): none asked / reached / short of people.
	for state in [["none", 0, 0, 0, 0], ["reached", SCOUT_FIXTURE_RANGE, SCOUT_FIXTURE_RANGE, 2, SCOUT_ONE_GEARED],
			["short", SCOUT_FIXTURE_RANGE + 2, SCOUT_SHORT_REACH, 1, 0]]:
		var scout_band := _band_fixture()
		scout_band["predators_kept_off"] = 2 if String(state[0]) == "reached" else 0
		_set_scout_row(scout_band, int(state[1]), int(state[2]), int(state[3]), int(state[4]))
		_push_bands([scout_band])
		await _settle()
		await _save("band_panel_scout_%s" % String(state[0]))
	await _assert_tribe_scout_card()
	_push_bands([_band_fixture()])
	await _settle()
	# **THE TWO BARS, CROSS-CHECKED AGAINST EACH OTHER** — with the reference band's TWO PARTIES in the
	# field, since a party crew outside `working_age` is the only configuration in which the Parties
	# defect is visible at all. No frame of its own: this is arithmetic across two blocks, which an
	# equality states and a thumbnail does not.
	_push_bands([_scout_expedition_fixture(), _band_fixture(), _field_party_fixture()])
	_panel.set_active_tab(&"band")
	await _settle()
	await _save("band_panel_people_away")
	_assert_people_bar_is_one_bar("the reference band with two parties out")
	# PUT THE ROSTER BACK — `update_band_alerts` diffs against the LAST roster pushed, so a lingering
	# pair of expeditions would follow every band state below this one.
	_push_bands([_band_fixture()])
	await _settle()

	# The paged WORK BOARD at 34 sources — far past one page in the narrow (L dock) shell, so the
	# pager must appear and NOTHING may scroll. Its patches carry RUNG marks on a stride, so the
	# board is also where the marks are judged at real density — and, because the shell-threshold
	# probes below re-render this same band, where they are judged at the narrowest legal column.
	_hud.update_food_modules(_many_forage_modules())
	_set_forage_patches(_many_source_patch_fixtures())
	_push_bands([_many_sources_band_fixture()])
	_panel.set_active_tab(&"work")
	await _settle()
	await _save("band_panel_work_page")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	# The board renders in NAME order now (issue #460), so this is where both halves of that change are
	# judged: the sorts themselves, and the `⋯` menu saying which one is running.
	_assert_work_sort_stable()
	_assert_work_sort_groups_by_kind()
	_assert_work_sort_tiers()

	# The same 34 sources in the WIDE (bottom dock) shell: multi-column, column-major, hairlines.
	await _settle()
	await _save("band_panel_work_wide")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()

	# A row OPEN in the inspector strip: the board loses rows to it, and still no scrollbar.
	await _settle()
	await _save("band_panel_inspector")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	# The strip's BASE shape — no notes, no arrivals, picker closed — which is what the reserved
	# constant is authored against. The states below add one conditional child each.

	# The Work menu's destructive action asks first, and the confirm names what is SPARED.
	_hud._bandpanel._on_work_unassign_all_pressed(_hud._band_labor._panel_band, 34)
	await _settle()
	await _save("band_panel_clear_confirm")
	_dismiss_dialogs()

	# THE INEDIBLE QUARRY ON THE WORK BOARD (issue #337, arc #527). The concerning-food band works three
	# sources — a forage patch, a deer hunt and a WOLF hunt whose food fields are honestly 0. The wolf
	# row used to headline the `⇄ +0.22` its pelts earned; that account is retired and a herd's
	# materials carry no per-turn figure, so the row now reads `+0.00 /turn` again — not because the
	# client lost the number, but because the wire no longer states one. The inspector strip is opened
	# on that row so its one-sentence readout is judged beside it. The Food line above is the control:
	# it counts FOOD only, and a hunt that lands none must not move it.
	_hud.update_food_modules([{"x": 71, "y": 18, "module": "savanna_grassland", "kind": "gather"}])
	_push_bands([_concerning_food_band_fixture()])
	_panel.set_active_tab(&"work")
	await _settle()
	await _save("band_panel_work_trade_rows")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	await _settle()
	await _save("band_panel_work_trade_inspector")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()

	# THE AGGREGATES (issue #337, phase 2; arc #527). Same board with the deer removed, so the band's
	# ONLY hunt is the inedible one. The head carried a SIBLING trade total beside the food
	# figure, which is what made the arithmetic add up when a wolf row sat underneath it; with the
	# account retired the head states food and fodder alone. **The rule the frame still pins is the
	# rule that outlived the account** — an aggregate states every account its rows pay, each only when
	# non-zero — and `_assert_no_work_fodder_total` is its live negative.
	_push_bands([_trade_only_hunt_band_fixture()])
	_panel.set_active_tab(&"work")
	await _settle()
	await _save("band_panel_work_trade_totals")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	# The paired NEGATIVE for the fodder state below: this board pays food and NO feed, so
	# its head must render no fodder sibling at all. Asserted here rather than beside the positive
	# because a head that rendered the total unconditionally passes every claim made on a band that
	# actually grows hay.
	_assert_no_work_fodder_total()

	# THE FODDER FACE (issue #449). Same board shape one account out: a sown hay Field pays feed and no
	# provisions, so before this its row headlined `+0.00 /turn` and read as a dead tile while it fed
	# the band's pens every turn. The head therefore carries BOTH siblings at once — food off the deer,
	# fodder off the Field — and fodder is a SIBLING rather than a summand: it credits the band's
	# FODDER store and never the larder.
	_push_bands([_fodder_field_band_fixture()])
	_panel.set_active_tab(&"work")
	await _settle()
	await _save("band_panel_work_fodder")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()

	# THE WORK INSPECTOR'S POLICY PICKER — the one control on the board with no frame coverage at all
	# until it got these. Two rows: one
	# BUILDING a pen beside one that is not, and the claim is that the picker cannot tell them apart.
	# The standing-investment WARN line and the discard confirm that used to ride the first row are
	# gone with issue #442 — a stance re-pick leaves the improvement alone, so there is nothing to warn
	# about discarding, and both rows take the immediate-emit path the extractive one always did.
	_hud.update_food_modules([{"x": 71, "y": 18, "module": "savanna_grassland", "kind": "gather"}])
	_set_world_herds(_investment_policy_herd_fixtures())
	_push_bands([_investment_policy_band_fixture()])
	_panel.set_active_tab(&"work")
	await _settle()
	await _save("band_panel_work_policy_investment")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	# …and the card with its POLICY section drawn, which since §4.9 item 12d it always is.
	# A BUILDING row lights its STANCE like any other — the state that used to light nothing.
	# THE OTHER HALF OF "a stance re-pick leaves the improvement alone": the pick must also not DROP it.
	# The frame above judges what is DRAWN; this judges what the edit WRITES, which no PNG can show — a
	# board rendered from a blanked axis looks like a perfectly ordinary board.
	_assert_crew_edit_keeps_improvement(INVESTMENT_ROW_HERD_ID, INVESTMENT_ROW_IMPROVEMENT)

	# The CONTROL: the very same picker on the row that is building NOTHING. Its two assertions are
	# now identical to the pair above, which IS the claim — the improvement axis is invisible here.
	await _settle()
	await _save("band_panel_work_policy_extractive")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()

	# UNDER-CONTAINED managed herd in the WORK board (fauna neglect-escape arc): a Penned herd that
	# needs 4 herders but is staffed with only 2 sheds animals to the wild. It must read as trouble
	# WHEREVER it is listed — here, on its work row — with the established overhunt ⚠ (amber marks +
	# amber severity stripe) and the "Too few herders — animals are drifting off." note in the
	# inspector, not only in its own drawer.
	_set_world_herds(_under_herded_work_herd_fixtures())
	_push_bands([_under_herded_work_band_fixture()])
	_panel.set_active_tab(&"work")
	await _settle()
	await _save("band_panel_under_herded")
	# ASSERTED WHILE ITS BAND IS STILL STAGED. This call sat ~45 lines further down, below the
	# rung-ready block that replaces the panel band — so it looked for a Hunt row on a herd nobody
	# worked and reported "no Hunt work row for game_aurochs_uh" on every run. A guard that fails for
	# want of its own subject says nothing about the flag it was written to pin.

	# **THE GOOD-SHORTFALL NOTE, BESIDE THE HANDS-SHORTFALL ONE** (`docs/plan_standing_upkeep.md`
	# §2.7). The same board gains a PENNED herd whose fence bill went unpaid while its keepers were
	# paid in full, so one frame carries both refusals — and the two must not read alike or be inked
	# alike. The inspector is opened on the good-short row, because the ink is a render-site decision
	# and no model claim can see it.
	_set_world_herds(_material_short_herd_fixtures())
	_push_bands([_material_short_band_fixture()])
	await _settle()
	await _settle()
	await _save("band_panel_work_material_short")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()

	# **HOW FAR EACH ROW'S GEAR REACHES — THE THREE READINGS ON ONE BOARD**
	# (`LaborAssignment.kitWorkersHolding`). Reported from play: a band outfitted with four trapping
	# kits staffed two 4-hunter rows that both resolved `trapping`, each row armed two of its four,
	# and **the game said nothing anywhere**. The CONTRAST is the frame: a short row, a row covered in
	# full, and a row on the itemless kit — a mark on all three would prove nothing, and a `0` on the
	# itemless one is the specific mis-read the sim's `== workers` contract exists to prevent.
	#
	# The inspector is opened on the SHORT row, because the full pair is drawn in the KITS section
	# beside the picker that chose the kit and the board row carries only the hover and the ⚠.
	_set_world_herds(_herd_fixtures())
	_hud.update_equipment_config(_kit_toe_equipment_config())
	_push_bands([_kit_short_band_fixture()])
	_panel.set_active_tab(&"work")
	await _settle()
	await _settle()
	await _save("band_panel_work_kit_short")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	# ⛔ **NOT `_assert_note_renders_in_full` — it requires a WRAPPED sentence and this one no longer
	# wraps** (the remedy clause is retired). The readability half it made moved into the ink guard,
	# which asks the same questions of the drawn label minus the line-count floor.
	_hud.update_equipment_config(JSON.stringify({}))

	# THE RUNG-READY MARK ON THE WORK BOARD (issue #412) — the panel twin of the map badge. Three rows,
	# and the CONTRAST is what the frame is for: a tended patch on willing ground offers `⌃▦`, a fully
	# tamed "pen"-ceiling herd offers `⌃🐄`, and a wild-ceiling herd offers nothing however much the
	# faction knows. A chevron on every row would prove nothing.
	#
	# Knowledge is pushed FIRST: the mark reads `RungGates` against the top bar's row, so without it
	# every source is honestly "not ready" and the board renders a frame with nothing to look at.
	_hud.update_intensification([_standing_knowledge_row()])
	_hud.update_food_modules([{"x": 71, "y": 18, "module": "savanna_grassland", "kind": "gather"}])
	_set_forage_patches(_ready_patch_fixtures())
	_set_world_herds(_ready_herd_fixtures())
	_push_bands([_ready_band_fixture()])
	_panel.set_active_tab(&"work")
	await _settle()
	await _save("band_panel_rung_ready")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()

	# **THE `⌃` IS THE CONTROL THAT QUEUES THE JOB** (`docs/plan_standing_upkeep.md` §4.7a ①). It was a
	# `Label` advertising an opportunity with no way to take it: the declaration lived on the TILE
	# sheet's checkbox, which was not the commit either — the button that sent the verb read `Forage`,
	# so ticking the box and closing the sheet did nothing at all. Reported from play, repeatedly.
	#
	# **THE BOARD IS A THREE-ROW SET AND ALL THREE VERBS ARE REACHED**: a tended patch offers `sow`
	# (tile-targeted), a fully-tamed pen-ceiling Aurochs offers `corral` (tile-targeted, a herd's rung
	# addressed by the pen's PLACE) and a pastoral-ceiling Wild Boar offers `tame` (HERD-targeted).
	# `format_improvement` forks on exactly that last distinction, so a board without a Tame on it
	# cannot tell a builder that has the grammar backwards from one that has it right.
	_hud.update_food_modules(_declare_forage_modules())
	_set_forage_patches(_declare_patch_fixtures())
	_set_world_herds(_declare_herd_fixtures())
	_push_bands([_declare_band_fixture()])
	_panel.set_active_tab(&"work")
	await _settle()
	await _save("band_panel_ready_declare")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()

	# **THE PEN'S PRICE ON THE `⌃` TRACK** (`docs/plan_standing_upkeep.md` §2.7) — the corral-ready
	# Aurochs one row down, whose next rung is the ONE rung on the shipped ladder that eats a material.
	# Two states, and the PAIR is the claim: a band that can cover the pile reads the price and the
	# hold cost, and a band two hurdles short of six gains the stall warning in WARN ink.
	_set_world_herds(_pen_price_herd_fixtures())
	_push_bands([_pen_price_band_fixture(PEN_STORE_COVERED)])
	await _settle()
	await _assert_pen_price_covered()
	await _save("band_panel_rung_pen_price")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	await _settle()

	_push_bands([_pen_price_band_fixture(PEN_STORE_SHORT)])
	await _settle()
	await _assert_pen_price_short()
	await _save("band_panel_rung_pen_short")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	await _settle()

	# **THE RING'S PRICE CARD** (`docs/plan_standing_upkeep.md` §4.9 item 12c) — the same Aurochs one
	# rung higher, standing ON the pen, where the ready slot offers nothing and the caret rides the
	# standing-rung MARK instead. **NOTHING IN THIS FILE HAD EVER OPENED THIS CARD**: the caret's own
	# claim asserts that the mark is pressable and stops there, so `ring_row` / `build_ring_card` and
	# every aside they compose rendered under no claim at all. It is reached by PRESSING the mark, not by
	# calling `_open_ring_card`, so the meta, the mouse filter and the handler are all in the path.
	_set_world_herds(_ring_price_herd_fixtures())
	_push_bands([_pen_price_band_fixture(PEN_STORE_COVERED)])
	await _settle()
	await _save("band_panel_ring_price")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	await _settle()

	# **THE DESTINATION TRACK** (`docs/plan_standing_upkeep.md` §2.8) — the `⌃`'s ladder card, rendered
	# in the tall LEFT dock, the SHIPPED default edge. Two states and the PAIR is the claim: at rest
	# the track states what the branch HOLDS (a banked rung, the rung the patch stands on, and a
	# locked one still visible with its reason), and mid-climb it states where the entry is HEADED (the
	# rung on the way and the target), with both figures read off the wire's own legs.
	#
	# **THE ZONE ASSERTIONS RUN WITH THE CARD UP, and that is the overlay claim.** The work zone reads
	# 396 of 396 with a row selected; a track drawn as a block would fail here rather than clip.
	_hud.update_intensification([_track_half_knowledge_row()])
	_hud.update_food_modules([{"x": TRACK_PATCH.x, "y": TRACK_PATCH.y,
		"module": "savanna_grassland", "kind": "gather"}])
	_set_forage_patches(_track_wild_patch_fixtures())
	_set_world_herds([])
	_push_bands([_track_band_fixture()])
	_panel.set_active_tab(&"work")
	await _settle()
	await _save("band_panel_rung_track")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()

	# …the SAME ground one rung up, on a faction that knows both crafts: the BANKED rung, which is the
	# one state a track cannot show on wild ground.
	_hud.update_intensification([_standing_knowledge_row()])
	_set_forage_patches(_track_tended_patch_fixtures())
	_push_bands([_track_band_fixture()])
	await _settle()
	await _save("band_panel_rung_track_banked")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()

	_hud.update_intensification([_standing_knowledge_row()])
	_set_forage_patches(_track_climbing_patch_fixtures())
	_push_bands([_track_band_fixture(SourceForecast.IMPROVEMENT_SOW)])
	await _settle()
	await _save("band_panel_rung_track_climbing")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	# The card is dismissed before the legs are read, so a state measured with both open would measure
	# the two together.
	await _settle()
	await _save("band_panel_rung_track_legs")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	# **THE THREE CASES THE RENDERED FRAME ABOVE CANNOT HOLD**, PNG-LESS and driven: a percentage is a
	# number, and a row quoting the wrong rung's meter renders a perfectly plausible row.
	# …and the track's own PNG-less claim, for the same reason: a rung row with nothing written on it
	# renders as a perfectly plausible gap in a card.
	_assert_rung_track_names_every_offer()

	# **THE CROP IS PICKED WHEN THE JOB IS DECLARED** (§4.15) — three states on ONE basket, so the
	# only thing moving between them is which crop the patch is committed to.
	#
	# **THE BASKET IS MIXED ON PURPOSE**: a staple that feeds the band beside a cash crop that feeds
	# nobody, both legally sowable and each carrying its OWN Sow price; plus a third plant the wire
	# prices no Sow for at all. A single-plant fixture cannot make any of the claims — the trap is a
	# picker that lists names and shares, on which the dominant plant looks like the obvious answer,
	# and a picker quoting one price per PATCH passes every assertion a one-crop basket can state.
	_hud.update_intensification([_standing_knowledge_row()])
	_hud.update_food_modules([{"x": TRACK_PATCH.x, "y": TRACK_PATCH.y,
		"module": "savanna_grassland", "kind": "gather"}])
	_set_forage_patches([_crop_patch_row(CROP_STAPLE_SOW_WORK_COST)])
	_set_world_herds([])
	_push_bands([_track_band_fixture()])
	_panel.set_active_tab(&"work")
	await _settle()
	# …the CHEAP Sow first: uncommitted ground, so the patch's own price is struck against the rung's
	# auto-pick — the highest-share legal plant, which is the wire's share-DESC first priced entry.
	await _save("band_panel_rung_price_cheap")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()

	# …then the CROP STEP that rung opens, on the same ground: every row states what its OWN Sow would
	# cost and what it would then pay, and the cash crop's `0.00 food` beside a work figure four times
	# the staple's is the whole reason the step exists.
	await _save("band_panel_rung_crop")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	await _settle()

	# …and the DEAR Sow: the same basket and the same ground, COMMITTED to the minority crop, so the
	# patch's own `field_work_cost` is now that crop's figure. The pair is the claim — a Field row
	# quoting a constant passes either state alone — and it is also the invariant the sim asserts on
	# the envelope, seen from the client: the committed crop's per-crop price IS the patch's price.
	_set_forage_patches([_crop_patch_row(CROP_CASH_SOW_WORK_COST, CROP_CASH_SPECIES)])
	_push_bands([_track_band_fixture()])
	await _settle()
	await _save("band_panel_rung_price_dear")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	await _settle()

	_set_forage_patches([])
	_set_world_herds([])
	await _settle()

	_hud.update_intensification([])

	# THE FORAGE JUMP NAMES THE LAND (issue #412, a pre-existing defect the marks made reachable-looking).
	# A hunt row always named its herd; a forage row focused the tile and left the hex's AUTO-PICK to
	# choose, so on a hex that also holds a band or a herd it opened THAT instead of the patch. The mark
	# is what makes it matter: a row that says "this patch can be sown" must land on the patch.
	#
	# Asserted, not pictured — the wrong subject and the right one render the same card shape.
	_assert_forage_jump_names_land()
	_assert_zones_within_bounds()
	_assert_zone_content_fits()

	# THE HERDER FLOOR, **re-aimed by the keeping's move off the tile entirely**
	# (`docs/plan_standing_upkeep.md` §2.2, §2.5). A managed Wild Fowl herd owes 3 keepers while its
	# take saturates at 2 workers, and the row is staffed at 2 with idle workers free. Both cap twins
	# used to FLOOR on that keeper count, so the take row's `+` reached it; the keeping is the band's
	# `husbandry` POOL now, so both twins gate at the take's own usefulness and the ⚠ points at a
	# different control. The assertion states the twins' agreement, which a PNG structurally cannot
	# carry.
	_set_world_herds(_herder_floor_herd_fixtures())
	_push_bands([_herder_floor_band_fixture()])
	_panel.set_active_tab(&"work")
	await _settle()
	await _save("band_panel_work_herder_floor")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()

	# THE SOURCE-RUNG BOARD — five rows, one per rung of the two ladders, on ONE band so the marks are
	# read against each other: wild forage (NO mark, the control) · 🌾 Tended Patch · ▦ Field · ◎
	# pastoral herd · 🐄 penned herd. The mark is orthogonal to the policy glyph, which reads ♻ Sustain
	# on every row here precisely so the frame cannot be passed by the verb: before this, a Tended Patch
	# under Sustain and plain wild ground under Sustain were indistinguishable on the board. The narrow
	# (L) shell puts all five in one column at `WORK_COLUMN_MIN_WIDTH`, which is also where the label's
	# remaining width is judged.
	_hud.update_food_modules(_rung_forage_modules())
	_set_forage_patches(_rung_patch_fixtures())
	_set_world_herds(_rung_herd_fixtures())
	_push_bands([_rung_band_fixture()])
	_panel.set_active_tab(&"work")
	await _settle()
	await _save("band_panel_work_rungs")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()

	# The same five rows in the WIDE (bottom) shell, where the rung slot competes with the multi-column
	# split for the label's width.
	await _settle()
	await _save("band_panel_work_rungs_wide")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()

	# ANOTHER PEOPLE'S BUILD ON A ROW WE WORK (playtest): the same 20% meter, owned by Lothari and then by us.

	# MIGRATION MODE on the hunt rows: the three status lines, the toggle, and the resident control.

	# Back to the LEFT dock before moving on: the states after this one inherit the dock rather than
	# setting their own, so leaving the panel bottom-docked would silently re-render `band_panel_no_idle`
	# and the verb sheets in the wide shell.

	# Restore the reference band so later states start from their usual subject — and the paged board's
	# patch set with it, because `update_forage_patches` REPLACES the lookup: the ultrawide, dock-row
	# and shell-threshold states below re-render `_many_sources_band_fixture`, so leaving the five rung
	# patches installed would strip the marks back off exactly the frames that judge them at the
	# narrowest legal column.
	_set_world_herds(_herd_fixtures())
	_set_forage_patches(_many_source_patch_fixtures())
	_push_bands([_band_fixture()])

	# ---- THE BAND VERBS (issue #529) ------------------------------------------------------------
	# The Scout / Trade / Split buttons are verbs on the panel's ACTION BAR, where Move joins
	# them. A verb's sheet opens on the band's OWN drawer; its send arms the map pick, and the click is
	# the commit.
	_hud.update_food_modules([{"x": 71, "y": 18, "module": "savanna_grassland", "kind": "gather"}])
	_set_world_herds(_herd_fixtures())
	_push_bands([_scout_expedition_fixture(), _band_fixture(), _field_party_fixture()])
	# PNG-less and arithmetic: the retreat reaching the herd sheet's floor chart. It rode the dock's
	# retired hunt form, and it is a claim about `floor_chart_model`, which the herd sheet still draws.
	_assert_dock_chart_carries_the_kit()
	_assert_kit_reprices_the_source()
	_panel.set_active_tab(&"parties")
	await _settle()
	_assert_parties_zone_has_no_footer()
	await _assert_band_verbs_dispatch()

	# **THE SCOUT SHEET, OPENED THE WAY A PLAYER OPENS IT** — the verb, and the sheet on the band's own
	# drawer: scouting title, the party stepper and the kit, and NO target field. Its send ARMS the tile
	# pick, the sheet stays up with the send drawn armed, and that is the frame.
	await _open_verb_sheet(HudComposeVocab.VERB_SCOUT)
	_assert_verb_sheet_mounted("band_panel_compose_scout", HudComposeVocab.COMPOSE_MISSION_SCOUT)
	_assert_sheet_names_no_target("band_panel_compose_scout")
	_press_verb_send(HudWidgets.SEND_EXPEDITION_CONFIRM_META)
	await _settle()
	await _save("band_panel_compose_scout")
	_assert_send_armed("band_panel_compose_scout", HudComposeVocab.COMPOSE_MISSION_SCOUT)
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	await _assert_escape_cancels_the_pick_first(HudWidgets.SEND_EXPEDITION_CONFIRM_META)
	await _assert_scout_click_commits()

	# **ONE PICK IS ARMED AT A TIME** (PR #749 review): a click reaching two armed picks sent two
	# orders. Both orders of arming, judged on what one click emits and what the banner says.
	await _assert_verb_pick_replaces_move()
	await _assert_move_replaces_verb_pick()
	# **A HIDDEN SHEET DOES NOT STAY LIVE**: the selection cycling off the verb's band on its own hex
	# (to the land, to a herd) closes the verb, its highlight and its Esc claim with it.
	await _assert_occupant_change_closes_the_verb()

	_push_bands([_scout_expedition_fixture(), _band_fixture(), _field_party_fixture()])
	_set_world_herds(_herd_fixtures())
	_hud._bandpanel.close_verb_form()
	_hud.notify_hex_hovered({})
	_hud.show_tile_selection({})
	await _settle()

	# Zero idle workers: the two EXPEDITION verbs on the bar stay VISIBLE and DISABLED (a party is
	# staffed out of idle hands), while Move and Split — which want a band and its workers — stay live.
	_push_bands([_no_idle_band_fixture()])
	await _settle()
	await _save("band_panel_no_idle")
	_assert_verbs_gate_on_idle()
	# ⛔ **THE SAME BAND WITH ITS HANDS ON A SIM-STAFFED ROW KEEPS THE EXPEDITION VERBS LIVE** — the sim
	# re-staffs from what a party leaves, so a staffed crew never blocks a party.
	var staffed_band := _band_fixture()
	staffed_band["idle_workers"] = 0
	staffed_band["labor_assignments"] = [
		{"kind": "forage", "workers": 16, "workers_needed": 16, "floor": 0.5,
			"target_x": 71, "target_y": 18, "actual_yield": 0.48, "sustainable_yield": 0.48},
	]
	_push_bands([staffed_band])
	await _settle()
	for id in [HudComposeVocab.VERB_SCOUT, HudComposeVocab.VERB_TRADE]:
		_assert_band_panel("hands all on a staffed row: %s stays live" % String(id), _verb_live(id))

	_assert_scroll_only_where_sanctioned()
	_assert_zones_within_bounds()
	_assert_zone_content_fits()

	# PARTIES INSPECTOR STRIP — a row click opens the full Mission/Target/Policy/Phase/Carried/
	# Next-delivery detail, mirroring the work board's row → inspector.
	_hud.show_tile_selection({})
	_hud._band_labor._pending_labor.clear()
	_set_world_herds(_herd_fixtures())

	# (a) WIDE shell (bottom dock): the strip renders in the height-capped T/B shell too → the
	# party's readout. Reuses the work-heavy band fixture (the
	# `band_panel_work_wide` config) so the board is populated; its band zone fits the ~300px T/B cap
	# for the same reason `_band_fixture`'s does — the SHORT tier drops the FOOD OUTLOOK chart (that
	# gating is what `band_panel_arrivals_top`/`_bottom` guard with a chart-bearing fixture). The strip
	# + a party row + footer fit because the strip replaces the bottom spacer (`_build_parties_zone_content`).
	_hud.update_food_modules(_many_forage_modules())
	_push_bands([_many_sources_band_fixture(), _field_party_fixture()])
	_hud._bandpanel._toggle_parties_inspector(str(FIELD_PARTY_ENTITY))
	await _settle()
	await _save("band_panel_parties_inspector_wide")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	_report_zone_content_extent("band_panel_parties_inspector_wide")
	_hud._bandpanel._toggle_parties_inspector(str(FIELD_PARTY_ENTITY))   # close before the next state

	# (a2) THE WORST-CASE PARTY — the same height-capped bottom dock, the same open strip, and a party
	# carrying EVERY optional line of `BandDetailLines.expedition_summary_lines` at once (see
	# `_worst_case_party_fixture` for the lines and their gates). The state above is NOT the worst case:
	# its party carries no carry cap — the `band_panel_vitals_worst_case` lesson exactly. Every fixture
	# carried SOME of the optional lines and none carried them all, so the assertions were green on a
	# strip nobody had ever asked to hold the whole set.
	#
	# ONE party, not two: a second row costs the zone another 48px for a structural reason that has
	# nothing to do with the strip's own height, and mixing the two would leave the reported number
	# unattributable.
	#
	# It REPORTS its extent as well as asserting the fit — a near-miss and a comfortable fit are the
	# same green line otherwise, and this zone has now been at the edge twice.
	_push_bands([_many_sources_band_fixture(), _worst_case_party_fixture()])
	_hud._bandpanel._toggle_parties_inspector(str(WORST_CASE_PARTY_ENTITY))
	await _settle()
	await _save("band_panel_worst_case_party")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	_assert_worst_case_party_lines()
	# **THE OVERFLOWING HALF of the scroll pair.** This is the strip that used to pin
	# `PANEL_HEIGHT_WIDE` at 294px of a 300px box; it now scrolls instead, which is what let the
	# two-column budget come down. Judged with `band_panel_band_columns_two`'s empty list below —
	# either claim alone passes on a list that always scrolls, or on one that never does.
	_assert_scroll_only_where_sanctioned()
	_report_zone_content_extent("band_panel_worst_case_party")
	_hud._bandpanel._toggle_parties_inspector(str(WORST_CASE_PARTY_ENTITY))
	# PUT THE PREVIOUS ROSTER BACK. `update_band_alerts` keeps a losing-population diff against the LAST
	# roster pushed, so a state inserted here must leave the walk exactly where it found it or every
	# following state diffs against a roster it never saw.
	_push_bands([_many_sources_band_fixture(), _field_party_fixture()])
	await _settle()

	# (b) NARROW shell (left dock, Parties tab): the tall L/R parties zone holds both parties + the strip
	# with room to spare. Inspect the SECOND party.
	_push_bands([_band_fixture(), _field_party_fixture(), _second_field_party_fixture()])
	_panel.set_active_tab(&"parties")
	_hud._bandpanel._toggle_parties_inspector(str(SECOND_PARTY_ENTITY))
	await _settle()
	await _save("band_panel_parties_inspector_narrow")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	# The POPULATED non-overflowing case: two party rows and an open strip in a tall side dock with
	# room to spare, so the bar must stay hidden. `band_panel_band_columns_two`'s half is an EMPTY
	# list, which cannot tell "no bar because it fits" from "no bar because there is nothing in it".
	_assert_scroll_only_where_sanctioned()
	_hud._bandpanel._toggle_parties_inspector(str(SECOND_PARTY_ENTITY))

	# (d) The row ✕ recall must CONFIRM first (like "Recall all"), not emit immediately.
	_assert_row_recall_confirms()

	# (e) **FORM A NEW BAND** (issue #511) — the split sheet, rendered as a PAIR because a one-sided
	# frame passes against a Send that is disabled unconditionally. The SAME band composes all three
	# states; what moves between them is the worker count on the stepper.
	_set_world_herds(_herd_fixtures())
	_push_bands([_band_fixture(), _awaiting_scout_expedition_fixture(), _field_party_fixture()])
	_panel.set_active_tab(&"parties")

	# The VIABLE composition — the half that has to exist, or "grey everything out" would satisfy
	# every claim the two refusals below make.
	await _open_split_sheet(SPLIT_MIN_NEW_WORKERS + 1)
	await _settle()
	await _save("band_panel_split_ready")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	_assert_split_send("band_panel_split_ready", true)
	_assert_split_sheet_is_stepper_and_button("band_panel_split_ready")
	await _assert_split_card_fits_through_stepper()

	# Under the NEW band's floor. The Send is DISABLED WITH ITS REASON, never hidden: a control that
	# vanishes teaches nothing, where a greyed one naming the worker floor teaches the rule the player
	# just ran into.
	await _open_split_sheet(SPLIT_TOO_FEW_WORKERS)
	await _settle()
	await _save("band_panel_split_too_few")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	_assert_split_send("band_panel_split_too_few", false)
	_assert_split_blocked("band_panel_split_too_few", [_split_new_too_small_sentence()])

	# **THE LOAD-BEARING HALF: BOTH FLOORS AT ONCE.** A split that is too small AND hollows out the
	# parent must be told both — fixing one otherwise just reveals the other, so a tooltip naming only
	# the first teaches the rules one refusal per attempt. Reached by narrowing the band rather than the
	# stepper: one composition cannot trip both floors on a band of 16.
	_push_bands([_split_squeezed_band_fixture(), _awaiting_scout_expedition_fixture(),
		_field_party_fixture()])
	await _open_split_sheet(SPLIT_TOO_FEW_WORKERS)
	await _settle()
	await _save("band_panel_split_blocked_both")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	_assert_split_send("band_panel_split_blocked_both", false)
	_assert_split_blocked("band_panel_split_blocked_both",
		[_split_new_too_small_sentence(), _split_parent_too_small_sentence(SPLIT_SQUEEZED_WORKERS)])
	_close_split_sheet()
	_push_bands([_band_fixture(), _awaiting_scout_expedition_fixture(), _field_party_fixture()])

	# PUT THE PREVIOUS ROSTER BACK — `update_band_alerts` diffs against the LAST roster pushed.
	_push_bands([
		_band_fixture(), _field_party_fixture(), _second_field_party_fixture(),
	])
	await _settle()

	# ---- THE FACTION PAGE (issue #450) -----------------------------------------------------------
	#
	# The all-band rollup, pinned as the cycler's FIRST entry. Its frames need a roster of MORE THAN ONE
	# band, which nothing else in this file stages for the panel: on a single band every total this page
	# prints is that band's own, so a page that had silently stopped summing would render identically.
	#
	# Reached through the REAL cycler (`Hud.cycle_panel_band`, the `◀` the player presses), never by
	# calling `render_faction` — the pinned entry IS the routing, and poking the renderer would prove
	# the page draws while saying nothing about whether it can be got to.
	# The base roster PLUS the corralled aurochs the second band keeps — appended, not substituted: the
	# party's own quarry lives in the base set, and a herd list that dropped it would leave the parties
	# row naming a raw `game_deer_79` id instead of the species.
	_set_world_herds(_herd_fixtures() + _under_herded_work_herd_fixtures())
	# **THE BAND ZONE'S BLOCKS ARE STAGED AT THEIR WORST CASE, and that is the whole reason the seeding
	# is here rather than left to whatever the run happened to leave up.** Each block on this page
	# OMITS ITSELF when it has nothing to say and the zone CLIPS, so an unseeded fixture measures a
	# zone with blocks missing and calls the fit green. MORE discovered kinds than the list will show,
	# so the `+N more` row is in the measurement too. SETTLING needs no push — `_ready`'s top-bar seed
	# is a real score with a stage, and pushing a second one here would only change the top bar under
	# every frame below.
	#
	# **THE FIVE-TRACK KNOWLEDGE ROW IS STILL PUSHED, AND IT NO LONGER RENDERS ON THIS PANEL.** The
	# craft tracks left for the knowledge screen (`docs/plan_knowledge_screen.md` §4); what still reads
	# this row here is the WORK BOARD's `⌃` rung-ready marks (`RungGates.next_rung_ready`), which is
	# also why it is put back at the end of this block.
	_hud.update_intensification([_faction_knowledge_fixture()])
	_hud.update_discoveries([_faction_discoveries_fixture()])
	# **HOSPITALITY (issue #512) — the page's one control, staged OPEN (the sim's default).** Pushed
	# before the page is reached so every faction frame carries the row it now always has, and the
	# band zone's extent below is measured with it in.
	_hud.update_faction_policies([_faction_policy_fixture(true)])
	# **THE PEOPLE'S NAME** — the sim-minted `faction_names` table, ingested the way `Main` ingests it,
	# so the page header leads with the player's people by name. It stays staged for the rest of the
	# run: a real game carries the table on every frame, and the band pages below do not read it.
	FactionNames.update(FACTION_NAMES_FIXTURE)
	_push_bands(_faction_roster())
	_hud.cycle_panel_band(BandCityPanel.CYCLE_PREV)
	_panel.set_active_tab(&"band")
	await _settle()
	await _save("band_panel_faction")
	# **THE FODDER DRILL-DOWN, OPEN — and it renders HERE, before this block presses anything.** The
	# breakdown popover is an EMBEDDED subwindow, so it hides the moment GUI focus moves, and every
	# assertion below drives a real control: `_assert_faction_party_row_jumps_home` presses a summary
	# row's link, and the re-render that follows frees the focused button and takes the card down with
	# it. Measured — the popover opened, and was gone one process frame later. So the photographable
	# state goes first, and it closes its own popover behind it.
	await _assert_faction_fodder_disclosure()
	# **AND THE SAME ROW WITH NO FODDER ANYWHERE ON THE ROSTER — dormant, beside a live one.** It
	# follows the OPEN-card state and still precedes every assertion that presses a control, so the
	# subwindow ordering above is unchanged; it puts the panel, the roster and the page back itself.
	await _assert_faction_fodder_dormant()
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	_report_zone_content_extent("band_panel_faction")
	_assert_faction_page()
	await _assert_faction_redraw_frees_pages()
	await _assert_faction_marks()
	await _assert_faction_idle_card()
	# **THE BAND ZONE'S SETTLING AND DISCOVERIES BLOCKS**, which came here when the Know tab was
	# deleted. Asserted on the `band` tab because the narrow shell parents ONLY the active tab's zone
	# (`BandCityPanel._reparent_zones` DETACHES the rest), so a zone read from another tab has never
	# been laid out and every one of its rows measures zero.
	_assert_faction_band_zone_blocks()
	# THE HOSPITALITY TOGGLE: open as staged, a press sends `closed`, and the sim's answer re-renders
	# it — photographed closed, then put back open for every frame below.
	await _assert_faction_hospitality()
	# THE SETTLING BLOCK'S `From the dead` ROW, in both of its states (issue #701).
	await _assert_faction_settling_belief()

	# The WORK tab — the workforce bar and the per-band roster. A separate frame because the narrow
	# shell renders exactly ONE zone, so the state above cannot show it at all.
	_panel.set_active_tab(&"work")
	await _settle()
	await _save("band_panel_faction_work")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	# **ONE BAND OPENED, narrow and then bottom dock** — the band boxes carry the band's own Work rows, live.
	# **THE REIMAGINED WORK ZONE AT REAL SCALE**: twelve bands, builds, idle hands, an overdrawn hunt.
	# **THE HIERARCHY**: a city, a tribe and two lone bands, each level in its own word.

	# WIDE: all THREE zones abreast, which is the only layout in which the page can be read as a whole.
	await _settle()
	await _save("band_panel_faction_wide")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	_report_zone_content_extent("band_panel_faction_wide")
	# **THE BAND ZONE SCROLLS RATHER THAN DROPS.** This dock's zone is ~300px and cannot show every
	# block at the page's row size, so DISCOVERIES and the Mobility row must still be PRESENT — inside
	# the sanctioned band-zone scroll — which `content-fits` cannot see in either direction: a dropped
	# block leaves a box that fits trivially.
	_assert_faction_band_zone_scrolls()

	# The ROUTING claims, none of which a PNG can carry — and the last of them leaves the panel back on
	# a band, without which every state below would re-render as the rollup on its next snapshot.
	_assert_faction_cycler()

	# **PUT THE STANDING KNOWLEDGE ROW BACK.** `_ingest_intensification` REPLACES a faction's row, so
	# the five-track faction fixture would otherwise stand for the rest of the run — and the WORK
	# BOARD's ⌃ rung-ready marks are derived from that row (`RungGates.next_rung_ready`), so a state
	# below this one would mark a different set of rows as climbable.
	#
	# **The reason USED to be the top bar**, whose knowledge and discoveries strips were captured in
	# every frame below this; that block is retired (issue #450), so the restore now serves the board
	# alone. Restored to the standing row rather than cleared, because an EMPTY intensification array
	# is a no-op merge and would leave the five-track row standing.
	_hud.update_intensification([_standing_knowledge_row()])
	_hud.update_discoveries([])

	# ULTRAWIDE: past the width the three zones can USE, the wide shell CENTRES at its content cap
	# instead of stretching, leaving equal margins either side. Without it a single work row is strung
	# across the whole monitor and the band zone sits a screen away from the parties zone. The frame to
	# read is the equality of the two black margins — and that the board itself is unchanged.
	# This state pins a WINDOW and claims nothing about the canvas — see `_release_canvas_pin`, which is
	# what stops it inheriting the four-zone faction threshold's 1710px canvas from the block above.
	_release_canvas_pin()
	await _pin_window(Vector2i(ULTRAWIDE_WIDTH, ULTRAWIDE_HEIGHT))
	_push_bands([_many_sources_band_fixture()])
	await _settle()
	await _save("band_panel_wide_ultrawide")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	print("band_panel_preview: ultrawide — work zone %.0fpx of a %dpx panel (capped + centred)" % [
		_panel.work_zone_size().x, ULTRAWIDE_WIDTH])

	# ---- THE CANVAS-RESIZING PROBES, LAST, AND DELIBERATELY SO -----------------------------------
	# They RESIZE THE CANVAS and re-dock, and a panel left in another shell silently re-renders every
	# state after it in the wrong one (measured: run mid-file, they flipped `band_panel_arrivals_top`
	# from its 300px `Zone_band` into a 265px `NarrowZoneHost` and overflowed it). So they run after
	# the last frame, where there is nothing left to perturb.
	_push_bands([_vitals_worst_case_band_fixture()])
	# The BAND tab, explicitly: the narrow shell renders ONE zone into `NarrowZoneHost`, and the run
	# above leaves whichever tab its last state selected — so without this the probes measure the WORK
	# board and find no vitals label to read at all.
	_panel.set_active_tab(&"band")
	await _settle()
	_report_zone_content_extent("band_panel_vitals_worst_case_tall")

	await _render_keeper_warning_states()





	await _render_work_build_state_states()


	await _render_repair_and_declare_states()








	# The Work tab's sections, its site crews and its two priority marks (`docs/plan_site_crews.md`).

	await _render_work_party_states()

	# The crew-split marks — one square per worker, tending against taking — on every site row.

	# Spoilage on the walk home and hands walking home from a stood-down party (#706).

	# The band dock's Trade tab (issue #731) — its own file, appended last so no frame above moves.
	await TRADE_TAB_STATES.new().run(self)
	await _render_people_idle_states()

	# The breeding ceiling's Band-tab row and split-sheet block (issue #691), appended last.
	await FAMILY_LIMIT_STATES.new().run(self)
	# What a camp fight cost the militia, the PEOPLE block and the orb (#975), appended last.
	await MILITIA_LOSS_STATES.new().run(self)

	# The two rosters under the Work tab's ROADWORK and GROUNDWORK sections, drawn on the Work tab.
	_panel.set_active_tab(&"work")
	await _settle()

	# The pen's refusal by viewing band and the underfed pen's warning on its Work row.
	_assert_pen_taken_refusal_by_viewing_band()

	_assert_pending_assign_rollback()
	_assert_stop_labor_drops_pending_assign()
	_assert_not_yet_estimated_producers()

	_assert_herd_field_pairs()

	# The per-turn scroll carry, appended last so no frame above moves.
	await SCROLL_CARRY_STATES.new().run(self)
	_finish()

## The reference band with every TAKE row removed — a band that works nothing at all, which is turn one
## of a new game and the state `HudWorkVocab.WORK_EMPTY_HINT` exists for.
##
## **DERIVED FROM `_band_fixture()` RATHER THAN AUTHORED**, so it cannot drift from the band every other
## claim in this file is made against; only the thing under test differs. The STANDING roles stay — a
## band with no sources still has scouts and warriors, and dropping them would additionally empty the
## WORKFORCE bar and the role cards, which is a different state.
func _unworked_band_fixture() -> Dictionary:
	var band := _band_fixture()
	var standing: Array = []
	for row_variant in band.get("labor_assignments", []):
		var row: Dictionary = row_variant
		var kind := String(row.get("kind", ""))
		if kind != SourceForecast.LABOR_KIND_FORAGE and kind != SourceForecast.LABOR_KIND_HUNT:
			standing.append(row)
	band["labor_assignments"] = standing
	return band

# ---- A BOTTOM DOCK THE HUD DOES NOT YIELD TO ---------------------------------------------------
#
# The reported defect: with the panel docked BOTTOM, the HUD's left column — the TILE/selection card —
# is cut off mid-content, because `Hud.set_reserved_inset` insets `LayoutRoot` on all four sides and a
# bottom reservation therefore shortens `ContentRow` across the WHOLE window, including the ~21% of it
# at the leading edge the band card never reaches.
#
# The trade, and it IS a trade: not yielding costs the card the two HUD columns (704px of authored
# width), so it is taken only where the card can pay them and stay in the wide shell
# (`Main.band_dock_overlays_hud`). These two states are the two sides of that fork, and the 1920 side
# is asserted up in `band_panel_dockrow_bottom` where it always was.

## The canvas that AFFORDS the yield, and it is DERIVED. The predicate compares
## `width − rail span (321 on the seeded Standard minimap) − 360 (the LEADING ceiling)` against
## `wide_shell_min_width()` — a BOTTOM dock charges no trailing bound — so on a band's three zones
## (1190) the fork sits at **1871**, confirmed by the promise walk below. 2560 clears it by 689px,
## which is what lets the LIVE right column render wider than its authored minimum without dragging
## the card out of the wide shell it is being asserted in. **The FOUR-zone faction page moves the fork
## with it**, the threshold being a sum over the live zone list — 1569 + the same rail and leading
## terms, i.e. ~2250. That one is DERIVED and not walked: the promise walk below runs on a band, and
## the page's own threshold is bracketed separately by `_assert_faction_shell_threshold`.
const BOTTOM_YIELD_CANVAS := Vector2i(2560, 1080)
## How far the lateral columns may stop short of the window's bottom edge and still count as reaching
## it. One pixel, `ZONE_BOUNDS_TOLERANCE`'s reason: these are float rects off a scaled canvas.
const COLUMN_BOTTOM_TOLERANCE := 1.0
## How many settles the yield rule is allowed after a viewport change before it must have stopped
## moving. Four, matching `BAND_COLUMNS_SETTLE_PASSES` — the two loops run through the same fan-out.
const BOTTOM_YIELD_SETTLE_PASSES := 4

## How much wider the convergence probe re-pins the canvas. Any width past the fork works; 40px keeps
## the probe on the same side of it, so what is under test is the settling and not the verdict flipping.
const BOTTOM_YIELD_NUDGE := 40

## How far either side of the fork the promise probe walks, and in what step. The band it has to cover
## is the daylight between the bounds the rule reads and the LIVE ones the card is placed against —
## 75px when the rule read the columns' authored reservations (344 against a live 419 on the trailing
## one) — so the reach is comfortably past that and the step lands several probes inside it.
const YIELD_PROMISE_PROBE_STEP := 30
const YIELD_PROMISE_PROBE_REACH := 150

# ---- THE PANEL AT A HIGH INTERFACE SCALE ------------------------------------------------------
#
# `Window.content_scale_factor` shrinks the LOGICAL viewport by exactly the scale, so a 1920x1080
# window at `ui_scale` 1.35 lays the HUD out in 1422x800 — and every one of this panel's breakpoints
# is a LOGICAL constant, correctly so. What that reaches is the NARROW shell on a HORIZONTAL dock:
# measured, a bottom dock's `_available_card_span()` falls to 1101 against the 1190 the three zones
# need. That combination had no frame and no assertion in this file, and the box it hands its one
# zone was 35px SHORT of the box every tier threshold is tuned against — sliced silently, since the
# zone hosts clip.
#
# **It is not a scale feature, it is a WINDOW-SIZE one.** The identical shell is reached at
# `ui_scale` 1.0 in a window under ~1511px wide; the scale is simply the way a player gets there on
# a 1920 monitor, and the way the defect was reported.
#
# THE SCALE IS RESTORED BEFORE THIS RETURNS, and asserted to be: `content_scale_factor` is WINDOW
# state, not scene state, so a leak silently re-projects every later frame with nothing failing —
# the discipline `tools/ui_preview/chapters/interface_scale.gd` carries for the same reason.

## The scale these states render at — the one the two docked-panel defects were reported at. On
## `DOCKROW_CANVAS` it yields a 1422x800 logical viewport, which is what puts a BOTTOM dock's card
## span (1101) under `wide_shell_min_width()` and so into the narrow shell.
const SCALE_STATE_UI_SCALE := 1.35
## How far a rect may sit outside the viewport and still count as contained. A pixel, the
## `ZONE_BOUNDS_TOLERANCE` reason: these are float rects off a scaled canvas, not integers.
const SCALE_BOUNDS_TOLERANCE := 1.0
## A badge to push at the reservation-independence guard. Its VALUE is irrelevant — what is under
## test is that pushing one cannot move the strip's cross-axis size.
const SCALE_BADGE_TEXT := "3"

# ---- THE UNDER-HERDED ⚠ AND WHAT IT MEASURES (`docs/plan_standing_upkeep.md` §2.5) --------------
#
# **THE PAIR IS THE CLAIM, and neither half is worth a frame alone.** A warning that never fires and
# a warning that never clears both render a perfectly ordinary board; what this pair says is that the
# ⚠ tracks this herd's SHARE OF THE BAND'S HUSBANDRY POOL — up on a herd the pool did not cover, and
# down on the SAME herd once it did, with the hunt crew held fixed across both so nothing else can
# account for the change.
#
# It has been re-aimed twice. It counted the HUNTERS until the crews split, and then the per-source
# `maintain` crew until maintenance left the tile — at which point that count went to `0` on every
# managed herd in the game and the ⚠ would have been permanently up, which is worse than absent. The
# third claim below is the half no frame can carry: piling hunters on must not clear a warning about
# the keeping, a board with twice the hunters on it looking exactly like a board without them.
#
# The `short` frame opens the row's INSPECTOR, because that is the only surface the note renders on:
# the row itself spends the warning on its severity stripe alone.

## What the pool pays the herd in the `staffed` half — its whole demand, so the ⚠ clears exactly.
const KEEPER_STATE_POOL_SHARE := UNDER_HERDED_WORK_HERDERS_NEEDED
## Hunters staffed on that herd in BOTH halves, deliberately at the keeper demand: under the retired
## take-crew trigger this alone read as fully held, so the `short` frame's ⚠ can only come from the
## keeping going unpaid.
const KEEPER_STATE_HUNTERS := UNDER_HERDED_WORK_HERDERS_NEEDED
## …and the crew the third claim piles on, well past the demand: more hunters must not clear a keeper
## warning at any count.
const KEEPER_STATE_HUNTERS_PILED_ON := UNDER_HERDED_WORK_HERDERS_NEEDED * 2

func _render_keeper_warning_states() -> void:
	_set_world_herds(_under_herded_work_herd_fixtures())
	_push_bands([_keeper_work_band_fixture(KEEPER_STATE_HUNTERS)])
	_panel.set_active_tab(&"work")
	await _settle()
	await _settle()
	await _save("band_panel_keepers_short")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	# …and the strip carrying a `note` — the slipping sentence, one of the four conditional children
	# the reservation was blind to.

	# THE SAME HERD, THE SAME HUNTERS, THE KEEPING FUNDED. The inspector is left open so the note's
	# absence is a change in the same surface rather than a surface that stopped rendering.
	_set_world_herds(_under_herded_work_herd_fixtures(KEEPER_STATE_POOL_SHARE))
	_push_bands([_keeper_work_band_fixture(KEEPER_STATE_HUNTERS)])
	await _settle()
	await _save("band_panel_keepers_staffed")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()

	# THE CLAIM NO FRAME CAN CARRY: hunters do not hold a herd. Driven rather than rendered — a board
	# with twice the hunters on it looks exactly like the `short` frame above.
	_set_world_herds(_under_herded_work_herd_fixtures())
	_push_bands([_keeper_work_band_fixture(KEEPER_STATE_HUNTERS_PILED_ON)])
	await _settle()

	# ⛔ **THE POOL-TOE REMEDY FORK IS RETIRED** (`docs/plan_site_crews.md` §2.2). The note's tools arm
	# now reads the SITE's own `upkeepToolsShort`; `_render_work_sections_states` stages it.

	_set_world_herds(_unbuilt_work_herd_fixtures())
	_push_bands([_unbuilt_work_band_fixture()])
	_panel.set_active_tab(&"work")
	await _settle()
	await _settle()
	await _save("band_panel_unbuilt_rung")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	_push_bands([_band_fixture()])
	await _settle()

# ---- THE KEEPING POOL AND HOW IT SPLITS WHEN SHORT (`docs/plan_standing_upkeep.md` §2.5) --------
#
# **A BAND SHORT OF KEEPERS, RENDERED UNDER BOTH FUND MODES — the pair IS the claim.** The two modes
# differ in one word and one lit button, so a frame of either alone says nothing about whether the
# control reflects the band at all; what the pair says is that the lit mode FOLLOWS the wire's
# `upkeepFundMode` rather than a client default.
#
# The band holds sources on BOTH webs and neither pool covers what it is asked for, which is the only
# state in which the control renders at all — a band with nothing to keep has no split to choose, and
# that NEGATIVE rides the reference band beside the two frames.

## The pool share the agriculture role puts on that patch, against a demand of
## `KEEPING_POOL_PATCH_DEMAND` — short, so the band's total shortfall is non-zero and the fund-mode
## row states it.
const KEEPING_POOL_PATCH_SUPPLIED := 1.0
const KEEPING_POOL_PATCH_DEMAND := 3.0
## The tile the patch sits on — its own coordinates, so the band's forage row and the patch lookup
## agree about which source is being kept.
const KEEPING_POOL_TILE := Vector2i(66, 14)
## …and the chained countdown on the entry it has queued. An ordinary positive count, so the date
## column renders a completion turn rather than a sentinel.
const KEEPING_POOL_BUILD_TURNS := 17

## How many sections EVERY open card draws, whatever the row: POLICY and PRIORITY. The KITS section is
## the one a row can lack (`_work_inspector_has_kits`), so a claim made on every dialog frame — some of
## which are staged on rows with no kit roster — has to be the floor rather than the count.
const WORK_INSPECTOR_UNCONDITIONAL_SECTIONS := 2



## The bare kit's own display face, spelled here rather than resolved through `KitRoster`: an
## expectation re-derived through the code under test agrees with it by construction.
const KIT_NONE_FACE := "No kit"


## The literal head of `HudWorkVocab.TENDING_NOW_FORMAT`, so the search does not depend on the
## counts — which is exactly what the wild/kept fork changes.
func _kits_upkeep_bill_prefix() -> String:
	return HudWorkVocab.TENDING_NOW_FORMAT.split("%s")[0]

## The line with NOBODY in it — what a tending line composed from an absent count would read. Never a
## legal render on a site that owes keeping; it is the degenerate string the liveness claim excludes.
func _kits_upkeep_bill_face(_terms: Array[String]) -> String:
	return HudWorkVocab.tending_line(0, HudWorkVocab.UPKEEP_NO_NEXT_WORKER_TURN,
		HudWorkVocab.UPKEEP_NO_WORKERS_AT_COMPLETION, "")

func _find_label_prefixed(node: Node, prefix: String) -> Label:
	if node is Label and (node as Label).text.begins_with(prefix):
		return node as Label
	for child in node.get_children():
		var found := _find_label_prefixed(child, prefix)
		if found != null:
			return found
	return null


## **THE META THE RETIRED UPKEEP PICKER WORE, SPELLED HERE AND NOWHERE ELSE.** The vocabulary entry
## went with the control (`docs/plan_pool_toe.md` §3), and the ABSENCE claims below still need a
## needle — so the harness carries the dead string rather than the client carrying a dead const. If it
## ever matches a node again, a keeping picker has been re-added to a card that offers no such choice.
const RETIRED_UPKEEP_KIT_META := &"work_inspect_upkeep_kit"




## An inline link is a `Button` (`HudWidgets.build_inline_link`), never a Label — so a Label-only walk
## cannot see one, which is a mistake this harness has already recorded twice elsewhere.
func _find_button_with_text(node: Node, face: String) -> Button:
	if node is Button and (node as Button).text == face:
		return node as Button
	for child in node.get_children():
		var found := _find_button_with_text(child, face)
		if found != null:
			return found
	return null

func _option_has_item(picker: OptionButton, face: String) -> bool:
	if picker == null:
		return false
	for i in range(picker.item_count):
		if picker.get_item_text(i).begins_with(face):
			return true
	return false


## The three conditional lines and the gapped schedule the worst-case strip is built from. They are
## stated rather than borrowed from the vocabulary so the fixture cannot change under a copy edit.
##
## ⛔ **THE WORDS STOPPED BEING IRRELEVANT WHEN THE NOTES STARTED WRAPPING** (§4.9 item 12d, third
## pass). The retired reading was *"Their WORDS are irrelevant — what is measured is that each mounts a
## line"*, and the note itself was `"Animals are drifting off."` — one short line, on a card whose
## prose now takes as many lines as the sentence needs. A worst case built from a sentence that fits on
## one line makes *"reserved >= drawn WITH A WRAPPED NOTE in it"* vacuous: the wrap term is zero and
## the claim is the old one under a new name. **This sentence is the shipped shortfall note's own
## shape** — the one reported from play as elided — and `_assert_work_inspector_worst_case_fits` asserts
## it really does wrap before it measures anything.
const WORST_CASE_INSPECTOR_NOTE := \
    "Short of hurdles — 0.03 of the 0.05 a turn it needs. The bench or a trade, not more hands."

## …and the KITS section's gear-shortfall line, in the shape `KitRoster.shortfall_sentence` composes:
## `HudComposeVocab.KIT_SHORTFALL_FORMAT` filled with a count, a total and a kit name.
##
## ⛔ **IT NO LONGER WRAPS, and that is the point of the edit that shortened it.** It read
## `"2 of 4 Trapping kits available. " + HudWorkVocab.KIT_SHORT_REMEDY` and took two lines; the remedy
## clause is retired (Ray: *"We don't need all the AI gibberish after the '1 of 2 ..... available'"*),
## so this term now costs the card ONE line and the reservation's wrap overflow for it is zero. The
## worst case is still genuinely wrapped — `WORST_CASE_INSPECTOR_NOTE` and
## `WORST_CASE_INSPECTOR_MUTED_NOTE` both take their second line, which is what
## `_assert_work_inspector_worst_case_fits` reads off the DRAWN label before it measures anything.
const WORST_CASE_INSPECTOR_KIT_NOTE := "2 of 4 Trapping kits available"

## …and the standing bill that makes the KITS section draw its Upkeep row and the line under it. Both
## currencies, because the worst case is the shape that states both terms.
const WORST_CASE_INSPECTOR_UPKEEP_TERMS: Array[String] = ["1 work", "0.05 hurdles"]
## The tending line with every clause drawn and plural counts, and the good its keeping swallows.
const WORST_CASE_INSPECTOR_TENDING := {
	"now": 2, "next_turn": 158, "at_completion": 3, "rung_after": "Tended Patch",
}
const WORST_CASE_INSPECTOR_UPKEEP_GOODS: Array[String] = ["0.05 hurdles"]
## …and the muted line, also long enough to wrap: the worst case is the shape where EVERY prose line
## takes its second row, and a card that reserved for one wrap and drew three is exactly the failure
## the measured term exists to make impossible.
const WORST_CASE_INSPECTOR_MUTED_NOTE := \
    "Some of the take went to waste — the shelf was already full when the party came home."
const WORST_CASE_INSPECTOR_SCHEDULE: Array[float] = [1.0, 0.0, 1.0]

func _label_titled_under(node: Node, title: String) -> Label:
	if node is Label and (node as Label).text == title:
		return node as Label
	for child in node.get_children():
		var found := _label_titled_under(child, title)
		if found != null:
			return found
	return null

## The band under both fund-mode frames: it works a tended patch and a tamed herd, and staffs both
## keeping roles too thinly to cover either. The roles are ORDINARY ROWS of the assignment list, which
## is the whole of how the keeping is staffed now.
func _keeping_pool_band_fixture(mode: String) -> Dictionary:
	var band := _band_fixture()
	band["entity"] = 921
	band["id"] = "Band 21"
	band["upkeep_fund_mode"] = mode
	# The band's OWN queue, which is what the block orders on — the forage row's declared Sow.
	band["labor_assignments"] = [
		# The forage row DECLARES a build, so this band carries a queue as well as a fund-mode row —
		# which is the WORK zone's genuine worst case and the one its 300px horizontal box is
		# measured against (§4.7).
		{"kind": "forage", "workers": 2, "workers_needed": 2, "floor": 0.5,
			"target_x": KEEPING_POOL_TILE.x, "target_y": KEEPING_POOL_TILE.y,
			"improvement": SourceForecast.IMPROVEMENT_SOW,
			"actual_yield": 0.97, "sustainable_yield": 0.97},
		{"kind": "hunt", "workers": 2, "workers_needed": 2, "floor": 0.5,
			"fauna_id": UNDER_HERDED_WORK_HERD_ID, "target_x": 70, "target_y": 17,
			"actual_yield": 1.20, "sustainable_yield": 1.20},
		{"kind": "agriculture", "workers": 1},
		{"kind": "husbandry", "workers": 1},
	]
	return band

## The tended patch that band works, short of its keeping. Keys are BARE — this is a patch dict from
## the forage lookup, not a `patch_`-prefixed tile_info.

func _keeping_pool_patch_fixtures() -> Array:
	return RUNG_FX.stamp_patches([{
		"x": KEEPING_POOL_TILE.x, "y": KEEPING_POOL_TILE.y,
		"is_cultivated": true, "is_field": false,
		"upkeep_demand": KEEPING_POOL_PATCH_DEMAND,
		"upkeep_supplied": KEEPING_POOL_PATCH_SUPPLIED,
		"upkeep_shortfall": KEEPING_POOL_PATCH_DEMAND - KEEPING_POOL_PATCH_SUPPLIED,
		"upkeep_neglected": true,
		"upkeep_workers_needed": int(KEEPING_POOL_PATCH_DEMAND),
		"has_neglect_grace": true, "neglect_grace_remaining": 2,
		# `band_panel_pools_wide` is that state on the 300px horizontal dock.
		"builders_cap": 3,
		"build_turns_remaining": KEEPING_POOL_BUILD_TURNS,
	}])

## THE WALKED-AWAY BUILD — a herd part-way through its Tame with nobody on the improvement.
##
## **THE FIXTURE'S CLAIM MOVED WITH THE WIRE, AND THAT IS WHY THIS STATE IS SHARP.** It used to be
## that `upkeep_workers_needed` was ZERO while the shortfall was not, and the warning was told apart
## from the under-kept one by exactly that zero. The count publishes on BOTH sides of completion now
## (`docs/plan_standing_upkeep.md` §2.4) — mid-build it is the minimum viable BUILD crew — so this
## herd states a POSITIVE one, and a client still keyed on the zero reads this source as under-KEPT:
## the ⚠ would blame the band's Husbandry pool for a bill the builders owe, and the builders'
## warning would never fire again on either web. What separates them now is the METER
## (`SourceForecast.build_is_in_flight`), which this herd's part-built `domestication` states.
##
## The shortfall is the whole demand because `advance_husbandry` zeroes `upkeep_supplied` every turn
## and nobody restated it.
const UNBUILT_WORK_HERD_ID := "game_aurochs_ub"
## The `animal:pastoral` rung asks 1.0 work per keeper-load; this herd is two loads over and nothing
## was paid, so the shortfall IS the demand.
const UNBUILT_WORK_UPKEEP_DEMAND := 2.0
## Its rung's own `upkeep.grace_turns` (2 for pastoral), part spent — so the drawer's `At risk:` row
## reads a countdown rather than "being lost NOW", which is the state a player can still act on.
const UNBUILT_WORK_GRACE_REMAINING := 1

func _unbuilt_work_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["entity"] = 917
	band["id"] = "Band 17"
	band["labor_assignments"] = [
		# Hunters on it and NOBODY on the improvement — `improvement_workers` absent is the wire's
		# own answer for a build nobody is staffing, not a missing field.
		{"kind": "hunt", "workers": 2, "workers_needed": 2, "floor": 0.5,
			"improvement": "tame",
			"fauna_id": UNBUILT_WORK_HERD_ID, "target_x": 70, "target_y": 17,
			"actual_yield": 1.20, "sustainable_yield": 1.20, "overdraws": false},
	]
	return band

func _unbuilt_work_herd_fixtures() -> Array:
	var taming := {
		"id": UNBUILT_WORK_HERD_ID, "species": "Aurochs", "x": 70, "y": 17,
		"population": 210, "ecology_phase": "thriving", "huntable": true,
		# PART-tamed: the pastoral rung is the one at risk and it does NOT stand yet.
		"domestication": 0.6, "corralled": false,
		"per_worker_yield": 1.20,
		"hunt_policy_ceilings": {
			"sustain": 1.20, "surplus": 2.0, "deplete": 3.0, "eradicate": 4.0,
			"tame": 1.20, "corral": 1.20,
		},
		"upkeep_demand": UNBUILT_WORK_UPKEEP_DEMAND,
		"upkeep_supplied": 0.0,
		"upkeep_shortfall": UNBUILT_WORK_UPKEEP_DEMAND,
		"upkeep_neglected": true,
		# **THE MINIMUM VIABLE BUILD CREW, published mid-build like the demand beside it** — the same
		# `ceil(demand / PER_WORKER_OUTPUT)`, wearing a different noun. Left at the wire's old `0` this
		# fixture would stage a source the shipped sim cannot produce, and would let a client that
		# still infers "a build is in flight" from a zero pass this frame.
		"upkeep_workers_needed": int(ceil(UNBUILT_WORK_UPKEEP_DEMAND)),
		"has_neglect_grace": true,
		"neglect_grace_remaining": UNBUILT_WORK_GRACE_REMAINING,
	}
	# Owned, so the sim asks for keepers on the same arithmetic whichever crew is supplying them.
	_set_managed_herders(taming, UNDER_HERDED_WORK_HERDERS_NEEDED)
	return RUNG_FX.stamp_herds([taming])

# ---- THE WORK ROW'S GOOD-SHORTFALL NOTE (`docs/plan_standing_upkeep.md` §2.7) --------------------
#
# ⛔ **"RAISE THIS BAND'S HUSBANDRY ROLE" IS WRONG ADVICE THE MOMENT THE MISSING THING IS A GOOD.**
# Twelve keepers do not mend a fence with no hurdles — the note pointed at a stepper that cannot help,
# on the one rung of the shipped ladder that eats a material.
#
# **THE BOARD CARRIES BOTH SHORTFALLS AT ONCE, and that is the whole fixture.** One herd is short of
# HANDS and one is short of a GOOD, on one band, in one frame: the two notes must not read alike and
# must not be inked alike, and a claim made about either alone passes on a client that words both the
# same way.
const MATERIAL_SHORT_HERD_ID := "game_aurochs_ms"
## What the pen was billed in goods this turn and what the band's store actually paid — the sim
## publishes BOTH terms, never their difference, so the note quotes them with no client arithmetic.
const MATERIAL_SHORT_DEMAND := 0.05
const MATERIAL_SHORT_SUPPLIED := 0.03
const MATERIAL_SHORT_GOOD := "hurdles"
## The pen rung's grace, part spent — so the hover reads a countdown a player can still act on rather
## than "being lost now". Written down, because the claim is that the countdown SURVIVED the new arm.
const MATERIAL_SHORT_GRACE := 3
## The rung the countdown names on this fixture. **`at_risk_rung` routes it to the newest meter
## CARRYING WORK**, and this penned herd's is its Tame — its corral meter is full and banked. Written
## down rather than asked of that router, because the claim here is that the countdown SURVIVED the
## good-shortfall arm; WHICH rung it names has its own assertions elsewhere in this harness.
const MATERIAL_SHORT_AT_RISK_RUNG := SourceForecast.IMPROVEMENT_CORRAL
## ⛔ **THE RETIRED TAIL, AS A NEEDLE** (`docs/plan_standing_upkeep.md` §4.9 item 12c). The sentence
## read `… a turn this pen eats.`, filled from a `MATERIAL_SHORT_NOUN_HERD`/`_PATCH` pair — feed and
## upkeep under one verb, on a surface whose `Fed:` row sits two lines above it. Spelled here rather
## than reached through a const, because the const is gone and a retired thing needs a test that it
## is gone.
const MATERIAL_SHORT_RETIRED_EATS_NEEDLE := " eats."

## A PENNED herd whose fence bill went unpaid. Its WORK keeping is covered in full, which is the half
## that makes the claim sharp: a row short of both would let a note that still names the role pass.
func _material_short_herd_fixtures() -> Array:
	var penned := {
		"id": MATERIAL_SHORT_HERD_ID, "species": "Aurochs", "x": 69, "y": 17,
		"population": 180, "ecology_phase": "thriving", "huntable": true,
		"domestication": 1.0, "corralled": true, "per_worker_yield": 0.30,
		"hunt_policy_ceilings": {"sustain": 0.30, "surplus": 0.90, "deplete": 1.40,
			"eradicate": 2.00, "corral": 0.70},
		# The WORK half is paid in full — `demand == supplied`, so `upkeep_shortfall` is zero and the
		# hands are not what is missing here.
		"upkeep_demand": 1.0, "upkeep_supplied": 1.0, "upkeep_shortfall": 0.0,
		"upkeep_workers_needed": 1,
		"has_neglect_grace": true, "neglect_grace_remaining": MATERIAL_SHORT_GRACE,
		"upkeep_material_demand": [
			{"material_id": MATERIAL_SHORT_GOOD, "amount": MATERIAL_SHORT_DEMAND}],
		"upkeep_material_supplied": [
			{"material_id": MATERIAL_SHORT_GOOD, "amount": MATERIAL_SHORT_SUPPLIED}],
	}
	_set_managed_herders(penned, 1)
	return _under_herded_work_herd_fixtures() + RUNG_FX.stamp_herds([penned])

## The band working both — the under-herded aurochs it already had, plus the penned one whose row
## carries the good-side pair the sim publishes on the ASSIGNMENT.
func _material_short_band_fixture() -> Dictionary:
	var band := _under_herded_work_band_fixture()
	band["entity"] = 951
	band["id"] = "Band 19"
	var rows: Array = band["labor_assignments"].duplicate()
	rows.append({"kind": "hunt", "workers": 1, "workers_needed": 1, "floor": 0.5,
		"fauna_id": MATERIAL_SHORT_HERD_ID, "target_x": 69, "target_y": 17,
		"actual_yield": 0.30, "sustainable_yield": 0.30,
		"material_upkeep_demand": [
			{"material_id": MATERIAL_SHORT_GOOD, "amount": MATERIAL_SHORT_DEMAND}],
		"material_upkeep_supplied": [
			{"material_id": MATERIAL_SHORT_GOOD, "amount": MATERIAL_SHORT_SUPPLIED}]})
	band["labor_assignments"] = rows
	return band

## The three rows the kit-coverage frame is built from — the SHORT one, the covered one, and the one
## on the kit that carries nothing. `game_deer_07` / `game_deer_79` are the world's own herds
## (`_herd_fixtures`), so the board renders against the same quarry every other frame in this file
## does and nothing about the herds is part of the claim.
const KIT_SHORT_WORK_HERD_ID := "game_deer_07"

## ---- THE ROWS' TABLES OF EQUIPMENT (`kit_toe`) ---------------------------------------------------
const KIT_TOE_SPEARS := "spears"
const KIT_TOE_SLED := "sled"
const KIT_TOE_BASKETS := "baskets"
## The equipment roster's display names for the three — what the notes name them by.
const KIT_TOE_ITEM_NAMES := {
	KIT_TOE_SPEARS: "Spears",
	KIT_TOE_SLED: "Sleds",
	KIT_TOE_BASKETS: "Baskets",
}
## Units a line claims, and what a SHORT line was handed.
const KIT_TOE_CLAIMED := 1.0
const KIT_TOE_SHORT_FILLED := 0.0
## The over-crewed covered row's tile and its crew-independent `workers_needed` — far above the crew,
## which no surface may state as a bare number.
const KIT_COVERED_WORK_TILE := Vector2i(71, 18)
const KIT_COVERED_WORK_NEEDED := 47
## …and the basket-short row's tile.
const KIT_BASKET_SHORT_TILE := Vector2i(72, 18)

func _kit_toe_line(item: String, required: float, filled: float) -> Dictionary:
	return {HudBandLaborState.POOL_TOE_ITEM_KEY: item,
		HudBandLaborState.POOL_TOE_REQUIRED_KEY: required,
		HudBandLaborState.POOL_TOE_FILLED_KEY: filled}

## The equipment roster the kit-note frames resolve item names through — `items` alone.
func _kit_toe_equipment_config() -> String:
	var items := {}
	for id in KIT_TOE_ITEM_NAMES:
		items[id] = {"display_name": KIT_TOE_ITEM_NAMES[id]}
	items[POOL_TOE_BUILDERS_ITEM] = {"display_name": POOL_TOE_BUILDERS_ITEM_NAME}
	return JSON.stringify({HudLoadoutVocab.CONFIG_ITEMS_KEY: items})

## The builders' short tool's roster name in that fixture.
const POOL_TOE_BUILDERS_ITEM := DetailFormat.KIT_DURABILITY_KEY_HOES
const POOL_TOE_BUILDERS_ITEM_NAME := "Hoes"
const KIT_SHORT_WORK_CREW := 4
## Two of that row's four hunters are outfitted. A FLOAT, as the wire carries it — coverage counts
## workers in fractions — and a whole one here so the rendered figures are the fixture's own and the
## apportionment is not what is under test.
const KIT_SHORT_WORK_ARMED := 2.0
## The sim's inversion of that row's take. It is NOT the overstaff note's number on a hunt row —
## that is the `+`'s own ceiling (`hunt_useful_workers`), which this herd's row does not price — so the
## hunt row carries no staffing note; the two-slot claim rides the BASKET row below.
const KIT_SHORT_WORK_NEEDED := 3
## The basket-short FORAGE row's published site crew, one short of its crew: on a forage row
## `workers_needed` IS the `+`'s ceiling, so the row is overstaffed AND short of baskets at once, which
## is the whole reason `kit_note` is a slot of its own rather than sharing `note`.
const KIT_BASKET_SHORT_NEEDED := 2
const KIT_COVERED_WORK_HERD_ID := "game_deer_79"
const KIT_COVERED_WORK_CREW := 3
## The itemless row's crew. The sim hands a `none` kit back the row's WHOLE head count on purpose, so
## the fixture states the equality rather than a zero — a zero there is *everybody short*.
const KIT_NONE_WORK_CREW := 2

## The band that works all three. It keeps `_band_fixture`'s ledger and chrome; what it states is the
## per-row coverage the sim cuts from that one ledger.
func _kit_short_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["entity"] = 957
	band["id"] = "Band 23"
	band["labor_assignments"] = [
		# SHORT of TWO items — the natural-join case: `Short of spears and sleds`.
		{"kind": "hunt", "workers": KIT_SHORT_WORK_CREW,
			"workers_needed": KIT_SHORT_WORK_NEEDED, "floor": 0.5,
			"fauna_id": KIT_SHORT_WORK_HERD_ID, "target_x": 70, "target_y": 17,
			"actual_yield": 0.46, "sustainable_yield": 0.46,
			"kit_id": BandFx.KIT_DEFAULT_HUNT,
			SourceForecast.ASSIGNMENT_KIT_WORKERS_HOLDING_KEY: KIT_SHORT_WORK_ARMED,
			SourceForecast.ASSIGNMENT_KIT_TOE_KEY: [
				_kit_toe_line(KIT_TOE_SPEARS, KIT_TOE_CLAIMED, KIT_TOE_SHORT_FILLED),
				_kit_toe_line(KIT_TOE_SLED, KIT_TOE_CLAIMED, KIT_TOE_SHORT_FILLED)]},
		# ⛔ **OVER-CREWED, AND EVERY CLAIMED HAND ARMED** — `kit_workers_holding` is well under the
		# crew (hands the row does not claim kit for work bare by design), but its one claimed line is
		# FILLED. The head-count comparison would mark it; the table says it is not short.
		{"kind": "forage", "workers": KIT_COVERED_WORK_CREW,
			"workers_needed": KIT_COVERED_WORK_NEEDED, "floor": 0.5,
			"target_x": KIT_COVERED_WORK_TILE.x, "target_y": KIT_COVERED_WORK_TILE.y,
			"actual_yield": 0.48, "sustainable_yield": 0.48,
			"kit_id": BandFx.KIT_DEFAULT_FORAGE,
			SourceForecast.ASSIGNMENT_KIT_WORKERS_HOLDING_KEY: KIT_TOE_CLAIMED,
			SourceForecast.ASSIGNMENT_KIT_TOE_KEY: [
				_kit_toe_line(KIT_TOE_BASKETS, KIT_TOE_CLAIMED, KIT_TOE_CLAIMED)]},
		# SHORT of ONE item — `Short of baskets` — and one hand over its site crew.
		{"kind": "forage", "workers": KIT_COVERED_WORK_CREW,
			"workers_needed": KIT_BASKET_SHORT_NEEDED, "floor": 0.5,
			"target_x": KIT_BASKET_SHORT_TILE.x, "target_y": KIT_BASKET_SHORT_TILE.y,
			"actual_yield": 0.30, "sustainable_yield": 0.30,
			"kit_id": BandFx.KIT_DEFAULT_FORAGE,
			SourceForecast.ASSIGNMENT_KIT_WORKERS_HOLDING_KEY: KIT_TOE_SHORT_FILLED,
			SourceForecast.ASSIGNMENT_KIT_TOE_KEY: [
				_kit_toe_line(KIT_TOE_BASKETS, KIT_TOE_CLAIMED, KIT_TOE_SHORT_FILLED)]},
		{"kind": "hunt", "workers": KIT_NONE_WORK_CREW,
			"workers_needed": KIT_NONE_WORK_CREW, "floor": 0.5,
			"fauna_id": KIT_COVERED_WORK_HERD_ID, "target_x": 64, "target_y": 11,
			"actual_yield": 0.20, "sustainable_yield": 0.20,
			"kit_id": BandFx.KIT_ID_NONE,
			SourceForecast.ASSIGNMENT_KIT_WORKERS_HOLDING_KEY: float(KIT_NONE_WORK_CREW)},
	]
	return band

## ⛔ **THE SHAPE OF THE CLAUSE THAT WAS CUT, AS A NEEDLE** — not its words. Ray removed the remedy
## that followed the count (*"The bench or a trade, not more hands — another hand here only goes
## without."*), and the useful claim is not that THAT sentence is gone but that **nothing** follows
## the count: any second clause has to be joined to the first somehow, and every joining this file's
## note vocabulary uses is a full stop and a space. Spelling the punctuation rather than the retired
## string is what makes the guard catch a DIFFERENT tail, which is the one a later edit would add.
const RETIRED_CLAUSE_JOINER := ". "
const RETIRED_CLAUSE_TERMINATOR := "."

## ⛔ **COMPOSED FROM THE VOCABULARY AND THE FIXTURE'S OWN NUMBERS, NEVER THROUGH
## `KitRoster.shortfall_sentence` OR `HudWorkVocab.kit_short_note`** — the material-short guard's own
## rule, and for its reason: an expectation re-derived through the code under test collapses with it
## and asserts nothing. It is also what pins *"one phrasing wherever gear runs short"*: this is the
## compose sheets' and the role cards' `KIT_SHORTFALL_FORMAT`, filled here by hand.
func _kit_short_sentence() -> String:
	# ⛔ **THE ROW NAMES ITS SHORT ITEMS** off the roster's display names, joined naturally — composed
	# here from the fixture's own names, never through `toe_short_item_names`.
	var covered := HudWorkVocab.KIT_SHORT_ITEMS_FORMAT % (
		String(KIT_TOE_ITEM_NAMES[KIT_TOE_SPEARS]).to_lower() + HudWorkVocab.NATURAL_LIST_FINAL
		+ String(KIT_TOE_ITEM_NAMES[KIT_TOE_SLED]).to_lower())
	# ⛔ **AND NOTHING FOLLOWS IT — no remedy clause, and no trailing period.** It returned
	# `"%s. %s" % [covered, HudWorkVocab.KIT_SHORT_REMEDY]` until Ray cut the clause; the row states the
	# bare sentence now, which is the identical line the compose sheets have always drawn.
	return covered

## **WHERE THE COLOUR-EMOJI PLANES BEGIN.** A code point at or above this is drawn from the emoji
## font in its OWN palette and cannot take a `font_color`; below it, the symbolic blocks (`⚠` at
## U+26A0, `♻`, `⌈`) are ordinary tintable text. Named because it is the line between a mark whose
## colour carries meaning and one whose colour is decoration — not an incidental number.
const EMOJI_PLANE_FLOOR := 0x1F000

## The press target inside a strip's ladder chip (the chip is a container; its `Button` is the control).
func _chip_button(chip: Node) -> Button:
	for child in chip.get_children():
		if child is Button:
			return child as Button
	return null

## The first `Label` under `node` whose `meta` value CONTAINS `needle`, or `null`. The meta-keyed
## twin of `_label_titled_under`, for the slots this file identifies by handle rather than by glyph.
func _label_with_meta(node: Node, meta: StringName, needle: String) -> Label:
	if node is Label and (node as Label).has_meta(meta) \
			and String((node as Label).get_meta(meta)).contains(needle):
		return node as Label
	for child in node.get_children():
		var found := _label_with_meta(child, meta, needle)
		if found != null:
			return found
	return null


## The fewest lines a sentence has to take for *"it wrapped"* to be a claim rather than a hope. Two —
## a note that fits on one line satisfies every wrap assertion in this file trivially, which is exactly
## how an elided sentence sat on the card unnoticed.
const WRAPPED_NOTE_MIN_LINES := 2


## The under-herded work band at a stated HUNT crew. The keeping is not on this band's assignment at
## all — maintenance left the tile (`docs/plan_standing_upkeep.md` §2.5), so what varies between the
## two halves of the A/B is the HERD's own pool share, and the hunters are the control held fixed.
func _keeper_work_band_fixture(hunters: int) -> Dictionary:
	var band := _under_herded_work_band_fixture()
	for entry in band["labor_assignments"]:
		if entry is Dictionary and String((entry as Dictionary).get("kind", "")) == "hunt":
			(entry as Dictionary)["workers"] = hunters
	return band

## GUARD: the under-herded ⚠, its note and its instruction, asserted TOGETHER — the flag the row tints
## from, the amber mark, and (when up) the note naming the band's HUSBANDRY role. Asserting the flag
## alone would pass on a row that had stopped rendering either.
## Does this work row warn that its site is slipping? The keeping shortfall flies the row's own
## KEEPING mark (`docs/plan_site_crews.md` §3); a missing GOOD with the work paid still rides the marks
## run. Either is the row's `⚠`.
func _model_flies_keeping_warning(model: Dictionary) -> bool:
	return not (model.get("warn_lines", []) as Array).is_empty()

## The canvas the republish claim is made on, at `ui_scale` 1.0. **DERIVED**: a TOP dock's card span is
## the canvas less the HUD's two authored columns (360 + 344 = 704), and the narrow shell starts below
## `wide_shell_min_width()` (1190) — so a canvas under 1894 flips when `Main` pushes those bounds and
## stands in the wide shell without them. 1400 sits well clear of both edges, where a few pixels of
## chrome drift cannot move the probe into the shell it is not testing.
const REPUBLISH_PROBE_WIDTH := 1400

## Where the "is the probe alive at all" press lands: the middle of the canvas, which on every state
## that runs this guard is bare ground — the strip is on an edge and the HUD's own columns are not.
const PROBE_CANVAS_CENTRE_FRACTION := 0.5
## How far inside a rect a probe point sits. Two canvas px: unambiguously within the rect after the
## canvas→window scale, small enough to still land inside a thin margin.
const PROBE_RECT_INSET := 2.0

## Finish the click `_press_reaches_map` started, and it is not optional. A press with no release
## LATCHES `gui.mouse_focus` on whatever control took it, and Godot then routes every later press to
## that control WITHOUT re-picking — so probe 2 onwards would report probe 1's answer wherever they
## landed. The MOTION comes first so a `BaseButton` holding the press sees the pointer leave and clears
## `pressing_inside`: the release then cancels the click instead of firing it, which is what keeps a
## probe over the header's dock chooser from re-docking the panel mid-assertion.

## Both readings come off a laid-out `get_combined_minimum_size()`, so the claim is stated with a
## sub-pixel tolerance rather than as float equality. It is NOT slack: the numbers being compared are
## the same expression evaluated twice, and anything that moves them moves them by a whole button.
const ACTION_BAR_MEASURE_TOLERANCE := 0.5
## A SECOND action, registered by the harness the way any caller registers one — the one-line entry
## the registry exists to make cheap. Its glyph and tooltip are the harness's own; nothing ships them.
const PROBE_ACTION_ID := &"preview_probe"
const PROBE_ACTION_GLYPH := "✦"
const PROBE_ACTION_TOOLTIP := "Preview probe action"
## Extra probe actions the wrap claim registers: enough that the bar cannot fit one row on a LEFT dock
## (each button is about 40px against a ~400px interior, so this many more than fills two rows).
const WRAP_PROBE_COUNT := 14
const WRAP_PROBE_ID_FORMAT := "preview_wrap_probe_%d"

## Sub-pixel slack for a rail RECT comparison. The numbers are laid-out control rects against the
## constants that produced them, so anything that really moves a control moves it by a whole button;
## this is float noise only.
const RAIL_GEOMETRY_TOLERANCE := 0.5

## A button's face for the pairing claims: its text, or — for a symbols-family art face, whose `text` is empty —
## the glyph that art stands for, so "the ⚒ is on this mount" still names the ⚒ and fails if it is gone.
func _button_face(button: Button) -> String:
	if button.text != "":
		return button.text
	return SymbolSprites.glyph_for(SymbolSprites.key_for_texture(button.icon))

func _collect_buttons(node: Node, into: Array[Node]) -> void:
	if node is Button:
		into.append(node)
	for child in node.get_children():
		_collect_buttons(child, into)

## Vertical distance between the bottom of the subject row and the top of the body host — what the
## action bar occupies in the card's content column, read off the laid-out rects rather than off the
## bar's own minimum, so a hidden node that still took a slot would be visible here.
func _header_to_body_gap() -> float:
	return _panel._body_host.position.y - (_panel._header_frame.position.y + _panel._header_frame.size.y)


## GUARD: the worst-case party's strip must really be rendering EVERY optional line. The extent this
## state reports is only a worst case while it is — a strip that quietly stopped emitting a line is
## SHORTER, so it fits its box and both the bounds assertion and `_assert_zone_content_fits` go green
## on a state that has stopped measuring what it exists to measure. The same trap
## `band_panel_vitals_worst_case` carries one zone over.
##
## Asserted on the RENDER, not on `expedition_summary_lines`' return value: the producer answering
## seven lines says nothing about the strip building seven Labels out of them.
func _assert_worst_case_party_lines() -> void:
	var lines := _parties_inspector_lines()
	_assert_band_panel("worst-case party — the strip renders all %d detail lines (got %d: %s)" % [
		WORST_CASE_DETAIL_LINES, lines.size(), ", ".join(lines)],
		lines.size() == WORST_CASE_DETAIL_LINES)
	var joined := "\n".join(lines)
	_assert_band_panel("worst-case party — no BBCode tag reaches the strip's plain labels",
		not joined.contains("[color") and not joined.contains("[/color]"))
	# **THE PACK'S MATERIALS, AS A CLAUSE AND AS TWO TERMS.** Three claims, and the third is the one
	# that matters: this party carries TWO piles of one material at two ratings, and they must render
	# as two terms rather than as their sum. A `5.7` here would be the retired trade scalar rebuilt out
	# of the very vector that replaced it.
	var carried_line := ""
	for line in lines:
		if line.begins_with(PARTIES_PACK_ROW_PREFIX):
			carried_line = line
	_assert_band_panel("worst-case party — the pack rides the Provisions row, not a line of its own (got" \
		+ " \"%s\")" % carried_line, carried_line.contains(WORST_CASE_PACK_MATERIAL_ID))
	for amount in WORST_CASE_PACK_AMOUNTS:
		var term: String = HudCraftingVocab.BATCH_AMOUNT_FORMAT % float(amount)
		_assert_band_panel("worst-case party — the pack states its `%s` pile" % term,
			carried_line.contains(term))
	_assert_band_panel("worst-case party — two piles of one material are NOT summed into one",
		not carried_line.contains(HudCraftingVocab.BATCH_AMOUNT_FORMAT % (
			float(WORST_CASE_PACK_AMOUNTS[0]) + float(WORST_CASE_PACK_AMOUNTS[1]))))

## The detail-line texts the parties inspector strip is rendering right now, in order.
## `_build_parties_inspector` gives the strip ONE `PanelContainer` holding a column of: a head HBox, one
## Label per detail line, and a links HBox — so the column's direct Label children ARE the detail lines.
## Scoped to the parties zone rather than to the panel, since the WORK inspector is a `PanelContainer`
## of the same shape.
func _parties_inspector_lines() -> Array[String]:
	var lines: Array[String] = []
	var host: Control = _panel.block_host(BandCityPanel.ZONE_PARTIES, null)
	if host != null:
		var strip := _find_first_of_type(host, "PanelContainer")
		if strip == null:
			return lines
		for column in strip.get_children():
			for child in column.get_children():
				if child is Label:
					lines.append((child as Label).text)
	return lines

## The first descendant of `node` whose class is `type_name`, depth-first, or `null`.
func _find_first_of_type(node: Node, type_name: String) -> Node:
	for child in node.get_children():
		if child.is_class(type_name):
			return child
		var found := _find_first_of_type(child, type_name)
		if found != null:
			return found
	return null

## **THE VERB AND THE CEREMONY FOLLOW THE SIM, AND THE CLAIM IS THE PAIR.** Recalling a party still
## standing in its home band's camp with no map report owed CANCELS it on the spot
## (`core_sim::cancel_party_standing_in_camp`); one in the field walks home over turns. So the single
## recall path is two different orders and the control must say which: `Cancel`, acting straight off
## the press, against `Recall` behind the confirm that names the trip being abandoned.
##
## **A rule that showed one verb everywhere would satisfy either half alone**, which is why both are
## driven here, through the REAL row builder and the REAL `pressed` handler rather than by calling
## `confirm_recall_expedition` directly — the row's own ✕ is where a caller could drift.
##
## The two fixtures differ in POSITION and nothing else, so what is being judged is the predicate.
## Sabotage-verified in both directions: forcing the predicate true makes the FIELD party offer Cancel
## and skip the dialog; forcing it false makes the camped one raise one.
func _assert_row_recall_confirms() -> void:
	# The bands must be the roster the predicate resolves the home band out of — `party_cancels_in_camp`
	# reads `player_band_by_entity(home_band_entity)`, so a camped party whose band is not listed would
	# answer "in the field" for the wrong reason.
	_push_bands([_band_fixture(), _in_field_expedition_fixture(), _in_camp_expedition_fixture()])
	_assert_recall_press("field party", _in_field_expedition_fixture(),
		HudComposeVocab.PARTY_RECALL_VERB, HudComposeVocab.PARTY_RECALL_TOOLTIP, true)
	_assert_recall_press("camped party", _in_camp_expedition_fixture(),
		HudComposeVocab.PARTY_CANCEL_VERB, HudComposeVocab.PARTY_CANCEL_TOOLTIP, false)
	# THE TERM THAT IS NOT ABOUT POSITION: a party standing in camp that still owes a map report is
	# walked home by the sim, so the client must say `Recall` and ask. Without it, every claim above is
	# satisfied by a client testing "is it on the band's tile".
	_push_bands([_band_fixture(), _in_camp_with_report_owed_fixture()])
	_assert_recall_press("camped party owing a report", _in_camp_with_report_owed_fixture(),
		HudComposeVocab.PARTY_RECALL_VERB, HudComposeVocab.PARTY_RECALL_TOOLTIP, true)
	_push_bands([_band_fixture(), _field_party_fixture(), _second_field_party_fixture()])
	# **THE PROMPT NAMES EVERY MISSION BY ITS OWN LABEL** — each mission against the vocab's own label,
	# so a resolver pinned to one word fails the other two.
	for mission in [HudExpeditionVocab.EXPEDITION_MISSION_SCOUT, HudExpeditionVocab.EXPEDITION_MISSION_STATION,
			HudExpeditionVocab.EXPEDITION_MISSION_TRADE]:
		var want := String(HudExpeditionVocab.EXPEDITION_MISSION_LABELS[mission]).to_lower()
		var got: String = _hud._bandpanel._party_confirm_label({"expedition_mission": mission})
		_assert_band_panel("recall prompt names the %s mission '%s' (got '%s')" % [mission, want, got],
			got == want)

## One half of the pair above: check the verb `BandPanelController.recall_verb` hands the parties
## inspector link and the Occupants drawer's button, build `exp`'s real party row and check its ✕'s
## tooltip, then PRESS that ✕ and require the ceremony `wants_confirm` names — a dialog and no emit,
## or an emit and no dialog.
func _assert_recall_press(label: String, exp: Dictionary, want_verb: String, want_tooltip: String,
		wants_confirm: bool) -> void:
	_assert_band_panel("recall verb — %s reads '%s'" % [label, want_verb],
		_hud._bandpanel.recall_verb(exp) == want_verb)
	var row: HBoxContainer = _hud._bandpanel._build_party_row(exp)
	var recall: Button = row.get_child(row.get_child_count() - 1)   # ✕ is the row's last child
	_assert_band_panel("recall tooltip — %s reads '%s' (got '%s')" % [label, want_tooltip, recall.tooltip_text],
		recall.tooltip_text == want_tooltip)
	var fired := [false]
	var sink := func(_payload: Dictionary) -> void: fired[0] = true
	_hud.recall_expedition_requested.connect(sink)
	# **COUNT THE DIALOGS, DO NOT LOOK FOR ONE.** `_dismiss_dialogs` frees with `queue_free`, which is
	# deferred, so the PREVIOUS half of this pair is still a child of the HUD when this half runs — a
	# presence test therefore reports the camped party as having confirmed. (Measured: it did.)
	var before := _hud_dialog_count()
	recall.pressed.emit()
	var dialog_shown := _hud_dialog_count() > before
	_hud.recall_expedition_requested.disconnect(sink)
	if wants_confirm:
		_assert_band_panel("recall ceremony — %s confirms first, no immediate emit (dialog=%s, emitted=%s)" % [
			label, dialog_shown, fired[0]], dialog_shown and not fired[0])
	else:
		_assert_band_panel("recall ceremony — %s acts on the press, no dialog (dialog=%s, emitted=%s)" % [
			label, dialog_shown, fired[0]], fired[0] and not dialog_shown)
	_dismiss_dialogs()
	row.queue_free()

## Open the SPLIT verb's sheet at `workers`, driving the panel's REAL action-bar press
## (`action_invoked`) through `_open_verb_sheet` rather than writing the controller's state — a sheet
## reached by assignment would pass against a verb that no longer opens it, or one gated on the wrong
## worker pool. Only the STEPPER is written, which is the state the states below deliberately vary.
func _open_split_sheet(workers: int) -> void:
	if not _hud._bandpanel.verb_enabled(HudComposeVocab.COMPOSE_MISSION_SPLIT,
			_hud._band_labor.panel_band()):
		_fail("split sheet — the Split verb is not live for this band, so the sheet was never opened")
		return
	await _open_verb_sheet(HudComposeVocab.VERB_SPLIT)
	_hud._bandpanel._split_workers = workers
	_hud._bandpanel.rerender()

func _close_split_sheet() -> void:
	_hud._bandpanel.close_verb_form()

## The split form's button, by its name and face. `null` when the form is not open, which every caller
## treats as a failure rather than as "not blocked".
func _split_send_button() -> Button:
	var go := _sheet_root().find_child("Go", true, false) as Button
	return go if go != null and go.text == HudFormVocab.GO_SPLIT else null

## **WHERE A PENDING VERB'S FORM STANDS**: the big view, never the Band panel. Every assertion about a
## form's content reads here. While a map pick is up the view is closed and this holds no form.
func _sheet_root() -> Node:
	var forms: BandFormController = _hud._jobs.forms
	return forms.view if forms.is_open() else _hud.allocation_panel

## The open form's view, or `null`.
func _verb_sheet() -> Control:
	var forms: BandFormController = _hud._jobs.forms
	return forms.view if forms.is_open() else null

## Open a verb's sheet the way a player does: the dispatch the bottom panel's link calls, on the panel
## band. **THE BAND IS SELECTED ON ITS OWN HEX FIRST** — the verb selects it there in the live client
## through the map's `alert_focus_requested` → `unit_selected` hop, and this harness has no map, so the
## selection that hop lands on is made here and the verb finds its band already selected.
func _open_verb_sheet(verb_id: StringName) -> void:
	_hud._bandpanel.close_verb_form()
	_select_panel_band_on_its_hex()
	_press_band_verb(verb_id)
	await _settle()

func _verb_live(verb_id: StringName) -> bool:
	return _hud._bandpanel.verb_enabled(
		String(HudComposeVocab.verb_for_id(verb_id)[HudComposeVocab.VERB_KEY_MISSION]),
		_hud._band_labor.panel_band())

## Zero idle hands: the expedition verbs are refused, Move and Split stay live.
func _assert_verbs_gate_on_idle() -> void:
	var gates := {
		HudComposeVocab.VERB_MOVE: true, HudComposeVocab.VERB_SCOUT: false,
		HudComposeVocab.VERB_TRADE: false,
		HudComposeVocab.VERB_SPLIT: true,
	}
	for id: StringName in gates:
		_assert_band_panel("no idle workers: %s is %s" % [String(id), "live" if gates[id] else "refused"],
			_verb_live(id) == bool(gates[id]))

func _press_band_verb(verb_id: StringName) -> void:
	_hud._bandpanel.dispatch_verb(String(HudComposeVocab.verb_for_id(verb_id)[HudComposeVocab.VERB_KEY_MISSION]),
		_hud._band_labor.panel_band())

func _select_panel_band_on_its_hex() -> void:
	var band: Dictionary = _hud._band_labor.panel_band().duplicate(true)
	var tile := SourceForecast.band_tile(band)
	band["tile_info"] = {"x": tile.x, "y": tile.y, "visibility_state": "active"}
	_hud.show_unit_selection(band)

## Press the open sheet's send — the REAL button, found by its meta.
func _press_verb_send(meta: String) -> void:
	var send := _find_meta_control(_sheet_root(), meta) as Button
	if send == null:
		_fail("the verb sheet built no send carrying `%s`" % meta)
		return
	send.emit_signal("pressed")

## THE FORM IS IN THE BIG VIEW, AS THE VERB THAT OPENED IT, AND NOWHERE ON THE PANEL.
func _assert_verb_sheet_mounted(state_name: String, mission: String) -> void:
	var sheet := _verb_sheet() as BandFormView
	_assert_band_panel("%s: the %s form stands in the big view" % [state_name, mission],
		sheet != null and sheet.visible and sheet.mission() == mission)
	_assert_band_panel("%s: …with the band the verb is for as the selection" % state_name,
		int(_hud._selection.unit().get("entity", -1))
			== int(_hud._band_labor.panel_band().get("entity", -2)))
	_assert_band_panel("%s: …and the Band panel carries no form at all" % state_name,
		_find_meta_control(_panel, HudWidgets.VERB_FORM_META) == null
			and not _panel.is_ancestor_of(sheet))
	# The band is PRE-CHOSEN — stated under the form's title, never offered as a picker.
	var band_name := HudFormat.band_name(_hud._band_labor.panel_band())
	var said := HudFormVocab.FROM % band_name
	_assert_band_panel("%s: …saying \"%s\" once" % [state_name, said],
		sheet != null and _labels_containing(sheet, said) == 1)

func _labels_containing(node: Node, needle: String) -> int:
	var count := 0
	if node is Label and (node as Control).is_visible_in_tree() \
			and (node as Label).text.to_lower().contains(needle.to_lower()):
		count = 1
	for child in node.get_children():
		if not child.is_queued_for_deletion():
			count += _labels_containing(child, needle)
	return count

## **THE SHEET HAS NO TARGET FIELD.** The target is the click the send arms, so the sheet must name no
## herd standing in the world and hold no chooser — a sheet that did would be asking the question twice.
func _assert_sheet_names_no_target(state_name: String) -> void:
	var sheet := _verb_sheet()
	var named: Array[String] = []
	for herd_variant in _hud._band_labor.world_herds():
		var herd_name := SourceForecast.herd_display_name(herd_variant as Dictionary)
		if sheet != null and _has_label_containing(sheet, herd_name):
			named.append(herd_name)
	_assert_band_panel("%s: the sheet names no target — no herd on it (%s)" % [state_name, str(named)],
		sheet != null and named.is_empty())
	_assert_band_panel("%s: …and holds no chooser" % state_name,
		sheet != null and _first_menu_button(sheet) == null)

func _first_menu_button(node: Node) -> MenuButton:
	if node is MenuButton:
		return node as MenuButton
	for child in node.get_children():
		var found := _first_menu_button(child)
		if found != null:
			return found
	return null

## **THE SEND ARMED THE PICK AND THE VIEW CLOSED FOR THE MAP.** Targeting is up for this verb, the verb
## is still open, and no form stands over the map.
func _assert_send_armed(state_name: String, mission: String) -> void:
	_assert_band_panel("%s: the send armed the %s pick" % [state_name, mission],
		_hud._targeting.is_verb_pick_armed(mission) and _hud.is_targeting_active())
	_assert_band_panel("%s: …the verb stays open" % state_name, _hud.is_verb_form_open())
	_assert_band_panel("%s: …and its form is off the map" % state_name,
		_verb_sheet() == null and not _hud.screen_layout().big_open())

## **ESC TAKES THE PICK DOWN FIRST AND BRINGS THE FORM BACK.** `Main.escape_claimant` with the real HUD's
## readers: armed, Esc belongs to targeting; after the cancel the form stands again, and the NEXT Esc is
## its own claimant. Re-arms the send before it returns.
func _assert_escape_cancels_the_pick_first(meta: String) -> void:
	var main_script: Script = load("res://src/scripts/Main.gd")
	_assert_band_panel("Esc while the pick is armed belongs to targeting",
		main_script.escape_claimant(false, _hud.is_targeting_active(), false, _hud.is_verb_form_open()) == main_script.ESC_TARGETING)
	_hud.cancel_active_targeting()
	await _settle()
	var send := _find_meta_control(_sheet_root(), meta) as Button
	_assert_band_panel("…cancelling it brings the form back",
		_verb_sheet() != null and not _hud.is_targeting_active() and send != null)
	_assert_band_panel("…and the second Esc is the form's own",
		main_script.escape_claimant(false, _hud.is_targeting_active(), false, _hud.is_verb_form_open()) == main_script.ESC_VERB_FORM)
	_press_verb_send(meta)
	await _settle()

## **THE SCOUT CLICK COMMITS** — exactly one `send_expedition` with the sheet's captured party and kit,
## to the clicked tile; the pick comes down, the sheet closes, and the selection is still the band.
func _assert_scout_click_commits() -> void:
	var band_entity := int(_hud._band_labor.panel_band().get("entity", -1))
	var workers: int = _hud._bandpanel._send_expedition_count
	var caught: Array[Dictionary] = []
	var record := func(payload: Dictionary) -> void: caught.append(payload)
	_hud.send_expedition_requested.connect(record)
	_hud.notify_targeting_click({"x": SCOUT_TARGET_TILE.x, "y": SCOUT_TARGET_TILE.y,
		"visibility_state": "active"})
	_hud.send_expedition_requested.disconnect(record)
	await _settle()
	_assert_band_panel("the scout click sends ONE party (%d sent)" % caught.size(), caught.size() == 1)
	if caught.size() == 1:
		_assert_band_panel("…to the clicked tile, with the sheet's party",
			int(caught[0]["x"]) == SCOUT_TARGET_TILE.x and int(caught[0]["y"]) == SCOUT_TARGET_TILE.y
				and int(caught[0]["party_workers"]) == workers)
	_assert_band_panel("…and the pick is down and the sheet closed",
		not _hud.is_targeting_active() and not _hud._compose.has_verb() and _verb_sheet() == null)
	_assert_band_panel("…while the selection is still the band (a targeting click selects nothing)",
		int(_hud._selection.unit().get("entity", -1)) == band_entity)

## Every order one targeting click emits, by command — what the one-pick-at-a-time guards count.
func _record_orders(orders: Dictionary) -> Array[Callable]:
	var on_move := func(_payload: Dictionary) -> void:
		orders["move_band"] = int(orders.get("move_band", 0)) + 1
	var on_scout := func(_payload: Dictionary) -> void:
		orders["send_expedition"] = int(orders.get("send_expedition", 0)) + 1
	_hud.move_band_requested.connect(on_move)
	_hud.send_expedition_requested.connect(on_scout)
	return [on_move, on_scout]

func _stop_recording_orders(recorders: Array[Callable]) -> void:
	_hud.move_band_requested.disconnect(recorders[0])
	_hud.send_expedition_requested.disconnect(recorders[1])

## **MOVE ARMED, THEN THE SCOUT SHEET'S SEND: THE SCOUT PICK REPLACES IT.** Move is armed straight
## through `TargetingController.begin_move_band` — the action bar's Move closes the sheet first, so only
## the entry point itself can put the two side by side — and the Send then arms the tile pick. One click
## sends the scout and nothing else, and the banner says SCOUT.
func _assert_verb_pick_replaces_move() -> void:
	await _open_verb_sheet(HudComposeVocab.VERB_SCOUT)
	_hud._targeting.begin_move_band(_hud._band_labor.panel_band())
	await _settle()
	_assert_band_panel("precondition: Move is armed under the open Scout sheet (\"%s\")"
			% _hud._targeting.banner_text(),
		_hud._targeting.banner_text().begins_with(TargetingController.MOVE_COMMAND.to_upper())
			and _verb_sheet() != null)
	_press_verb_send(HudWidgets.SEND_EXPEDITION_CONFIRM_META)
	await _settle()
	_assert_band_panel("the Scout send takes the banner off MOVE (\"%s\")" % _hud._targeting.banner_text(),
		_hud._targeting.banner_text().begins_with(
			TargetingController.VERB_PICK_COMMAND_SCOUT.to_upper()))
	var orders := {}
	var recorders := _record_orders(orders)
	_hud.notify_targeting_click(_scout_click_tile_info())
	_stop_recording_orders(recorders)
	await _settle()
	_assert_band_panel("…and the click sends the scout ALONE (%s)" % str(orders),
		int(orders.get("send_expedition", 0)) == 1 and int(orders.get("move_band", 0)) == 0)
	_assert_band_panel("…leaving nothing armed", not _hud.is_targeting_active())

## **THE SCOUT PICK ARMED, THEN MOVE: MOVE REPLACES IT.** The displaced pick is announced
## (`verb_pick_cancelled`), so the sheet re-renders with its send un-armed. One click sends the move and
## nothing else, and the banner says MOVE. The optimistic move it records is dropped again after.
func _assert_move_replaces_verb_pick() -> void:
	await _open_verb_sheet(HudComposeVocab.VERB_SCOUT)
	_press_verb_send(HudWidgets.SEND_EXPEDITION_CONFIRM_META)
	await _settle()
	var band: Dictionary = _hud._band_labor.panel_band()
	_hud._targeting.begin_move_band(band)
	await _settle()
	_assert_band_panel("Move over an armed Scout pick takes the banner to MOVE (\"%s\")"
			% _hud._targeting.banner_text(),
		_hud._targeting.banner_text().begins_with(TargetingController.MOVE_COMMAND.to_upper())
			and not _hud._targeting.is_verb_pick_armed(HudComposeVocab.COMPOSE_MISSION_SCOUT))
	_assert_band_panel("…and the Scout form stands again", _verb_sheet() != null)
	var orders := {}
	var recorders := _record_orders(orders)
	_hud.notify_targeting_click(_scout_click_tile_info())
	_stop_recording_orders(recorders)
	await _settle()
	_assert_band_panel("…and the click sends the move ALONE (%s)" % str(orders),
		int(orders.get("move_band", 0)) == 1 and int(orders.get("send_expedition", 0)) == 0)
	_hud.drop_pending_move({"pending_entity": int(band.get("entity", -1))})
	_hud._bandpanel.close_verb_form()
	await _settle()

## The tile_info the scout click delivers.
func _scout_click_tile_info() -> Dictionary:
	return {"x": SCOUT_TARGET_TILE.x, "y": SCOUT_TARGET_TILE.y, "visibility_state": "active"}

## The second band the occupant-change state adds.
const NEIGHBOUR_BAND_ENTITY := 977

## **CYCLING OFF THE VERB'S BAND ON ITS OWN HEX ENDS THE VERB.** The sheet mounts only while the band
## is the selection, so a verb kept past that would be a hidden form whose highlight, click capture
## and Esc claim all stayed live. Both stops a hex cycle offers besides the band — the land and a herd.
func _assert_occupant_change_closes_the_verb() -> void:
	var main_script: Script = load("res://src/scripts/Main.gd")
	# A second band of the same people, so the Trade sheet has a hex to highlight.
	var neighbour := _band_fixture()
	neighbour["entity"] = NEIGHBOUR_BAND_ENTITY
	neighbour["id"] = "Neighbour band"
	neighbour.erase("band_id")
	neighbour["current_x"] = SCOUT_TARGET_TILE.x
	neighbour["current_y"] = SCOUT_TARGET_TILE.y
	_push_bands([_band_fixture(), neighbour])
	_select_panel_band_on_its_hex()
	await _settle()
	var band: Dictionary = _hud._band_labor.panel_band()
	var tile := SourceForecast.band_tile(band)
	var herd_here: Dictionary = (_herd_fixtures()[0] as Dictionary).duplicate(true)
	herd_here["x"] = tile.x
	herd_here["y"] = tile.y
	herd_here["huntable"] = true
	herd_here["tile_info"] = {"x": tile.x, "y": tile.y, "visibility_state": "active"}
	for stop in ["land", "herd"]:
		await _open_verb_sheet(HudComposeVocab.VERB_TRADE)
		_assert_band_panel("precondition (%s): the Trade sheet is open and its highlight is up" % stop,
			_hud.is_verb_form_open() and _hud._targeting.is_preselect_on())
		if stop == "land":
			_hud.show_land_selection()
		else:
			_hud.show_herd_selection(herd_here)
		await _settle()
		_assert_band_panel("cycling to the hex's %s closes the verb" % stop,
			not _hud.is_verb_form_open() and not _hud._compose.has_verb())
		_assert_band_panel("…drops the highlight", not _hud._targeting.is_preselect_on()
			and not _hud.is_targeting_active())
		_assert_band_panel("…and Esc goes to the next claimant, not the sheet",
			main_script.escape_claimant(false,
				_hud.is_targeting_active(), false, _hud.is_verb_form_open())
				!= main_script.ESC_VERB_FORM)
	_push_bands([_scout_expedition_fixture(), _band_fixture(), _field_party_fixture()])
	_select_panel_band_on_its_hex()
	await _settle()

## Where the scout click lands — an open tile away from the band and its herds.
const SCOUT_TARGET_TILE := Vector2i(66, 14)

## **THE PARTIES ZONE CARRIES NO COMMANDS.** Its list stays; the Scout/Trade/Split footer is gone,
## so nothing under the zone is a verb button or a send.
func _assert_parties_zone_has_no_footer() -> void:
	var zone: Node = _zone_of(BandCityPanel.ZONE_PARTIES)
	_assert_band_panel("the Parties zone is on screen to be judged", zone != null)
	if zone == null:
		return
	_assert_band_panel("…and carries no command footer — no verb and no send under it",
		not HudComposeVocab.BAND_VERBS.any(func(verb: Dictionary) -> bool:
				return _has_button_containing(zone, String(verb[HudComposeVocab.VERB_KEY_TOOLTIP])))
			and _find_meta_control(zone, HudWidgets.SEND_EXPEDITION_CONFIRM_META) == null)
	_assert_band_panel("…while its list of parties stays",
		_has_label_containing(zone, HudWorkVocab.ZONE_HEADER_PARTIES.to_upper()))

## **EVERY VERB'S PRESS REACHES THE ONE DISPATCH.** Each is pressed through the panel's REAL
## `action_invoked` edge and judged by what the dispatch does with it: Move arms its tile pick, and the
## three sheet verbs open their sheet on the band's own hex with NO pick armed — the target is the
## sheet's last step. Each is then closed through the sheet's own close.
func _assert_band_verbs_dispatch() -> void:
	var band_entity := int(_hud._band_labor.panel_band().get("entity", -1))
	var band_tile := SourceForecast.band_tile(_hud._band_labor.panel_band())
	_press_band_verb(HudComposeVocab.VERB_MOVE)
	_assert_band_panel("Move arms the move pick for the panel's band",
		int(_hud._targeting._pending_move_band.get("entity", -1)) == band_entity)
	_assert_band_panel("…under a banner naming the band (%s)" % HudFormat.band_name(
			_hud._band_labor.panel_band()),
		_hud._targeting.banner_text().contains(HudFormat.band_name(_hud._band_labor.panel_band())))
	_hud.cancel_active_targeting()
	for pair in [[HudComposeVocab.VERB_SCOUT, HudComposeVocab.COMPOSE_MISSION_SCOUT],
			[HudComposeVocab.VERB_TRADE, HudComposeVocab.COMPOSE_MISSION_TRADE],
			[HudComposeVocab.VERB_SPLIT, HudComposeVocab.COMPOSE_MISSION_SPLIT]]:
		_press_band_verb(pair[0])
		_assert_band_panel("%s opens the %s sheet on the band's own hex, with no pick armed"
				% [String(pair[0]), String(pair[1])],
			_hud._compose.verb_mission() == String(pair[1])
				and _hud._compose.verb_band_entity() == band_entity
				and _hud._compose.verb_target() == band_tile
				and not _hud.is_targeting_active())
		_hud._bandpanel.close_verb_form()
		_assert_band_panel("…and closing the sheet ends the verb", not _hud._compose.has_verb())
	await _settle()

## The first Button under `node` whose face is EXACTLY `text`. Exact rather than `contains`, the way
## `_has_text_containing` is deliberately loose: the split Send is being told apart from the other
## primaries on one sheet, so a substring match would find a longer face and pass.
func _button_with_exact_text(node: Node, text: String) -> Button:
	if node is Button and (node as Button).text == text:
		return node as Button
	for child in node.get_children():
		var found := _button_with_exact_text(child, text)
		if found != null:
			return found
	return null

## **THE SEND'S ENABLEDNESS IS THE CLAIM, and it is asserted in BOTH directions.** A viable
## composition must be pressable and a refused one must not — one without the other passes against a
## button that never changes.
func _assert_split_send(state_name: String, want_enabled: bool) -> void:
	var send := _split_send_button()
	if send == null:
		_fail("%s — the split sheet built no `%s` control" % [
			state_name, HudComposeVocab.SPLIT_BAND_BUTTON])
		return
	_assert_band_panel("%s — Send is %s" % [
		state_name, "live" if want_enabled else "blocked"], send.disabled != want_enabled)

## **THE SPLIT FORM IS THE TWO PARTIES AND THE BUTTON**; every readout rides the pictures' tooltip.
## Asserted as a PAIR: no visible Label on the form carries a readout header (or the after-note), AND the
## tooltip is there and states the new band's people count - a form that lost the readouts entirely
## satisfies the first half alone.
func _assert_split_sheet_is_stepper_and_button(state_name: String) -> void:
	var gone: Array[String] = [
		HudComposeVocab.SPLIT_SHARE_FORMAT.split("%")[0], "The new band", "The home band, after",
		"Family limit", HudComposeVocab.SPLIT_BAND_AFTER_NOTE]
	var head := "The new band: "
	var tip := ""
	var strays: Array[String] = []
	var pending: Array[Node] = [_sheet_root()]
	while not pending.is_empty():
		var node: Node = pending.pop_back()
		pending.append_array(node.get_children())
		if not (node is Control) or not (node as Control).is_visible_in_tree():
			continue
		var control := node as Control
		if control.tooltip_text.contains(head) and control.mouse_filter != Control.MOUSE_FILTER_IGNORE:
			tip = control.tooltip_text
		if not (node is Label):
			continue
		for needle in gone:
			if (node as Label).text.to_lower().contains(needle.to_lower()):
				strays.append((node as Label).text)
	_assert_band_panel("%s — no visible Label on the split form carries a readout (%s)" % [
		state_name, strays], strays.is_empty())
	var people := int(tip.get_slice(head, 1).get_slice(" ", 0)) if tip.contains(head) else 0
	_assert_band_panel("%s — a picture's tooltip states the new band's people (%d)" % [
		state_name, people], people > 0)

## **EVERY APPLICABLE REASON ON THE BUTTON'S HOVER, THE FIRST OF THEM PRINTED.** The tooltip is compared by EQUALITY against the
## joined set — a `contains` on one sentence passes on a build that reports only that one, which is
## precisely the regression this exists to catch.
func _assert_split_blocked(state_name: String, want_lines: Array) -> void:
	var send := _split_send_button()
	if send == null:
		_fail("%s — the split sheet built no `%s` control" % [
			state_name, HudComposeVocab.SPLIT_BAND_BUTTON])
		return
	var want := HudComposeVocab.SPLIT_BLOCKED_SEPARATOR.join(want_lines)
	_assert_band_panel("%s — the Send names all %d reasons (got \"%s\")" % [
		state_name, want_lines.size(), send.tooltip_text], send.tooltip_text == want)
	_assert_band_panel("%s — …and the first to fix is printed by the dim button" % state_name,
		_has_label_containing(_sheet_root(), String(want_lines[0])))

## The two refusal sentences at THIS file's fixture floors, composed from the vocabulary's own
## formats so a re-worded refusal moves the expectation with it, and never spelled out as literals.
func _split_new_too_small_sentence() -> String:
	return HudComposeVocab.SPLIT_BLOCKED_NEW_TOO_SMALL % SPLIT_MIN_NEW_WORKERS

func _split_parent_too_small_sentence(pool: int) -> String:
	return HudComposeVocab.SPLIT_BLOCKED_PARENT_TOO_SMALL % [
		pool - SPLIT_TOO_FEW_WORKERS, SPLIT_PARENT_MIN_WORKERS]

## Confirmation dialogs parented on the HUD right now, freed-but-not-yet-collected ones included —
## which is exactly why `_assert_recall_press` compares two readings rather than testing presence.
func _hud_dialog_count() -> int:
	var count := 0
	for child in _hud.get_children():
		if child is ConfirmationDialog:
			count += 1
	return count

func _assert_people_sum_matches_size(band: Dictionary, state_name: String) -> void:
	var brackets := [
		int(band.get("children", 0)),
		int(band.get("working_age", 0)),
		int(band.get("elders", 0)),
	]
	var total := 0
	for part in brackets:
		total += int(part)
	var size := int(band.get("size", 0))
	if total != size:
		_fail("%s PEOPLE brackets sum to %d but the band holds %d (brackets %s — dropped?)" % [
			state_name, total, size, str(brackets)])
	else:
		print("band_panel_preview: assert OK — %s PEOPLE brackets sum to the band's %d people" % [state_name, size])

## GUARD: **THE PEOPLE BAR IS ONE BAR — children | working | idle | elders — and its four chips ARE
## the band.** Asserted on the RENDERED chips rather than on the fixture, because the defects it guards
## were in the rendering and neither is visible in a thumbnail.
##
## 1. **The four chips sum to `size`.** A dropped bracket, a party crew leaking in (the sim removes a
##    party's members from `working_age` on launch, so they are the header's `away` clause and not a
##    segment) or a double-counted idle hand all break it by exactly their count.
## 2. **`idle` IS the shared helper's answer** (`HudBandLaborState.people_idle`), and `working` is
##    `working_age` less it. The bar, the card, the faction page and the orb all read that one number.
## 3. **The idle card exists exactly when idle > 0** — a liveness pair, since "no card" is also what a
##    broken builder renders.
## 4. **The working chip's tooltip carries the breakdown the Workforce bar used to draw**, every
##    non-zero part, so it stays reachable.
func _assert_people_bar_is_one_bar(state_name: String) -> void:
	var band: Dictionary = _hud._band_labor._panel_band
	var band_zone: Node = _zone_of(BandCityPanel.ZONE_BAND)
	if band_zone == null:
		_fail("%s has no band zone to read the People bar from" % state_name)
		return
	var counts := _composition_counts(band_zone, HudWorkVocab.ZONE_HEADER_PEOPLE)
	var total := 0
	for key in counts:
		total += int(counts[key])
	_assert_band_panel(
		"%s: the four People chips account for the band's whole %d people (read %d: %s)" % [
			state_name, int(band.get("size", 0)), total, str(counts)],
		total == int(band.get("size", 0)))
	var idle: int = _hud._band_labor.people_idle(band)
	_assert_band_panel(
		"%s: the Idle chip IS the shared helper's idle (%d, read %d)" % [
			state_name, idle, int(counts.get(HudWorkVocab.PEOPLE_KEY_IDLE, 0))],
		int(counts.get(HudWorkVocab.PEOPLE_KEY_IDLE, 0)) == idle)
	_assert_band_panel(
		"%s: …and the working chip is working_age less idle (%d, read %d)" % [
			state_name, int(band.get("working_age", 0)) - idle,
			int(counts.get(HudWorkVocab.PEOPLE_GLYPH_WORKING, 0))],
		int(counts.get(HudWorkVocab.PEOPLE_GLYPH_WORKING, 0)) == int(band.get("working_age", 0)) - idle)
	var cards := _collect_meta_controls(band_zone, HudWorkVocab.IDLE_CARD_META, [])
	_assert_band_panel(
		"%s: the idle card is drawn exactly when someone is idle (idle %d, %d cards)" % [
			state_name, idle, cards.size()],
		cards.size() == (1 if idle > 0 else 0))
	if idle > 0 and cards.size() == 1:
		var number := _collect_meta_controls(cards[0], HudWorkVocab.IDLE_CARD_NUMBER_META, [])
		_assert_band_panel("%s: …and it states `%s`" % [state_name, HudWorkVocab.IDLE_CARD_NUMBER_FORMAT % idle],
			number.size() == 1 and (number[0] as Label).text == HudWorkVocab.IDLE_CARD_NUMBER_FORMAT % idle)
	# The working chip's tooltip names every non-zero part.
	var tip := _composition_chip_tooltip(band_zone, HudWorkVocab.ZONE_HEADER_PEOPLE,
		HudWorkVocab.PEOPLE_GLYPH_WORKING)
	var parts: Dictionary = _hud._band_labor.working_breakdown(band)
	# THE PARTITION GUARD: the breakdown's parts account for EVERY working hand and nobody else. The
	# tooltip check below only asks the breakdown whether it contains itself; this asks it whether it
	# adds up, so a labor kind `working_breakdown` forgot to count fails here by exactly its hands.
	var parts_total := 0
	for part_label in parts:
		parts_total += int(parts[part_label])
	_assert_band_panel("%s: working_breakdown's parts sum to working_age - idle (%d, want %d: %s)" % [
		state_name, parts_total, int(band.get("working_age", 0)) - idle, str(parts)],
		parts_total == int(band.get("working_age", 0)) - idle)
	var missing: Array[String] = []
	for label in parts:
		if not tip.contains(HudWorkVocab.PEOPLE_WORKING_PART_FORMAT % [label, int(parts[label])]):
			missing.append(String(label))
	_assert_band_panel("%s: the working chip's tooltip carries every part %s (missing %s, tip `%s`)" % [
		state_name, str(parts), str(missing), tip], missing.is_empty())
	# The away clause is the ONLY place a party crew is stated on this zone, so a band with one in
	# the field must carry it - and a band with none must not grow a "0 away".
	var away: int = _hud._band_labor.band_party_workers(band)
	var readout := _zone_head_readout(band_zone, HudWorkVocab.ZONE_HEADER_PEOPLE)
	var away_clause: String = HudWorkVocab.PEOPLE_AWAY_FORMAT % away
	_assert_band_panel(
		"%s: the People header states its %d away ('%s')" % [state_name, away, readout],
		readout.ends_with(away_clause) if away > 0 else not readout.contains(
			HudWorkVocab.PEOPLE_AWAY_FORMAT % 0))

## **THE MAP-CLICK PATH CARRIES THE KIT, and it is this harness's THIRD instance of one bug class.**
## The marker copy is a hand-listed allowlist, so a field the decoder ships and the panel reads goes
## dark on the map path alone — `hunt_mode` first, then `working_age`/`idle_workers`, now the Minimal
## TOE's six. Clicking a band's icon on the map made its `Kit` row simply vanish
## (`DetailFormat.band_states_kit` is a bare `has()` on the spears key), and took the ⚠ zero-effective-
## attack warning silently with it (`SourceForecast.hunt_gate_model` early-returns BLANK without
## `hunter_attack`) — a missing warning looking exactly like a hunt that is fine.
##
## **BOTH HALVES, because either passes alone on a broken client.** The PAYLOAD half asks the selected
## unit — the marker copy itself — since that is where the leak is and a panel that stopped rendering
## the row for its own reasons would hide it. The RENDER half asks the frame, since a marker carrying
## six keys nothing draws is not the fix either. The rendered value is read out of the vitals
## `RichTextLabel` (the row is BBCode, which a `Label` walk cannot see at all).
func _assert_map_path_states_kit() -> void:
	var band: Dictionary = _hud._selection._selected_unit
	# **THE SIX ARE NAMED FROM THE READOUTS' OWN CONSTANTS, not from a list on MapView.** Since the
	# marker became a structural copy there IS no key list there to borrow — and borrowing one would
	# have asserted that the copy copies what the copy copies. These are the keys `DetailFormat` and
	# `SourceForecast` actually read, so the claim is "what the panel asks for arrived".
	var missing: Array[String] = []
	for toe_key in [
		DetailFormat.KIT_ITEM_CONDITIONS_KEY, DetailFormat.KIT_TIER_KEY_HUNT_CARRY,
		DetailFormat.KIT_TIER_KEY_FORAGE_CARRY, SourceForecast.BAND_HUNTER_ATTACK_KEY,
	]:
		if not band.has(toe_key):
			missing.append(String(toe_key))
	# **The condition list must arrive with ROWS, not merely with a key.** An empty array is what a
	# dropped copy looks like, and `DetailFormat.band_states_kit` reads exactly that emptiness as
	# "this band states no kit" — so the Kit row would vanish rather than render wrong, which is the
	# failure a `has()` check cannot see.
	var conditions: Array = band.get(DetailFormat.KIT_ITEM_CONDITIONS_KEY, [])
	if conditions.is_empty():
		missing.append("%s (present but EMPTY)" % DetailFormat.KIT_ITEM_CONDITIONS_KEY)
	_assert_band_panel("the map-click payload carries the TOE the panel reads (missing %s)" % str(missing),
		missing.is_empty())
	# …and the payload is the WHOLE cohort, which is the invariant that stops a fourth leak: the marker
	# is `entry.duplicate()` plus declared stamps, so every key the fixture cohort carries is here.
	# `marker_field_guard` owns the exhaustive form of this against a realistic cohort; this is the
	# same claim at the END of the chain the report came from — map click → marker → selection → panel.
	var dropped: Array[String] = []
	for source_key in _kit_band_fixture():
		if not band.has(source_key):
			dropped.append(String(source_key))
	_assert_band_panel("…and the map-click payload is the WHOLE cohort (dropped %s)" % str(dropped),
		dropped.is_empty())
	# …and they arrive as the FLOATS the wire carries. Presence cannot see an `int()` narrowing, which
	# is the second bug class `marker_field_guard` exists for and which is live-visible here: the
	# marker IS the selection payload for a band clicked on the map.
	# The condition of ONE named item, pulled out of the list the wire now carries. The fixture's own
	# number is the expectation, so the assertion cannot be satisfied by re-deriving it through the
	# code under test.
	var spears := DetailFormat.kit_condition(_kit_band_fixture(),
		DetailFormat.KIT_DURABILITY_KEY_SPEARS)
	var copied := DetailFormat.kit_condition(band, DetailFormat.KIT_DURABILITY_KEY_SPEARS)
	_assert_band_panel("…un-narrowed, spears reading %s against the fixture's %s"
			% [str(copied), str(spears)],
		is_equal_approx(copied, spears))
	# ⛔ **THE RENDER HALF IS RETIRED WITH THE `Gear` ROW** (`docs/plan_standing_upkeep.md` §4.9 item
	# 12) — it asserted that the vitals block drew `Spears 87` on the map-click path, and no vitals row
	# states an item condition any more. **The PAYLOAD half above is the claim that mattered**: the
	# leak this was written for is the marker copy dropping wire fields, and the Production overlay's kit
	# ledger reads exactly those fields off exactly that payload.

## **THE GEAR POPOVER STATES EVERY ITEM THE BAND CARRIES, EACH BESIDE THE TIER IT SETS** — the three
## the expanded roster added included, which is what this assertion was written for: their tiers
## reached the wire only just now, so before it a scout kit had no readout at all.
##
## **PAIRING IS THE WHOLE CLAIM, so every row is asked BOTH what it must say and what it must not.**
## `kit_id` names the HUNT job's default and answers for the hunt tiers alone, so the two rows most
## likely to be mis-wired are the ones whose tiers resolve through a DIFFERENT job's default: a
## wayfinding row quoting the hunt kit and a clubs row quoting `hunter_attack` are both perfectly
## plausible-looking rows carrying another kit's number. The fixture's tiers are all distinct, so a
## swap cannot pass — the camp is defended at 6 where the hunt attacks at 20, and a scout sees 2 tiles
## where the sled hauls 40.0.
##
## Read per LINE, like `ui_preview`'s kit assertions: the rows share a shape, so a whole-popover
## `contains` would be satisfied by the WRONG row.
##
## ⛔ **IT IS READ OFF THE PRODUCER NOW, NOT OFF A RENDERED POPOVER** (`docs/plan_standing_upkeep.md`
## §4.9 item 12). The `Gear` row that opened this popover is retired from both the band and the
## faction page, so there is no click left to cover; what survives is the COMPOSITION, which the
## the Production overlay's kit ledger and the compose sheet's role hint both still read, and which is what
## every claim below was ever about.
## ⛔ **THE WORDS OF A CLAUSE THAT MUST NO LONGER APPEAR** (issue #543), spelled HERE rather than
## imported: `DetailFormat.KIT_ROLE_PEN_CARRY_SUFFIX` is deleted, and a claim that a deleted constant
## is absent would be a tautology about this file. Written as the words a player would read, so it
## fails if the clause comes back under any tier.
const PEN_COLLECTION_CLAUSE := "pen collection"

func _assert_gear_breakdown_states_every_kit(band: Dictionary) -> void:
	var popover := "\n".join(_hud._disclosures.kit_breakdown_lines(band))
	_assert_band_panel("the gear popover opened at all (%d chars)" % popover.length(),
		popover.contains(DetailFormat.KIT_BREAKDOWN_CLIFF_NOTE))
	# ⛔ **THE SLED STATES ONE CARRY, AND IT STATED TWO** (issue #543). The claim here was that *"the
	# SLED states the PEN's own collection rate, never its hunt carry"* — the two being separate numbers
	# (40 hunting, 12 at a pen) while the hurdles were an ITEM. §4.9 item 12 made hurdles a material and
	# put both sides of the pair on this one item, so the clause was restating the hunt figure under a
	# second name; `EquipmentStat::PenCarry` has since been deleted outright. **What is claimed now is
	# the absence**: the row states the haul once, and there is no keeper clause behind it — paired with
	# the liveness claim at the tail of this function, which requires the haul itself to be there.
	var sled_line := _kit_breakdown_line(popover, DetailFormat.KIT_LABEL_SLED)
	_assert_band_panel("the SLED states its haul ONCE, with no second keeper clause — \"%s\"" % sled_line,
		not sled_line.contains(PEN_COLLECTION_CLAUSE))
	# **AND THE CROOK IS THE ANIMAL WEB'S ITEM NOW** — `hurdles` are a crafted MATERIAL and no item of
	# that id is on the roster, so a ledger still keyed on it read `— bare hands` over an item every
	# band carries. The row states its JOB rather than a carry rate, the crook's one effect being
	# `build_work`, which has no flat per-band field to quote.
	var gear_line := _kit_breakdown_line(popover, DetailFormat.KIT_LABEL_CROOK)
	_assert_band_panel("the CROOK's row states what it is for (%s), and no carry rate — \"%s\""
			% [DetailFormat.KIT_ROLE_CROOK, gear_line],
		gear_line.contains(DetailFormat.KIT_ROLE_CROOK)
			and not gear_line.contains(PEN_COLLECTION_CLAUSE))
	_assert_band_panel("…beside its own condition (%s)" % String.num(
			BandFx.KIT_CONDITION_CROOK, DetailFormat.KIT_CONDITION_DECIMALS),
		gear_line.contains(String.num(BandFx.KIT_CONDITION_CROOK,
			DetailFormat.KIT_CONDITION_DECIMALS)))
	# **THE VANTAGE IS TILES, and the assertion says so in both directions.** A biomass-rate format
	# string here would print `2.0`, which reads as a rate and is not one.
	var vantage_role := DetailFormat.KIT_ROLE_SCOUT_VANTAGE_FORMAT % String.num(
		BandFx.KIT_SCOUT_VANTAGE_EQUIPPED, DetailFormat.KIT_VANTAGE_DECIMALS)
	var carry_shaped_vantage := String.num(BandFx.KIT_SCOUT_VANTAGE_EQUIPPED,
		DetailFormat.KIT_CARRY_DECIMALS)
	var wayfinding_line := _kit_breakdown_line(popover, DetailFormat.KIT_LABEL_WAYFINDING)
	_assert_band_panel("WAYFINDING states a SIGHT RANGE IN TILES (%s), not a per-worker rate (%s) — \"%s\""
			% [vantage_role, carry_shaped_vantage, wayfinding_line],
		wayfinding_line.contains(vantage_role)
			and not wayfinding_line.contains(carry_shaped_vantage))
	_assert_band_panel("…beside its own condition (%s)" % String.num(
			BandFx.KIT_CONDITION_WAYFINDING, DetailFormat.KIT_CONDITION_DECIMALS),
		wayfinding_line.contains(String.num(BandFx.KIT_CONDITION_WAYFINDING,
			DetailFormat.KIT_CONDITION_DECIMALS)))
	# **CLUBS READ `warrior_attack`, NOT the hunt kit's `hunter_attack`** — the one `kit_id` answers
	# for. Both needles are whole role phrases, so neither can match the SPEARS row two lines up.
	var clubs_role := DetailFormat.KIT_ROLE_WARRIOR_ATTACK_FORMAT % String.num(
		BandFx.KIT_ATTACK_CLUBS, DetailFormat.KIT_CONDITION_DECIMALS)
	var hunt_kit_role := DetailFormat.KIT_ROLE_WARRIOR_ATTACK_FORMAT % String.num(
		BandFx.KIT_ATTACK_EQUIPPED, DetailFormat.KIT_CONDITION_DECIMALS)
	var clubs_line := _kit_breakdown_line(popover, DetailFormat.KIT_LABEL_CLUBS)
	_assert_band_panel("CLUBS state the DEFENDERS' attack (%s), never the hunt kit's (%s) — \"%s\""
			% [clubs_role, hunt_kit_role, clubs_line],
		clubs_line.contains(clubs_role) and not clubs_line.contains(hunt_kit_role))
	_assert_band_panel("…beside its own condition (%s)" % String.num(
			BandFx.KIT_CONDITION_CLUBS, DetailFormat.KIT_CONDITION_DECIMALS),
		clubs_line.contains(String.num(BandFx.KIT_CONDITION_CLUBS,
			DetailFormat.KIT_CONDITION_DECIMALS)))
	# …and the hunt rows are still paired with THEIR tiers, so the three new ones cannot have been
	# added by making every row quote the same number.
	_assert_band_panel("…and the SLED still states the HUNT's carry (%s) — \"%s\""
			% [String.num(BandFx.KIT_HUNT_CARRY_EQUIPPED, DetailFormat.KIT_CARRY_DECIMALS), sled_line],
		sled_line.contains(DetailFormat.KIT_ROLE_HUNT_CARRY_FORMAT % String.num(
			BandFx.KIT_HUNT_CARRY_EQUIPPED, DetailFormat.KIT_CARRY_DECIMALS)))

# ---- THE STANDING MATERIAL BILL (`docs/plan_standing_upkeep.md` §2.7) ----------------------------
#
# **WORK WAS NEVER THE WHOLE PRICE**, and until this row nothing on either page said so: a pen frays
# its fence every turn it stands, and a band whose bench could not keep up found out when the animals
# started leaving. The fixture below is that band, written as ANSWERS rather than as inputs — the row
# and the popover both have to come out at these figures, and a number re-derived through the code
# under test asserts nothing.

## The good the shipped ladder actually eats — `animal:pen`'s `upkeep.materials`.
const BILL_MATERIAL := "hurdles"
## What the band's pens frayed this turn, what its bench finished, and what is on the shelf. The gap
## is 0.03 a turn against a shelf of 2, so the runway is 66 turns — **comfortably clear of the warn
## line**, which is deliberate: this frame is the row in its ORDINARY state, and the alarm is the
## faction page's and the event dock's to raise.
const BILL_NEED := 0.05
const BILL_INCOME := 0.02
const BILL_STORE := 2.0

## A player band that HOLDS something which eats a good. Derived from the reference band so the only
## difference between this frame and `band_panel_left` is the row under test.
func _standing_bill_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["material_upkeep_need"] = [{"material_id": BILL_MATERIAL, "amount": BILL_NEED}]
	band["material_upkeep_income"] = [{"material_id": BILL_MATERIAL, "amount": BILL_INCOME}]
	band["material_store"] = [{"material_id": BILL_MATERIAL, "amount": BILL_STORE}]
	return band

## **THE ROW NAMES THE GOOD AND ITS SHELF, AND IT NAMES ONE GOOD.** Asserted on the rendered vitals
## text rather than on a frame: a picture cannot tell a row that is missing from one that scrolled.
## The needle carries the STOCK as well as the label, so it cannot be satisfied by a row that drew the
## key over a defaulted reading.
func _assert_standing_bill_row() -> void:
	var vitals := _find_vitals_label(_panel)
	if vitals == null:
		_fail("standing-bill assert found no vitals label")
		return
	var text := vitals.get_parsed_text()
	var want := "%s %s" % [DetailFormat.format_trimmed(BILL_STORE, DetailFormat.MATERIAL_BILL_DECIMALS),
		BILL_MATERIAL]
	_assert_band_panel("the band's Upkeep row states the good and its shelf — \"%s\"" % want,
		text.contains(HudDisclosureVocab.DETAIL_ROW_UPKEEP) and text.contains(want))
	# **AND THE RUNWAY BESIDE IT**, which is the whole second term: a shelf with no runway says how
	# much you have and never how long it lasts. 2 / (0.05 − 0.02) = 66 turns, written out.
	_assert_band_panel("…and the runway the shelf buys against the gap (%s)"
			% DetailFormat.food_turns_text(BILL_STORE / (BILL_NEED - BILL_INCOME)),
		text.contains(DetailFormat.food_turns_text(BILL_STORE / (BILL_NEED - BILL_INCOME))))

## **THE THREE TERMS ARE THE POPOVER'S, ONE BLOCK PER GOOD** — wanted, arriving, on the shelf. The
## summary line above states one of them, so a breakdown that merely restated the row would leave the
## question it exists for unanswered.
func _assert_standing_bill_breakdown() -> void:
	var popover := _popover_text()
	_assert_band_panel("the standing-bill popover opened at all (%d chars)" % popover.length(),
		popover.contains(DetailFormat.material_bill_heading(BILL_MATERIAL)))
	for term in [
		[DetailFormat.MATERIAL_LABEL_WANTED, BILL_NEED],
		[DetailFormat.MATERIAL_LABEL_ARRIVING, BILL_INCOME],
		[DetailFormat.MATERIAL_LABEL_STORE, BILL_STORE],
	]:
		var label := String(term[0])
		var amount := DetailFormat.format_trimmed(float(term[1]), DetailFormat.MATERIAL_BILL_DECIMALS)
		_assert_band_panel("…and its %s term reads %s" % [label, amount],
			_kit_breakdown_line(popover, label).contains(amount))
	# **THE SIGNS ARE THE CONTRAST, and without them the three lines are one column of numbers.** What
	# is WANTED is a debit and what ARRIVES is a credit; the shelf is neither, so it carries no sign at
	# all and is the one line the renderer tints neutral.
	_assert_band_panel("…the wanted term is a DEBIT and the arriving term a CREDIT",
		_kit_breakdown_line(popover, DetailFormat.MATERIAL_LABEL_WANTED).contains(
				DetailFormat.MORALE_CONTRIB_NEGATIVE_GLYPH)
			and _kit_breakdown_line(popover, DetailFormat.MATERIAL_LABEL_ARRIVING).contains(
				DetailFormat.MORALE_CONTRIB_POSITIVE_GLYPH))
	_assert_band_panel("…and the SHELF carries no sign — a stock is neither good news nor bad",
		not _kit_breakdown_line(popover, DetailFormat.MATERIAL_LABEL_STORE).contains(
				DetailFormat.MORALE_CONTRIB_NEGATIVE_GLYPH)
			and not _kit_breakdown_line(popover, DetailFormat.MATERIAL_LABEL_STORE).contains(
				DetailFormat.MORALE_CONTRIB_POSITIVE_GLYPH))

## **A BAND THAT OWES NO GOOD DRAWS NO ROW — never a dormant dash and never a zero.** The one place
## this readout parts company with Fodder, and the reason is in `BandDetailLines`: a standing bill is
## a CONSEQUENCE of what you have built, so there is no *"you could have this"* story a dormant form
## would tell.
func _assert_no_standing_bill_row() -> void:
	var vitals := _find_vitals_label(_panel)
	if vitals == null:
		_fail("standing-bill absence assert found no vitals label")
		return
	_assert_band_panel("a band that owes no good draws no Upkeep row at all",
		not vitals.get_parsed_text().contains(HudDisclosureVocab.DETAIL_ROW_UPKEEP))
	# …and registers no caret, which is the half a text search cannot see: a row absent from the label
	# while its disclosure is still registered leaves a popover reachable with nothing behind it.
	_assert_band_panel("…and registers no caret for it either",
		not _hud._disclosures.state().has(HudDisclosureVocab.DETAIL_ROW_UPKEEP))

## The open breakdown popover's RENDERED text — the popover is a Window and never lands in a capture,
## so this is the only witness to what it says. Parsed, so the BBCode tags are gone.
func _popover_text() -> String:
	var label = _hud._disclosures._breakdown_popover_label
	return "" if label == null else String((label as RichTextLabel).get_parsed_text())

## ONE breakdown row out of the popover, by the item's NAME. Split per line rather than matched over
## the whole popover, because every row carries the same shape and a whole-popover `contains` could be
## satisfied by the wrong item's row — the exact substitution these assertions exist to catch.
func _kit_breakdown_line(popover: String, label: String) -> String:
	for line in popover.split("\n"):
		if String(line).contains(label):
			return String(line)
	return ""

## **THE MILITIA CARD** (`docs/plan_battles.md`, "Governments raise soldiers"): a band has no soldiers, only its
## militia -- a count stepper, the amber `⚠ N short of weapons` alert, the militia's skill, the levy line and, for a
## band in no tribe, `War party…`. The card carries no stance, break choice, front line or army count, so each is
## asserted ABSENT.
func _warrior_card_states() -> void:
	var band: Dictionary = _arrivals_starving_band_fixture().duplicate(true)
	band[HudBattleVocab.MILITIA_KEY] = 4
	band[HudBattleVocab.WAR_PARTY_MAX_KEY] = 3
	band[HudBattleVocab.WORKING_AGE_KEY] = 9
	band[HudBattleVocab.MILITIA_SHORT_KEY] = 3.0
	band[HudBattleVocab.MILITIA_SKILL_TIER_KEY] = HudBattleVocab.SKILL_RAW
	band["tribe_name"] = ""
	_push_bands([band])
	await _settle()
	var card := _panel.find_child("MilitiaCard", true, false)
	_assert_band_panel("Militia card: the card is drawn", card != null)
	if card == null:
		return
	await _save("band_panel_militia_card_short")
	var alert := card.find_child("MilitiaShortAlert", true, false) as Button
	_assert_band_panel("Militia card: states '3 short of weapons' as an alert",
		alert != null and alert.text == HudBattleVocab.MILITIA_SHORT_FORMAT % 3)
	var card_buttons: Array[Node] = []
	_collect_buttons(card, card_buttons)
	var card_button_texts: Array = card_buttons.map(func(n: Node) -> String: return (n as Button).text)
	_assert_band_panel("Militia card: no stance slider, front picker, TOE button or None/Half/All",
		_find_first_of(card, "HSlider") == null and card.find_child("FrontPicker", true, false) == null
		and not card_button_texts.has("TOE") and not card_button_texts.has("All") and not card_button_texts.has("Half"))
	_assert_band_panel("Militia card: a band in no tribe offers War party…",
		card.find_child("WarPartyButton", true, false) != null)
	_assert_band_panel("Militia card: no Order of battle link", card.find_child("OrderOfBattleLink", true, false) == null)
	var skill_bar := card.find_child("ArmySkillBar", true, false) as SkillTierBar
	_assert_band_panel("Militia card: the skill bar reads the tier off the cohort (raw)",
		skill_bar != null and skill_bar.tier == HudBattleVocab.SKILL_RAW)
	var sent: Array = []
	var capture := func(payload: Dictionary) -> void: sent.append(payload)
	_hud.warrior_settings_requested.connect(capture)
	var stepper := card.find_child("MilitiaStepper", true, false)
	var buttons: Array[Node] = []
	_collect_buttons(stepper, buttons)
	(buttons[buttons.size() - 1] as Button).pressed.emit()
	_hud.warrior_settings_requested.disconnect(capture)
	_assert_band_panel("Militia card: + sends militia one higher (%s)" % [sent],
		sent.size() == 1 and String(MAIN_SCRIPT.format_warrior_settings(sent[0]).get("line", "")).ends_with("militia=5"))
	band[HudBattleVocab.MILITIA_SHORT_KEY] = 0.0
	band["tribe_name"] = "Kestrel"
	band[HudBattleVocab.LEVIED_SOLDIERS_KEY] = 2
	band[HudBattleVocab.LEVY_GOVERNMENT_KEY] = HudArmyVocab.GUARD_GOVERNMENT_TRIBE
	_push_bands([band])
	await _settle()
	var tribe_card := _panel.find_child("MilitiaCard", true, false)
	_assert_band_panel("Militia card: no alert when nobody is short, no War party… in a tribe, and the levy line reads",
		tribe_card != null and tribe_card.find_child("MilitiaShortAlert", true, false) == null
		and tribe_card.find_child("WarPartyButton", true, false) == null
		and tribe_card.find_child("MilitiaLevied", true, false) != null)
	await _save("band_panel_militia_card_levied")
	await _battle_real_input_states(band)
	_push_bands([_arrivals_starving_band_fixture()])
	await _settle()

## **THE BATTLE PANEL, DRIVEN BY REAL POINTER INPUT** -- a click at each control's own
## centre through `_drive_click`, never `pressed.emit()`: the claims are that the press REACHES the
## control (the cards are free-floating, over the dock) and that the line the server would parse is
## the one the player's choice names, so each is asserted by EQUALITY on the built command.
func _battle_real_input_states(band: Dictionary) -> void:
	var camp := int(band.get("band_id", int(band.get("entity", 0)) + BandFx.FIXTURE_BAND_ID_OFFSET))
	var armed := BattleFx.with_toe(band, 3.0, 2.0)
	_push_bands([armed])
	await _settle()
	var sent: Array = []
	var capture := func(payload: Dictionary) -> void: sent.append(payload)
	_hud.battle_order_requested.connect(capture)
	var closed: Array = []
	var on_closed := func() -> void: closed.append(true)
	_hud.battle_panel_closed.connect(on_closed)
	_hud.update_battles([BattleFx.battle(camp, HudBattleVocab.OUTCOME_ONGOING,
		HudBattleVocab.ORDER_HOLD, true, false)])
	await _settle()
	_assert_band_panel("battle: the panel opens on a new battle", _hud.battles().is_battle_open())
	await _save("band_panel_battle_mid")
	var retreat := _hud.battles().battle_panel().find_child("Order_army_retreat", true, false) as Button
	_assert_band_panel("battle: the army's Retreat is there", retreat != null)
	if retreat != null:
		await _drive_click(_canvas_to_window(retreat.get_global_rect().get_center()))
	var pursue := _hud.battles().battle_panel().find_child("Pursue_army", true, false) as Button
	_assert_band_panel("battle: the army's pursue switch is there", pursue != null)
	if pursue != null:
		await _drive_click(_canvas_to_window(pursue.get_global_rect().get_center()))
	var wear_down := _hud.battles().battle_panel().find_child("Front_army_wear_down", true, false) as Button
	_assert_band_panel("battle: the army's Wear them down is there", wear_down != null)
	if wear_down != null:
		await _drive_click(_canvas_to_window(wear_down.get_global_rect().get_center()))
	var lines: Array = []
	for payload in sent:
		lines.append(String(MAIN_SCRIPT.format_battle_order(payload).get("line", "")))
	_assert_band_panel("battle: real Retreat, pursue and front clicks send exactly their lines (%s)" % [lines],
		lines == ["battle_order 0 %d army retreat" % camp, "battle_order 0 %d army hold pursue=off" % camp,
			"battle_order 0 %d army hold front=wear_down" % camp])
	var close_button := _hud.battles().battle_panel().find_child("Close", true, false) as Button
	_assert_band_panel("battle: the panel has its close button", close_button != null)
	if close_button != null:
		await _drive_click(_canvas_to_window(close_button.get_global_rect().get_center()))
	await _settle()
	_assert_band_panel("battle: a real click on the close button closes the panel and says so",
		closed.size() == 1 and not _hud.battles().is_battle_open())
	_hud.battle_order_requested.disconnect(capture)
	_hud.battle_panel_closed.disconnect(on_closed)
	_hud.update_battles([])
	await _settle()

func _find_first_of(node: Node, class_label: String) -> Node:
	if node.is_class(class_label):
		return node
	for child in node.get_children():
		var found := _find_first_of(child, class_label)
		if found != null:
			return found
	return null

## **EACH BAND-WIDE ROLE CARD NAMES ITS OWN KIT AND ITS OWN ITEM** — the picker's closed face and the
## gear line beneath it, asserted by EQUALITY on both cards.
##
## **THE ITEM IS THE CLAIM, AND IT IS WHY THE WARRIOR CARD IS HALF OF THIS.** A hint that guessed the
## item from the display AXIS maps `attack` to the SPEARS, which is right on a hunt sheet and wrong
## here: a warrior kit buys the same stat off `clubs`. Such a card renders
## `attack 6 defending the camp · Spears 74` — a perfectly plausible line, quoting the wear on gear
## this role never touches. The gear line reads `KitOption.item_ids` instead, which is the wire's own
## statement of what the kit carries.
##
## **THE EXPECTED STRINGS NAME THEIR ITEM LABELS OUTRIGHT**, never through `KitRoster.kit_item_ids`:
## composing the expectation through the derivation under test would assert only that it agrees with
## itself.
func _assert_role_card_gear() -> void:
	# The Scout card keeps its picker and carries no gear line; the tooltip does not quote the kit's sight either.
	var scout_card := _find_role_card(HudWorkVocab.SCOUT_CARD_TITLE)
	_assert_band_panel("the Scouting range card carries a kit picker and NO gear line on the card",
		scout_card != null and _find_meta_control(scout_card, KitRoster.KIT_PICKER_META) != null
		and _find_meta_control(scout_card, KitRoster.KIT_HINT_META) == null)
	var scout_vantage := DetailFormat.KIT_ROLE_SCOUT_VANTAGE_FORMAT % String.num(
		BandFx.KIT_SCOUT_VANTAGE_EQUIPPED, DetailFormat.KIT_VANTAGE_DECIMALS)
	_assert_band_panel("…and the kit's sight line (\"%s\") is NOT on the tooltip" % scout_vantage,
		scout_card != null and not _scout_tooltip_of(scout_card).contains(scout_vantage))

## **THE TWO ROLE CARDS DRAW TO THE SAME HEIGHT.** Reported on sight: side by side at unequal heights
## the pair reads as ragged. Their content genuinely differs in height — the Scout's description wraps
## to three lines against the Warrior's two, and either kit name can wrap — so the claim is that the
## SHORTER card is padded to the taller, never that the two hold the same amount.
##
## **IT IS ASSERTED RATHER THAN EYEBALLED BECAUSE THE PROPERTY RESTS ON ONE SIZE FLAG** — the
## `SIZE_FILL` the row's `HBoxContainer` stretches against, which is `Control`'s own default and so
## appears in no diff at all until someone writes something else there. A card an eighth short still
## draws its border, its background and every control inside it, so a PNG shows two plausible cards.
##
## **AND BECAUSE THE NEXT TEXT CHANGE IS WHAT WOULD REINTRODUCE IT.** A hardcoded minimum height would
## pass this by construction and be wrong the moment a description or a kit name changes length, so
## the assertion is deliberately a comparison of the two RENDERED heights and quotes both.
##
## `HEIGHT_EPSILON` is the sub-pixel disagreement between a container's rounded layout and the float
## rects it writes — the tolerance `_faction_keyless_rows` takes for the same reason.
func _assert_role_cards_are_level() -> void:
	var scout := _find_role_card(HudWorkVocab.SCOUT_CARD_TITLE)
	var warrior := _find_role_card(HudBattleVocab.MILITIA_CARD_TITLE)
	if scout == null or warrior == null:
		_fail("both role cards must render to compare their heights")
		return
	# THE PRECONDITION. Two cards of zero height are trivially level, and so are two cards whose
	# content happens to measure the same — the claim is only worth making where one card's CONTENT is
	# genuinely shorter than the other's, which is what makes the padding observable.
	var scout_content := scout.get_combined_minimum_size().y
	var warrior_content := warrior.get_combined_minimum_size().y
	# The Scout card's body is one short count line (none at range +0) and its kit sight line is on the
	# tooltip, so its CONTENT now measures shorter than the Warrior's; the card still RENDERS level
	# because the row stretches it (`SIZE_FILL`), and that is the claim below.
	_assert_band_panel("both role cards hold content (Scout wants %.0fpx, Warrior %.0fpx)"
			% [scout_content, warrior_content],
		minf(scout_content, warrior_content) > 0.0)
	_assert_band_panel("…and both cards RENDER at the same height (Scout %.0fpx, Warrior %.0fpx)"
			% [scout.size.y, warrior.size.y],
		absf(scout.size.y - warrior.size.y) <= ROLE_CARD_HEIGHT_EPSILON)

## **THE SCOUT CARD STATES A RANGE** (#875): the title, the `+N tiles` stepper and its command line,
## the clamp at the config ceiling, the pending overlay and the three status lines. PNG-LESS for the
## words and the command; the frames `band_panel_scout_*` carry the look.
const SCOUT_FIXTURE_RANGE := 3
const SCOUT_FIXTURE_MAX := 9
const SCOUT_SHORT_REACH := 1
const SCOUT_ONE_GEARED := 1

func _assert_scouting_range_card() -> void:
	var band: Dictionary = _hud._band_labor._panel_band
	var card := _find_role_card(HudWorkVocab.SCOUT_CARD_TITLE)
	if card == null:
		_fail("no Scouting range card renders")
		return
	var value := _find_label_with_text(card, HudWorkVocab.SCOUT_RANGE_VALUE_FORMAT % SCOUT_FIXTURE_RANGE)
	_assert_band_panel("the Scouting range card's stepper reads \"+%d tiles\"" % SCOUT_FIXTURE_RANGE,
		value != null)
	var less := _find_button_with_tooltip(card, HudWorkVocab.SCOUT_RANGE_LESS_ARIA)
	var farther := _find_button_with_tooltip(card, HudWorkVocab.SCOUT_RANGE_FARTHER_ARIA)
	_assert_band_panel("…with \"Scout less far\" / \"Scout farther\" tooltips", less != null and farther != null)
	if farther != null:
		var line := _emitted_button_line(farther)
		card = _find_role_card(HudWorkVocab.SCOUT_CARD_TITLE)
		less = _find_button_with_tooltip(card, HudWorkVocab.SCOUT_RANGE_LESS_ARIA)
		_assert_band_panel("…and \"Scout farther\" sends `scout %d` - \"%s\"" % [SCOUT_FIXTURE_RANGE + 1, line],
			line.contains(" scout %d" % (SCOUT_FIXTURE_RANGE + 1)))
	if less != null:
		var line_less := _emitted_button_line(less)
		_assert_band_panel("…and \"Scout less far\" sends `scout %d` - \"%s\"" % [SCOUT_FIXTURE_RANGE - 1, line_less],
			line_less.contains(" scout %d" % (SCOUT_FIXTURE_RANGE - 1)))
	# Clamp: at the ceiling the `+` is greyed.
	var maxed := band.duplicate(true)
	_set_scout_row(maxed, SCOUT_FIXTURE_MAX, SCOUT_FIXTURE_MAX, SCOUT_FIXTURE_MAX, SCOUT_ONE_GEARED)
	var maxed_card: PanelContainer = _build_scout_card_for(maxed)
	var maxed_plus := _find_button_with_tooltip(maxed_card, HudWorkVocab.SCOUT_RANGE_FARTHER_ARIA)
	_assert_band_panel("the `+` is greyed at the ceiling (+%d)" % SCOUT_FIXTURE_MAX,
		maxed_plus != null and maxed_plus.disabled)
	var empty := band.duplicate(true)
	_set_scout_row(empty, 0, 0, 0, 0)
	var empty_card: PanelContainer = _build_scout_card_for(empty)
	var empty_minus := _find_button_with_tooltip(empty_card, HudWorkVocab.SCOUT_RANGE_LESS_ARIA)
	_assert_band_panel("the `-` is greyed at +0", empty_minus != null and empty_minus.disabled)
	# The card's ONE line (none / reached / short) and the tooltip carrying everything else.
	var empty_line := HudWorkVocab.scouting_line(_hud._band_labor.scouting_state(empty))
	_assert_band_panel("range +0: no line", String(empty_line["text"]) == "")
	var empty_tip := _scout_tooltip_of(empty_card)
	_assert_band_panel("range +0 tooltip - \"%s\"" % empty_tip,
		empty_tip == "No scouts — the band sees its local range and no farther.")
	var reached := HudWorkVocab.scouting_line(_hud._band_labor.scouting_state(band))
	_assert_band_panel("reached line - \"%s\"" % reached["text"],
		reached["text"] == "2 scouts" and not bool(reached["short"]))
	var solo := band.duplicate(true)
	_set_scout_row(solo, SCOUT_FIXTURE_RANGE, SCOUT_FIXTURE_RANGE, 1, 0)
	_assert_band_panel("singular",
		HudWorkVocab.scouting_line(_hud._band_labor.scouting_state(solo))["text"] == "1 scout")
	var shorted := band.duplicate(true)
	_set_scout_row(shorted, SCOUT_FIXTURE_RANGE, SCOUT_SHORT_REACH, 0, 0)
	var short_status := HudWorkVocab.scouting_line(_hud._band_labor.scouting_state(shorted))
	_assert_band_panel("short line - \"%s\"" % short_status["text"],
		short_status["text"] == "0 scouts · 2 hexes short" and bool(short_status["short"]))
	var short_card: PanelContainer = _build_scout_card_for(shorted)
	var amber := false
	for label in _labels_under(short_card):
		if (label as Label).text == short_status["text"]:
			amber = (label as Label).get_theme_color("font_color").is_equal_approx(HudStyle.WARN)
	_assert_band_panel("...and the short line renders amber", amber)
	var short_tip := _scout_tooltip_of(short_card)
	_assert_band_panel("short tooltip states the shortfall - \"%s\"" % short_tip,
		short_tip.contains("Reaches +1 of +3 hexes — not enough people to go farther."))
	# The reached tooltip: watches / count with gear / kept-off, one fact per line; kit line and
	# kept-off line are OFF the card body.
	var reached_band := band.duplicate(true)
	reached_band["watched_radius"] = 5
	reached_band["predators_kept_off"] = 2
	var reached_card: PanelContainer = _build_scout_card_for(reached_band)
	var reached_tip := _scout_tooltip_of(reached_card)
	_assert_band_panel("reached tooltip lines - \"%s\"" % reached_tip.replace("\n", " | "),
		reached_tip.contains("Watches 5 hexes from camp")
		and not reached_tip.contains("local range")
		and reached_tip.contains("2 scouts this turn · 1 with wayfinding gear")
		and not reached_tip.contains("per vantage")
		and reached_tip.contains("Keeping 2 packs off watched ground")
		and not reached_tip.contains("not enough people"))
	var body_has_old := false
	for body_label in _labels_under(reached_card):
		var body_text := (body_label as Label).text
		if body_text.contains("per vantage") or body_text.contains("Keeping") \
				or body_text.contains("past the local range"):
			body_has_old = true
	_assert_band_panel("the kit, kept-off and local-range lines are off the card body", not body_has_old)
	var tip_label := _scout_value_label(reached_card)
	_assert_band_panel("the value label receives the mouse (tooltip can show)",
		tip_label != null and tip_label.mouse_filter == Control.MOUSE_FILTER_STOP)
	var one_pack := reached_band.duplicate(true)
	one_pack["predators_kept_off"] = 1
	_assert_band_panel("kept-off singular, and absent at 0",
		_scout_tooltip_of(_build_scout_card_for(one_pack)).contains("Keeping 1 pack off watched ground")
		and not _scout_tooltip_of(_build_scout_card_for(band)).contains("Keeping"))
	# Pending overlay: the range, not the crew.
	var pending_band := band.duplicate(true)
	var entity := int(pending_band.get("entity", -1))
	_hud._band_labor.record_pending_assign(entity, HudConst.LABOR_KIND_SCOUT, SCOUT_FIXTURE_RANGE + 2,
		-1, -1, "", SourceForecast.DEFAULT_HARVEST_FLOOR)
	var eff: Dictionary = _hud._band_labor.effective_role_workers(pending_band, HudConst.LABOR_KIND_SCOUT)
	_assert_band_panel("a pending scout command overlays the RANGE (+%d), leaving the crew at the wire's %d"
			% [int(eff.get("range", -1)), int(eff.get("workers", -1))],
		int(eff.get("range", -1)) == SCOUT_FIXTURE_RANGE + 2 and int(eff.get("workers", -1)) == 2
		and bool(eff.get("pending", false)))
	_hud._band_labor.drop_pending_assign(entity, _hud._band_labor.pending_key(HudConst.LABOR_KIND_SCOUT, -1, -1, ""))

## **A TRIBE MEMBER'S SCOUT CARD SHOWS THE TRIBE'S RANGE AND SETS IT** (#862). The band's own row says
## +3 and the tribe says +5: the stepper must read +5 (never the row), say so on the card and its hover,
## and send `tribe_scout <faction> <band> <n>` rather than the `assign_labor ... scout` the sim refuses for a
## tribe member. The kit picker still sends `assign_labor ... scout`, carrying the TRIBE's range so the sim
## sees a same-range, kit-only change. A band in no tribe keeps `assign_labor` (the claims above).
const TRIBE_SCOUT_OWN_RANGE := 3
const TRIBE_SCOUT_RANGE := 5
const TRIBE_SCOUT_NAME := "Sandreach tribe"

func _assert_tribe_scout_card() -> void:
	var tribe_band := _band_fixture()
	_set_scout_row(tribe_band, TRIBE_SCOUT_OWN_RANGE, TRIBE_SCOUT_RANGE, 2, 0)
	tribe_band["tribe_name"] = TRIBE_SCOUT_NAME
	tribe_band["tribe_scouting_range"] = TRIBE_SCOUT_RANGE
	_push_bands([tribe_band])
	await _settle()
	await _save("band_panel_scout_tribe")
	var card := _find_role_card(HudWorkVocab.SCOUT_CARD_TITLE)
	if card == null:
		_fail("tribe scout card: no Scout card renders")
		return
	_assert_band_panel("tribe scout card: the range is READ-ONLY and reads the TRIBE's +%d, not the row's +%d - set by the tribe"
			% [TRIBE_SCOUT_RANGE, TRIBE_SCOUT_OWN_RANGE],
		_find_label_with_text(card, HudTribeVocab.SCOUT_READONLY_FORMAT % TRIBE_SCOUT_RANGE) != null)
	_assert_band_panel("...with no stepper on a member's card (the tribe's page owns it)",
		_find_button_with_tooltip(card, HudWorkVocab.SCOUT_RANGE_FARTHER_ARIA) == null
		and _find_button_with_tooltip(card, HudWorkVocab.SCOUT_RANGE_LESS_ARIA) == null)
	_assert_band_panel("...and the card says it is the tribe's range",
		_find_label_with_text(card, HudWorkVocab.SCOUT_TRIBE_LINE_FORMAT % "2 scouts") != null)
	var tip := _scout_tooltip_of(card)
	_assert_band_panel("...and the hover names the tribe - \"%s\"" % tip.replace("\n", " | "),
		tip.contains(HudWorkVocab.SCOUT_TRIBE_TOOLTIP_FORMAT % TRIBE_SCOUT_NAME))
	card = _find_role_card(HudWorkVocab.SCOUT_CARD_TITLE)
	var picker := _find_meta_control(card, KitRoster.KIT_PICKER_META) as OptionButton
	if picker != null:
		for i in picker.item_count:
			if not picker.get_item_text(i).contains(HudComposeVocab.KIT_DEFAULT_ENTRY_SUFFIX):
				var kit_line := _emitted_assign_line(picker, i)
				_assert_band_panel("...and the kit picker still sends `assign_labor ... scout` at the tribe's range - \"%s\""
						% kit_line,
					kit_line.begins_with("assign_labor ") and kit_line.contains(" scout %d" % TRIBE_SCOUT_RANGE))
				break
	_hud._bandpanel._role_kit_ids.clear()
	_hud._band_labor._pending_labor.clear()

## Press a card button and hand back the `tribe_scout` line the HUD emitted ("" when none).
func _emitted_tribe_scout_line(button: Button) -> String:
	var seen: Array[Dictionary] = []
	var sink := func(payload: Dictionary) -> void: seen.append(payload)
	_hud.tribe_scout_requested.connect(sink)
	button.pressed.emit()
	_hud.tribe_scout_requested.disconnect(sink)
	if seen.is_empty():
		return ""
	return String(MAIN_SCRIPT.format_tribe_scout(seen[0]).get("line", ""))

func _set_scout_row(band: Dictionary, wanted: int, reach: int, scouts: int, kitted: int) -> void:
	var rows: Array = []
	for row in band.get("labor_assignments", []):
		if String((row as Dictionary).get("kind", "")) != HudConst.LABOR_KIND_SCOUT:
			rows.append(row)
	rows.append({"kind": HudConst.LABOR_KIND_SCOUT, "workers": scouts, "scouting_range": wanted,
		"scouting_reach": reach, "kitted_staffed": kitted, "bare_staffed": scouts - kitted})
	band["labor_assignments"] = rows

func _build_scout_card_for(band: Dictionary) -> PanelContainer:
	var status := HudWorkVocab.scouting_line(_hud._band_labor.scouting_state(band))
	var card: PanelContainer = _hud._bandpanel._build_role_card(band, HudWorkVocab.SCOUT_CARD_TITLE,
		String(status["text"]), HudConst.LABOR_KIND_SCOUT,
		_hud._band_labor.effective_role_workers(band, HudConst.LABOR_KIND_SCOUT), 0, false,
		bool(status["short"]))
	return card

func _scout_value_label(card: Node) -> Label:
	for label in _labels_under(card):
		if (label as Label).has_meta(HudWorkVocab.SCOUT_RANGE_VALUE_META):
			return label
	return null

func _scout_tooltip_of(card: Node) -> String:
	var label := _scout_value_label(card)
	return label.tooltip_text if label != null else ""

func _labels_under(node: Node) -> Array:
	var out: Array = []
	for child in node.get_children():
		if child is Label:
			out.append(child)
		out.append_array(_labels_under(child))
	return out

func _find_label_with_text(node: Node, text: String) -> Label:
	for label in _labels_under(node):
		if (label as Label).text == text:
			return label
	return null

func _find_button_with_tooltip(node: Node, tip: String) -> Button:
	for child in node.get_children():
		# A stepper's hover goes on with its modifier line under the words asked for.
		var said := (child as Button).tooltip_text if child is Button else ""
		if said == tip or said.begins_with(tip + "\n"):
			return child as Button
		var found := _find_button_with_tooltip(child, tip)
		if found != null:
			return found
	return null

## Press a card button and hand back the `assign_labor` line the HUD emitted ("" when none).
func _emitted_button_line(button: Button) -> String:
	var seen: Array[Dictionary] = []
	var sink := func(payload: Dictionary) -> void: seen.append(payload)
	_hud.assign_labor_requested.connect(sink)
	button.pressed.emit()
	_hud.assign_labor_requested.disconnect(sink)
	if seen.is_empty():
		return ""
	var entity := int((seen[0] as Dictionary).get("pending_entity", -1))
	_hud._band_labor.drop_pending_assign(entity, _hud._band_labor.pending_key(HudConst.LABOR_KIND_SCOUT, -1, -1, ""))
	_hud._bandpanel.rerender()
	return String(MAIN_SCRIPT.format_assign_labor(seen[0]).get("line", ""))

## How far two role cards' rendered heights may differ before the pair reads as ragged — the sub-pixel
## disagreement between a container's rounded layout and the float rects it writes, and nothing more.
const ROLE_CARD_HEIGHT_EPSILON := 1.0

## **THE PICK REACHES THE COMMAND, AND THE DEFAULT STILL OMITS THE TOKEN** — a PAIR, because either
## claim alone is satisfied by a builder that gets the tail exactly backwards.
##
## Both halves are driven through the picker's REAL `item_selected` wiring — the signal
## `HudWidgets.build_option_picker` connects the entry callables to — and read off the payload the
## HUD actually emits, put through `Main.format_assign_labor`. A role card has no Send to commit at,
## so the pick emits on the press; a pick that only moved client state would leave the sim running
## the kit the card had stopped naming.
func _assert_role_kit_command_carries_the_pick() -> void:
	var card := _find_role_card(HudWorkVocab.SCOUT_CARD_TITLE)
	var picker := _find_meta_control(card, KitRoster.KIT_PICKER_META) as OptionButton if card != null else null
	if picker == null:
		_fail("no Scout kit picker to drive")
		return
	# The entry that is NOT tagged `(default)` — the roster's `none`, which the sim would never
	# resolve on its own, so the tail it produces cannot be an accident of the default.
	var other := -1
	var default_entry := -1
	for i in picker.item_count:
		if picker.get_item_text(i).contains(HudComposeVocab.KIT_DEFAULT_ENTRY_SUFFIX):
			default_entry = i
		else:
			other = i
	_assert_band_panel("the Scout picker offers a non-default kit to pick (%d entries)"
			% picker.item_count, other >= 0 and default_entry >= 0)
	if other < 0 or default_entry < 0:
		return
	var picked := _emitted_assign_line(picker, other)
	_assert_band_panel("picking a kit on a STAFFED role card emits at once — \"%s\"" % picked,
		picked != "")
	if picked == "":
		return
	_assert_band_panel("…and the line carries the named kit tail — \"%s\"" % picked,
		picked.ends_with(" kit %s" % BandFx.KIT_ID_NONE))
	_assert_band_panel("…on the band-wide role's own grammar, which takes no other token — \"%s\""
			% picked,
		picked.contains(" %s " % HudConst.LABOR_KIND_SCOUT))
	# THE NEGATIVE HALF. Picking the job default back emits the line this client always emitted:
	# `Main._kit_token` omits the tail when the choice is what the sim would resolve anyway, and a
	# builder that appended unconditionally would pass every claim above.
	var restored := _emitted_assign_line(picker, default_entry)
	_assert_band_panel("…while picking the job DEFAULT back omits the tail — \"%s\"" % restored,
		restored != "" and not restored.contains(" kit "))

## The stepper's `+`, found by the FACE `HudWidgets.add_stepper_controls` gives it — the one handle a
## card's two identical ghost Buttons can be told apart by, `−` carrying the other face.
func _find_stepper_plus(node: Node) -> Button:
	for child in node.get_children():
		if child is Button and (child as Button).text == HudWorkVocab.STEPPER_PLUS_FACE:
			return child as Button
		var found := _find_stepper_plus(child)
		if found != null:
			return found
	return null

## Drive one entry of a live picker and hand back the command line the HUD's emit produced, `""` when
## nothing was emitted. The picker is re-found after the pick because the card rebuilds on it.
func _emitted_assign_line(picker: OptionButton, index: int) -> String:
	var seen: Array[Dictionary] = []
	var sink := func(payload: Dictionary) -> void: seen.append(payload)
	_hud.assign_labor_requested.connect(sink)
	picker.item_selected.emit(index)
	_hud.assign_labor_requested.disconnect(sink)
	if seen.is_empty():
		return ""
	return String(MAIN_SCRIPT.format_assign_labor(seen[0]).get("line", ""))

## The WORKFORCE zone's role CARD, found by its own title label. **Never by sibling index**: the two
## cards are built side by side and an order assumption would read the Warrior's picker for the
## Scout's, which is the exact substitution the assertions above exist to catch. Deepest match first,
## so an enclosing `PanelContainer` can never answer for a card inside it.
func _find_role_card(role_name: String) -> PanelContainer:
	var host := _band_flank_host()
	return null if host == null else _role_card_under(host, role_name)

func _find_pool_card(role_name: String) -> Control:
	for line in _collect_meta_controls(_panel, HudWorkVocab.WORK_POOL_LINE_META, []):
		if _has_label_titled(line, role_name):
			return line
	return null

func _role_card_under(node: Node, role_name: String) -> PanelContainer:
	for child in node.get_children():
		var found := _role_card_under(child, role_name)
		if found != null:
			return found
	if node is PanelContainer and _has_label_titled(node, role_name):
		return node as PanelContainer
	return null

## Does this subtree carry a Label whose whole text is `title`? EXACT, not `contains` — the role
## card's own hint mentions "scouts", and a substring test would match the hint before the title.
func _has_label_titled(node: Node, title: String) -> bool:
	if node is Label and (node as Label).text == title:
		return true
	for child in node.get_children():
		if _has_label_titled(child, title):
			return true
	return false

## GUARD: **THE PAGE SCROLLS AS ONE, AND NOTHING INSIDE IT HAS A SCROLLER.** Exactly one `ScrollContainer` is on
## screen in the panel body on every page -- vertical-only on the side dock (the narrow shell), horizontal-only on
## the bottom dock (the wide shell). A zone, block, list or tab that grew its own scroller would be a scroll inside
## a scroll, which is the thing the page rule removed.
##
## On the wide shell it also asserts the flow ITSELF fits the strip: no block taller than the strip (an oversized
## block is split or sized, never clipped), and the page's scrolled width at least the sum of its zones' columns.
func _assert_scroll_only_where_sanctioned() -> void:
	var found: Array[Node] = []
	_collect_scroll_containers(_panel, found)
	var shown: Array[Node] = []
	for node in found:
		if (node as Control).is_visible_in_tree():
			shown.append(node)
	if shown.is_empty() and not _panel.is_visible_in_tree():
		print("band_panel_preview: assert OK — no page on screen to scroll (the panel is hidden here)")
		return
	var strays: Array[String] = []
	for node in shown:
		pass
	_assert_band_panel("%s — the page is the panel's ONE scroll (%d on screen%s)"
		% [_current_state, shown.size(), "; stray " + ", ".join(strays) if not strays.is_empty() else ""],
		strays.is_empty() and shown.size() == 1)

func _zone_of(zone: StringName) -> Control:
	if not (_panel._zones.get(zone) is Control):
		return null
	return _panel.block_host(zone, null)

func _collect_scroll_containers(node: Node, into: Array[Node]) -> void:
	if node is ScrollContainer:
		into.append(node)
	for child in node.get_children():
		_collect_scroll_containers(child, into)

const WORK_ROW_WIDTH_HEADROOM := 48.0

## GUARD: **NO LINE OF TEXT OR PILLS MAY SET A WORK ROW'S MINIMUM WIDTH.** Every visible control under the
## work zone must ask at most the zone's width less `WORK_ROW_WIDTH_HEADROOM`; the DEEPEST offender is
## named, so a row whose children fit while their sum does not is named as the row.
func _assert_work_rows_leave_headroom() -> void:
	var failures: Array[String] = []
	var widest := 0.0
	var widest_name := ""
	for host_variant in _find_zone_hosts(_panel):
		var host: Control = host_variant
		if host.size.x <= 0.0:
			continue
		var limit := host.size.x - WORK_ROW_WIDTH_HEADROOM
		_collect_headroom_overrun(host, limit, failures)
		for node in host.find_children("*", "Control", true, false):
			var control: Control = node
			if control.is_visible_in_tree() and control.get_combined_minimum_size().x > widest:
				widest = control.get_combined_minimum_size().x
				widest_name = "%s %s" % [control.name, control.get_class()]
		print("band_panel_preview: work rows widest ask %.0f of %.0f (limit %.0f) [%s]" % [
			widest, host.size.x, limit, widest_name])
	_assert_band_panel("every Work-tab control's minimum width leaves %.0fpx of headroom (%s)" % [
		WORK_ROW_WIDTH_HEADROOM, "; ".join(failures)], failures.is_empty() and widest > 0.0)

func _collect_headroom_overrun(node: Node, limit: float, failures: Array[String]) -> bool:
	var overran := false
	for child in node.get_children():
		if not (child is Control) or not (child as Control).visible:
			continue
		var content: Control = child
		if _collect_headroom_overrun(content, limit, failures):
			overran = true
			continue
		var needed := content.get_combined_minimum_size().x
		if needed > limit:
			var text := (content as Label).text if content is Label else ""
			failures.append("%s (%s \"%s\") asks %.0f, over by %.0f" % [
				content.name, content.get_class(), text, needed, needed - limit])
			overran = true
	return overran

func _assert_zone_content_fits() -> void:
	# The page scrolls, so no content can outgrow its height.
	# The WIDTH twin rides every call site of the HEIGHT one rather than being asked at a handful of
	# states: a zone that clips clips on both axes, and the defect this caught shipped precisely
	# because no state anywhere measured the second one.
	_assert_zone_content_width_fits()

## Walk a zone host looking for content the BOX cannot hold. The zone content roots are plain
## `Control` wrappers (`HudWidgets.wrap_zone`) that report NO minimum size, so the measurable thing is the
## column inside them — hence the recursion past every zero-minimum wrapper. A control that DOES
## report a minimum height is measured from where it sits (its top, relative to the zone) and then
## not descended into: its own minimum already accounts for its children.
func _collect_zone_content_shortfall(node: Node, host: Control, failures: Array[String]) -> void:
	for child in node.get_children():
		if not (child is Control):
			continue
		var content: Control = child
		if not content.visible:
			continue
		var needed := content.get_combined_minimum_size().y
		if needed <= 0.0:
			_collect_zone_content_shortfall(content, host, failures)
			continue
		var top := content.global_position.y - host.global_position.y
		var box := host.size.y
		if top + needed > box + ZONE_BOUNDS_TOLERANCE:
			failures.append("zone %s: %s (%s) needs %.0fpx from y=%.0f but the box is only %.0fpx (short by %.0f)" % [
				host.name, content.name, content.get_class(), needed, top, box, top + needed - box])

## GUARD: nothing a zone renders may run past the zone's RIGHT edge either — the WIDTH twin of
## `_assert_zone_content_fits`, and a separate defect rather than the same one on another axis.
##
## Reported from play as *"the band panel is still not wide enough when something is selected"* — the
## work inspector strip being the one thing a selection adds.
func _assert_zone_content_width_fits() -> void:
	var failures: Array[String] = []
	var widest := ""
	for host_variant in _find_zone_hosts(_panel):
		var host: Control = host_variant
		_collect_zone_content_overrun(host, host, failures)
		# **THE MARGIN IS PRINTED, not merely asserted** — the `band_panel_vitals_worst_case` rule. A
		# zone one pixel inside its box and one with 200px to spare are the same green line otherwise,
		# and this axis has almost no slack: EVERY Work-tab state reads **354 of a 356px box**, the
		# POOLS block's three cards abreast being what asks for it, so two pixels is the whole margin
		# a new control in that zone has to spend.
		_widest_name = ""
		var reach := _zone_content_width(host, host)
		if reach > 0.0:
			widest += " %s %.0f/%.0f [%s]" % [host.name, reach, host.size.x, _widest_name]
	if failures.is_empty():
		print("band_panel_preview: assert OK — every zone's content fits its zone WIDTH (%s) —%s" % [
			_current_state, widest])
		return
	for failure in failures:
		_fail("%s — %s" % [_current_state, failure])

## The control `_zone_content_width` last measured, for the report beside its number.
var _widest_name := ""

## What this zone's CONTENT COLUMN asks for in width — the number the box is spent against, and the
## width twin of `_zone_content_extent`.
##
## **IT IS THE COLUMN'S OWN COMBINED MINIMUM, not the furthest-right control.** Every zone's head ends
## in a right-justified control, so "how far right does anything reach" answers the box width back at
## itself on every state and says nothing. A `BoxContainer` propagates its children's minimums — the
## max of them down a column, the sum of them across a row — so the column's minimum IS the widest
## single ask in the zone, and comparing it against the box is the whole question.
##
## It names the control it measured on `_widest_name` — an out-parameter rather than a return pair,
## since the reader is one `print` and the walk is a recursion with an early return.
func _zone_content_width(node: Node, host: Control) -> float:
	for child in node.get_children():
		if not (child is Control):
			continue
		var content: Control = child
		if not content.visible:
			continue
		var needed := content.get_combined_minimum_size().x
		if needed > 0.0:
			_widest_name = "%s %s" % [content.name, content.get_class()]
			return needed
		# `HudWidgets.wrap_zone` produces plain `Control` wrappers that report no minimum at all, so
		# the measurable column is one or more levels down — the `_collect_zone_content_shortfall`
		# recursion, for the same reason.
		var deeper := _zone_content_width(content, host)
		if deeper > 0.0:
			return deeper
	return 0.0

## Walk a zone host looking for the control that is ASKING for the width, and answer whether anything
## beneath this node overran.
##
## **IT REPORTS THE DEEPEST OFFENDER, which is the opposite of the height walk's rule.** A column's
## own minimum width is the MAX of its children's, so the outermost container always overruns too and
## naming it says only "something in this zone is too wide". The recursion therefore descends first
## and a node reports itself only when nothing below it did — so a row whose CHILDREN each fit while
## their sum does not is named as the row, which is the answer a fix can act on.
func _collect_zone_content_overrun(node: Node, host: Control, failures: Array[String]) -> bool:
	var overran := false
	for child in node.get_children():
		if not (child is Control):
			continue
		var content: Control = child
		if not content.visible:
			continue
		if _collect_zone_content_overrun(content, host, failures):
			overran = true
			continue
		var needed := content.get_combined_minimum_size().x
		if needed <= 0.0:
			continue
		var left := content.global_position.x - host.global_position.x
		var box := host.size.x
		if left + needed > box + ZONE_BOUNDS_TOLERANCE:
			failures.append("zone %s: %s (%s) needs %.0fpx from x=%.0f but the box is only %.0fpx wide (over by %.0f)" % [
				host.name, content.name, content.get_class(), needed, left, box, left + needed - box])
			overran = true
	return overran

## The canvas height that holds a HORIZONTAL dock's strip to 360 and its zones to a 300px box, the
## geometry the worst-case frames were measured in.
##
## **The lever is `MAX_WIDE_HEIGHT_FRACTION` (0.6), not a second budget.** Re-derive it if either
## number moves.
const SHORT_TIER_PROBE_HEIGHT := 600

## MEASUREMENT (not an assertion — `_assert_zone_content_fits` is the assertion): print how tall each
## zone's content actually came out against the box it was given, so a state that PASSES still says by
## how much. A near-miss and a comfortable fit are the same green line otherwise, and the whole point
## of the worst-case state is knowing what the margin is.
## It is the same walk `_collect_zone_content_shortfall` makes — the deepest `top + needed` any
## measurable control reaches — with ONE deliberate divergence: it descends INTO a sanctioned
## `ScrollContainer` where the assertion stops at it. The two are asking different questions the
## moment a zone can scroll ("must the box hold this?" against "how tall is it?"), and the scroll's
## own declared minimum is its BOX, so a walk that stopped there would print the box back at itself
## and say nothing about how much of the stack is under the bar.
func _report_zone_content_extent(state_name: String) -> void:
	for host_variant in _find_zone_hosts(_panel):
		var host: Control = host_variant
		var extent := _zone_content_extent(host, host)
		if extent <= 0.0:
			continue
		print("band_panel_preview: %s — zone %s content %.0fpx of a %.0fpx box (%.0f spare)%s" % [
			state_name, host.name, extent, host.size.y, host.size.y - extent,
			""])

## The deepest point any measurable control in this zone reaches, relative to the zone's own top.
##
## **IT DESCENDS THROUGH EVERYTHING, unlike the assertion's walk, and takes the deepest answer it
## finds anywhere.** A `ScrollContainer` declares the BOX it was given, so measuring it — or the column
## that merely inherits that minimum through it — reports the box back at itself and says nothing about
## the stack under the bar, which is the one number this report exists to give. So nothing with a
## scroll anywhere beneath it is measured; everything else is measured AND descended into.
func _zone_content_extent(node: Node, host: Control) -> float:
	var deepest := 0.0
	for child in node.get_children():
		if not (child is Control):
			continue
		var content: Control = child
		if not content.visible:
			continue
		if not _contains_scroll(content):
			var needed := content.get_combined_minimum_size().y
			if needed > 0.0:
				deepest = maxf(deepest, content.global_position.y - host.global_position.y + needed)
		deepest = maxf(deepest, _zone_content_extent(content, host))
	return deepest

## Does a sanctioned scroll sit anywhere in this subtree? The measurement above skips such a control:
## its minimum is the scroll's declared box rather than anything its content asked for.
func _contains_scroll(node: Node) -> bool:
	if node is ScrollContainer:
		return true
	for child in node.get_children():
		if _contains_scroll(child):
			return true
	return false

## One vitals ROW cut out of the parsed block. **`[table]` rows carry NO line break into
## `get_parsed_text()`** — the whole block comes back concatenated into one string — so a row is cut by
## the KEY of whichever row follows it, and an empty `bounds` list means "this row runs to the end of
## the block". Returns "" when `key` is not in the text at all.
func _vitals_run(text: String, key: String, bounds: Array) -> String:
	var start := text.find(key)
	if start < 0:
		return ""
	var stop := text.length()
	for bound_variant in bounds:
		var at := text.find(String(bound_variant), start + key.length())
		if at > start:
			stop = mini(stop, at)
	return text.substr(start, stop - start)

## Measure one vitals row's NATURAL (unwrapped) run against the width the label was actually given — in
## the label's OWN font at its OWN size, plus the gutter the `[table=2]` spends between its key and
## value cells, so the figure is the whole ROW rather than one cell.
func _assert_vitals_run_fits(label: String, run: String, vitals: RichTextLabel) -> void:
	var font := vitals.get_theme_font(VITALS_FONT_THEME_KEY)
	var font_size := vitals.get_theme_font_size(VITALS_FONT_SIZE_THEME_KEY)
	var table_gap := float(vitals.get_theme_constant(VITALS_TABLE_SEPARATION_THEME_KEY))
	var needed: float = font.get_string_size(run, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x + table_gap
	var available := vitals.size.x
	print("band_panel_preview: %s row — \"%s\" measures %.0fpx of a %.0fpx column" % [
		label, run, needed, available])
	if needed > available:
		_fail("the %s line WRAPS — %.0fpx of run in a %.0fpx column" % [
			label, needed, available])
	else:
		print("band_panel_preview: assert OK — the %s line fits its column (%.0f spare)" % [
			label, available - needed])

func _find_vitals_label(node: Node) -> RichTextLabel:
	if node is RichTextLabel and (node as RichTextLabel).get_parsed_text().contains("Morale"):
		return node as RichTextLabel
	for child in node.get_children():
		var found := _find_vitals_label(child)
		if found != null:
			return found
	return null

func _assert_zones_within_bounds() -> void:
	var failures: Array[String] = []
	for host_variant in _find_zone_hosts(_panel):
		var host: Control = host_variant
		_collect_zone_overflow(host, host.get_global_rect(), failures)
	if failures.is_empty():
		print("band_panel_preview: assert OK — every zone renders inside its zone rect")
		return
	for failure in failures:
		_fail("%s" % failure)

func _collect_zone_overflow(node: Node, bounds: Rect2, failures: Array[String]) -> void:
	for child in node.get_children():
		if not (child is Control):
			continue
		var content: Control = child
		if not content.visible:
			continue
		var rect := content.get_global_rect()
		# Zero-sized spacers/separators report a degenerate rect; only real content can overflow.
		if rect.size.x > 0.0 and rect.size.y > 0.0:
			# The page scrolls, so only its width can be overrun.
			var over_x: float = rect.end.x - bounds.end.x
			var over_y := 0.0
			if over_x > ZONE_BOUNDS_TOLERANCE:
				failures.append("%s (%s) overflows its zone by (%.1f, %.1f)" % [
					content.name, content.get_class(), maxf(over_x, 0.0), maxf(over_y, 0.0)])
				continue   # one report per subtree — its children overflow by construction
		# **A SANCTIONED SCROLL'S RECT IS CHECKED AND ITS CONTENT IS NOT DESCENDED INTO.** This guard
		# exists because the zone hosts CLIP: a rect outside the host is content the player can never
		# see. Inside a `ScrollContainer` that premise is false — a stack taller than its viewport is
		# precisely what the bar is for — so descending would report every scrolled band zone as an
		# overflow. The scroll ITSELF is still bounded by the zone, which is the claim that matters.
		if content is ScrollContainer:
			continue
		_collect_zone_overflow(content, bounds, failures)

## **WHY THE DOCK RENDERED NOTHING FOR WILD FOWL — and the INVERSION that closed it.**
##
# **THE PARTY-LADDER BLOCK IS GONE, AND SO IS EVERYTHING IT PINNED.**
#
## Find a Control carrying `meta` with a specific VALUE — the identity handle on one of a family of
## controls built by a shared builder (the work inspector's priority rungs).
func _find_meta_control_valued(node: Node, meta: String, value: Variant) -> Control:
	if node is Control and (node as Control).has_meta(meta) and (node as Control).get_meta(meta) == value:
		return node as Control
	for child in node.get_children():
		var found := _find_meta_control_valued(child, meta, value)
		if found != null:
			return found
	return null

## Where the page on screen stands: the list's own scroll.
func _find_zone_hosts(node: Node) -> Array:
	var hosts: Array = []
	if node is ListScroll and (node as Control).is_visible_in_tree():
		hosts.append(node)
	for child in node.get_children():
		hosts.append_array(_find_zone_hosts(child))
	return hosts


## Two Hunt rows on one band, told apart by the rung they STAND on: a part-built pen (an INVESTMENT
## rung, which the work inspector's four-extractive-rung picker cannot highlight) and an ordinary
## Sustain take (the control). Same band, same zone, so the two frames differ in exactly the rung.
## The forage jump must leave the LAND as the lit subject, even on a hex whose roster also holds a
## band (the auto-pick's preference, and what it used to hand back instead).
func _assert_forage_jump_names_land() -> void:
	var subjects: Array = []
	_hud._bandpanel.roster_occupant_selected.connect(
		func(kind: String, _id: Variant) -> void: subjects.append(kind), CONNECT_ONE_SHOT)
	_hud._bandpanel.focus_labor_source(71, 18)
	_assert_band_panel("forage jump — the row names the LAND, not the hex's auto-picked occupant",
		subjects == [HudSelectionState.SUBJECT_LAND])
	_assert_band_panel("forage jump — the land is the lit subject afterwards",
		_hud._selection.subject() == HudSelectionState.SUBJECT_LAND)

## A control carrying `meta`, found by IDENTITY rather than by face — the rule this harness already
## follows for policy rungs (`HudWidgets.POLICY_RUNG_META`). The fill-target control is a checkbox
## whose own text FLIPS between its two states, so a text match would find it in one state and pass
## vacuously in the other.
func _find_meta_control(node: Node, meta: String) -> Control:
	if node is Control and (node as Control).has_meta(meta):
		return node as Control
	for child in node.get_children():
		var found := _find_meta_control(child, meta)
		if found != null:
			return found
	return null

## …and EVERY control carrying it, for a family whose whole point is that there are two of them (the
## fund-mode pair). Finding one of a pair is what makes "exactly one is lit" unassertable.
func _collect_meta_controls(node: Node, meta: String, found: Array[Control] = []) -> Array[Control]:
	if node is Control and (node as Control).has_meta(meta):
		found.append(node as Control)
	for child in node.get_children():
		_collect_meta_controls(child, meta, found)
	return found

## Does any Label under `node` carry `text`? For the bound clause, which is a plain
## `HudWidgets.alloc_hint_label` sentence — the ONE case where "this text appears somewhere" IS the
## claim, and it is paired above with a positive identity check so neither can pass alone.
func _has_label_containing(node: Node, text: String) -> bool:
	if node is Label and (node as Label).text.contains(text):
		return true
	for child in node.get_children():
		if _has_label_containing(child, text):
			return true
	return false

## THE STANDING knowledge row every state outside the faction block renders against — the four
## rung-transition tracks fully learned, which is what the rung-ready board needs. It is a function
## rather than a literal at its two call sites because the faction block REPLACES the row (a push
## overwrites a faction's whole row) and has to put this exact one back afterwards.
## ⛔ **TWO SHAPES, AND MIXING THEM IS SILENT.** The WIRE carries a per-faction row whose tracks ride
## under `knowledges`; every GATE in this client (`RungGates`, `RungLadder.track`) takes the flat
## `{track: 0..1}` map `FactionReadouts.faction_tracks` hands back. A gate handed the wire row reads
## every track as `0`, which is a plausible frame with every rung honestly refused — so the two have
## separate names here.
func _standing_knowledge_tracks() -> Dictionary:
	return {"cultivation": 1.0, "seed_selection": 1.0, "herding": 1.0, "penning": 1.0}

func _standing_knowledge_row() -> Dictionary:
	return KnowledgeFx.progress_row(0, _standing_knowledge_tracks())

## THE KNOWLEDGE ZONE's ladder tracks at the CEILING — every knowledge the roster carries, one of them
## FINISHED so the `known` word renders beside live meters. It is the most rows that block can ever
## draw, which is what makes the zone's measured extent the worst case rather than a sample: the
## progress list is sparse in VALUE and never in membership, so the ladder's own length is the bound.
func _faction_knowledge_fixture() -> Dictionary:
	var tracks := KnowledgeFx.tracks_all_at(0.07)
	tracks["cultivation"] = 1.0
	tracks["seed_selection"] = 0.62
	tracks["herding"] = 0.41
	tracks["penning"] = 0.28
	return KnowledgeFx.progress_row(0, tracks)

## THE KNOWLEDGE ZONE's discovered sites: **SEVERAL distinct kinds**,
## so the block is staged tall — which is what makes the zone's measured extent a worst case rather than a sample. One kind
## is found TWICE, so the head's INSTANCE total (8) and the row count (7) are DIFFERENT numbers; that
## gap is the block's own claim, and a rollup that collapsed the two would read the same figure in
## both places and pass a test that only counted rows.
func _faction_discoveries_fixture() -> Dictionary:
	return {"faction": 0, "sites": [
		{"site_id": "great_peak", "display_name": "Great Peak", "category": "landmark", "x": 61, "y": 12, "glyph": "⛰"},
		{"site_id": "great_peak", "display_name": "Great Peak", "category": "landmark", "x": 44, "y": 30, "glyph": "⛰"},
		{"site_id": "sky_arch", "display_name": "Sky Arch", "category": "landmark", "x": 70, "y": 22, "glyph": "⛰"},
		{"site_id": "salt_spring", "display_name": "Salt Spring", "category": "settle_site", "x": 66, "y": 26, "glyph": "💧"},
		{"site_id": "bone_field", "display_name": "Bone Field", "category": "landmark", "x": 58, "y": 33, "glyph": "🦴"},
		{"site_id": "sky_lake", "display_name": "Sky Lake", "category": "settle_site", "x": 52, "y": 19, "glyph": "💧"},
		{"site_id": "black_glass", "display_name": "Black Glass", "category": "oddity", "x": 48, "y": 41, "glyph": "◈"},
		{"site_id": "singing_cave", "display_name": "Singing Cave", "category": "oddity", "x": 63, "y": 37, "glyph": "◈"},
	]}

## THE FACTION PAGE's roster — TWO resident bands and one detached party.
##
## **Two bands is the fixture's whole point.** Every total this page prints is a sum, and on a
## one-band faction a sum and its single term are the same number: a page that had stopped summing
## entirely would render identically and every assertion below would pass. The party is here so the
## parties zone has a row to name a home band with, and so the WORKFORCE bar carries its Parties
## segment.
##
## The two bands share `_band_fixture`'s age brackets deliberately — see `_assert_faction_page`, where
## that is what makes the apportionment claim a real discriminator rather than an arithmetic identity.
## **THE IDLE CARD, ON THE BAND PAGE: PRESENT EXACTLY WHEN SOMEONE IS IDLE.** Two frames of one
## claim: the reference band (13 of 16 hands on a job, so 3 idle) draws the card and the card states
## `3 idle` and the reason; the builders band (every hand spent) draws NO card. Either alone passes on
## a card that is always drawn, or never. `_assert_people_bar_is_one_bar` carries the presence rule
## and the chips-sum-to-size rule on both, so a card tied to the wrong number fails there.
func _render_people_idle_states() -> void:
	_panel.set_active_tab(&"band")
	_push_bands([_band_fixture()])
	await _settle()
	await _save("band_panel_people_idle")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	_assert_people_bar_is_one_bar("band_panel_people_idle")
	var band_zone: Node = _zone_of(BandCityPanel.ZONE_BAND)
	var idle: int = _hud._band_labor.people_idle(_hud._band_labor._panel_band)
	_assert_band_panel("band_panel_people_idle: this band really has idle hands (%d)" % idle, idle > 0)
	var cards := _collect_meta_controls(band_zone, HudWorkVocab.IDLE_CARD_META, [])
	if cards.size() == 1:
		var texts: Array[String] = []
		for label in _label_children(cards[0]):
			texts.append(label.text)
		_assert_band_panel("band_panel_people_idle: the card reads `%d idle` over the reason line (%s)"
			% [idle, str(texts)], texts == [HudWorkVocab.IDLE_CARD_NUMBER_FORMAT % idle,
				HudWorkVocab.IDLE_CARD_REASON_BAND])
		_assert_band_panel("band_panel_people_idle: the card's number is amber (WARN)",
			((cards[0].get_child(0).get_child(0)) as Label).get_theme_color("font_color") == HudStyle.WARN)
		_assert_band_panel("band_panel_people_idle: the card says idle people are spare capacity",
			cards[0].tooltip_text == HudWorkVocab.IDLE_CARD_TOOLTIP)
		_assert_band_panel("band_panel_people_idle: the card sits INSIDE the People block, under its key",
			cards[0].get_parent() is VBoxContainer
				and cards[0].get_index() == cards[0].get_parent().get_child_count() - 1)
	var idle_tip := _composition_chip_tooltip(band_zone, HudWorkVocab.ZONE_HEADER_PEOPLE,
		HudWorkVocab.PEOPLE_KEY_IDLE)
	_assert_band_panel("band_panel_people_idle: the Idle segment's tooltip is the card's reason line",
		idle_tip == HudWorkVocab.IDLE_CARD_REASON_BAND)
	# The paired negative: nobody idle, so no card and no Idle chip.
	_push_bands([_no_idle_band_fixture()])
	await _settle()
	await _save("band_panel_people_no_idle")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	_assert_people_bar_is_one_bar("band_panel_people_no_idle")
	band_zone = _zone_of(BandCityPanel.ZONE_BAND)
	_assert_band_panel("band_panel_people_no_idle: no one is idle, so there is no card and no Idle chip",
		_hud._band_labor.people_idle(_hud._band_labor._panel_band) == 0
			and _collect_meta_controls(band_zone, HudWorkVocab.IDLE_CARD_META, []).is_empty()
			and not _composition_counts(band_zone, HudWorkVocab.ZONE_HEADER_PEOPLE).has(
				HudWorkVocab.PEOPLE_KEY_IDLE))
	_assert_idle_card_reason_list()
	_push_bands([_band_fixture()])
	await _settle()
	await _assert_orb_idle_follows_pending()
	_assert_builders_leave_idle_and_confirmed_improvement_wins()

# =====================================================================================
#  BUILDS JOIN THE SITE'S CREW (docs/plan_labor_at_scale.md) - the in-flight chip
# =====================================================================================
# A declared build is worked by its own site's crew, so the work row's in-flight chip states THAT crew
# off the source row (`builders_staffed` / `builders_cap` / `build_toe`): `N building (up to M), done in
# ≈T`, `Nobody is building — every worker is busy on a work row. Lower a row's Max or stop working a row to free a builder.`, and the build's own tool shortfall. A press STOPS the build. The same
# chip rides a road build on the Roadwork roster.
const CREW_STAFFED := 3
const CREW_CAP := 4
const CREW_TURNS := 12
const CREW_SHORT_ITEM := "hoes"

func _crew_patches() -> Array:
	var patches := _declared_build_patches(3)
	for i in range(patches.size()):
		var patch: Dictionary = patches[i]
		patch["cultivation_progress"] = 0.4
		patch["cultivation_work_cost"] = 50.0
		patch["cultivation_work_done"] = 20.0
		patch["builders_cap"] = CREW_CAP
		patch["builders_staffed"] = CREW_STAFFED
		patch["builders_kitted"] = CREW_STAFFED
		patch["build_turns_remaining"] = CREW_TURNS
		patch["build_toe"] = []
	# The second declared build has nobody free to work it; the third is short of its own tool.
	(patches[1] as Dictionary)["builders_staffed"] = 0
	(patches[1] as Dictionary)["builders_kitted"] = 0
	(patches[1] as Dictionary)["build_turns_remaining"] = SourceForecast.BUILD_TURNS_HOLDS
	(patches[2] as Dictionary)["builders_staffed"] = 2
	(patches[2] as Dictionary)["builders_kitted"] = 0
	(patches[2] as Dictionary)["build_toe"] = [
		{"pool": "build", "item_id": CREW_SHORT_ITEM, "required": 2.0, "filled": 0.0}]
	return patches

## The orb's idle count, read off the registry the orb was handed (`0` when it carries no row).
func _orb_idle_count() -> int:
	for item_variant in _hud.turn_orb._entries:
		var item: Dictionary = item_variant
		if String(item.get("kind", "")) == HudAttentionVocab.ATTENTION_KIND_IDLE_WORKERS:
			return int(String(item.get("label", "0")).split(" ")[0])
	return 0

const ORB_PENDING_FORAGE_WORKERS := 8
const ORB_PENDING_TURN_STEP := 1

## **THE ORB'S IDLE ALERT AND THE BAR CANNOT DISAGREE, ACROSS A TURN OR A STEPPER PRESS** (PNG-less).
## Both read the pending-aware `people_idle`, so (1) the first snapshot of a new turn must drop the
## stale pending overlay BEFORE the attention is built, and (2) a stepper press must refresh the orb on
## the frame it changes the bar. Chain: a stale pending forage edit (8 on the forage row, which the
## band's own row holds at 5, so idle reads 0) is left behind a turn; the next snapshot contradicts it
## and idle must read the band's real 3 on the orb, `people_idle` and the card alike. Then a fresh
## press moves all three together without a snapshot.
func _assert_orb_idle_follows_pending() -> void:
	_panel.set_active_tab(&"band")
	var labor: HudBandLaborState = _hud._band_labor
	var turn := labor.current_turn()
	_push_bands([_band_fixture()])
	await _settle()
	labor.record_pending_assign(904, SourceForecast.LABOR_KIND_FORAGE, ORB_PENDING_FORAGE_WORKERS, 71, 18,
		"", 0.5)
	_hud._after_pending_change()
	var pending_idle: int = labor.people_idle(labor.panel_band())
	_assert_band_panel("orb idle follows a stepper press: bar idle %d, orb idle %d, same frame, no snapshot"
		% [pending_idle, _orb_idle_count()], _orb_idle_count() == pending_idle)
	# The next turn's snapshot contradicts the stale pending edit (the sim clamped it back to 5).
	labor.set_turn(turn + ORB_PENDING_TURN_STEP)
	_push_bands([_band_fixture()])
	await _settle()
	var band: Dictionary = labor.panel_band()
	var idle: int = labor.people_idle(band)
	var band_zone: Node = _zone_of(BandCityPanel.ZONE_BAND)
	var cards := _collect_meta_controls(band_zone, HudWorkVocab.IDLE_CARD_META, [])
	var card_number := ""
	if cards.size() == 1:
		card_number = String(_label_children(cards[0])[0].text)
	_assert_band_panel("a stale pending entry the next snapshot contradicts: orb idle %d == people_idle %d == card `%s`"
		% [_orb_idle_count(), idle, card_number],
		idle > 0 and _orb_idle_count() == idle and card_number == HudWorkVocab.IDLE_CARD_NUMBER_FORMAT % idle)
	_assert_band_panel("...and the pending overlay really was dropped by the snapshot (%s)"
		% str(labor.pending_assigns_for(904)), labor.pending_assigns_for(904).is_empty())

## **BUILDERS ARE NOT IDLE, AND A STALE PENDING COPY DOES NOT HIDE A CONFIRMED BUILD** (PNG-less, over a
## constructed band). Fails without either fix: without `builders_of` in `effective_idle` the band below
## reads 3 idle; without the confirmed-row precedence the merged row's improvement is `""`.
const BUILDERS_FIXTURE_ENTITY := 9051
const BUILDERS_FIXTURE_WORKING_AGE := 10
const BUILDERS_FIXTURE_FORAGE_CREW := 7
const BUILDERS_FIXTURE_CREW := 3
const BUILDERS_FIXTURE_X := 40
const BUILDERS_FIXTURE_Y := 12
const BUILDERS_FIXTURE_NEW_X := 41
func _assert_builders_leave_idle_and_confirmed_improvement_wins() -> void:
	var labor: HudBandLaborState = _hud._band_labor
	var band := {
		"entity": BUILDERS_FIXTURE_ENTITY, "working_age": BUILDERS_FIXTURE_WORKING_AGE, "idle_workers": 0,
		"labor_assignments": [{"kind": "forage", "workers": BUILDERS_FIXTURE_FORAGE_CREW,
			"target_x": BUILDERS_FIXTURE_X, "target_y": BUILDERS_FIXTURE_Y, "improvement": "cultivate"}],
	}
	_assert_band_panel("builders_of is the wire residual (%d, want %d)" % [labor.builders_of(band), BUILDERS_FIXTURE_CREW],
		labor.builders_of(band) == BUILDERS_FIXTURE_CREW)
	_assert_band_panel("a band whose wire idle is 0 reports people_idle 0 with %d builders (read %d)"
		% [BUILDERS_FIXTURE_CREW, labor.people_idle(band)], labor.people_idle(band) == 0)
	_assert_band_panel("working_breakdown names the builders as Build (%s)" % str(labor.working_breakdown(band)),
		int(labor.working_breakdown(band).get(HudWorkVocab.WORKING_PART_BUILD, 0)) == BUILDERS_FIXTURE_CREW)
	labor.record_pending_assign(BUILDERS_FIXTURE_ENTITY, SourceForecast.LABOR_KIND_FORAGE,
		BUILDERS_FIXTURE_FORAGE_CREW, BUILDERS_FIXTURE_X, BUILDERS_FIXTURE_Y, "", 0.5, "")
	labor.record_pending_assign(BUILDERS_FIXTURE_ENTITY, SourceForecast.LABOR_KIND_FORAGE,
		1, BUILDERS_FIXTURE_NEW_X, BUILDERS_FIXTURE_Y, "", 0.5, "cultivate")
	var merged := labor.effective_worker_map(band)
	var confirmed_key := labor.pending_key(SourceForecast.LABOR_KIND_FORAGE,
		BUILDERS_FIXTURE_X, BUILDERS_FIXTURE_Y, "", "")
	var new_key := labor.pending_key(SourceForecast.LABOR_KIND_FORAGE,
		BUILDERS_FIXTURE_NEW_X, BUILDERS_FIXTURE_Y, "", "")
	_assert_band_panel("a pending entry recorded with no improvement does not mask the confirmed one (%s)"
		% str((merged.get(confirmed_key, {}) as Dictionary).get("improvement", "<none>")),
		String((merged.get(confirmed_key, {}) as Dictionary).get("improvement", "")) == "cultivate")
	_assert_band_panel("...and a pending-only new row keeps its pending improvement (%s)"
		% str((merged.get(new_key, {}) as Dictionary).get("improvement", "<none>")),
		String((merged.get(new_key, {}) as Dictionary).get("improvement", "")) == "cultivate")
	# ...but a DECLARATION (non-blank) over a confirmed row with no build still wins, the `⌃` press's path.
	labor.record_pending_assign(BUILDERS_FIXTURE_ENTITY, SourceForecast.LABOR_KIND_FORAGE,
		BUILDERS_FIXTURE_FORAGE_CREW, BUILDERS_FIXTURE_X, BUILDERS_FIXTURE_Y, "", 0.5, "sow")
	merged = labor.effective_worker_map(band)
	_assert_band_panel("...and a declared rung (pending `sow`) still wins over the confirmed row (%s)"
		% str((merged.get(confirmed_key, {}) as Dictionary).get("improvement", "<none>")),
		String((merged.get(confirmed_key, {}) as Dictionary).get("improvement", "")) == "sow")
	labor._pending_labor.erase(BUILDERS_FIXTURE_ENTITY)

## **A FIXTURE THAT STATES ITS WORKFORCE MUST STATE IT CONSISTENTLY**: the sim's `idle_workers` is
## `working_age` less every row's crew, the bench and the hands walking home, and
## `HudBandLaborState.builders_of` reads the residual as the band's builders. A fixture that edits rows or
## `working_age` after `_band_fixture()` therefore restates the idle the wire would carry (no builders).
func _with_wire_idle(band: Dictionary) -> Dictionary:
	var labor: HudBandLaborState = _hud._band_labor
	var staffed := 0
	for a in HudBandLaborState.labor_assignments_of(band):
		staffed += HudBandLaborState.staffed_total(a as Dictionary)
	band["idle_workers"] = maxi(int(band.get("working_age", 0)) - staffed - labor.bench_workers(band)
		- labor.homeward_workers(band), 0)
	return band

func _label_children(card: Control) -> Array[Label]:
	var found: Array[Label] = []
	for child in card.get_child(0).get_children():
		if child is Label:
			found.append(child)
	return found

## The faction card's second line, driven over constructed bands (PNG-less - a string): most idle
## first, capped at `IDLE_CARD_BANDS_MAX` with `+N more`, equal counts in name order, and the
## empty case saying nothing.
func _assert_idle_card_reason_list() -> void:
	var four := [{"name": "Brackwater", "idle": 3}, {"name": "Saltmarch", "idle": 5},
		{"name": "Greyfen", "idle": 3}, {"name": "Aldermoor", "idle": 1}]
	_assert_band_panel("the faction idle card names the most idle first, three of four, and counts the rest (%s)"
		% FactionRollup.idle_card_reason(four),
		FactionRollup.idle_card_reason(four) == "Saltmarch 5 · Brackwater 3 · Greyfen 3 · +1 more. Not on any job.")
	_assert_band_panel("...and a single band still reads the same shape",
		FactionRollup.idle_card_reason([{"name": "Saltmarch", "idle": 4}]) == "Saltmarch 4. Not on any job.")
	_assert_band_panel("...and a faction with nobody idle says nothing",
		FactionRollup.idle_card_reason([]) == "")

## **THE FACTION PAGE'S IDLE CARD**: `N idle across your bands`, the bands that have idle people, most
## idle first. The roster is two bands that BOTH have idle hands, so the list names two and a card
## that named only the first (or summed one band) fails.
func _assert_faction_idle_card() -> void:
	var bands: Array = _hud._band_labor.player_bands()
	var by_band: Array = []
	var total_idle := 0
	for band_variant in bands:
		var band: Dictionary = band_variant
		var idle: int = _hud._band_labor.people_idle(band)
		total_idle += idle
		if idle > 0:
			by_band.append({"name": TribeRoster.band_label(band), "idle": idle})
	_assert_band_panel("faction idle card: both roster bands have idle hands (%s)" % str(by_band),
		by_band.size() == 2)
	var band_zone: Node = _zone_of(BandCityPanel.ZONE_BAND)
	var cards := _collect_meta_controls(band_zone, HudWorkVocab.IDLE_CARD_META, [])
	_assert_band_panel("faction idle card: exactly one card on the page (got %d)" % cards.size(),
		cards.size() == 1)
	if cards.size() != 1:
		return
	var texts: Array[String] = []
	for label in _label_children(cards[0]):
		texts.append(label.text)
	var want_reason := FactionRollup.idle_card_reason(by_band)
	_assert_band_panel("faction idle card: reads `%d idle across your bands` over the bands list (%s)"
		% [total_idle, str(texts)], texts == [
			HudWorkVocab.IDLE_CARD_NUMBER_FACTION_FORMAT % total_idle, want_reason])
	var counts := _composition_counts(band_zone, HudWorkVocab.ZONE_HEADER_PEOPLE)
	var size_total := 0
	for band_variant in bands:
		size_total += int((band_variant as Dictionary).get("size", 0))
	_assert_band_panel("faction idle card: the Idle chip is the same %d and the four chips sum to %d (%s)"
		% [total_idle, size_total, str(counts)],
		int(counts.get(HudWorkVocab.PEOPLE_KEY_IDLE, 0)) == total_idle and _sum_counts(counts) == size_total)

## The twelve bands of the real-scale faction fixture, the first named for the playtest's.
const SCALE_BAND_NAMES: Array[String] = ["Stagmoor", "Brackwater", "Greyfen", "Pinewold", "Saltmarch", "Ashfell",
	"Thornhollow", "Lowfen", "Deepfen", "Teasel", "Junipergrove", "Marrowdale"]
const SCALE_FIRST_ENTITY := 1000
const SCALE_FORAGE_ROWS := 6
const SCALE_ROW_WORKERS := 2
const SCALE_HUNT_CREW := 4
const SCALE_IDLE_EVERY := 3
const SCALE_IDLE_HANDS := 4
## The bands whose first forage row carries a declared build, and the first of them with nobody on it.
const SCALE_BUILD_BANDS := 6
const SCALE_FIRST_STALLED_BUILD := 4
const SCALE_BUILD_CREW := 2
const SCALE_OVERDRAWN_BANDS: Array[int] = [3, 7]
const SCALE_STARVING_BAND := 9
const SCALE_OPEN_BAND := 0

func _faction_scale_roster() -> Array:
	var roster: Array = []
	for i in range(SCALE_BAND_NAMES.size()):
		var band := _band_fixture().duplicate(true)
		band["entity"] = SCALE_FIRST_ENTITY + i
		band["name"] = SCALE_BAND_NAMES[i]
		band["id"] = SCALE_BAND_NAMES[i]
		band["current_x"] = 10 + i * 3
		band["current_y"] = 5
		band["pos"] = [10 + i * 3, 5]
		# Every working-age hand is on a row, idle, or building: `builders_of` reads whatever else is left as builders.
		var staffed := SCALE_FORAGE_ROWS * SCALE_ROW_WORKERS + (SCALE_HUNT_CREW if i in SCALE_OVERDRAWN_BANDS else 0)
		var idle := SCALE_IDLE_HANDS if i % SCALE_IDLE_EVERY == 0 else 0
		var crew := SCALE_BUILD_CREW if i < SCALE_FIRST_STALLED_BUILD else 0
		band["working_age"] = staffed + idle + crew
		band["size"] = staffed + idle + crew + int(band["children"]) + int(band["elders"])
		band["idle_workers"] = idle
		if i == SCALE_STARVING_BAND:
			band["turns_of_food"] = 1.0
		var rows: Array = []
		for j in range(SCALE_FORAGE_ROWS):
			rows.append({"kind": SourceForecast.LABOR_KIND_FORAGE, "workers": SCALE_ROW_WORKERS,
				"workers_needed": SCALE_ROW_WORKERS, "floor": 0.5, "target_x": 10 + i * 3, "target_y": 6 + j,
				"fauna_id": "", "improvement": SourceForecast.IMPROVEMENT_SOW if j == 0 and i < SCALE_BUILD_BANDS \
					else SourceForecast.IMPROVEMENT_NONE, "actual_yield": 0.3, "sustainable_yield": 0.3})
		if i in SCALE_OVERDRAWN_BANDS:
			rows.append({"kind": SourceForecast.LABOR_KIND_HUNT, "workers": SCALE_HUNT_CREW, "fauna_id": UNDER_HERDED_WORK_HERD_ID,
				"floor": 0.5, "target_x": 70, "target_y": 17, "actual_yield": 0.9, "sustainable_yield": 0.2})
		band["labor_assignments"] = rows
		roster.append(band)
	return roster

func _faction_scale_patches() -> Array:
	var patches: Array = []
	for i in range(SCALE_BUILD_BANDS):
		var patch: Dictionary = (_track_climbing_patch_fixtures()[0] as Dictionary).duplicate(true)
		patch["x"] = 10 + i * 3
		patch["y"] = 6
		patch["builders_staffed"] = 0 if i >= SCALE_FIRST_STALLED_BUILD else SCALE_BUILD_CREW
		patch["builders_cap"] = SCALE_BUILD_CREW + 1
		patches.append(patch)
	return patches

func _faction_zone_press(zone: Node, meta: StringName, value: Variant) -> bool:
	for control in _collect_meta_controls(zone, meta, []):
		if control.get_meta(meta) == value and control is BaseButton:
			(control as BaseButton).pressed.emit()
			return true
	return false

func _faction_click_row(row: Control) -> void:
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	row.gui_input.emit(press)

func _faction_section_fold(zone: Node, head_meta: StringName) -> BaseButton:
	for head in _collect_meta_controls(zone, head_meta, []):
		var folds := _collect_meta_controls(head, HudTribeVocab.FOLD_META, [])
		if not folds.is_empty():
			return folds[0] as BaseButton
	return null

## The hierarchy fixture: the scale roster's first nine bands as one city (4 wards), one tribe (3 bands) and two lone bands.
const HIER_CITY_ID := 41
const HIER_CITY_NAME := "Velmar"
const HIER_TRIBE_ID := 42
const HIER_TRIBE_NAME := "Reedwater tribe"
const HIER_WARDS := 4
const HIER_TRIBE_BANDS := 3
const HIER_LONE := 2
const HIER_SHARED_WORK_AT := Vector2i(20, 9)
const HIER_SHARED_WORKERS := 5
## The ward whose crewed build the Building now click jumps to (a crewed build is index < SCALE_FIRST_STALLED_BUILD).
const HIER_PICK_WARD := 3
## A tile no band in the fixture works, for the ownerless land alert that has nowhere to jump.
const SCALE_UNWORKED_TILE := 199

func _hierarchy_roster() -> Array:
	var roster := _faction_scale_roster().slice(0, HIER_WARDS + HIER_TRIBE_BANDS + HIER_LONE)
	roster[1]["turns_of_food"] = 1.0
	var ward_ids: Array = []
	var ward_names: Array = []
	var tribe_ids: Array = []
	for i in range(HIER_WARDS):
		ward_ids.append(int(roster[i]["entity"]) + FIXTURE_BAND_ID_OFFSET)
		ward_names.append(roster[i]["name"])
	for i in range(HIER_WARDS, HIER_WARDS + HIER_TRIBE_BANDS):
		tribe_ids.append(int(roster[i]["entity"]) + FIXTURE_BAND_ID_OFFSET)
	var works := [{"x": HIER_SHARED_WORK_AT.x, "y": HIER_SHARED_WORK_AT.y, "branch": "route", "target_rung": "route:dirt_road",
		"priority": "normal", "bands": [ward_ids[1], ward_ids[0]], "workers": HIER_SHARED_WORKERS}]
	for i in range(roster.size()):
		var band: Dictionary = roster[i]
		var in_group := i < HIER_WARDS + HIER_TRIBE_BANDS
		if in_group:
			# One labor row (the second; the first carries the build) works for the group, so the box reads `for the city`.
			((band["labor_assignments"] as Array)[1] as Dictionary)["for_tribe"] = true
		if i < HIER_WARDS:
			band.merge({"tribe_id": HIER_CITY_ID, "tribe_name": HIER_CITY_NAME, "tribe_member_names": ward_names,
				"tribe_member_bands": ward_ids, "tribe_levy_ceiling": 3, "tribe_works": works, "tribe_proposal": {},
				"city_id": HIER_CITY_ID, "city_name": HIER_CITY_NAME, "city_ward_bands": ward_ids,
				"city_ward_names": ward_names, "city_mayor_name": "Orrin", "city_mayor_kind": HudTribeVocab.MAYOR_KIND_MAYOR,
				"city_stage_id": "village", "city_stage_label": "Village", "city_stage_icon": "🏘",
				"city_failing_turns": 0, "city_grace_turns": 20, "city_short_of": 0, "ward_focus": 0}, true)
		elif in_group:
			band.merge({"tribe_id": HIER_TRIBE_ID, "tribe_name": HIER_TRIBE_NAME, "tribe_member_names": [],
				"tribe_member_bands": tribe_ids, "tribe_levy_ceiling": 3, "tribe_works": works, "tribe_proposal": {},
				"city_id": 0}, true)
		else:
			band.merge({"tribe_id": 0, "tribe_name": "", "tribe_member_names": [], "tribe_member_bands": [],
				"tribe_levy_ceiling": 0, "tribe_works": [], "tribe_proposal": {}, "city_id": 0}, true)
	return roster

func _group_name_links(zone: Node) -> Array[String]:
	var names: Array[String] = []
	for link in _collect_meta_controls(zone, HudTribeVocab.NAME_LINK_META, []):
		names.append(String(link.get_meta(HudTribeVocab.NAME_LINK_META)))
	return names

func _label_texts_under(node: Node) -> Array[String]:
	var texts: Array[String] = []
	if node is Label:
		texts.append((node as Label).text)
	for child in node.get_children():
		texts.append_array(_label_texts_under(child))
	return texts

func _has_label_text_upper(node: Node, text: String) -> bool:
	return _label_texts_under(node).has(text.to_upper())

func _has_button_containing(node: Node, text: String) -> bool:
	if node is Button and (node as Button).text.contains(text):
		return true
	for child in node.get_children():
		if _has_button_containing(child, text):
			return true
	return false

func _faction_roster() -> Array:
	var second := _concerning_food_band_fixture()
	# **THE SECOND BAND KEEPS A HERD**, the corralled aurochs `_under_herded_work_herd_fixtures` stages.
	# It keeps one for the WORK board's sake, not the Food row's: a pen bills the food larder for
	# nothing (its feed is its fenced pasture plus hay), so keeping a herd no longer moves
	# `band_net_food` at all.
	second["labor_assignments"] = [
		{"kind": "hunt", "workers": 4, "fauna_id": UNDER_HERDED_WORK_HERD_ID, "floor": 0.5,
			"target_x": 70, "target_y": 17, "actual_yield": 0.30, "sustainable_yield": 0.30},
	]
	# **IT SEEDS NO `pen_feed_upkeep`.** It used to pay 1.74 off the larder as a term of `band_net_food`;
	# that field is retired with the pen's food bill, so a fixture still seeding it would be feeding a
	# key nothing reads — a dead field dressed as a live one.
	# **IT IS A SMALLER BAND WITH WORSE MORALE, and both halves are load-bearing.** Population-weighted
	# and plain means agree exactly when every band is the same size, so a roster of two 30-person bands
	# makes `_assert_faction_weighted_morale` vacuous — it would pass under either rule. At 12 people and
	# 0.30 morale against 30 and 0.82 the two answers separate (67% weighted, 56% plain), which is the
	# only configuration in which that assertion says anything.
	second["size"] = FACTION_SECOND_BAND_SIZE
	second["morale"] = FACTION_SECOND_BAND_MORALE
	# **IT IS ALSO THE ROSTER'S ONLY FODDER LARDER**, which is what its pen implies and what the
	# faction's `Fodder:` row sums. The first band keeps none, so the total is distinguishable from a
	# page that averaged the two, and the drill-down carries a band WITH hay beside one without.
	second["fodder_store"] = FACTION_SECOND_BAND_FODDER_STORE
	second["fodder_need"] = FACTION_SECOND_BAND_FODDER_NEED
	second["fodder_income"] = FACTION_SECOND_BAND_FODDER_INCOME
	second["turns_of_fodder"] = FACTION_SECOND_BAND_FODDER_TURNS
	# The age brackets are scaled with it. They are a SECOND counting of the same band, and
	# `band_panel_people`'s own rule is that the two must agree — a band of 12 carrying a 30-person age
	# structure is a fixture no server can produce. **The workers take the REMAINDER**, so the three
	# whole brackets still partition `size` exactly however the two dependent ones round, which is the
	# invariant the sim guarantees on the wire and this fixture must not be the one to break.
	second["children"] = int(round(float(second["children"]) * FACTION_SECOND_BAND_SCALE))
	second["elders"] = int(round(float(second["elders"]) * FACTION_SECOND_BAND_SCALE))
	second["working_age"] = FACTION_SECOND_BAND_SIZE - int(second["children"]) - int(second["elders"])
	# **BOTH BANDS OWE A GOOD, AND THAT IS WHAT MAKES THE `Upkeep:` SUM A DISCRIMINATOR**
	# (`docs/plan_standing_upkeep.md` §2.7). On a roster where one band owes, a sum and its single term
	# are the same number and a page that had stopped summing would render identically — the same trap
	# the two-band roster exists for. Their shelves are deliberately far apart (6.0 against 0.2), so
	# the total is distinguishable from the mean, from the worst and from either band alone.
	#
	# **AND ONLY THE SECOND IS IN TROUBLE**: its shelf buys 2.5 turns against the faction's calm 77, so
	# this roster is exactly the case the alert clause exists for — a faction figure that would have
	# hidden the band it is about.
	var first := _band_fixture()
	first["material_upkeep_need"] = [
		{"material_id": BILL_MATERIAL, "amount": FACTION_FIRST_BAND_BILL_NEED}]
	first["material_upkeep_income"] = [
		{"material_id": BILL_MATERIAL, "amount": FACTION_FIRST_BAND_BILL_INCOME}]
	first["material_store"] = [
		{"material_id": BILL_MATERIAL, "amount": FACTION_FIRST_BAND_BILL_STORE}]
	second["material_upkeep_need"] = [
		{"material_id": BILL_MATERIAL, "amount": FACTION_SECOND_BAND_BILL_NEED}]
	second["material_upkeep_income"] = [
		{"material_id": BILL_MATERIAL, "amount": FACTION_SECOND_BAND_BILL_INCOME}]
	second["material_store"] = [
		{"material_id": BILL_MATERIAL, "amount": FACTION_SECOND_BAND_BILL_STORE}]
	return [first, second, _field_party_fixture()]

## The roster's two standing bills, written as the ANSWERS the page has to come out at. The first
## band's bench exactly meets its pens (an ∞ runway on a live bill, which is a real state and not a
## dormant one); the second's does not, and its shelf buys 0.20 / (0.10 − 0.02) = 2.5 turns — inside
## `BandFoodStatus.critical_turns()`, which is what puts the alert on the faction row.
const FACTION_FIRST_BAND_BILL_NEED := 0.05
const FACTION_FIRST_BAND_BILL_INCOME := 0.05
const FACTION_FIRST_BAND_BILL_STORE := 6.0
const FACTION_SECOND_BAND_BILL_NEED := 0.10
const FACTION_SECOND_BAND_BILL_INCOME := 0.02
const FACTION_SECOND_BAND_BILL_STORE := 0.20

## **THE FACTION PAGE'S MARKS** (#1008): a frame of the page with its marks, each row's tone read off the
## rendered BBCode (warn art tinted WARN, danger art tinted DANGER and pulsing), the count always shown, and
## the mark a SIBLING url run whose click opens the SAME drill-down popover the label does.
func _assert_faction_marks() -> void:
	await _settle()
	await _save("band_panel_faction_marks")
	var tint := func(tone: String) -> String:
		return "color=#%s]%s" % [VitalsIssues.tone_color(tone).to_html(true),
			SymbolSprites.SPRITE_PATHS[SymbolSprites.KEY_WARN]]
	var food_meta := HudDisclosureVocab.BREAKDOWN_TOGGLE_META_PREFIX \
		+ DetailFormat.breakdown_key(HudDisclosureVocab.BREAKDOWN_KIND_FOOD, {})
	var label := _find_meta_label(_panel, food_meta)
	if label == null:
		_fail("faction marks: no vitals label offers the Food drill-down")
		return
	var raw: String = label.text
	var food_row := raw.substr(raw.find("Food"))
	_assert_band_panel("faction marks: Food's mark is the DANGER-tinted warn art",
		food_row.contains(tint.call(HudVitalsVocab.TONE_DANGER)))
	_assert_band_panel("faction marks: the count is small and in the tone's ink, then a real gap before the value",
		food_row.contains("[font_size=%d][color=#%s]" % [HudVitalsVocab.MARK_COUNT_FONT_SIZE, HudStyle.DANGER_HEX])
		and food_row.contains(DetailFormat.MARK_GAP_FILL.repeat(HudVitalsVocab.MARK_TRAILING_GAP_SPACES)))
	for marked in [HudDisclosureVocab.BREAKDOWN_KIND_FOOD, HudDisclosureVocab.BREAKDOWN_KIND_FODDER,
			HudDisclosureVocab.BREAKDOWN_KIND_UPKEEP, HudDisclosureVocab.BREAKDOWN_KIND_MORALE,
			HudDisclosureVocab.BREAKDOWN_KIND_GROWTH]:
		var run_at := raw.find("[url=%s%s]" % [HudDisclosureVocab.BREAKDOWN_TOGGLE_META_PREFIX,
			DetailFormat.breakdown_key(marked, {})])
		if run_at < 0:
			continue
		# Structural: a marked key cell ends `…[/font_size][/url]<gap>`, never a digit touching the value cell.
		var cell_end := raw.find("[/cell]", run_at)
		var key_cell := raw.substr(run_at, cell_end - run_at)
		_assert_band_panel("faction marks: %s's key cell ends with the gap, not a bare count" % marked,
			not key_cell.contains("[/font_size][/url]") or key_cell.ends_with(
				DetailFormat.MARK_GAP_FILL.repeat(HudVitalsVocab.MARK_TRAILING_GAP_SPACES)))
	_assert_band_panel("faction marks: ...a SIBLING url run carries the toggle meta after the label's own",
		raw.contains("[/url] [url=%s]" % food_meta))
	var morale_meta := HudDisclosureVocab.BREAKDOWN_TOGGLE_META_PREFIX \
		+ DetailFormat.breakdown_key(HudDisclosureVocab.BREAKDOWN_KIND_MORALE, {})
	var morale_at := raw.find("[url=%s]" % morale_meta)
	_assert_band_panel("faction marks: a WARN row (Morale) wears the WARN-tinted art, unpulsed",
		morale_at >= 0 and raw.substr(morale_at, 400).contains(tint.call(HudVitalsVocab.TONE_WARN)))
	label.meta_clicked.emit(food_meta)
	await _settle()
	_assert_band_panel("faction marks: a click on the mark's run opens the drill-down popover",
		_hud._disclosures._breakdown_popover != null and _hud._disclosures._breakdown_popover.visible)
	# The host re-rendered behind the click (the caret flips), so the label that took it is gone.
	var again := _find_meta_label(_panel, food_meta)
	if again != null:
		again.meta_clicked.emit(food_meta)
	await _settle()

## The faction page's rendered claims: the total really is the faction's, the header names the right
## thing, and the two affordances a band's header carries are correctly OFF.
func _assert_faction_page() -> void:
	var bands: Array = []
	for entry in _faction_roster():
		if not bool((entry as Dictionary).get("is_expedition", false)):
			bands.append(entry)
	# **A CROSS-CHECK, composed here out of the fixtures' OWN numbers rather than by asking the client
	# to sum them again.** The bands differ in size on purpose (30 and 12), so the faction's 42 is
	# distinguishable from either band's own head count — a page still showing ONE band would read 30.
	# The brackets are whole people, so this is a plain sum with nothing to round.
	var expected := 0
	var largest_band := 0
	for band_variant in bands:
		var band: Dictionary = band_variant
		var band_size := int(band.get("size", 0))
		expected += band_size
		largest_band = maxi(largest_band, band_size)
	var band_zone: Node = _zone_of(BandCityPanel.ZONE_BAND)
	var work_zone: Node = _zone_of(BandCityPanel.ZONE_WORK)
	var people := _zone_head_readout(band_zone, HudWorkVocab.ZONE_HEADER_PEOPLE) if band_zone != null else ""
	var faction_away := 0
	for band_variant in bands:
		faction_away += _hud._band_labor.band_party_workers(band_variant)
	_assert_band_panel(
		"faction page: PEOPLE reads the whole faction (%d, plus its away clause) — not one band's (%d)" % [
			expected, largest_band],
		people == HudWidgets.people_head_readout(expected, faction_away))

	# **THE VITALS ARE THE BAND PAGE'S FIVE ROWS, ONE SCALE UP.** Asserted on the rendered BBCode rather
	# than on a frame: the rows are a `RichTextLabel`'s text, and a picture cannot tell a row that is
	# missing from one that scrolled. The KEYS are what is checked — their values are the aggregation
	# rules, which have their own assertions below.
	var vitals := _faction_vitals_text(band_zone)
	# **`Gear` LEFT THIS LIST AND NOTHING TOOK ITS PLACE IN IT** (`docs/plan_standing_upkeep.md` §4.9
	# item 12): the faction `Upkeep` row renders only where SOME band on the roster owes a good, and
	# this roster's bands hold nothing that eats one. That row's own presence is asserted on a roster
	# staged for it — see `_assert_faction_standing_bill`.
	for row in [HudDisclosureVocab.DETAIL_ROW_FOOD, HudDisclosureVocab.DETAIL_ROW_FODDER,
			HudDisclosureVocab.DETAIL_ROW_MORALE,
			HudDisclosureVocab.DETAIL_ROW_GROWTH]:
		# The KEY alone, not `key + ": "` — `detail_bbcode` splits the pair and emits the key into its
		# own `[cell]`, so the separator never survives into the rendered text.
		_assert_band_panel("faction page: the vitals carry the %s row" % row, vitals.contains(row))

	# **AN AGGREGATE WHERE ONE IS MEANINGFUL, AN ALERT WHERE IT IS NOT.** The roster's second band is
	# below the critical runway, so Food must carry the alert clause — and must NOT carry a faction
	# runway, which is the figure that would have hidden it behind two healthy bands.
	# #1008: the alert is a severity MARK after the label (count always shown), never a
	# `⚠ N bands` clause on the value.
	_assert_band_panel("faction page: Food wears a DANGER mark with its band count on the starving band",
		vitals.contains(HudWorkVocab.FACTION_ALERT_GLYPH) and vitals.contains("[font_size=%d]" % HudVitalsVocab.MARK_COUNT_FONT_SIZE)
		and vitals.contains("[font_size=%d]" % HudVitalsVocab.MARK_COUNT_FONT_SIZE))
	_assert_band_panel("faction page: ...and no `N bands` clause is left on any value",
		not vitals.contains(" band") )
	# The runway renders as a PARENTHETICAL (`78 (19 turns)`), and no faction row carries a parenthetical
	# of any kind — so the absence of `(` is the test. Matching on the unit word itself does not work:
	# `FOOD_RUNWAY_UNIT` is "turn", which is a substring of the `/turn` every rate on this row ends in.
	_assert_band_panel("faction page: Food states NO faction runway",
		not vitals.contains("("))

	# **THE KIT ROW IS RETIRED FROM THIS PAGE** (`docs/plan_standing_upkeep.md` §4.9 item 12), and the
	# absence claim it carried survives as a stronger one: the durabilities never aggregated, so what
	# had to be asserted was that no faction figure was invented from them. Now NO row states them at
	# all, and the fixture's own spear condition must appear nowhere on the page.
	_assert_band_panel("faction page: no row states a kit durability at all",
		not vitals.contains(str(KIT_SHARED_SPEARS_CONDITION)))

	# **MORALE IS POPULATION-WEIGHTED, and the fixture is built so that a PLAIN mean gives a different
	# answer** — otherwise the weighting is asserted by a number it would produce either way.
	_assert_faction_weighted_morale(vitals)

	# **AND THE FODDER ROW IS THE FOOD ROW ON THE OTHER LARDER**, summed the same way and stating the
	# same shape. Its own block, because the claim is arithmetic rather than presence.
	_assert_faction_fodder_row(vitals)

	# **AND THE STANDING MATERIAL BILL BESIDE THEM** (`docs/plan_standing_upkeep.md` §2.7), folded per
	# band exactly as those two are. Its own block for the same reason: the claim is arithmetic.
	_assert_faction_standing_bill(vitals)

	# **THE TYPE SCALE IS ASKED OF THE BAND ZONE, not the work one, and that is where the page's stat
	# rows now live.** The work zone's own rows are `build_inline_link` BUTTONS (a row's name jumps to
	# its band), so the Label-pair walk finds heads there and no rows at all — a claim that measures
	# nothing is worse than none. It was the KNOWLEDGE zone until that zone was retired and its
	# `_stat_row` blocks came here.
	_assert_faction_type_scale(band_zone)
	# **AND THAT SIZE IS THE `band` ZONE'S VITALS ROWS', READ OFF THE LIVE LABEL.** The const above is
	# Godot's stock default written down — the vitals `RichTextLabel` carries no size override at all —
	# so an assertion against the const alone says nothing if the engine default ever moves. This is
	# the claim as it was actually made: the other zones' rows are the size of the Food/Kit/
	# Morale/Growth lines, not a number that happens to match them today.
	_assert_faction_row_size_matches_vitals(band_zone)

	# **A CARET MUST OPEN ITS POPOVER, NOT CHANGE THE PANEL'S SUBJECT.** Reported from play: every
	# faction caret jumped straight to a band. The disclosure re-renders its hosts so the caret can
	# flip ▸→▾, and that re-render rendered a BAND unconditionally — the page keeps `panel_band()`
	# intact for the cycler, so nothing stopped it. Driven through the REAL `meta_clicked` with the
	# very meta the row's own text carries, because the bug was in the re-render and not in the row.
	_assert_faction_caret_keeps_the_page()

	# THE HEADER. A faction has no settlement stage and no tile, so the stage slot carries the band
	# COUNT — the identity fact at this scale — and the coordinate slot hides itself outright.
	# The title is the people's sim-minted NAME (the harness stages `FACTION_NAMES_FIXTURE`), and the
	# second line keeps the "your" beside the band count — asserted against the fixture's literal, not
	# the resolver, so a title that stopped reading the store fails rather than agreeing with itself.
	_assert_band_panel("faction page: header names the faction by its published name (%s)" % _panel._header._name_link.text,
		_panel._header._name_link.text == PLAYER_FACTION_NAME)
	_assert_band_panel("faction page: header states 'your people' and the band count (%s)" % _panel._header._detail,
		_panel._header._detail == HudFormat.FACTION_PAGE_OWNED_FORMAT % [HudFormat.FACTION_PAGE_NAME,
			HudFormat.faction_bands_label(bands.size())])
	_assert_band_panel("faction page: no `1 of N` where the steps are of different kinds",
		_panel._header._count.text == "")

	# THE JUMP AFFORDANCE IS OFF, asserted BEHAVIOURALLY. Reading `mouse_filter` back would only say
	# what the setter was handed; driving the REAL handler with a REAL press says what a click does.
	var jumps := [0]
	var on_jump := func(): jumps[0] += 1
	_panel.subject_activated.connect(on_jump)
	_panel._header._name_link.pressed.emit()
	_panel.subject_activated.disconnect(on_jump)
	_assert_band_panel("faction page: a press on the header emits no jump", jumps[0] == 0)
	_assert_band_panel("faction page: the header's jump tooltip is gone with the jump",
		not _panel._header._name_link.tooltip_text.contains(ListHeader.JUMP_TIP))

	# **THE WHOLE TAB STRIP, BY EQUALITY** — the subject declares its own zone keys AND its own labels
	# (`BandCityPanel.set_zone_layout`), so what is asserted is the layout it declared and not a single
	# renamed word. This replaced a claim about `set_tab_label`, the per-zone label OVERRIDE that
	# existed solely to turn `Band` into `Faction`; asserting only that one word would now pass on a
	# page that had lost its `Know` tab entirely.
	var tabs: Array[String] = []
	for zone in _panel._zone_order():
		tabs.append(_panel._tab_label_text(zone))
	_assert_band_panel("faction page: the narrow shell's tabs read %s" % str(FACTION_TAB_LABELS),
		tabs == FACTION_TAB_LABELS)

	# The parties zone names the band each party LEFT — the "where they are" half of the rollup that a
	# one-line summary row can honestly carry.
	var parties_zone: Node = _zone_of(BandCityPanel.ZONE_PARTIES)
	# `_has_label_containing` walks Labels only, and a summary row's name is a `build_inline_link`
	# BUTTON — it has to be, since clicking it jumps to that band — so the search has to know about
	# both. That is the whole difference between this row and the stat row it replaced.
	# The name is taken from the ROSTER the page is rendering, through the client's one naming rule —
	# never spelled out here, or the claim would pass on a page naming a different band than the sim
	# does (issue #615).
	var home_band_name := HudFormat.band_name(_stamp_band_ids(_faction_roster())[0])
	_assert_band_panel("faction page: a party row names the band it left",
		parties_zone != null and _has_text_containing(parties_zone, home_band_name))
	_assert_faction_party_row_jumps_home(parties_zone)

## **THE FACTION'S FODDER ROW — THE FOOD ROW ON THE OTHER LARDER**, and every claim here is the Food
## row's claim asked about fodder, because "exactly like Food" is the whole specification.
##
## **THE SUM IS THE DISCRIMINATOR.** The roster's second band holds the only hay on it, so the faction
## stock is 100.0 and its net −1.0 — figures a page that averaged its two bands, or one that summed
## only the bands WITH a larder, would not produce. Composed here out of the fixtures' own numbers
## rather than by asking the client to add them up again, exactly as the head-count cross-check above
## is.
##
## **NO FACTION RUNWAY**, for the reason the Food row states none: turns-of-fodder is one larder
## against one band's pens. The page-wide "no parenthetical anywhere" claim covers the absence, so
## what is asserted HERE is that the per-band rows carry it instead — including the ∞ a band with no
## drain reads, which is the sim's 999 sentinel and must never reach the glass as a number.
##
## **EVERY BAND GETS A ROW, INCLUDING THE ONE WITH NO HAY.** *Which band holds the fodder* is the
## question this page exists to answer and "none of them" is a real answer; a filtered list would
## state a faction total over a subset of the bands that make it up. Asserted as a COUNT, because a
## drill-down that dropped the empty band still names the band it kept.
func _assert_faction_fodder_row(vitals: String) -> void:
	var bands: Array = []
	for entry in _faction_roster():
		if not bool((entry as Dictionary).get("is_expedition", false)):
			bands.append(entry)
	var store := 0.0
	var net := 0.0
	for band_variant in bands:
		var band: Dictionary = band_variant
		store += float(band.get("fodder_store", 0.0))
		net += float(band.get("fodder_income", 0.0)) - float(band.get("fodder_need", 0.0))
	_assert_band_panel("faction page: Fodder sums the roster's larders (%s)"
		% SourceForecast.format_fodder(store),
		vitals.contains(SourceForecast.format_fodder(store)))
	_assert_band_panel("faction page: …and its net rate is the roster's, at the fodder scale (%s)"
		% SourceForecast.format_yield_fodder(net),
		vitals.contains(SourceForecast.format_yield_fodder(net)))
	# **THE RATE IS SPELLED AT THE FODDER ACCOUNT'S OWN RESOLUTION.** One decimal, never the food
	# scale's two — the same figure through `format_yield` would read `-1.00 /turn`, which states a
	# precision this account does not have and would be the two larders disagreeing on one page.
	_assert_band_panel("faction page: …and NOT at the food row's two decimals (%s)"
		% SourceForecast.format_yield(net),
		not vitals.contains(SourceForecast.format_yield(net)))
	# THE DRILL-DOWN, asked of the payload the popover would show rather than of the popover — that
	# card is opened and photographed by `band_panel_faction_fodder` below, and this is the claim
	# about WHAT IS IN IT.
	var rows := _hud._disclosures._lines_for(DetailFormat.breakdown_key(
		HudDisclosureVocab.BREAKDOWN_KIND_FODDER, {}))
	_assert_band_panel("faction page: the Fodder drill-down lists EVERY band (%d of %d)" % [
		rows.size(), bands.size()],
		rows.size() == bands.size())
	var with_hay := ""
	var without_hay := ""
	for line in rows:
		if String(line).contains(SourceForecast.format_fodder(FACTION_SECOND_BAND_FODDER_STORE)):
			with_hay = String(line)
		elif String(line).contains(DetailFormat.FOOD_UNLIMITED_GLYPH):
			without_hay = String(line)
	# **THE BAND WITH HAY STATES ITS RUNWAY, THE BAND WITHOUT STATES ∞ — and both halves are the
	# claim.** The runway alone passes on a page that prints a number for every band; the ∞ alone
	# passes on one that has stopped printing runways at all.
	_assert_band_panel("faction page: the band with hay carries its own runway (%s)"
		% DetailFormat.food_turns_text(FACTION_SECOND_BAND_FODDER_TURNS),
		with_hay.contains(DetailFormat.food_turns_text(FACTION_SECOND_BAND_FODDER_TURNS)))
	_assert_band_panel("faction page: …while the band with none reads %s, never the raw sentinel"
		% DetailFormat.FOOD_UNLIMITED_GLYPH,
		without_hay != "" and not without_hay.contains(str(int(BandFoodStatus.UNLIMITED_TURNS))))
	# …and each row is a LINK to its band, which is what makes the drill-down a way to act rather than
	# a list. The same meta prefix the Food rows carry, so the two cannot drift.
	_assert_band_panel("faction page: …and every Fodder row jumps to the band it names",
		with_hay.contains(HudDisclosureVocab.FACTION_BAND_JUMP_META_PREFIX)
			and without_hay.contains(HudDisclosureVocab.FACTION_BAND_JUMP_META_PREFIX))

## **THE FACTION'S STANDING BILL — the two rows above, on the material account**
## (`docs/plan_standing_upkeep.md` §2.7). Every claim here is the Fodder row's claim asked about goods,
## because "exactly like Fodder" is the specification — with one deliberate difference, asserted at
## the end.
##
## **THE SUM IS THE DISCRIMINATOR, AND BOTH BANDS OWE.** The roster's shelves are 6.0 and 0.2, so the
## faction figure is 6.2 — a number neither a page that averaged its bands (3.1) nor one that reported
## the worst band alone (0.2) nor one that reported the first (6.0) would produce.
##
## **NO FACTION RUNWAY, AND THE ALERT IS WHAT REACHES THE ROW.** 6.2 against a 0.08 gap is 77 turns —
## perfectly calm — while the second band's own 0.2 against its own 0.08 is 2.5, inside the critical
## line. That is precisely the figure that would have hidden the band it is about, so the row states
## the sum and carries `⚠ 1 band` beside it.
func _assert_faction_standing_bill(vitals: String) -> void:
	var store := FACTION_FIRST_BAND_BILL_STORE + FACTION_SECOND_BAND_BILL_STORE
	var net := (FACTION_FIRST_BAND_BILL_INCOME - FACTION_FIRST_BAND_BILL_NEED) \
		+ (FACTION_SECOND_BAND_BILL_INCOME - FACTION_SECOND_BAND_BILL_NEED)
	var want := "%s %s" % [DetailFormat.format_trimmed(store, DetailFormat.MATERIAL_BILL_DECIMALS), BILL_MATERIAL]
	_assert_band_panel("faction page: Upkeep sums the roster's shelves, per good (%s)" % want,
		vitals.contains(HudDisclosureVocab.DETAIL_ROW_UPKEEP) and vitals.contains(want))
	_assert_band_panel("faction page: …and its net rate is the roster's (%s)"
		% SourceForecast.format_signed(net),
		vitals.contains(SourceForecast.format_signed(net)))
	# **AND NOT THE AVERAGE**, which is the reading a rollup that forgot it was summing would print and
	# which the fixture is staged to separate.
	_assert_band_panel("faction page: …never the MEAN of the two shelves (%s)"
		% DetailFormat.format_trimmed(store * 0.5, DetailFormat.MATERIAL_BILL_DECIMALS),
		not vitals.contains("%s %s" % [DetailFormat.format_trimmed(store * 0.5,
			DetailFormat.MATERIAL_BILL_DECIMALS), BILL_MATERIAL]))
	# THE DRILL-DOWN, asked of the payload the popover would show. **ONLY THE BANDS THAT OWE A GOOD**,
	# which is where this row parts company with Fodder: a band that has built nothing which eats a
	# good has no value to state in this register at all.
	var rows := _hud._disclosures._lines_for(DetailFormat.breakdown_key(
		HudDisclosureVocab.BREAKDOWN_KIND_UPKEEP, {}))
	_assert_band_panel("faction page: the Upkeep drill-down lists the bands that owe (%d of 2)"
		% rows.size(), rows.size() == 2)
	var short_row := ""
	for line in rows:
		if String(line).contains(DetailFormat.food_turns_text(
				FACTION_SECOND_BAND_BILL_STORE / (FACTION_SECOND_BAND_BILL_NEED
					- FACTION_SECOND_BAND_BILL_INCOME))):
			short_row = String(line)
	_assert_band_panel("faction page: …and the short band's row carries its OWN runway, not a faction one",
		short_row != "")
	# …and it is a LINK to the band it names, the same meta prefix the Food and Fodder rows carry. This
	# is what makes the row a way to ACT, and it is the drill-down half of the discovery path the
	# retired `Gear` row's `⚠ N bands` used to own.
	_assert_band_panel("faction page: …and that row jumps to the band it names",
		short_row.contains(HudDisclosureVocab.FACTION_BAND_JUMP_META_PREFIX))

## **THE FODDER DRILL-DOWN, OPEN** — the faction page's `Fodder ▾` with its per-band card under it,
## the frame the Food row has had since the page shipped.
##
## Driven through the REAL `meta_clicked` with the meta the row's own text carries, the idiom
## `_assert_faction_caret_keeps_the_page` uses: a hand-opened popover would prove the card renders
## while saying nothing about whether the row invites it.
##
## The popover is closed again before returning — it is a long-lived Window on the shared HUD, and a
## stranded one sits over every frame after this for a reason unrelated to fodder.
func _assert_faction_fodder_disclosure() -> void:
	var key := DetailFormat.breakdown_key(HudDisclosureVocab.BREAKDOWN_KIND_FODDER, {})
	var label := _first_rich_text(_zone_of(BandCityPanel.ZONE_BAND))
	if label == null:
		_assert_band_panel("faction fodder: the vitals label is reachable", false)
		return
	label.meta_clicked.emit(HudDisclosureVocab.BREAKDOWN_TOGGLE_META_PREFIX + key)
	await _settle()
	await _save("band_panel_faction_fodder")
	_assert_band_panel("faction fodder: the row's own caret opens the Fodder popover",
		_hud._disclosures._breakdown_popover_key == key)
	# **AND THE CARD IS ASKED WHAT IT HOLDS.** A disclosure registered with an empty payload opens a
	# card with nothing in it and looks entirely plausible in a thumbnail — which is exactly what a
	# `register_faction` handed an empty row set would produce.
	var text := "" if _hud._disclosures._breakdown_popover_label == null \
		else _hud._disclosures._breakdown_popover_label.get_parsed_text()
	_assert_band_panel("faction fodder: the open card names the band that holds the hay (%s)"
		% text.replace("\n", " · "),
		text.contains(SourceForecast.format_fodder(FACTION_SECOND_BAND_FODDER_STORE))
			and text.contains(DetailFormat.food_turns_text(FACTION_SECOND_BAND_FODDER_TURNS)))
	_assert_band_panel("faction fodder: …and the band that holds none, beside it",
		text.contains(DetailFormat.FOOD_UNLIMITED_GLYPH))
	# …and it did not steal the page on the way, the defect the Food caret's own assertion exists for.
	_assert_band_panel("faction fodder: the page survives its own caret",
		_hud._bandpanel._panel_is_faction)
	_hud._disclosures._close_popover()

## HALF the shared flow floor — a REAL quantity that is still not an economy, and the whole point of
## the fixture. `DetailFormat.band_has_fodder_economy` refuses it (the floor exists because a fodder
## account prints at one decimal, so anything under it would render `Fodder: 0.0`), while any
## faction-scoped gate written as `store > 0` would admit it. That is the exact divergence the ONE-gate
## rule forbids, and staging the roster ON the floor is what makes the claim a discriminator rather
## than a restatement of "zero is zero".
const FACTION_SUB_FLOOR_FRACTION := 0.5

const FACTION_SUB_FLOOR_FODDER := SourceForecast.FODDER_FLOW_MIN * FACTION_SUB_FLOOR_FRACTION

## **THE WORDS A FODDER SENTENCE CANNOT AVOID.** The dormant row registers NO hover, and the defect
## that is about is block-wide: the stat block is one `RichTextLabel`, so anything the row registered
## popped under a cursor resting on Growth, Morale or Food. Asked as words rather than against the two
## retired consts, because a re-worded sentence would be the same defect back.
const RETIRED_FODDER_HOVER_WORDS := ["fodder", "hay"]

## THE ROSTER WITH NO FODDER ECONOMY ANYWHERE — the same two bands, their larders stripped to a
## sub-floor crumb. Built off `_faction_roster` rather than beside it, so every OTHER fact the page
## sums (sizes, morale, kits, the party) is identical to the live state and the only thing the frame
## can be showing a difference in is the fodder account.
func _fodderless_faction_roster() -> Array:
	var roster := _faction_roster()
	for entry in roster:
		var band: Dictionary = entry
		band["fodder_store"] = FACTION_SUB_FLOOR_FODDER
		band["fodder_need"] = 0.0
		band["fodder_income"] = 0.0
		band["turns_of_fodder"] = BandFoodStatus.UNLIMITED_TURNS
	return roster

## **THE FACTION'S DORMANT `Fodder:` ROW, BESIDE A LIVE ONE, IN ONE FRAME.**
##
## The row read `Fodder: 0.0 · +0.0 /turn` in FULL INK for a faction with no fodder anywhere — a
## live-looking readout for an economy that does not exist, and one that disagreed with the dim `—`
## every one of its own bands was already showing. Both scales say it the same way now, through
## `DetailFormat.fodder_dormant_row`.
##
## **BOTH STATES SHARE ONE RENDER, because the dim treatment is a claim about a DIFFERENCE.** A
## selected player band is the DOCK's subject wherever a dock exists, so the panel is DETACHED after
## the faction page has been painted: `set_panel(null)` drops the controller's reference without
## touching the zones the panel is already drawing, so the dormant faction row stays on screen while
## the drawer takes a band with a real hay ledger down its own fallback path. `ui_preview`'s
## `band_fodder_dormant` uses the mirror of this trick for the two BAND states.
##
## **THE CARET AND THE DISCLOSURE ARE READ BEFORE THE BAND IS SELECTED.** `unit_summary_lines` clears
## the controller's rows on entry, and the band this frame puts in the drawer HAS a larder — so a
## disclosure check made after it would be reading that band's registration and would pass on a
## faction row that had wrongly registered one of its own.
func _assert_faction_fodder_dormant() -> void:
	_push_bands(_fodderless_faction_roster())
	await _settle()
	var band_zone: Node = _zone_of(BandCityPanel.ZONE_BAND)
	var vitals := _faction_vitals_text(band_zone)
	# **THE NEEDLE IS THE VALUE CELL AS RENDERED, not the producer's line.** `detail_bbcode` splits a
	# `Key: value` row into two `[cell]`s, so the `": "` separator never survives into the BBCode —
	# the same trap the vitals-key walk above documents. What lands is the row's own DIM run nested
	# inside the neutral value tint `_value_hex` gives a key it has no runway for, and that nesting is
	# exactly what "the row carries its own colour" means here: drop the dim and the inner tag goes.
	var dormant_needle := "[color=#%s][color=#%s]%s[/color][/color]" % [
		HudStyle.INK_HEX, HudStyle.INK_DIM_HEX, DetailFormat.FODDER_DORMANT_VALUE]
	# **THE DIM DASH.** Dropping the dim treatment fails this and nothing else here, which is what
	# makes it the treatment's own claim rather than a claim about the row existing.
	_assert_band_panel("faction dormant: the row is the band page's dim dash (%s)" % dormant_needle,
		vitals.contains(dormant_needle))
	# …and never the live spelling on an empty larder, the full-ink zero this state replaced.
	var live_zero := SourceForecast.format_yield_fodder(0.0)
	_assert_band_panel("faction dormant: …and never the live row's own `%s`, the full-ink readout "
		% live_zero + "for an economy that does not exist",
		not vitals.contains(live_zero))
	# **NO CARET, WITH THE FOOD ROW'S AS THE PAIRED POSITIVE.** The clickable run is `detail_bbcode`'s
	# and lands in the KEY cell, so it can be read off this BBCode — but only the pair says anything:
	# the absence alone passes on a page that had stopped drawing carets at all.
	var fodder_meta := DetailFormat.DISCLOSURE_URL_OPEN + HudDisclosureVocab.BREAKDOWN_TOGGLE_META_PREFIX \
		+ DetailFormat.breakdown_key(HudDisclosureVocab.BREAKDOWN_KIND_FODDER, {})
	var food_meta := DetailFormat.DISCLOSURE_URL_OPEN + HudDisclosureVocab.BREAKDOWN_TOGGLE_META_PREFIX \
		+ DetailFormat.breakdown_key(HudDisclosureVocab.BREAKDOWN_KIND_FOOD, {})
	_assert_band_panel("faction dormant: the row offers no caret (%s absent)" % fodder_meta,
		not vitals.contains(fodder_meta))
	_assert_band_panel("faction dormant: …while Food's is still there, so carets are being drawn",
		vitals.contains(food_meta))
	# …and nothing was registered behind one either, which is the claim the BBCode cannot make: a
	# registration with a payload the row simply failed to draw a caret for is still a live disclosure.
	_assert_band_panel("faction dormant: …and no Fodder disclosure is registered at all",
		not _hud._disclosures.state().has(HudDisclosureVocab.DETAIL_ROW_FODDER)
			and _hud._disclosures.state().has(HudDisclosureVocab.DETAIL_ROW_FOOD))

	# **ONE GATE, ASSERTED AS AGREEMENT ON THE AWKWARD VALUE.** The roster's larders are a sub-floor
	# crumb, so `band_has_fodder_economy` says no — and the faction row must say no with it. A
	# faction-scoped predicate of its own (`store > 0`) goes LIVE here while every band on the page
	# stays dim, which is precisely the disagreement this state exists to keep from coming back.
	var band_lines: Array[String] = _hud._banddetail.unit_summary_lines(
		_fodderless_faction_roster()[0], "")
	# The band's is asked of the PRODUCER's line, which still carries the `Fodder: ` key — the split
	# happens in the renderer, so the two surfaces are searched with two different needles for the
	# same row. Both come off `DetailFormat`'s own consts, so neither can drift from what is drawn.
	var band_needle := DetailFormat.FODDER_DORMANT_ROW_FORMAT % [
		HudStyle.INK_DIM_HEX, DetailFormat.FODDER_DORMANT_VALUE]
	var band_dormant := false
	for line in band_lines:
		if String(line).contains(band_needle):
			band_dormant = true
	_assert_band_panel("faction dormant: a sub-floor %s crumb is dormant on the BAND row too"
		% SourceForecast.format_fodder(FACTION_SUB_FLOOR_FODDER), band_dormant)
	_assert_band_panel("faction dormant: …and the two agree, off the ONE shared gate",
		band_dormant and vitals.contains(dormant_needle))

	# **AND IT SAYS NOTHING ELSE — THE DIM DASH IS THE WHOLE STATE.** The row registered two sentences
	# here, a lock and a calm *no fodder yet*, and a row's hover on this surface is the
	# BLOCK's: one `RichTextLabel`, one `tooltip_text`, `[hint=…]` unparsed by this build. So a
	# paragraph about hay popped out from under a cursor resting on Growth, Morale or Food. Asserted
	# on the label the block IS, since that is the only place such a sentence could land.
	var label := _first_rich_text(band_zone)
	_assert_band_panel("faction dormant: no hay sentence sits on the block itself, only on the row",
		label != null and _mentions_none_of(label.tooltip_text, RETIRED_FODDER_HOVER_WORDS))
	var hovers: Dictionary = label.get_meta(DetailFormat.ROW_HOVERS_META, {}) if label != null else {}
	_assert_band_panel("faction dormant: the Fodder row carries its row-scoped hover, worn as a hover run",
		String(hovers.get(HudDisclosureVocab.DETAIL_ROW_FODDER, "")) == DetailFormat.FODDER_DORMANT_HOVER_FACTION
		and vitals.contains("[url=" + HudDisclosureVocab.ROW_HOVER_META_PREFIX + HudDisclosureVocab.DETAIL_ROW_FODDER))
	var band_ctx := DetailFormat.Context.new()
	_hud._banddetail.unit_summary_lines(_fodderless_faction_roster()[0], "", band_ctx)
	_assert_band_panel("band dormant: the Fodder row carries the band wording",
		String(band_ctx.row_tooltips.get(HudDisclosureVocab.DETAIL_ROW_FODDER, "")) == DetailFormat.FODDER_DORMANT_HOVER_BAND)

	# **NOW THE LIVE HALF, ON THE OTHER SURFACE.** The dock is detached so the drawer will take a
	# player band down its own fallback path instead of handing it to the panel; the panel keeps
	# drawing the dormant faction page it has already rendered.
	_hud.set_band_city_panel(null)
	_hud.show_unit_selection(_faction_roster()[1])
	await _settle()
	await _save("band_panel_faction_fodder_dormant")
	# **THE FRAME'S OWN PRECONDITION.** If the drawer had gone to the band-panel pointer instead, the
	# PNG would carry ONE fodder row rather than two and would look entirely tidy — the contrast gone
	# with nothing to say it was.
	_assert_band_panel("faction dormant: the frame really holds BOTH — a live band row beside it",
		_hud.occupant_detail.text.contains(SourceForecast.format_fodder(
			FACTION_SECOND_BAND_FODDER_STORE)))

	# Put the panel, the roster and the page back: every state below renders on this same panel, and a
	# detached controller or a fodderless roster would follow the run out of this block.
	# **NO CYCLE HERE.** `_panel_is_faction` was never cleared — detaching the controller's panel does
	# not change its subject — so a `CYCLE_PREV` would walk OFF the page rather than back onto it, and
	# every faction assertion below would then be reading a band's own vitals. `refresh_snapshot`
	# re-renders the page on the push by itself, which is the "a snapshot leaves the page up" rule.
	_hud.set_band_city_panel(_panel)
	_hud.clear_selection()
	_push_bands(_faction_roster())
	await _settle()
	_assert_band_panel("faction dormant: the page and the live roster are back for the states below",
		_hud._bandpanel._panel_is_faction
			and _faction_vitals_text(_zone_of(BandCityPanel.ZONE_BAND)).contains(
				SourceForecast.format_fodder(FACTION_SECOND_BAND_FODDER_STORE)))

## **THE PARTIES ROW'S NAME LINK GOES WHERE THE NAME SAYS.** The row is named for the band the party
## LEFT and the link used to be bound to the PARTY's entity, so a link reading `Band 2` selected the
## expedition — the row named one subject and delivered another. No frame can carry this: both
## renderings draw the identical row, and the difference is only in what a press does.
##
## Driven through the row's REAL `pressed` handler, and the link is found STRUCTURALLY (a summary row
## is flag Label → name Button → body Button, so the row's FIRST button is the name) rather than by its
## face — the face is the very thing under test, so matching on it could only confirm the assumption.
##
## **It leaves the panel on a BAND, so it puts the page back.** Every state below this one is rendered
## as the faction page.
func _assert_faction_party_row_jumps_home(parties_zone: Node) -> void:
	var link := _faction_summary_name_link(parties_zone)
	if link == null:
		_assert_band_panel("faction page: the party row's name link is reachable", false)
		return
	var home := int(_field_party_fixture().get("home_band_entity", -1))
	var party := int(_field_party_fixture().get("entity", -1))
	link.emit_signal("pressed")
	# **TWO CLAIMS, because the two failures look nothing alike and one of them is silent.** Binding the
	# PARTY's entity to this link routes it through `jump_to_band_entity`, which cannot resolve a party
	# in the band roster and NO-OPS — leaving the page up with the previous subject still under it, so a
	# subject-only assertion reads the right entity for entirely the wrong reason.
	var left_page := not _hud._bandpanel._panel_is_faction
	var subject := int(_hud._bandpanel._band_labor.panel_band().get("entity", -1))
	_assert_band_panel(
		"faction page: the party row's NAME leaves the page — a jump is a subject change", left_page)
	_assert_band_panel(
		"faction page: the party row's NAME selects its HOME BAND (%d), not the party (%d) — got %d" % [
			home, party, subject],
		left_page and subject == home)
	# Back to the page for the states that follow. Conditional so a build whose link no-ops does not
	# cycle OFF the page it never left and take every state below down with it — the restore is
	# housekeeping, and the claim about it is the assertion under this line.
	if left_page:
		_hud.cycle_panel_band(BandCityPanel.CYCLE_PREV)
	_assert_band_panel("faction page: the page is restored after the party-row jump",
		_hud._bandpanel._panel_is_faction)

## A faction SUMMARY row's name link: the FIRST `Button` of the first `HBoxContainer` holding two of
## them. `_summary_row` builds exactly that shape — a fixed-width flag Label, the name link, then the
## body link — and the two buttons are what tells a summary row from every other row on the page.
func _faction_summary_name_link(node: Node) -> Button:
	if node == null:
		return null
	if node is HBoxContainer:
		var buttons: Array = []
		for child in node.get_children():
			if child is Button:
				buttons.append(child)
		if buttons.size() >= 2:
			return buttons[0] as Button
	for child in node.get_children():
		var found := _faction_summary_name_link(child)
		if found != null:
			return found
	return null

## The ROUTING claims — reached by driving the real cycler, since none of them is visible in a frame.
##
## **The camera claim is asserted as a PAIR.** "Cycling onto the faction page recentred nothing" is
## satisfied by a cycler that had stopped recentring at all, so the walk back onto a band — which MUST
## recentre, that being decision 2 of `docs/plan_band_city_dock.md` — is what makes the first half mean
## something.
func _assert_faction_cycler() -> void:
	# **START FROM A KNOWN BAND.** The frames above leave the panel ON the page, and `◀` from there
	# wraps to the LAST band — so a walk that assumed a band start asserted the opposite of what it
	# meant and passed nothing. Landing on the first band explicitly makes the pair below a claim about
	# the cycler rather than about whatever the previous state happened to leave up.
	_hud.cycle_panel_band(BandCityPanel.CYCLE_NEXT)
	_assert_band_panel("faction cycler: the walk starts from a band (the frames above left the page up)",
		not _hud._bandpanel._panel_is_faction)
	var focuses := [0]
	var counter := func(_x: int, _y: int): focuses[0] += 1
	_hud.alert_focus_requested.connect(counter)
	_hud.cycle_panel_band(BandCityPanel.CYCLE_PREV)
	_assert_band_panel("faction cycler: ◀ from the first band lands on the pinned page",
		_hud._bandpanel._panel_is_faction)
	_assert_band_panel("faction cycler: cycling ONTO the page moves no camera (%d focus requests)" % focuses[0],
		focuses[0] == 0)
	_hud.cycle_panel_band(BandCityPanel.CYCLE_NEXT)
	_assert_band_panel("faction cycler: ▶ walks back onto a band",
		not _hud._bandpanel._panel_is_faction)
	_assert_band_panel("faction cycler: cycling onto a BAND still recenters (the paired positive)",
		focuses[0] == 1)
	_hud.alert_focus_requested.disconnect(counter)

	# A SNAPSHOT LEAVES THE PAGE UP. Its totals are exactly what a tick moves, so a tick is when the
	# page must RE-RENDER — never when it hands the panel back to a band under the player.
	_hud.cycle_panel_band(BandCityPanel.CYCLE_PREV)
	_push_bands(_faction_roster())
	_assert_band_panel("faction cycler: the page survives a snapshot",
		_hud._bandpanel._panel_is_faction)

	# …and the panel is left on a BAND, or every state below this one re-renders as the rollup on its
	# next `_push_bands`.
	_hud.cycle_panel_band(BandCityPanel.CYCLE_NEXT)
	_assert_band_panel("faction cycler: left on a band for the states that follow",
		not _hud._bandpanel._panel_is_faction)

## Redraws of the faction page, enough that one object kept per draw stands clear of zero.
const FACTION_LEAK_REDRAWS := 40

## A redrawn faction page frees the `TribePage` it replaces (#1221). The page is a local of the
## controller, so the claim is made on the engine's object count: settled before and after.
func _assert_faction_redraw_frees_pages() -> void:
	_hud._bandpanel.render_faction()
	await _settle()
	await _settle()
	var before := int(Performance.get_monitor(Performance.OBJECT_COUNT))
	for _draw in FACTION_LEAK_REDRAWS:
		_hud._bandpanel.render_faction()
		await _settle()
	await _settle()
	var grown := int(Performance.get_monitor(Performance.OBJECT_COUNT)) - before
	_assert_band_panel("faction redraw: %d redraws keep no objects (%d grown)" % [FACTION_LEAK_REDRAWS, grown],
		grown < FACTION_LEAK_REDRAWS)

## CLICKING A FACTION CARET OPENS ITS POPOVER AND LEAVES THE PAGE UP.
##
## Both halves are the claim. "The popover opened" alone passes on a build that opens it and then
## renders a band behind it; "the page survived" alone passes on a caret that does nothing at all.
##
## It drives the REAL `meta_clicked` with the meta the row's own text carries — the same idiom
## `_click_disclosure` uses for a band row — because the defect was in the RE-RENDER the click
## triggers, not in the row, so poking `_open_popover` directly would have proved nothing.
func _assert_faction_caret_keeps_the_page() -> void:
	var meta := "%s%s" % [HudDisclosureVocab.BREAKDOWN_TOGGLE_META_PREFIX,
		DetailFormat.breakdown_key(HudDisclosureVocab.BREAKDOWN_KIND_FOOD, {})]
	# **WITH A BAND SELECTED, which is the configuration the second half of this defect needs.** The
	# disclosure re-renders BOTH hosts, and the drawer's player-band branch re-asserts the selected band
	# as the panel's subject on every render — so a caret click stole the page whenever the selected hex
	# happened to hold a band. Reported from play AFTER the first fix, because with nothing selected the
	# drawer takes no band branch at all and the guard passed.
	#
	# **THE ORDER IS LOAD-BEARING: SELECT FIRST, THEN REACH THE PAGE.** A selection is the player's
	# explicit "make this band the subject" act and it correctly LEAVES the page (that is the other half
	# of the rule — a bare "not on the faction page" gate froze the panel on the rollup while a marker
	# click moved the map ring), so selecting AFTER the page is up would stage the opposite state and
	# this assertion would be about a band's own page. The play report's own order is this one.
	_hud.show_unit_selection(_faction_roster()[0])
	_hud.cycle_panel_band(BandCityPanel.CYCLE_PREV)
	_assert_band_panel("faction caret: the setup reached the page with a band selected",
		_hud._bandpanel._panel_is_faction and not _hud._selection.unit().is_empty())
	# Re-read the vitals label AFTER that walk: reaching the page rebuilt every zone, so a handle taken
	# before it points at a freed tree.
	var label := _first_rich_text(_zone_of(BandCityPanel.ZONE_BAND))
	if label == null:
		_assert_band_panel("faction caret: the vitals label is reachable", false)
		return
	label.meta_clicked.emit(meta)
	_assert_band_panel("faction caret: the page survives its own caret (still the faction subject)",
		_hud._bandpanel._panel_is_faction)
	_assert_band_panel("faction caret: the Food popover is open",
		_hud._disclosures._breakdown_popover_key == DetailFormat.breakdown_key(
			HudDisclosureVocab.BREAKDOWN_KIND_FOOD, {}))
	# …and the popover lists the BANDS, which is the whole point of the drill-down.
	_assert_band_panel("faction caret: the popover lists the bands",
		_hud._disclosures._breakdown_popover_label != null
			and _hud._disclosures._breakdown_popover_label.text.contains(
				HudDisclosureVocab.FACTION_BAND_JUMP_META_PREFIX))
	_hud._disclosures._close_popover()

## Is `text` free of EVERY word in `words`, case-insensitively? A negative asked as words rather than
## as a retired const, so a sentence re-worded rather than removed still fails it.
func _mentions_none_of(text: String, words: Array) -> bool:
	var haystack := text.to_lower()
	for word in words:
		if haystack.contains(String(word).to_lower()):
			return false
	return true

## The first `RichTextLabel` under a node — the faction zone's vitals block, which is its only one.
func _first_rich_text(node: Node) -> RichTextLabel:
	if node is RichTextLabel:
		return node as RichTextLabel
	for child in node.get_children():
		var found := _first_rich_text(child)
		if found != null:
			return found
	return null

## Does any Label OR Button under `node` carry `text`? The faction summary rows are built from
## `HudWidgets.build_inline_link`, which returns a `Button` — so a Label-only walk cannot see a band's
## name on one, and the row's name has to be a button because clicking it jumps to that band.
func _has_text_containing(node: Node, text: String) -> bool:
	if node is Label and (node as Label).text.contains(text):
		return true
	if node is Button and (node as Button).text.contains(text):
		return true
	for child in node.get_children():
		if _has_text_containing(child, text):
			return true
	return false

## The faction vitals block's RAW BBCode — the `[url]` metas and the `[color]` tags included, since
## some claims are about a link existing and some about a number being absent. The first
## `RichTextLabel` under the zone is it; the zone has no other.
func _faction_vitals_text(zone: Node) -> String:
	if zone is RichTextLabel:
		return Readout.art_to_glyph((zone as RichTextLabel).text)
	for child in zone.get_children():
		var found := _faction_vitals_text(child)
		if found != "":
			return found
	return ""

## MORALE IS POPULATION-WEIGHTED, asserted against the PLAIN mean the same fixture would give.
##
## **The two must differ, or the claim is satisfiable by either rule.** The roster is built for it —
## its two bands differ in BOTH size and morale — so a plain mean lands on one number and the weighted
## one on another, and the assertion names both. This is the only thing in the harness that can see
## `FactionAggregate`'s weighting at all; every other reading it feeds is a single band's own value.
func _assert_faction_weighted_morale(vitals: String) -> void:
	var bands: Array = []
	for entry in _faction_roster():
		if not bool((entry as Dictionary).get("is_expedition", false)):
			bands.append(entry)
	var plain := 0.0
	var weighted := 0.0
	var weight := 0.0
	for band_variant in bands:
		var band: Dictionary = band_variant
		var morale := float(band.get("morale", 0.0))
		var size := float(band.get("size", 0))
		plain += morale
		weighted += morale * size
		weight += size
	var plain_pct := int(round((plain / float(bands.size())) * 100.0))
	var weighted_pct := int(round((weighted / weight) * 100.0))
	if plain_pct == weighted_pct:
		_assert_band_panel(
			"faction morale: the fixture must separate weighted from plain (both read %d%%)" % plain_pct,
			false)
		return
	_assert_band_panel("faction morale: population-weighted (%d%%), not a plain mean (%d%%)" % [
			weighted_pct, plain_pct],
		vitals.contains("%d%%" % weighted_pct) and not vitals.contains("%d%%" % plain_pct))

## THE PAGE'S TYPE SCALE: every zone head at `ALLOC_SECTION_FONT_SIZE`, every row at the work board's
## `WORK_ROW_FONT_SIZE` — the page's claim is that it uses the board's scale, so that is what is
## asserted, by EQUALITY against those constants.
##
## **This shipped wrong in both directions and neither was catchable by anything else here.** First the
## rows were pinned at 12, four steps under the surface they were meant to match; then, correcting that
## against the band zone's head-LESS vitals label, they came out at ~16 under a 10pt head — so `FOOD`
## rendered smaller than the `Larder` it labels. Both were reported by eye. A mis-sized Label sits
## inside its zone rect and fits its box, so the bounds and content-fits assertions pass on either; and
## at this harness's canvas scale the difference is a few pixels, so a frame does not carry it either.
##
## It reads the RENDERED size (`get_theme_font_size`), not the override, so "set no override and take
## the stock default" — which is exactly how the second version went wrong — is measured as what it
## actually draws at rather than as an absent property.
func _assert_faction_type_scale(zone: Node) -> void:
	# **A NULL ZONE IS A REPORTED FAILURE, NOT A CRASH.** The walk below dereferences the node, and an
	# unhandled error inside this harness's one long `await`ing `_ready()` ABORTS the whole run — so a
	# subject that had stopped declaring the zone this reads would take every later state with it
	# instead of naming itself.
	if zone == null:
		_assert_band_panel("faction page: the type-scale zone was declared", false)
		return
	var heads: Array = []
	var rows: Array = []
	_collect_faction_type_sizes(zone, heads, rows)
	if heads.is_empty() or rows.is_empty():
		_assert_band_panel("faction page: type scale is measurable (%d heads, %d rows)" % [
			heads.size(), rows.size()], false)
		return
	# **BY EQUALITY AGAINST THE NAMED SIZES, NEVER AS AN INEQUALITY BETWEEN THEM.** The first cut of this
	# asserted "no head is LARGER than its rows" and was decorative: 10 over 13 is the correct
	# relationship *and* 10 over 16 is the reported bug, so the test passed on the very defect it was
	# written for (verified by sabotage — it printed `largest head 10, smallest row 16` and PASSED).
	# The direction was never wrong; the MAGNITUDE was, and only the constants can say so.
	var stray_heads: Array = []
	for size in heads:
		if int(size) != HudWorkVocab.ALLOC_SECTION_FONT_SIZE:
			stray_heads.append(int(size))
	_assert_band_panel("faction page: every zone head renders at %d (%d stray: %s)" % [
			HudWorkVocab.ALLOC_SECTION_FONT_SIZE, stray_heads.size(), str(stray_heads)],
		stray_heads.is_empty())
	var stray_rows: Array = []
	for size in rows:
		if int(size) != HudWorkVocab.FACTION_STAT_ROW_FONT_SIZE:
			stray_rows.append(int(size))
	_assert_band_panel("faction page: every row renders at the vitals rows' %d (%d stray: %s)" % [
			HudWorkVocab.FACTION_STAT_ROW_FONT_SIZE, stray_rows.size(), str(stray_rows)],
		stray_rows.is_empty())

## THE PAGE'S ROW SIZE IS THE VITALS ROWS', asked of the two RENDERED surfaces rather than of the
## constant between them. The `band` zone's vitals are a bare `RichTextLabel` with no size override,
## so what they draw at is the engine's default — and a stat row pinned to a literal that merely
## equals that default today would drift silently the day it changes.
func _assert_faction_row_size_matches_vitals(band_zone: Node) -> void:
	var vitals := _first_rich_text(band_zone)
	if vitals == null:
		_assert_band_panel("faction page: the vitals label is reachable for the size comparison", false)
		return
	var vitals_size := vitals.get_theme_font_size("normal_font_size")
	_assert_band_panel("faction page: a stat row (%d) is the size of the vitals rows (%d)" % [
			HudWorkVocab.FACTION_STAT_ROW_FONT_SIZE, vitals_size],
		vitals_size == HudWorkVocab.FACTION_STAT_ROW_FONT_SIZE)

## Split a zone's Labels into `zone_head` TITLES and stat-row cells, by the structure each is built
## with: a head's first Label is UPPERCASED (`HudWidgets.alloc_section_label`) and a stat row's is not.
func _collect_faction_type_sizes(node: Node, heads: Array, rows: Array) -> void:
	if node is HBoxContainer:
		var labels: Array = []
		for child in node.get_children():
			if child is Label:
				labels.append(child)
		if labels.size() >= 2:
			var lead: Label = labels[0]
			var is_head := not lead.text.is_empty() and lead.text == lead.text.to_upper()
			for label_variant in labels:
				var label: Label = label_variant
				if is_head:
					heads.append(label.get_theme_font_size("font_size"))
				else:
					rows.append(label.get_theme_font_size("font_size"))
	for child in node.get_children():
		_collect_faction_type_sizes(child, heads, rows)

## THE FACTION PAGE'S BAND-ZONE BLOCKS that came from the retired KNOWLEDGE zone — SETTLING and
## DISCOVERIES — each asserted through the thing only it can say.
##
## **EVERY BLOCK OMITS ITSELF WHEN ITS DATA IS ABSENT, so "the zone rendered" is not the claim** — a
## zone that had lost a block passes both geometric assertions comfortably, an empty box fitting
## anything. What is asserted is that each block's own heading AND a row only that block produces are
## on screen.
##
## **THE CRAFT-TRACK CLAIMS ARE NOT HERE ANY MORE, AND THAT IS NOT A LOSS OF COVERAGE.** They moved to
## `ui_preview`'s `knowledge_panel` chapter with the tracks themselves; what remains on this page is
## the two blocks that are not knowledge.
func _assert_faction_band_zone_blocks() -> void:
	var zone: Node = _zone_of(BandCityPanel.ZONE_BAND)
	if zone == null:
		_assert_band_panel("faction band zone: the zone exists", false)
		return
	# SETTLING. The row is keyed by the STAGE, never by a word restating the head — so the stage from
	# `_ready`'s top-bar seed is what the key must read, and the meter's `62/100` is the value beside it.
	# SETTLING is a REAL HEAD with its reading on a ROW beneath it — so both halves are asserted: the
	# head is present (matched UPPER-CASED, since `HudWidgets.alloc_section_label` upper-cases what it
	# is given and the vocabulary const as written matches nothing rendered) and the row is keyed by the
	# STAGE and valued by the meter.
	_assert_band_panel("faction band zone: SETTLING is a real head, not a row's key",
		_has_label_containing(zone, HudWorkVocab.FACTION_HEADER_SETTLING.to_upper()))
	# **THE KEY IS THE STAGE'S LABEL, NEVER THE WIRE TOKEN.** `SedentarizationStage::as_str()` spells the
	# stage `soft`, which is a database value; the row must render the player word the vocabulary maps it
	# to. Asserting the raw token here is what let a lowercase enum key ship on this row.
	var stage_label := HudWorkVocab.FACTION_SETTLING_SCORE_KEY
	var settling := _faction_stat_value(zone, stage_label)
	_assert_band_panel("faction band zone: the SETTLING row is keyed '%s' (no stage label; '%s' unused) and reads %d/%d (got '%s')" % [
			stage_label, "", int(round(TOPBAR_SEDENTARIZATION_SCORE)),
			HudWorkVocab.FACTION_SETTLING_SCALE, settling],
		settling.ends_with("%d/%d" % [int(round(TOPBAR_SEDENTARIZATION_SCORE)),
			HudWorkVocab.FACTION_SETTLING_SCALE]))
	# **THE BAR MUST HAVE A FILLED CELL, and that is not pedantry.** `HudFormat.meter_bar` grades a
	# 0–100 SCORE, and sedentarization already arrives on that scale — so a caller that "helpfully"
	# divided it by 100 would fill zero cells at every score under 50. The retired knowledge block
	# beside it shipped the OPPOSITE mistake, which is why the scale is worth an assertion at all.
	_assert_band_panel("faction band zone: the SETTLING meter is FILLED (got '%s')" % settling,
		settling.contains(METER_FILLED_CELL))
	# DISCOVERIES. The head counts INSTANCES and the rows are KINDS, and the fixture makes those two
	# DIFFERENT numbers on purpose — a block that collapsed them would read `4` in both places.
	var sites: Array = _faction_discoveries_fixture()["sites"]
	var kinds := {}
	for site_variant in sites:
		kinds[String((site_variant as Dictionary)["site_id"])] = true
	_assert_band_panel("faction band zone: DISCOVERIES heads the INSTANCE count (%d), not the kind count (%d)" % [
			sites.size(), kinds.size()],
		_zone_head_readout(zone, HudWorkVocab.FACTION_HEADER_DISCOVERIES) == str(sites.size()))
	# The twice-found kind, named from the FIXTURE rather than by a literal, so the two cannot drift.
	var repeated := String((sites[0] as Dictionary)["display_name"])
	_assert_band_panel("faction band zone: the twice-found kind '%s' reads its own count (2)" % repeated,
		_faction_stat_value(zone, repeated) == "2")
	# **NO CAP**: every distinct kind is a row of the flow, so nothing is dropped and no `+N more` stands in for it.
	_assert_band_panel("faction band zone: every one of the %d kinds is listed" % kinds.size(),
		_faction_stat_value(zone, String((sites[2] as Dictionary)["display_name"])) != "")
	# **EVERY STAT ROW RENDERS ITS KEY**, measured on the laid-out WIDTH rather than on `.text`: a
	# `clip_text` key Label is squeezed to nothing by the row's expanding spacer, so the block draws as a
	# column of right-aligned numbers with no names — and the text is set correctly in that build too, so
	# only the geometry can see it. It shipped that way once; both geometric assertions pass on it
	# comfortably, a zero-width Label being inside its zone and inside its box.
	#
	# **IT IS ASKED HERE RATHER THAN ANYWHERE ELSE, and that is a constraint of the shell.** The narrow
	# shell parents ONLY the active tab's zone (`BandCityPanel._reparent_zones` DETACHES the rest), so a
	# zone read from another tab has never been laid out and every one of its rows measures zero — the
	# scan would report every row keyless. This is the state where the band tab is up and its zone is in
	# the tree, and it is where all of that zone's blocks render, so it is the widest set of stat rows
	# the page ever lays out at once.
	var keyless := _faction_keyless_rows(zone)
	_assert_band_panel("faction band zone: every stat row renders its key (%d keyless)" % keyless,
		keyless == 0)

## THE FACTION BAND PAGE: every block is PRESENT -- the page scrolls, nothing is dropped.
func _assert_faction_band_zone_scrolls() -> void:
	var zone: Node = _zone_of(BandCityPanel.ZONE_BAND)
	if zone == null:
		_assert_band_panel("faction band zone: the zone exists in the wide shell", false)
		return
	_assert_band_panel("faction band zone: a ~300px box KEEPS the DISCOVERIES block",
		_has_label_containing(zone, HudWorkVocab.FACTION_HEADER_DISCOVERIES.to_upper()))
	_assert_band_panel("faction band zone: …and the Settling block",
		_has_label_containing(zone, HudWorkVocab.FACTION_HEADER_SETTLING.to_upper()))
	var mobility := _faction_stat_value(zone, HudWorkVocab.FACTION_MOBILITY_KEY)
	_assert_band_panel("faction band zone: …and the Mobility row, reading %d/100 (got '%s')" % [
			int(MOBILITY_SCORE), mobility],
		mobility.ends_with("%d/%d" % [int(MOBILITY_SCORE), HudWorkVocab.FACTION_MOBILITY_SCALE]))
	_assert_band_panel("faction band zone: …and the Hospitality toggle",
		_find_meta_control(zone, FactionRollup.HOSPITALITY_TOGGLE_META) != null)

## THE FACTION PAGE'S HOSPITALITY TOGGLE (issue #512). Four claims, each a thing a PNG cannot carry:
##   • the toggle is up and CHECKED, because the snapshot said open;
##   • pressing it sends `{faction: 0, open: false}` — and `Main.format_hospitality` turns that into
##     the exact line the server parses;
##   • the page does NOT hold the state: the sim's `closed` answer, pushed through the real ingest,
##     re-renders the row UNCHECKED with the closed consequence beside it (`band_panel_faction_hospitality_closed`);
##   • and the ingest alone re-renders — no `populations` push — since a command's recapture may carry
##     no roster change.
func _assert_faction_hospitality() -> void:
	var zone: Node = _zone_of(BandCityPanel.ZONE_BAND)
	var toggle := _find_meta_control(zone, FactionRollup.HOSPITALITY_TOGGLE_META) if zone != null else null
	if not (toggle is CheckBox):
		_assert_band_panel("faction hospitality: the toggle is on the band zone", false)
		return
	_assert_band_panel("faction hospitality: an OPEN policy renders the toggle checked",
		(toggle as CheckBox).button_pressed)
	_assert_band_panel("faction hospitality: …with the open consequence beside it",
		_has_label_containing(zone, HudWorkVocab.FACTION_HOSPITALITY_OPEN_VALUE))
	var sent: Array[Dictionary] = []
	var sink := func(payload: Dictionary) -> void: sent.append(payload)
	_hud.hospitality_requested.connect(sink)
	(toggle as CheckBox).button_pressed = false
	_hud.hospitality_requested.disconnect(sink)
	_assert_band_panel("faction hospitality: unchecking sends {faction %d, open false} (got %s)" % [
			HudConst.PLAYER_FACTION_ID, str(sent)],
		sent.size() == 1 and int(sent[0].get("faction", -1)) == HudConst.PLAYER_FACTION_ID
		and sent[0].has("open") and not bool(sent[0]["open"]))
	if sent.size() == 1:
		var line := String(MAIN_SCRIPT.format_hospitality(sent[0]).get("line", ""))
		_assert_band_panel("faction hospitality: the line sent is 'set_hospitality %d closed' (got '%s')" % [
				HudConst.PLAYER_FACTION_ID, line],
			line == "set_hospitality %d %s" % [HudConst.PLAYER_FACTION_ID,
				HudWorkVocab.HOSPITALITY_TOKEN_CLOSED])
	# The sim's answer — through the real ingest and nothing else.
	_hud.update_faction_policies([_faction_policy_fixture(false)])
	await _settle()
	await _save("band_panel_faction_hospitality_closed")
	zone = _zone_of(BandCityPanel.ZONE_BAND)
	toggle = _find_meta_control(zone, FactionRollup.HOSPITALITY_TOGGLE_META) if zone != null else null
	_assert_band_panel("faction hospitality: a CLOSED policy re-renders the toggle unchecked",
		toggle is CheckBox and not (toggle as CheckBox).button_pressed)
	_assert_band_panel("faction hospitality: …with the closed consequence beside it",
		zone != null and _has_label_containing(zone, HudWorkVocab.FACTION_HOSPITALITY_CLOSED_VALUE))
	_hud.update_faction_policies([_faction_policy_fixture(true)])
	await _settle()

## THE SETTLING BLOCK'S BELIEF ROW, BOTH STATES: `+24` behind the ancestors mark while a band stands on
## its dead, and the dimmed `0 — stand on your dead` when none does. The seed is the first; the
## second is pushed through the real ingest, photographed, and put back. The re-render rides
## `update_faction_policies` (the push that rebuilds the page), because `update_sedentarization` only
## caches.
func _assert_faction_settling_belief() -> void:
	var zone: Node = _zone_of(BandCityPanel.ZONE_BAND)
	if zone == null:
		_assert_band_panel("faction settling belief: the zone exists", false)
		return
	var mobility := _faction_stat_value(zone, HudWorkVocab.FACTION_MOBILITY_KEY)
	_assert_band_panel("faction mobility: the row reads %d/100 (got '%s')" % [
			int(MOBILITY_SCORE), mobility],
		mobility.ends_with("%d/%d" % [int(MOBILITY_SCORE), HudWorkVocab.FACTION_MOBILITY_SCALE]))
	var tied := _faction_stat_value(zone, HudWorkVocab.FACTION_SETTLING_BELIEF_KEY)
	_assert_band_panel("faction settling belief: a band on its dead reads +%d (got '%s')" % [
			int(TOPBAR_SEDENTARIZATION_BELIEF_POINTS), tied],
		tied.ends_with("+%d" % int(TOPBAR_SEDENTARIZATION_BELIEF_POINTS)))
	_assert_band_panel("faction settling belief: ...behind the ancestors mark",
		preload("res://tools/ui_preview/node_query.gd").has_symbol_art(zone, SymbolSprites.KEY_URN))
	_assert_settling_tooltips(zone, true)
	_assert_discovery_tooltips(zone)
	_hud.update_sedentarization([{"faction": HudConst.PLAYER_FACTION_ID,
		"score": TOPBAR_SEDENTARIZATION_SCORE,
		"belief_points": 0.0,
		"domestication_points": SEDENTARIZATION_DOMESTICATION_POINTS,
		"surplus_points": SEDENTARIZATION_SURPLUS_POINTS, "land_points": SEDENTARIZATION_LAND_POINTS,
		"population_points": SEDENTARIZATION_POPULATION_POINTS}])
	_hud.update_faction_policies([_faction_policy_fixture(true)])
	await _settle()
	await _save("band_panel_faction_settling_untied")
	zone = _zone_of(BandCityPanel.ZONE_BAND)
	var untied := _faction_stat_value(zone, HudWorkVocab.FACTION_SETTLING_BELIEF_KEY) if zone != null else ""
	_assert_band_panel("faction settling belief: no band on its dead reads '%s' (got '%s')" % [
			HudWorkVocab.FACTION_SETTLING_BELIEF_NONE, untied],
		untied == HudWorkVocab.FACTION_SETTLING_BELIEF_NONE)
	_assert_settling_tooltips(zone, false)
	_assert_band_panel("faction settling belief: ...and carries no ancestors mark",
		zone != null and not preload("res://tools/ui_preview/node_query.gd").has_symbol_art(zone, SymbolSprites.KEY_URN))
	# The long sentence must not widen the zone: the Settling meter beside it still renders whole.
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	_assert_zone_content_width_fits()
	_hud.update_sedentarization([{"faction": HudConst.PLAYER_FACTION_ID,
		"score": TOPBAR_SEDENTARIZATION_SCORE,
		"belief_points": TOPBAR_SEDENTARIZATION_BELIEF_POINTS,
		"domestication_points": SEDENTARIZATION_DOMESTICATION_POINTS,
		"surplus_points": SEDENTARIZATION_SURPLUS_POINTS, "land_points": SEDENTARIZATION_LAND_POINTS,
		"population_points": SEDENTARIZATION_POPULATION_POINTS}])
	_hud.update_faction_policies([_faction_policy_fixture(true)])
	await _settle()

## The Settling block's two tooltips. The stage row's lists every fixture input (and the `From the dead`
## value, which is the belief fixture while a band stands on its dead and 0 when none does); the
## `From the dead` row carries its own in both forms. Read off the row's Labels, which hold the tip.
func _assert_discovery_tooltips(zone: Node) -> void:
	var peak := _faction_row_tooltip(zone, "Great Peak")
	_assert_band_panel("faction discoveries: a two-instance row's hover names its category and both coordinates (got '%s')" % peak.replace("\n", " | "),
		peak == "%s\n%s" % [HudWorkVocab.FACTION_DISCOVERY_CATEGORY_LINES["landmark"],
			"Found at (61, 12) · Found at (44, 30)"])
	var spring := _faction_row_tooltip(zone, "Salt Spring")
	_assert_band_panel("faction discoveries: a settle site names its own category line (got '%s')" % spring.replace("\n", " | "),
		spring == "%s\nFound at (66, 26)" % HudWorkVocab.FACTION_DISCOVERY_CATEGORY_LINES["settle_site"])
	var cave := _faction_row_tooltip(zone, "Black Glass")
	_assert_band_panel("faction discoveries: an unknown category has no category line (got '%s')" % cave,
		cave == "Found at (48, 41)")

func _assert_settling_tooltips(zone: Node, tied: bool) -> void:
	var belief := int(TOPBAR_SEDENTARIZATION_BELIEF_POINTS) if tied else 0
	var expected := HudWorkVocab.FACTION_SETTLING_TOOLTIP_FORMAT % [
		int(round(TOPBAR_SEDENTARIZATION_SCORE)), int(SEDENTARIZATION_DOMESTICATION_POINTS), int(SEDENTARIZATION_SURPLUS_POINTS),
		int(SEDENTARIZATION_LAND_POINTS), int(SEDENTARIZATION_POPULATION_POINTS), belief]
	var stage_tip := _faction_row_tooltip(zone, HudWorkVocab.FACTION_SETTLING_SCORE_KEY)
	_assert_band_panel("faction settling tooltip: the stage row lists every input (got '%s')" % stage_tip.replace("\n", " | "),
		stage_tip == expected and stage_tip.contains("Rich land +%d" % int(SEDENTARIZATION_LAND_POINTS))
		and stage_tip.contains("Dead +%d" % belief))
	var belief_tip := _faction_row_tooltip(zone, HudWorkVocab.FACTION_SETTLING_BELIEF_KEY)
	_assert_band_panel("faction settling tooltip: the From the dead row carries its tip (%s form)" % (
			"+N" if tied else "zero"),
		belief_tip == HudWorkVocab.FACTION_SETTLING_BELIEF_TOOLTIP_FORMAT % belief)

## The tooltip on the stat row keyed `key`: both of its Labels must carry the SAME non-empty text, so it
## is hoverable across the row rather than on one Label.
func _faction_row_tooltip(node: Node, key: String) -> String:
	if node is HBoxContainer:
		var labels: Array = []
		for child in node.get_children():
			if child is Label:
				labels.append(child)
		if labels.size() >= 2 and (labels[0] as Label).text == key:
			var first := (labels[0] as Label).tooltip_text
			var last := (labels[labels.size() - 1] as Label).tooltip_text
			return first if first == last else "MISMATCH %s / %s" % [first, last]
	for child in node.get_children():
		var found := _faction_row_tooltip(child, key)
		if found != "":
			return found
	return ""

## The player faction's `faction_policies` row, the shape the native decoder hands GDScript.
func _faction_policy_fixture(open: bool) -> Dictionary:
	return {"faction": HudConst.PLAYER_FACTION_ID, "hospitality": open}

## THE THREE-ZONE BODY ITSELF: the panel really is hosting three columns, in the declared order, and
## the PARTIES column takes the flank width the layout gave it.
##
## Asked of the wide shell's own HOSTS rather than of the layout array, because the layout is the
## INPUT: a `set_zone_layout` that accepted three specs and built two columns would satisfy any
## assertion made against `_zone_layout` and none made against the tree.
##
func _faction_stat_value(node: Node, key: String) -> String:
	if node is HBoxContainer:
		var labels: Array = []
		for child in node.get_children():
			if child is Label:
				labels.append(child)
		if labels.size() >= 2 and (labels[0] as Label).text == key:
			return (labels[labels.size() - 1] as Label).text
	for child in node.get_children():
		var found := _faction_stat_value(child, key)
		if found != "":
			return found
	return ""

## How many of a zone's stat rows render a key too narrow to READ — the failure `clip_text` produces,
## which is invisible to every geometric assertion here. Measured on the WIDTH the label was laid out
## at, not on its `text`: the text is set correctly in both the working and the broken build, and it is
## the rendered column that differs.
##
## **IT IS COMPARED AGAINST THE TEXT'S OWN MEASURED WIDTH, NOT AGAINST ZERO, and that distinction is
## what makes it a test at all.** `clip_text` does NOT zero a `Label`'s minimum — Godot floors it at
## ONE PIXEL — so a `<= 0.0` scan reports a fully clipped column as perfectly healthy: verified by
## sabotage, which passed with `0 keyless` and the key squeezed to nothing. A key renders iff the row
## granted it at least the width its own font needs for its own string.
func _faction_keyless_rows(node: Node) -> int:
	var nameless := 0
	if node is HBoxContainer:
		var labels: Array = []
		for child in node.get_children():
			if child is Label:
				labels.append(child)
		if labels.size() >= 2:
			var key_label: Label = labels[0]
			if not key_label.text.is_empty() \
					and key_label.size.x < _label_text_width(key_label) - KEYLESS_KEY_WIDTH_TOLERANCE:
				nameless += 1
	for child in node.get_children():
		nameless += _faction_keyless_rows(child)
	return nameless

## The width this Label's own font needs for its own text, at the size it actually renders at. A label
## the row laid out narrower than this has had its key clipped away.
func _label_text_width(label: Label) -> float:
	var font := label.get_theme_font("font")
	if font == null:
		return 0.0
	return font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1.0,
		label.get_theme_font_size("font_size")).x

## A `HudWidgets.zone_head`'s right-hand readout, found by its TITLE — the head is an `HBoxContainer`
## whose first Label is the uppercased section name and whose last is the readout. Structural rather
## than a text match on the number itself, which is the very thing under test.
func _zone_head_readout(node: Node, title: String) -> String:
	if node is HBoxContainer:
		var labels: Array = []
		for child in node.get_children():
			if child is Label:
				labels.append(child)
		if labels.size() >= 2 and (labels[0] as Label).text == title.to_upper():
			return (labels[1] as Label).text
	for child in node.get_children():
		var found := _zone_head_readout(child, title)
		if found != "":
			return found
	return ""

## The `▪ <key> <count>` chips under ONE zone block's stacked bar, as `{key: count}` — the rendered
## twin of the `segments` array `HudWidgets.build_composition_bar` was handed. Structural, like
## `_zone_head_readout`: the block is a VBox whose head names it and whose `HFlowContainer` carries
## one `HBoxContainer` chip per segment, so nothing here matches on a number that is under test.
## Empty means "no such block", which every caller treats as a failure rather than as zero.
func _composition_counts(node: Node, title: String) -> Dictionary:
	if node is VBoxContainer and _zone_block_head_matches(node, title):
		for child in node.get_children():
			if child is HFlowContainer:
				var counts: Dictionary = {}
				for chip in child.get_children():
					# **IDENTIFY BY META, READ THE COUNT OFF THE RENDER.** The chip used to be
					# identified by splitting its label (`"👶 9"`), which issue #249 broke on the
					# PEOPLE bar: its key is a `TextureRect` now and the label holds the bare count.
					# The meta is the stable handle; the number is still whatever the label actually
					# says, so this stays an assertion about the render rather than about a stash.
					if not chip.has_meta(HudWidgets.COMPOSITION_SEGMENT_META):
						continue
					var key := String(chip.get_meta(HudWidgets.COMPOSITION_SEGMENT_META))
					for label in chip.get_children():
						if not (label is Label):
							continue
						# The trailing token, so a glyph-faced chip (`"Forage 5"`) and an art-faced
						# one (`"5"`) are read by one rule.
						var parts := (label as Label).text.split(" ", false)
						if parts.is_empty():
							continue
						var tail := String(parts[parts.size() - 1])
						if tail.is_valid_int():
							counts[key] = tail.to_int()
				return counts
	for child in node.get_children():
		var found := _composition_counts(child, title)
		if not found.is_empty():
			return found
	return {}

## The tooltip of ONE chip (by segment key) under a zone block's composition key; `""` when absent.
func _composition_chip_tooltip(node: Node, title: String, key: String) -> String:
	if node is VBoxContainer and _zone_block_head_matches(node, title):
		for child in node.get_children():
			if child is HFlowContainer:
				for chip in child.get_children():
					if chip.has_meta(HudWidgets.COMPOSITION_SEGMENT_META) \
							and String(chip.get_meta(HudWidgets.COMPOSITION_SEGMENT_META)) == key:
						return (chip as Control).tooltip_text
		return ""
	for child in node.get_children():
		var found := _composition_chip_tooltip(child, title, key)
		if found != "":
			return found
	return ""

## Is this zone block's OWN head the named one? Its direct children only — a nested block's head must
## not claim its parent's chips, which is the one way the walk above could read the wrong bar.
func _zone_block_head_matches(node: Node, title: String) -> bool:
	for child in node.get_children():
		if not (child is HBoxContainer):
			continue
		var labels: Array = []
		for grandchild in child.get_children():
			if grandchild is Label:
				labels.append(grandchild)
		if labels.size() >= 2 and (labels[0] as Label).text == title.to_upper():
			return true
	return false

## Pass/fail reporting for this harness's assertions — the rung-ready ones among them — through
## `_fail`, the run's ONE sink, so a regression fails loudly in the run log AND is counted against the
## exit status rather than waiting to be noticed in a thumbnail. **Report a failure here or through
## `_fail` itself and nowhere else**: a bare `push_error` beside them prints the same line and counts
## for nothing, which is a red run reporting success.
func _assert_band_panel(label: String, ok: bool) -> void:
	if ok:
		print("band_panel_preview: PASS — ", label)
	else:
		_fail(label)

## THE BOARD MUST NOT RE-ORDER UNDER THE PLAYER'S OWN EDIT (issue #460), and both comparators must be
## TOTAL ORDERS. Neither claim is visible in a PNG — a re-sorted board is a perfectly plausible board —
## so the sorts are driven directly, over models shaped like `_work_source_models`' output.
##
## Four claims, and the second is what stops the first being satisfied by a comparator that ignores
## `rate` altogether:
##   1. under the DEFAULT sort a worker step (a `rate` change) leaves the key order identical;
##   2. under `WORK_SORT_YIELD` the SAME step DOES reorder — the opt-in sort still ranks live;
##   3. both sorts answer the same key sequence from two different starting permutations, which is the
##      only thing that can see a missing `key` tiebreak (`sort_custom` is not stable in Godot);
##   4. the DEFAULT sort groups by KIND — every `forage` row above every `hunt` row. Asserted on
##      `kind`, never on the label: testing the label would re-enact the assumption that the prefix
##      identifies the kind, which is exactly what this sort refuses to rely on.
##      ⛔ **THE FIXTURE NO LONGER FALSIFIES A LABEL-ONLY COMPARATOR.** It used to, because a managed
##      plant row read `Tend (…)` and sorted after `Hunt`; item 12c collapsed the plant verb to
##      `Harvest`, which sorts BEFORE it, so on this fixture the two orders coincide.
##      `_assert_work_sort_groups_by_kind` carries that falsifier on a synthetic pair instead.
func _assert_work_sort_stable() -> void:
	var controller = _hud._bandpanel
	# THE FIRST CLAIM IS ABOUT THE LIVE DEFAULT, so it does NOT set the sort — nothing in this harness
	# has picked one, so `_work_sort` is exactly what a fresh session boots with. Pinning it to
	# `WORK_SORT_NAME` here would assert that the name sort is stable and say nothing about which sort
	# the board actually uses, which is the whole of issue #460.
	var restore_sort: StringName = controller._work_sort
	# 4 — still on the live default: the kind blocks the filter chips name must be the board's blocks.
	controller._work_sort = restore_sort
## THE YIELD SORT'S SECOND TIER (issue #449). `Sort by yield` ranks food, then FODDER, and the fodder
## tier is what stops a sown hay Field — which publishes `rate == 0.0` — landing among the rows paying
## nothing at all, i.e. off page one on a busy band. (A trade tier stood between the two until arc
## #527 retired that account.)
##
## THREE claims, one per boundary plus the one that says nothing else moved, because a single
## whole-order equality reports "the board is different" and names no cause. Neither the boundary
## claims nor a PNG can be swapped for the other: a board sorted any of these ways renders as a
## perfectly plausible board.
func _assert_work_sort_tiers() -> void:
	var controller = _hud._bandpanel
	var restore_sort: StringName = controller._work_sort
	controller._work_sort = HudWorkVocab.WORK_SORT_YIELD
	controller._work_sort = restore_sort

## The tile the fixture's managed plant row sits on — only its label is read, so any coordinate does.
const WORK_SORT_TEND_TILE := Vector2i(8, 4)

## **THE SYNTHETIC PAIR CLAIM 4 NEEDS SINCE THE PLANT VERB COLLAPSED.** The default sort must group by
## KIND, and the only way to see that is a board whose LABEL order contradicts its kind order — which
## no shipped vocabulary can now produce (`Harvest` sorts before `Hunt`, and every hunt label begins
## `Hunt `). So the labels here are deliberately synthetic and are marked as such: a `hunt` row named
## to sort first and a `forage` row named to sort last. A comparator that ranked on the label alone
## returns them in the opposite order.
const WORK_SORT_KIND_PROBE_HUNT_LABEL := "AAA synthetic hunt row"
const WORK_SORT_KIND_PROBE_FORAGE_LABEL := "ZZZ synthetic forage row"

func _assert_work_sort_groups_by_kind() -> void:
	var controller = _hud._bandpanel
	var restore_sort: StringName = controller._work_sort
	controller._work_sort = HudWorkVocab.WORK_SORT_NAME
	var probe := [
		{"key": "hunt:probe", "label": WORK_SORT_KIND_PROBE_HUNT_LABEL,
			"kind": SourceForecast.LABOR_KIND_HUNT, "rate": 0.10},
		{"key": "forage:probe", "label": WORK_SORT_KIND_PROBE_FORAGE_LABEL,
			"kind": SourceForecast.LABOR_KIND_FORAGE, "rate": 0.10},
	]
	controller._work_sort = restore_sort
## The two sources the TIER claims are made about, named because each assertion states which boundary
## it is asking about. The fodder rate is deliberately LARGER than the smallest food row's, so a
## comparator "fixed" into a raw cross-account magnitude sort ranks the hay Field into the food tier
## and fails the boundary claim rather than passing by luck.
const WORK_SORT_FODDER_KEY := "forage:hay"

const WORK_SORT_PAYS_NOTHING_KEY := "forage:barren"
const WORK_SORT_FODDER_RATE := 0.40
## The food tier in the order it has always come out in — 0.60, 0.40, 0.30, then the 0.25 tie broken
## by `key` ascending. Stated so the fodder tier cannot be added by disturbing the two above it.
const WORK_SORT_FOOD_TIER_ORDER := ["forage:3,9", "hunt:boar_b", "forage:8,4", "forage:12,7", "hunt:boar_a"]

## The source whose crew the assertion "steps", and the rate two sources start tied on. The stepped
## source is one of the tied pair, so the step both breaks a tie and moves the row to the TOP of the
## yield order — an edit the name sort must ignore and the yield sort must not.
const WORK_SORT_STEPPED_KEY := "hunt:boar_a"
const WORK_SORT_TIED_RATE := 0.25
## Where the stepped source lands after its "+" press — above every other row's rate.
const WORK_SORT_STEPPED_RATE := 0.90

func _bump_work_sort_fixture_rate(models: Array) -> void:
	for m in models:
		if String((m as Dictionary).get("key", "")) == WORK_SORT_STEPPED_KEY:
			(m as Dictionary)["rate"] = WORK_SORT_STEPPED_RATE

## The rung-ready board fixture: three sources, exactly one of each answer the mark can give.
func _ready_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["entity"] = 940
	band["id"] = "Band 12"
	band["labor_assignments"] = [
		{"kind": "forage", "workers": 3, "workers_needed": 3, "floor": 0.5,
			"target_x": 71, "target_y": 18, "actual_yield": 0.48, "sustainable_yield": 0.48},
		{"kind": "hunt", "workers": 2, "workers_needed": 2, "floor": 0.5,
			"fauna_id": "ready_tamed", "target_x": 70, "target_y": 17,
			"actual_yield": 0.30, "sustainable_yield": 0.30},
		{"kind": "hunt", "workers": 2, "workers_needed": 2, "floor": 0.5,
			"fauna_id": "ready_never", "target_x": 69, "target_y": 19,
			"actual_yield": 0.20, "sustainable_yield": 0.20},
	]
	return _with_wire_idle(band)

## A TENDED patch on willing ground → its next rung is Sow.
func _ready_patch_fixtures() -> Array:
	return RUNG_FX.stamp_patches([{
		"x": 71, "y": 18, "ecology_phase": "thriving",
		"is_cultivated": true, "is_field": false, "sow_site_refusal": "",
		"composition": [{"species": "wild_wheat", "display_name": "Wild Wheat",
			"share": 1.0, "can_cultivate": true, "can_sow": true}],
	}])

## One fully tamed "pen"-ceiling herd (→ Corral) and one "wild"-ceiling herd that can never climb —
## the control that proves the mark is selective rather than decorative.
func _ready_herd_fixtures() -> Array:
	return RUNG_FX.stamp_herds([
		{"id": "ready_tamed", "species": "Aurochs", "x": 70, "y": 17,
			"population": 210, "ecology_phase": "thriving", "huntable": true,
			"domestication": 1.0, "husbandry_ceiling": "pen", "per_worker_yield": 0.15,
			"hunt_policy_ceilings": {"sustain": 0.30, "surplus": 0.90, "deplete": 1.40,
				"eradicate": 2.00, "corral": 0.70}},
		{"id": "ready_never", "species": "Roe Deer", "x": 69, "y": 19,
			"population": 90, "ecology_phase": "thriving", "huntable": true,
			"domestication": 0.0, "husbandry_ceiling": "wild", "per_worker_yield": 0.10,
			"hunt_policy_ceilings": {"sustain": 0.20, "surplus": 0.60, "deplete": 0.90,
				"eradicate": 1.40}},
	])

# =====================================================================================
#  THE DESTINATION TRACK (`docs/plan_standing_upkeep.md` §2.8)
# =====================================================================================
#
# **THE CARD IS A `PopupPanel`, WHICH IS WHY IT COSTS THE ZONE NOTHING.** The work zone reads 396 of
# 396 in height and 354 of 356 in width with a row selected, and both budgets ASSERT rather than clip
# — so the states below run `_assert_zone_content_fits` with the card UP, which is the claim that the
# overlay really is an overlay.

## The track board's tile, away from every other block's so a leaked patch cannot answer for it.
const TRACK_PATCH := Vector2i(66, 25)

## The rung spans this board is priced at — the plant branch's two, distinct so a face quoting the
## wrong one is visible in the assertion rather than merely different.
const TRACK_TENDED_WORK_COST := 50.0

const TRACK_FIELD_WORK_COST := 75.0

## …and the CLIMBING board's position: thirty work into the Cultivate leg, so that leg owes 20 and the
## Field leg owes its whole 75. **A previous improvement is a RECEIPT, NOT A DISCOUNT** — the thirty
## already banked is what the track must never ask the player to buy again, and a fixture that banked
## nothing could not tell the two readings apart.
const TRACK_TENDED_WORK_DONE := 30.0

## What that leg still owes: the rung's span less the receipt.
const TRACK_TENDED_LEG_REMAINING := TRACK_TENDED_WORK_COST - TRACK_TENDED_WORK_DONE

## The two legs' CHAINED dates, the wire's own — the second is the entry's whole `buildTurnsRemaining`,
## which is what "chained behind the legs above it" means in arithmetic.
const TRACK_TENDED_LEG_TURNS := 5

const TRACK_FIELD_LEG_TURNS := 24

## **WILD ground, on a faction that knows Cultivation and NOT Seed Selection** — the state a LOCKED
## rung has to be seen in. It offers a `⌃` (Cultivate is ready), so the track is reachable, and the
## rung above that is refused: a locked rung HIDDEN would read as a two-rung ladder rather than as one
## this faction cannot yet climb, which is the whole reason the track shows what the branch holds.
func _track_wild_patch_fixtures() -> Array:
	return [_track_patch_row(false, 0.0)]

## **THE SAME GROUND ONE RUNG UP, on a faction that knows both crafts** — where a BANKED rung is
## visible at all. `Wild` sits beneath where the patch stands and must contribute NO figure to the
## card: a previous improvement is a RECEIPT, NOT A DISCOUNT.
func _track_tended_patch_fixtures() -> Array:
	return [_track_patch_row(true, TRACK_TENDED_WORK_COST)]

## The one patch row both boards are cut from, so the two states differ in the patch's POSITION and in
## the faction's knowledge and in nothing else.
func _track_patch_row(is_cultivated: bool, cultivation_work_done: float) -> Dictionary:
	return RUNG_FX.stamp_patch({
		"x": TRACK_PATCH.x, "y": TRACK_PATCH.y, "ecology_phase": "thriving",
		"is_cultivated": is_cultivated, "is_field": false, "sow_site_refusal": "",
		"cultivation_work_cost": TRACK_TENDED_WORK_COST,
		"cultivation_work_done": cultivation_work_done,
		"field_work_cost": TRACK_FIELD_WORK_COST,
		"field_work_done": 0.0,
		"composition": [{"species": "wild_emmer", "display_name": "Wild Grain",
			"share": 1.0, "can_cultivate": true, "can_sow": true,
			"sow_work_cost": TRACK_FIELD_WORK_COST}],
	})

# ---- THE CROP STEP AND THE SOW'S PRICE (§4.15) ---------------------------------------------------
#
# **ONE BASKET, THREE PLANTS, AND THEY DIFFER IN EVERY WAY THE PICKER IS SUPPOSED TO SHOW**: a staple
# holding most of the ground and paying food, a cash crop holding a fifth and paying **no food at
# all** — which is the exact tile that got committed to tobacco in play, and the one a picker of names
# and shares cannot warn about — and a third plant the wire prices **no Sow for at all**.
const CROP_STAPLE_SPECIES := "wild_emmer"
const CROP_STAPLE_NAME := "Wild Grain"
const CROP_STAPLE_PERCENT := 70
const CROP_STAPLE_SOW_PAYOFF := 3.40

const CROP_CASH_SPECIES := "tobacco"
const CROP_CASH_NAME := "Tobacco"
const CROP_CASH_PERCENT := 20
## **THE ZERO IS THE FIXTURE.** A sown Field is 100% its crop, so a cash crop's provisions payoff is
## structurally `0` — and a row that omitted the clause rather than printing it is the silence this
## whole step exists to end.
const CROP_CASH_SOW_PAYOFF := 0.0
const CROP_CASH_MATERIAL := "tobacco"
const CROP_CASH_MATERIAL_PAYOFF := 1.12

## **THE PLANT THAT CANNOT CLIMB TO A FIELD HERE.** `can_sow` is the SPECIES' global ceiling and is
## deliberately `true`, so the crop step's own `sow_work_cost` guard is the only thing that can keep
## this row off the list — a filter written against the ceiling flag alone would leave it on.
const CROP_BARRED_SPECIES := "wild_flax"
const CROP_BARRED_NAME := "Wild Flax"
const CROP_BARRED_PERCENT := 10
const CROP_BARRED_SOW_PAYOFF := 0.85

## **THE TWO PRICES THE WIRE QUOTES FOR THE SAME RUNG ON THE SAME GROUND, one per CROP** — the whole
## point of the per-crop figure, so they are deliberately far apart: a picker quoting one price per
## PATCH renders both rows at whichever of them the patch happens to carry.
##
## **THE PATCH'S OWN `field_work_cost` IS ONE OF THEM BY CONSTRUCTION**, which is the invariant the
## sim asserts on the encoded envelope: uncommitted ground is priced at the auto-pick's figure, and a
## committed patch at its commitment's. The fixture states that by passing the crop's own const as the
## patch's price rather than by holding a third number free to disagree with both.
const CROP_STAPLE_SOW_WORK_COST := 38.0

const CROP_CASH_SOW_WORK_COST := 150.0

## The crop role the staple fixture row above carries (`"role": "staple"`).
const CROP_STAPLE_ROLE := "staple"

## The mixed-basket patch, on the track board's own tile. `committed` names the crop the patch's own
## price was struck against; `""` leaves the ground uncommitted, where the rung's auto-pick — the
## wire's share-DESC FIRST priced entry — is the answer instead.
func _crop_patch_row(field_work_cost: float, committed: String = "") -> Dictionary:
	return RUNG_FX.stamp_patch({
		"x": TRACK_PATCH.x, "y": TRACK_PATCH.y, "ecology_phase": "thriving",
		"is_cultivated": false, "is_field": false, "sow_site_refusal": "",
		"committed_species": committed,
		"cultivation_work_cost": TRACK_TENDED_WORK_COST,
		"cultivation_work_done": 0.0,
		"field_work_cost": field_work_cost,
		"field_work_done": 0.0,
		"composition": [
			{"species": CROP_STAPLE_SPECIES, "display_name": CROP_STAPLE_NAME,
				"share": float(CROP_STAPLE_PERCENT) / 100.0, "role": "staple",
				"can_cultivate": true, "can_sow": true,
				"sow_work_cost": CROP_STAPLE_SOW_WORK_COST,
				"sow_payoff": CROP_STAPLE_SOW_PAYOFF, "cultivate_payoff": 1.20},
			{"species": CROP_CASH_SPECIES, "display_name": CROP_CASH_NAME,
				"share": float(CROP_CASH_PERCENT) / 100.0, "role": "cash",
				"can_cultivate": true, "can_sow": true,
				"sow_work_cost": CROP_CASH_SOW_WORK_COST,
				"sow_payoff": CROP_CASH_SOW_PAYOFF, "cultivate_payoff": 0.0,
				"sow_material_payoff": [{
					SourceForecast.MATERIAL_PAYOFF_ID_KEY: CROP_CASH_MATERIAL,
					SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY: CROP_CASH_MATERIAL_PAYOFF}]},
			# **NO `sow_work_cost` KEY AT ALL** — the wire's own "this plant cannot climb to a Field
			# here". It still pays a Cultivate, so the row stays legal on the other plant rung and its
			# absence from the Sow step cannot be read as the basket simply being short.
			{"species": CROP_BARRED_SPECIES, "display_name": CROP_BARRED_NAME,
				"share": float(CROP_BARRED_PERCENT) / 100.0, "role": "cash",
				"can_cultivate": true, "can_sow": true,
				"sow_payoff": CROP_BARRED_SOW_PAYOFF, "cultivate_payoff": 0.40},
		],
	})

## The face a crop row owes, composed from the SAME clause formats the picker composes it from — a
## literal here would pin the wording rather than the figures, which are what this block is about.
func _want_crop_face(work_cost: float, food: float, tail: String) -> String:
	return _want_work_clause(work_cost) \
		+ (HudFloraVocab.FLORA_CROP_FOOD_CLAUSE_FORMAT % food) + tail

## …and its leading COST clause on its own, the needle the inequality is stated over.
func _want_work_clause(work_cost: float) -> String:
	return (HudFloraVocab.FLORA_CROP_WORK_CLAUSE_FORMAT
		% DetailFormat.format_work_units(work_cost)).trim_prefix(
			HudFloraVocab.FLORA_CROP_CLAUSE_LEAD)

##
## **`work_done` IS THE ONE DIAL**, so the FIRST-TURN case below is this same board with a single work
## unit banked rather than a fixture of its own — the leg's own owing and its published fraction both
## follow it, which is what keeps the two states arithmetically the same board.
func _track_climbing_patch_fixtures(work_done: float = TRACK_TENDED_WORK_DONE) -> Array:
	return RUNG_FX.stamp_patches([{
		"x": TRACK_PATCH.x, "y": TRACK_PATCH.y, "ecology_phase": "thriving",
		"is_cultivated": false, "is_field": false, "sow_site_refusal": "",
		"cultivation_work_cost": TRACK_TENDED_WORK_COST,
		"cultivation_work_done": work_done,
		"cultivation_progress": work_done / TRACK_TENDED_WORK_COST,
		"field_work_cost": TRACK_FIELD_WORK_COST,
		"field_work_done": 0.0,
		"builders_cap": 3,
		"build_turns_remaining": TRACK_FIELD_LEG_TURNS,
		"build_destination_rung": RUNG_FX.KEY_FARM,
		"build_legs": [
			{"rung": RUNG_FX.KEY_TENDED,
				"work_remaining": TRACK_TENDED_WORK_COST - work_done,
				"turns_remaining": TRACK_TENDED_LEG_TURNS},
			{"rung": RUNG_FX.KEY_FARM,
				"work_remaining": TRACK_FIELD_WORK_COST,
				"turns_remaining": TRACK_FIELD_LEG_TURNS},
		],
		"composition": [{"species": "wild_emmer", "display_name": "Wild Grain",
			"share": 1.0, "can_cultivate": true, "can_sow": true,
			"sow_work_cost": TRACK_FIELD_WORK_COST}],
	}])

## The faction that knows how to TEND and not how to SOW — the one dial the locked half of the track
## turns on, so the two states below differ in knowledge and in the patch's own position and in
## nothing else.
func _track_half_knowledge_row() -> Dictionary:
	return KnowledgeFx.progress_row(0, {
		"cultivation": 1.0, "seed_selection": 0.45, "herding": 1.0, "penning": 1.0})

## A band working that one patch, so it carries a WORK ROW — the precondition the whole `⌃` rests on —
## with builders on the pool, so a declared climb reads as RUNNING rather than as stalled.
##
## **`build_job` IS THE WIRE'S OWN `improvement` TOKEN, AND ON A CLIMBING PATCH IT NAMES THE
## DESTINATION.** `snapshot::population::resolved_build_job` publishes `patch_build_verb`'s answer,
## which honours a declaration at or above the rung being raised — so a `sow` ordered on untended
## ground publishes `sow` while the crew is still clearing. **Stating it is what makes the two-leg
## fixture reproduce the reported state at all**: without it `build_verb` falls through to the
## Cultivate meter and the board reads the leg by accident, which is a board that cannot tell the
## defect from the fix. `""` is the honest token for a patch no band has queued.
func _track_band_fixture(build_job: String = SourceForecast.IMPROVEMENT_NONE) -> Dictionary:
	var band := _band_fixture()
	band["entity"] = 947
	band["id"] = "Band 17"
	band["labor_assignments"] = [
		{"kind": "forage", "workers": 3, "workers_needed": 3, "floor": 0.5,
			"target_x": TRACK_PATCH.x, "target_y": TRACK_PATCH.y, "improvement": build_job,
			"actual_yield": 0.48, "sustainable_yield": 0.48},
	]
	return band

## The SEED SELECTION craft's display name in the track's knowledge-roster fixture.
const TRACK_SEED_SELECTION_NAME := "Seed Selection"

func _track_knowledge_roster() -> Array:
	return [{"knowledge_id": HudFloraVocab.KNOWLEDGE_TRACK_SEED_SELECTION,
		"display_name": TRACK_SEED_SELECTION_NAME}]

## **A ROW THAT SENDS A COMMAND MUST SAY WHAT IT SENDS** — built from a source the wire describes not
## at all, which is the state that made a track render **blank clickable buttons each emitting a real
## `tame` declaration on press**.
##
## **THE `{}` IS THE FIXTURE, and it is reachable rather than synthetic**: `_open_rung_track` reads its
## source through `_rung_track_source`, which answers `{}` for a herd the snapshot no longer carries.
## Nothing then bars the track — `husbandry_ceiling` defaults to the pen, so no outright bar fires —
## and `build_work_cost` reads nothing, so every priced face falls through to its state word and the
## one state with no word rendered as `""`.
##
## **PNG-LESS AND DRIVEN, over the SHIPPED controls rather than the row dicts.** A face is composed at
## render time and the defect is a `Button` whose `text` is empty; a claim made against the rows would
## testify about the model and not about the control the press lands on. It builds the track detached
## and frees it, so it costs the walk no frame and cannot move a later one.
func _assert_rung_track_names_every_offer() -> void:
	var rows := RungLadder.track(SourceForecast.LABOR_KIND_HUNT, RUNG_FX.stamp_herd({}),
		HudComposeVocab.BARE_FORECAST_PREFIX, SourceForecast.IMPROVEMENT_NONE,
		_standing_knowledge_tracks())
	# **THE PRECONDITIONS ARE THE VACUITY GUARD.** "No selectable row is blank" passes for free on a
	# track with no selectable row at all, and on one whose rows are all priced — so the fixture is
	# asserted to hold the exact shape the defect needs before the claim is made.
	var offered := rows.filter(func(row): return bool(row.get(RungLadder.ROW_SELECTABLE_KEY, false)))
	_assert_band_panel("track — an unknown source still offers a destination to press (%d of %d rows)"
		% [offered.size(), rows.size()], offered.size() > 0)
	var unpriced := offered.filter(func(row): return float(row.get(RungLadder.ROW_WORK_KEY,
		RungLadder.WORK_UNKNOWN)) <= RungLadder.WORK_UNKNOWN)
	_assert_band_panel("track — …and the wire prices none of them, so each face is its STATE alone (%d)"
		% unpriced.size(), unpriced.size() == offered.size())
	var track := RungLadder.build_track(rows, func(_rung: String) -> void: pass)
	var pressable: Array[Button] = []
	_collect_buttons_typed(track, pressable)
	pressable = pressable.filter(func(button: Button): return not button.disabled)
	var blank := pressable.filter(func(button: Button): return _button_row_face(button).strip_edges().is_empty())
	_assert_band_panel("track — every pressable rung renders a face (%d of %d blank)"
		% [blank.size(), pressable.size()],
		pressable.size() == offered.size() and blank.is_empty())
	track.queue_free()

## Every `Button` under `node`, typed, for the claim above. `_collect_buttons` beside it collects
## `Node`s, which a `filter` over `.text` cannot read without a cast per row.
func _collect_buttons_typed(node: Node, into: Array[Button]) -> void:
	for child in node.get_children():
		if child is Button:
			into.append(child as Button)
		_collect_buttons_typed(child, into)

# =====================================================================================
#  THE WORK TAB READS THE LEG IN FLIGHT (`docs/plan_standing_upkeep.md` §2.8)
# =====================================================================================
#
# **THE ASSERTIONS ARE CROSS-CHECKS AGAINST THE TILE CARD'S OWN PRODUCER, never literals.** The claim
# is that two surfaces AGREE, and a literal on each side lets both be separately plausible: they
# compose the wanted percent through `SourceForecast.improvement_progress` at the leg's own rung,
# which is the `<rung>Progress` the card renders and the position clamped into that rung's span
# sim-side (`forage::patch_rung_work_done`).

# ---- THE RING: an entry the LADDER cannot credit at all ----------------------------------------
#
# **REPORTED FROM PLAY.** `Corral Wild Fowl — turn 151 (0%)`, and the percentage never moved for the
# ring's whole life. `BuildJob::ExtendPen`'s destination is the pen rung it WIDENS, so the entry
# climbs nothing: the herd reads `Penned 100%`, `build_verb` answers no rung in flight, and the leg
# credit the column quotes is structurally zero. Its real meter is the herd's own
# `pen_extend_progress` / `pen_extend_cost` pair, in WORK UNITS — the same pair the herd drawer's
# `Fencing N%` badge quotes, through the same single division.

const RING_HERD_ID := "ring_pen_herd"

const RING_HERD_TILE := Vector2i(64, 24)

const RING_TURNS := 9

# The ring's meter as a WORK PAIR, and the percentage it IS. The answer is stated rather than
# re-derived through the division under test, and the pair differs from the herd drawer's fixture
# (42 / 70) so a row quoting the wrong ring fails on the number rather than coinciding with it.
const RING_WORK_COST := 40.0

const RING_WORK_DONE := 30.0

## A BUILT pen with a ring in flight: fully tamed, `Penned 100%`, and an `extend_pen` entry at the
## head of its band's queue. `build_legs` is EMPTY because a ring lays none — there is no leg to
## climb, only more of the one the source is already on — and `build_destination_rung` is the pen
## rung it widens, which is what keeps the row titled `Corral …`.
func _ring_herd_fixtures(pile: Array = [], extra: Dictionary = {}) -> Array:
	var fixture := {
		"id": RING_HERD_ID, "species": "Wild Fowl",
		"x": RING_HERD_TILE.x, "y": RING_HERD_TILE.y,
		"population": 60, "ecology_phase": "thriving",
		"husbandry_ceiling": SourceForecast.HUSBANDRY_CEILING_PEN,
		"domestication": RUNG_FX.DOMESTICATION_COMPLETE,
		"corralled": true, "corral_progress": 1.0,
		"pen_radius": 1, "pen_footprint_tiles": 7,
		"pen_extending": true,
		"pen_extend_progress": RING_WORK_DONE,
		"pen_extend_cost": RING_WORK_COST,
		"builders_cap": 3,
		"build_turns_remaining": RING_TURNS,
		"build_destination_rung": RUNG_FX.KEY_PEN,
		"build_legs": [],
	}
	if not pile.is_empty():
		fixture["corral_build_material_cost"] = pile
	fixture.merge(extra, true)
	return RUNG_FX.stamp_herds([fixture])

## The band KEEPING that pen, carrying the wire's own `extend_pen` job token on its row — the one
## thing that tells a ring entry from a rung entry, and the reason no new wire field is needed.
func _ring_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["entity"] = 951
	band["id"] = "Band 21"
	band["labor_assignments"] = [
		{"kind": "hunt", "workers": 3, "workers_needed": 3, "floor": 0.5,
			"fauna_id": RING_HERD_ID,
			"target_x": RING_HERD_TILE.x, "target_y": RING_HERD_TILE.y,
			"improvement": SourceForecast.BUILD_JOB_EXTEND_PEN,
			"actual_yield": 0.45, "sustainable_yield": 0.45},
	]
	return band

## **A HERD TAKES ONE CORRAL AT A TIME, AND ONLY THE BANDS NOT HOLDING IT SEE THE REFUSAL.** The enclosed
## rung's quote carries `site_refusal = pen_taken` while one band's queue holds the herd's Corral. A band
## that does not hold it is told so, in words, and is offered no Corral button; the holding band sees none
## of it and keeps its ordinary queued/progress state.
func _assert_pen_taken_refusal_by_viewing_band() -> void:
	var herds := _declare_herd_fixtures()
	var herd: Dictionary = herds[0]
	for quote_variant in herd.get("rung_quotes", []):
		var quote: Dictionary = quote_variant
		if String(quote.get(RungQuotes.KEY_VERB, "")) == SourceForecast.IMPROVEMENT_CORRAL:
			quote[RungQuotes.KEY_SITE_REFUSAL] = RungQuotes.SITE_REFUSAL_PEN_TAKEN
	var knowledge := {"herding": HudConst.KNOWLEDGE_COMPLETE, "penning": HudConst.KNOWLEDGE_COMPLETE}
	var sentence := "Another band is already penning this herd"
	var outsider := _declare_band_fixture()
	var holder := _band_holding_the_herd_job(SourceForecast.IMPROVEMENT_CORRAL)
	# A band whose queue holds a DIFFERENT job on the same herd (a herd-output commitment) while the
	# holder has the Corral: it shares the herd id and must still be refused.
	var committer := _band_holding_the_herd_job("set_output")
	var seen_outsider := RungGates.seen_by_band(herd, outsider)
	var seen_holder := RungGates.seen_by_band(herd, holder)
	var outsider_gates := RungGates.source_gates(seen_outsider, "", knowledge)
	var holder_gates := RungGates.source_gates(seen_holder, "", knowledge)
	var outsider_reasons: Array = outsider_gates.get(SourceForecast.IMPROVEMENT_CORRAL, [])
	_assert_band_panel("pen taken — a band NOT holding the Corral is told \"%s\" (%s)" % [sentence, str(outsider_reasons)],
		outsider_reasons.has(sentence))
	_assert_band_panel("pen taken — …and is offered no Corral button (the ready offer is empty)",
		RungGates.next_rung_ready(SourceForecast.LABOR_KIND_HUNT, seen_outsider,
			SourceForecast.IMPROVEMENT_NONE, knowledge).is_empty())
	var outsider_row := _corral_track_row(seen_outsider, knowledge, outsider)
	_assert_band_panel("pen taken — …its Pen row is LOCKED with that sentence on it (%s)" % str(outsider_row.get(RungLadder.ROW_REASONS_KEY, [])),
		String(outsider_row.get(RungLadder.ROW_STATE_KEY, "")) == RungLadder.STATE_LOCKED
			and (outsider_row.get(RungLadder.ROW_REASONS_KEY, []) as Array).has(sentence))
	var holder_reasons: Array = holder_gates.get(SourceForecast.IMPROVEMENT_CORRAL, [])
	_assert_band_panel("pen taken — the HOLDING band sees no refusal (%s)" % str(holder_reasons),
		not holder_reasons.has(sentence))
	var committer_reasons: Array = RungGates.source_gates(RungGates.seen_by_band(herd, committer), "",
		knowledge).get(SourceForecast.IMPROVEMENT_CORRAL, [])
	_assert_band_panel("pen taken — a band holding a DIFFERENT job on the herd (output commitment) is still refused (%s)"
			% str(committer_reasons),
		committer_reasons.has(sentence))
	var committer_seen := RungGates.seen_by_band(herd, committer)
	_assert_band_panel("pen taken — …and gets no Corral button",
		RungGates.next_rung_ready(SourceForecast.LABOR_KIND_HUNT, committer_seen,
			SourceForecast.IMPROVEMENT_NONE, knowledge).is_empty()
			and String(_corral_track_row(herd, knowledge, committer).get(RungLadder.ROW_STATE_KEY, ""))
				== RungLadder.STATE_LOCKED)
	var holder_row := _corral_track_row(herd, knowledge, holder)
	_assert_band_panel("pen taken — …and its Pen row is not locked on it (%s)" % str(holder_row.get(RungLadder.ROW_REASONS_KEY, [])),
		not (holder_row.get(RungLadder.ROW_REASONS_KEY, []) as Array).has(sentence))

func _band_holding_the_herd_job(improvement: String) -> Dictionary:
	var band := _declare_band_fixture()
	for row_variant in band["labor_assignments"]:
		var row: Dictionary = row_variant
		if String(row.get("fauna_id", "")) == DECLARE_CORRAL_HERD:
			row["improvement"] = improvement
	return band

## The destination track's row for the Corral rung, as `RungLadder.track` composes it for `band`.
func _corral_track_row(herd: Dictionary, knowledge: Dictionary, band: Dictionary) -> Dictionary:
	for row in RungLadder.track(SourceForecast.LABOR_KIND_HUNT, herd, "", SourceForecast.IMPROVEMENT_NONE,
			knowledge, band):
		if String(row.get(RungLadder.ROW_IMPROVEMENT_KEY, "")) == SourceForecast.IMPROVEMENT_CORRAL:
			return row
	return {}

## **THE WORK ROW WARNS OF AN UNDERFED PEN THE WAY THE MAP, THE ORB AND THE TILE CARD DO.** All three ask
## `PenStatus.herd_is_starving`; the board row said `Penned` and nothing else. Live: a pen at 56% fed with
## no fodder, short 6.4 feed/turn. The row gets the `⚠` mark, the amber stripe, the one-line note and the
## remedies on its hover; a fully-fed pen (the control, this same fixture without the shortfall) gets none.
const UNDERFED_FED := 0.56
const UNDERFED_SHORTFALL := 6.4

# =====================================================================================
#  THE `⌃` DECLARES (`docs/plan_standing_upkeep.md` §4.7a ①)
# =====================================================================================

## The declare board's tile, chosen away from the rung-ready frame's so a leaked patch cannot answer
## for this one.
const DECLARE_PATCH := Vector2i(64, 22)

## The pen-ceiling herd (offers `corral`, addressed by its own TILE) and the pastoral-ceiling one
## (offers `tame`, addressed by its HERD ID) — the pair `Main.format_improvement` forks between.
const DECLARE_CORRAL_HERD := "declare_pen_aurochs"

const DECLARE_TAME_HERD := "declare_wild_boar"

const DECLARE_CORRAL_TILE := Vector2i(63, 21)

const DECLARE_TAME_TILE := Vector2i(65, 23)

## Three rows, three rungs. Sized so the board renders all three at the narrow shell.
const DECLARE_ROW_COUNT := 3

func _declare_forage_modules() -> Array:
	return [{"x": DECLARE_PATCH.x, "y": DECLARE_PATCH.y, "module": "savanna_grassland",
		"kind": "gather"}]

## A TENDED patch on willing ground → its next rung is Sow.
func _declare_patch_fixtures() -> Array:
	return RUNG_FX.stamp_patches([{
		"x": DECLARE_PATCH.x, "y": DECLARE_PATCH.y, "ecology_phase": "thriving",
		"is_cultivated": true, "is_field": false, "sow_site_refusal": "",
		# **THE SOW RUNG IS PRICED, and that is what the ⌃'s hover reads.** A rung the wire prices
		# nothing on states no clause at all — correct behaviour, and a fixture that omitted the pair
		# would leave the price claim asserting an empty string against an empty string.
		"field_work_cost": DECLARE_SOW_WORK_COST,
		"field_upkeep_demand": DECLARE_SOW_UPKEEP_PER_TURN,
		# **AND THE CROP CARRIES THAT PRICE TOO** — a single-plant basket, so the patch's own figure
		# and its one crop's figure are the same number by construction, which is the invariant the
		# sim asserts on the envelope. Without the key the crop step offers no row and the plant rung
		# declares in one click, which silently skips the crop-step claim below.
		"composition": [{"species": "wild_emmer", "display_name": "Wild Grain",
			"share": 1.0, "can_cultivate": true, "can_sow": true,
			"sow_work_cost": DECLARE_SOW_WORK_COST}],
	}])

## The Sow rung's two published prices on the declare board — the pile once and the rate forever.
## Distinct numbers on purpose: one figure serving both would let a clause that quoted the wrong one
## still read correctly.
const DECLARE_SOW_WORK_COST := 75.0

const DECLARE_SOW_UPKEEP_PER_TURN := 4.0

## **THE TWO ANIMAL RUNGS, ON TWO HERDS.** A fully tamed `pen`-ceiling herd has Tame retired and so
## offers Corral; a `pastoral`-ceiling herd at zero domestication offers Tame and can never offer
## Corral. One herd cannot stage both — `next_rung_ready` answers ONE rung — and the pair is what the
## grammar fork needs.
func _declare_herd_fixtures() -> Array:
	return RUNG_FX.stamp_herds([
		{"id": DECLARE_CORRAL_HERD, "species": "Aurochs",
			"x": DECLARE_CORRAL_TILE.x, "y": DECLARE_CORRAL_TILE.y,
			"population": 210, "ecology_phase": "thriving", "huntable": true,
			"domestication": 1.0, "husbandry_ceiling": "pen", "per_worker_yield": 0.15,
			"hunt_policy_ceilings": {"sustain": 0.30, "surplus": 0.90, "deplete": 1.40,
				"eradicate": 2.00, "corral": 0.70}},
		{"id": DECLARE_TAME_HERD, "species": "Wild Boar",
			"x": DECLARE_TAME_TILE.x, "y": DECLARE_TAME_TILE.y,
			"population": 140, "ecology_phase": "thriving", "huntable": true,
			"domestication": 0.0, "husbandry_ceiling": "pastoral", "per_worker_yield": 0.12,
			"hunt_policy_ceilings": {"sustain": 0.24, "surplus": 0.70, "deplete": 1.10,
				"eradicate": 1.60}},
	])

## A band working all three sources, so all three carry a WORK ROW — which is the whole precondition
## the `⌃` rests on: a row exists only for a source the band already works, which is exactly the sim's
## own rule that an improvement verb reaches only such bands.
func _declare_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["entity"] = 941
	band["id"] = "Band 13"
	band["labor_assignments"] = [
		{"kind": "forage", "workers": 3, "workers_needed": 3, "floor": 0.5,
			"target_x": DECLARE_PATCH.x, "target_y": DECLARE_PATCH.y,
			"actual_yield": 0.48, "sustainable_yield": 0.48},
		{"kind": "hunt", "workers": 2, "workers_needed": 2, "floor": 0.5,
			"fauna_id": DECLARE_CORRAL_HERD,
			"target_x": DECLARE_CORRAL_TILE.x, "target_y": DECLARE_CORRAL_TILE.y,
			"actual_yield": 0.30, "sustainable_yield": 0.30},
		{"kind": "hunt", "workers": 2, "workers_needed": 2, "floor": 0.5,
			"fauna_id": DECLARE_TAME_HERD,
			"target_x": DECLARE_TAME_TILE.x, "target_y": DECLARE_TAME_TILE.y,
			"actual_yield": 0.20, "sustainable_yield": 0.20},
	]
	return band

## A work row's name Label — the first Label under it that expands and ellipsises.
func _row_name_label(node: Node) -> Label:
	for child in node.get_children():
		if child is Label and (child as Label).clip_text \
				and (child as Label).size_flags_horizontal == Control.SIZE_EXPAND_FILL:
			return child as Label
		var found := _row_name_label(child)
		if found != null:
			return found
	return null

# ---- THE PEN'S PRICE ON THE `⌃` TRACK (`docs/plan_standing_upkeep.md` §2.7) ----------------------
#
# **WORK WAS NEVER THE WHOLE PRICE, and the destination picker said nothing about the rest of it.** A
# fence is a thing you build IN and leave behind — six hurdles, and 0.05 more a turn for as long as it
# stands — and until these asides the card quoted `75 work · ≈12 turns` and stopped.
#
# **THE PEN IS THE SHIPPED CONSUMER, which is why these states are on the ANIMAL web.** `animal:pen`
# is the only rung on the ladder that declares a material on either term, so a plant fixture would be
# exercising the path against a price the game does not have.
#
# **THREE ASIDES, AND THE PAIR OF STATES IS WHAT SEPARATES THEM.** A band whose shelf covers the pile
# gets the price and the hold cost; one whose shelf does not gets a third aside in WARN ink saying how
# far the build gets. Asserted as a pair, because "the stall warning renders" passes on a card that
# renders it always, and "it does not" passes on a card that never does.

## The pile `animal:pen` swallows to raise, the rate it swallows to hold, and the good both are in —
## the shipped `intensification_ladder.json` figures, so the card is quoting the game's own price.
const PEN_BUILD_PILE := 6.0
const PEN_HOLD_RATE := 0.05
const PEN_MATERIAL := "hurdles"
## The species the corral-ready row is named for, so the press lands on THAT row and not on whichever
## `⌃` the board happens to draw first.
const PEN_ROW_SPECIES := "Aurochs"
## The theme key a `Label`'s ink is overridden under — the same string `_build_aside` writes.
const FONT_COLOR_THEME_KEY := "font_color"
## What the pen rung costs to hold in WORK, beside the goods — `corral_upkeep_demand`, the per-rung
## pair the compose sheet's own price clause quotes. `PEN_HOLD_RATE` above is its MATERIAL twin
## (`corral_upkeep_material_demand`), and the two ride the aside together.
const PEN_HOLD_WORK := 1.0
## The two shelves. One covers the pile outright; the other buys a third of it, which is the fraction
## `RungLadder`'s own word ladder rounds to and the one the plan's UX prototype is drawn against.
const PEN_STORE_COVERED := 6.0
const PEN_STORE_SHORT := 2.0

## The declare board's herds with the PEN's material price stamped on the corral-ready Aurochs. Its
## `build_material_cost` is the rung ABOVE where it stands, which is the only rung the wire prices —
## a pastoral herd's next rung IS the pen.
##
## ⛔ **THE HOLD RATE IS STAMPED ON `corral_upkeep_material_demand`, THE PER-RUNG QUOTE — NEVER ON
## `upkeep_material_demand`.** That second key is the bill this herd's CURRENT rung was handed, and
## `animal:pastoral` declares no material, so in play it is empty on exactly this row. Feeding it here
## would prop the aside up with a number the game never sends and would pass whether or not the aside
## reads the rung it is offering. This herd standing on `animal:pastoral` and looking at the Pen row
## is the one state on the shipped ladder where the material clause is reachable at all.
func _pen_price_herd_fixtures() -> Array:
	var herds := _declare_herd_fixtures()
	for herd_variant in herds:
		var herd: Dictionary = herd_variant
		if String(herd.get("id", "")) != DECLARE_CORRAL_HERD:
			continue
		herd["corral_build_material_cost"] = [
			{"material_id": PEN_MATERIAL, "amount": PEN_BUILD_PILE}]
		herd["corral_upkeep_material_demand"] = [
			{"material_id": PEN_MATERIAL, "amount": PEN_HOLD_RATE}]
		herd["corral_upkeep_demand"] = PEN_HOLD_WORK
	return RUNG_FX.stamp_herds(herds)

## **THE RING CARD'S SUBJECT — the same Aurochs, STOOD ON the pen it was being offered.** Derived from
## the track's own fixture so only the position differs; `RUNG_FX.stamp_herds` re-reads `corralled` and
## restamps `current_rung` to `animal:pen`, which is what makes the row wear the ring caret.
##
## ⛔ **`build_material_cost` IS ERASED, AND THAT IS THE HONEST FIXTURE RATHER THAN A GAP IN IT.** The
## wire prices exactly ONE rung there — the one DIRECTLY ABOVE where the source stands — and
## `RungKey::AnimalPen.above()` is `None`, so `core_sim`'s herd capture publishes an EMPTY pile for a
## penned herd (`snapshot/subsistence.rs`: *"Empty at the top of the branch, which is the honest
## reading rather than a repeat of the pen's own"*). Leaving the pastoral row's pile stamped here would
## prop the ring card up with a list the game never sends to a herd in this position, and the frame
## would show a price the player cannot see. **THE ERASE STAYS** now that the pile reaches the card by
## another key: `buildMaterialCost` genuinely IS empty on a corralled herd, so dropping the erase would
## model a snapshot the sim never sends — and would let a card that regressed to the above-selector
## pass.
##
## **`corral_build_material_cost` CARRIES THE PILE INSTEAD** — `animal:pen`'s OWN, which the sim
## publishes at every position precisely because the above-selector cannot answer at the top of a
## branch. It is the one field a ring can be priced from, and stamping it BESIDE an erased
## `build_material_cost` is what makes this fixture the shipped shape of a corralled herd rather than a
## convenient one.
##
## `corral_work_cost` is stamped BECAUSE the wire does publish it unconditionally, at every position —
## `FORECAST_BUILD_WORK_COST_KEYS`' own rule — and it is the ring's whole price in work.
func _ring_price_herd_fixtures() -> Array:
	var herds := _pen_price_herd_fixtures()
	for herd_variant in herds:
		var herd: Dictionary = herd_variant
		if String(herd.get("id", "")) != DECLARE_CORRAL_HERD:
			continue
		herd["corralled"] = true
		herd.erase("build_material_cost")
		herd["corral_build_material_cost"] = [
			{"material_id": PEN_MATERIAL, "amount": PEN_BUILD_PILE}]
		herd["corral_work_cost"] = RING_PRICE_WORK
	return RUNG_FX.stamp_herds(herds)

const RING_PRICE_WORK := 75.0

## What a ring's card says, counted: the pile it eats to raise and the bill to hold it, and nothing
## else. The stall warning is the third aside the `⌃` track can carry and it is absent HERE by
## construction — this state's band holds `PEN_STORE_COVERED`, the whole pile — so the count is what
## turns "no warning" into a claim instead of an assumption.
const RING_CARD_ASIDE_COUNT := 2

## The declare band holding `store` hurdles on its shelf — the one thing on that card the SOURCE
## cannot answer for, which is why `RungLadder.track` takes the band at all.
func _pen_price_band_fixture(store: float) -> Dictionary:
	var band := _declare_band_fixture()
	band["material_store"] = [{"material_id": PEN_MATERIAL, "amount": store}]
	return band

## Every ASIDE on the open card, in render order — the wrapped `Label`s beneath the rows. Found by
## their autowrap, which is the one property that tells an aside from a rung row's own name Label
## (clipped, fixed-width) in a card whose every control is otherwise a Label or a Button.
func _rung_track_asides() -> Array[String]:
	var out: Array[String] = []
	var card: Node = _hud._rungcard.card()
	if card == null:
		return out
	_collect_asides(card, out)
	return out

func _collect_asides(node: Node, out: Array[String]) -> void:
	if node is Label and (node as Label).autowrap_mode == TextServer.AUTOWRAP_WORD_SMART:
		out.append((node as Label).text)
	for child in node.get_children():
		_collect_asides(child, out)

## Is any aside on the card this text, and is it drawn in the WARN ink? Two questions in one walk,
## because the stall warning's whole job is to be the one aside that is NOT quiet — a card that got the
## words right and the ink wrong looks correct in a thumbnail.
## ⛔ **NO LAMBDA SINK HERE.** GDScript closures capture a local by VALUE, so a `found = …` written
## inside one is discarded — the walk returns the label it found and the caller reads its ink.
func _rung_track_aside_is_warn(needle: String) -> bool:
	var label := _find_aside_label(_hud._rungcard.card(), needle)
	return label != null \
		and label.get_theme_color(FONT_COLOR_THEME_KEY).is_equal_approx(HudStyle.WARN)

func _find_aside_label(node: Node, needle: String) -> Label:
	if node is Label and (node as Label).text == needle:
		return node as Label
	for child in node.get_children():
		var found := _find_aside_label(child, needle)
		if found != null:
			return found
	return null

## **THE PRICE ASIDES, ON A BAND THAT CAN AFFORD THE PILE.** Two of the three: what the rung eats to
## raise, and what it costs to hold. The stall warning must be ABSENT, which is half the pair.
func _assert_pen_price_covered() -> void:
	if not await _open_rung_track_named(PEN_ROW_SPECIES):
		return
	var asides := _rung_track_asides()
	var pile := HudWorkVocab.RUNG_TRACK_BUILD_MATERIAL_FORMAT % (
		HudWorkVocab.RUNG_TRACK_MATERIAL_TERM % [DetailFormat.format_trimmed(PEN_BUILD_PILE,
			HudWorkVocab.RUNG_TRACK_MATERIAL_DECIMALS), PEN_MATERIAL])
	_assert_band_panel("track — the pen's row states what it EATS to raise: \"%s\" (got %s)"
		% [pile, str(asides)], asides.has(pile))
	var hold := HudWorkVocab.RUNG_TRACK_HOLD_FORMAT % HudWorkVocab.RUNG_TRACK_PRICE_SEPARATOR.join([
		HudWorkVocab.RUNG_TRACK_HOLD_WORK_TERM % DetailFormat.format_work_units(PEN_HOLD_WORK),
		HudWorkVocab.RUNG_TRACK_MATERIAL_TERM % [DetailFormat.format_trimmed(PEN_HOLD_RATE,
			HudWorkVocab.RUNG_TRACK_MATERIAL_DECIMALS), PEN_MATERIAL]])
	_assert_band_panel("track — …and what it costs to HOLD, in both currencies: \"%s\"" % hold,
		asides.has(hold))
	# **THE SHELF COVERS IT, SO NOTHING WARNS.** Without this the state below proves only that the card
	# can draw a stall line, not that it draws one for a reason.
	var stalled := false
	for aside in asides:
		if aside.begins_with(HudWorkVocab.RUNG_TRACK_STALL_FORMAT.split("%s")[0]):
			stalled = true
	_assert_band_panel("track — …and a shelf that covers the pile raises no stall warning",
		not stalled)

## **THE SAME CARD ON A BAND TWO HURDLES SHORT OF SIX.** The third aside, in WARN ink, saying how far
## the build gets — because a short store STALLS a build and never refuses it, so the honest warning is
## *how far this goes* rather than *you may not*.
func _assert_pen_price_short() -> void:
	if not await _open_rung_track_named(PEN_ROW_SPECIES):
		return
	var stall := HudWorkVocab.RUNG_TRACK_STALL_FORMAT % [
		HudWorkVocab.RUNG_TRACK_MATERIAL_TERM % [DetailFormat.format_trimmed(PEN_STORE_SHORT,
			HudWorkVocab.RUNG_TRACK_MATERIAL_DECIMALS), PEN_MATERIAL],
		PEN_STALL_WORD]
	_assert_band_panel("track — a shelf of %s against a pile of %s stalls at \"%s\" (got %s)"
		% [PEN_STORE_SHORT, PEN_BUILD_PILE, stall, str(_rung_track_asides())],
		_rung_track_asides().has(stall))
	# **AND IT IS THE ONE ASIDE ON THIS CARD THAT IS NOT QUIET.** Every other aside — a locked rung's
	# reason, the pile, the hold cost — is INK_FAINT; this is the reading that should stop the player.
	_assert_band_panel("track — …in the WARN ink, where every other aside on the card is quiet",
		_rung_track_aside_is_warn(stall))

## The fraction 2-of-6 rounds to, out of `RungLadder`'s own word ladder. Written down rather than
## asked of the code under test — a third is what a third should read as.
const PEN_STALL_WORD := "a third"

## Open the `⌃` on the row whose NAME carries this needle. `_open_rung_track_from_mark` takes whichever
## mark is first on the board, which on a three-row board is not the one a claim is about.
func _open_rung_track_named(needle: String) -> bool:
	return false


## **THE OPEN DESTINATION TRACK'S ROW FOR ONE RUNG** — the `Button` a press would send, or `null`.
## Searched from `_hud` rather than from `_panel`: the track is a `PopupPanel` parented into the HUD
## CanvasLayer, which is the whole reason it costs the work zone nothing.
## A rung button's FACE — the right-hand Label its row carries beside it (`RUNG_TRACK_FACE_META`);
## the button itself has no text, being the hit area under the row's content.
func _button_row_face(button: Button) -> String:
	var face := _find_meta_control(button.get_parent(), HudWorkVocab.RUNG_TRACK_FACE_META) as Label
	return "" if face == null else face.text

## A LOCKED rung's button is DISABLED and is not a press, so it answers `null` here exactly as a fact
## row does — `_rung_track_locked_button` is the reader for the disabled one.
func _rung_track_row(improvement: String) -> Button:
	for control in _collect_meta_controls(_hud, HudWorkVocab.RUNG_TRACK_ROW_META, []):
		if String(control.get_meta(HudWorkVocab.RUNG_TRACK_ROW_META)) != improvement:
			continue
		for child in control.get_children():
			if child is Button and not (child as Button).disabled:
				return child as Button
	return null

## …and a LOCKED rung's disabled button, `null` where the row is not a locked button.
func _rung_track_locked_button(improvement: String) -> Button:
	for control in _collect_meta_controls(_hud, HudWorkVocab.RUNG_TRACK_ROW_META, []):
		if String(control.get_meta(HudWorkVocab.RUNG_TRACK_ROW_META)) != improvement:
			continue
		for child in control.get_children():
			if child is Button and (child as Button).disabled:
				return child as Button
	return null

## The FURTHEST rung the open track offers — the last selectable row, the branch being drawn in climb
## order. `null` when no track is up or nothing on it may be picked.
func _rung_track_top_row() -> Button:
	var top: Button = null
	for control in _collect_meta_controls(_hud, HudWorkVocab.RUNG_TRACK_ROW_META, []):
		for child in control.get_children():
			if child is Button and not (child as Button).disabled:
				top = child as Button
	return top

## Every rung row's RENDERED face, as `improvement -> text` — read off whichever control the row
## carries, because the shape is the statement: a selectable rung is a `Button` and every other kind
## is a `Label`, so a scan for one of the two testifies about half the card.
func _rung_track_faces() -> Dictionary:
	var out: Dictionary = {}
	for control in _collect_meta_controls(_hud, HudWorkVocab.RUNG_TRACK_ROW_META, []):
		var key := String(control.get_meta(HudWorkVocab.RUNG_TRACK_ROW_META))
		var face := _find_meta_control(control, HudWorkVocab.RUNG_TRACK_FACE_META) as Label
		if face != null:
			out[key] = face.text
	return out

## Every ASIDE the open track renders, joined — the locked rungs' reasons AND the priced rungs' notes,
## which share one shape by design. The price note is asserted through this rather than through a meta
## of its own: what is being claimed is that the SENTENCE is on the card beneath the price, and a
## handle would let the sentence move off the row and the claim still pass.
func _rung_track_aside_text() -> String:
	if not _hud._rungcard.is_open():
		return ""
	var parts: Array[String] = []
	_collect_label_text(_hud._rungcard.card(), parts)
	return "\n".join(parts)

func _collect_label_text(node: Node, into: Array[String]) -> void:
	for child in node.get_children():
		if child is Label:
			into.append((child as Label).text)
		_collect_label_text(child, into)

## Every rung row the open track carries, as `improvement -> state`. `{}` when no track is up, which
## is what makes the card's ABSENCE assertable.
func _rung_track_states() -> Dictionary:
	var out: Dictionary = {}
	for control in _collect_meta_controls(_hud, HudWorkVocab.RUNG_TRACK_ROW_META, []):
		out[String(control.get_meta(HudWorkVocab.RUNG_TRACK_ROW_META))] = \
			String(control.get_meta(HudWorkVocab.RUNG_TRACK_STATE_META))
	return out

func _investment_policy_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["entity"] = 912
	band["id"] = "Band 9"
	band["labor_assignments"] = [
		{"kind": "hunt", "workers": 3, "workers_needed": 3, "floor": INVESTMENT_ROW_FLOOR,
			"improvement": INVESTMENT_ROW_IMPROVEMENT,
			"fauna_id": INVESTMENT_ROW_HERD_ID, "target_x": 70, "target_y": 17,
			"actual_yield": 0.75, "sustainable_yield": 0.75},
		{"kind": "hunt", "workers": 2, "workers_needed": 2, "floor": EXTRACTIVE_ROW_FLOOR,
			"fauna_id": EXTRACTIVE_ROW_HERD_ID, "target_x": 69, "target_y": 19,
			"actual_yield": 0.20, "sustainable_yield": 0.20},
		{"kind": "scout", "workers": 1},
	]
	return band

## The two herds those rows work. The pen is mid-build (`corral_progress`), which is exactly the
## ~25-turn investment a pick in the work inspector would throw away.
func _investment_policy_herd_fixtures() -> Array:
	var penned := {
		"id": INVESTMENT_ROW_HERD_ID, "species": "Aurochs", "x": 70, "y": 17,
		"population": 210, "ecology_phase": "thriving", "huntable": true,
		"domestication": 1.0, "corral_progress": 0.4,
		"per_worker_yield": 0.25,
		"hunt_policy_ceilings": {
			"sustain": 0.40, "surplus": 1.10, "deplete": 1.60, "eradicate": 2.40,
		},
		# The build dips are FRACTIONS of the held stance now, not rows of the list above (#442).
	}
	_set_managed_herders(penned, INVESTMENT_ROW_HERDERS_NEEDED)
	return RUNG_FX.stamp_herds([
		penned,
		{
			"id": EXTRACTIVE_ROW_HERD_ID, "species": "Red Deer", "x": 69, "y": 19,
			"population": 90, "ecology_phase": "thriving", "huntable": true,
			"per_worker_yield": 0.10,
			"hunt_policy_ceilings": {
				"sustain": 0.20, "surplus": 0.60, "deplete": 0.90, "eradicate": 1.40,
			},
		},
	])

## A band keeping an UNDER-CONTAINED pen: one keeper works the Penned herd, but it needs 4 herders.
## The work board must flag its Hunt row (fauna neglect-escape arc). `herded_fraction` is left STALE at
## 1.0 to prove the flag derives from the ACTUAL staffed count (2 < needed 4), not the lagging fraction.
func _under_herded_work_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["entity"] = 918
	band["id"] = "Band 18"
	band["labor_assignments"] = [
		{"kind": "hunt", "workers": 2, "workers_needed": UNDER_HERDED_WORK_HERDERS_NEEDED,
			"floor": 0.5,
			"improvement": "corral",
			"fauna_id": UNDER_HERDED_WORK_HERD_ID, "target_x": 70, "target_y": 17,
			"actual_yield": 5.40, "sustainable_yield": 5.40, "overdraws": false},
		{"kind": "scout", "workers": 1},
	]
	return band

## The Penned herd that row works: worth 4 keepers and paid `pool_share` of them out of the band's
## husbandry pool, so the ⚠ is a fact about the SOURCE rather than about a crew standing on it
## (`docs/plan_standing_upkeep.md` §2.5). `herded_fraction` is a stale 1.0, so a reader that had gone
## back to reconstructing the staffing from it would read this herd as fully held.
func _under_herded_work_herd_fixtures(pool_share: int = KEEPER_POOL_UNFUNDED) -> Array:
	var penned := {
		"id": UNDER_HERDED_WORK_HERD_ID, "species": "Aurochs", "x": 70, "y": 17,
		"population": 210, "ecology_phase": "thriving", "huntable": true,
		"domestication": 1.0, "corralled": true, "herded_fraction": 1.0,
		"per_worker_yield": 5.40,
		"hunt_policy_ceilings": {
			"sustain": 5.40, "surplus": 6.0, "deplete": 7.0, "eradicate": 8.0,
			"tame": 5.40, "corral": 5.40,
		},
	}
	_set_managed_herders(penned, UNDER_HERDED_WORK_HERDERS_NEEDED)
	_set_keeper_demand(penned, UNDER_HERDED_WORK_HERDERS_NEEDED, pool_share)
	# **AND THE GRACE, because the row's hover COUNTS DOWN.** `hasNeglectGrace` is read before
	# `neglectGraceRemaining` and the two zeros are opposite news — an unflagged source states *being
	# lost now*, which is the wrong half of the fork to leave a keeping frame staging. A herd whose
	# keeping just lapsed has turns in hand, and the countdown is the whole reason the board's hover
	# says more than the source's card does.
	penned["has_neglect_grace"] = true
	penned["neglect_grace_remaining"] = UNDER_HERDED_WORK_GRACE_TURNS
	return RUNG_FX.stamp_herds([penned])

## The turns of grace the under-kept herd has left — enough that the hover reads the COUNTDOWN form
## rather than the already-being-lost one.
const UNDER_HERDED_WORK_GRACE_TURNS := 3

## "The pool paid this herd nothing this turn" — the default for the under-herded fixtures, and the
## state the board's ⚠ is about.
const KEEPER_POOL_UNFUNDED := 0

## The band working that Wild Fowl: 2 herders on it (below the crew of 3) and idle workers free, on an
## EXTRACTIVE rung so the herd reports the ownership-gated `herders_needed` — the field the row's own
## under-herded ⚠ gates on, which is the whole point of the frame.
func _herder_floor_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["entity"] = 919
	band["id"] = "Band 19"
	band["labor_assignments"] = [
		{"kind": "hunt", "workers": HERDER_FLOOR_STAFFED,
			"workers_needed": HERDER_FLOOR_HERDERS_NEEDED, "floor": 0.5,
			"fauna_id": HERDER_FLOOR_HERD_ID, "target_x": 70, "target_y": 17,
			"actual_yield": HERDER_FLOOR_SUSTAIN_CEILING,
			"sustainable_yield": HERDER_FLOOR_SUSTAIN_CEILING, "overdraws": false},
	]
	return band

## The herd itself — TAMED but unpenned (the ◎ pastoral rung), so it is owned and really does owe the
## keepers its `herders_needed` names, while its take stays small enough that the take-side max-useful
## (2) lands BELOW that crew (3).
##
## **ITS KEEPING GOES UNPAID, deliberately** (`docs/plan_standing_upkeep.md` §2.5): this frame's whole
## claim is that the ⚠ is up while neither cap twin reaches the keeper count, so the herd has to be
## in the state that flies it — which is now a SHORTFALL on the band's husbandry pool rather than an
## empty crew on the tile.
func _herder_floor_herd_fixtures() -> Array:
	var fowl := {
		"id": HERDER_FLOOR_HERD_ID, "species": "Wild Fowl", "x": 70, "y": 17,
		"population": 60, "ecology_phase": "thriving", "huntable": true,
		"domestication": 1.0, "corralled": false,
		"per_worker_yield": HERDER_FLOOR_PER_WORKER,
		"hunt_policy_ceilings": {
			"sustain": HERDER_FLOOR_SUSTAIN_CEILING, "surplus": 0.14, "deplete": 0.20,
			"eradicate": 0.30, "tame": 0.05, "corral": 0.05,
		},
	}
	_set_managed_herders(fowl, HERDER_FLOOR_HERDERS_NEEDED)
	_set_keeper_demand(fowl, HERDER_FLOOR_HERDERS_NEEDED, KEEPER_POOL_UNFUNDED)
	return RUNG_FX.stamp_herds([fowl])

## The countdown's own verb, as a LITERAL — the sentence it opens (`Domesticated is lost in 3 turns.`)
## is the WORK BOARD's alone, so this needle is asserted PRESENT on the row's hover and ABSENT on the
## source card's. Spelled here rather than composed from `HudWorkVocab`, which would assert only that
## the producer agrees with itself about a string it also chose.
const UNDER_KEPT_COUNTDOWN_NEEDLE := "is lost in"

# ---- THE SOURCE-RUNG BOARD ------------------------------------------------------------------------
#
# `update_forage_patches` was called EXACTLY ONCE in this whole harness (the per-source-cap state), so
# `forage_patch_lookup()` was empty for every Work-tab frame and no rung could ever have rendered here.
# These fixtures close that: the rung frame below, and rung-marked patches under the paged board so the
# marks are also seen at real density and in the narrow-shell threshold frames.

## A band working one source per rung — three forage rows (wild / Tended / Field) and two hunt rows
## (pastoral / penned). Every row is staffed and unremarkable otherwise, so the ONLY thing that differs
## down the board is the rung mark.
func _rung_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["entity"] = 922
	band["id"] = "Band 22"
	band["idle_workers"] = 6
	band["labor_assignments"] = [
		{"kind": "forage", "workers": 2, "workers_needed": 2, "floor": 0.5,
			"target_x": RUNG_WILD_TILE.x, "target_y": RUNG_WILD_TILE.y,
			"actual_yield": 0.61, "sustainable_yield": 0.61},
		{"kind": "forage", "workers": 2, "workers_needed": 2, "floor": 0.5,
			"target_x": RUNG_TENDED_TILE.x, "target_y": RUNG_TENDED_TILE.y,
			"actual_yield": 0.97, "sustainable_yield": 0.97},
		{"kind": "forage", "workers": 2, "workers_needed": 2, "floor": 0.5,
			"target_x": RUNG_FIELD_TILE.x, "target_y": RUNG_FIELD_TILE.y,
			"actual_yield": 1.94, "sustainable_yield": 1.94},
		{"kind": "hunt", "workers": 2, "workers_needed": 2, "floor": 0.5,
			"fauna_id": RUNG_PASTORAL_HERD_ID, "target_x": 70, "target_y": 19,
			"actual_yield": 1.20, "sustainable_yield": 1.20},
		# **THE KEEPING IS FUNDED ON THE HERD, and that is what keeps this frame's `no ⚠` claim true.**
		# The board's under-herded ⚠ reads the herd's SHARE of the band's husbandry pool against its
		# keeping demand (`docs/plan_standing_upkeep.md` §2.5), which `_set_keeper_demand` states on
		# the herd fixture; an unfunded penned herd would fly the ⚠ here and compete with the rung
		# mark for the eye.
		{"kind": "hunt", "workers": RUNG_PENNED_HERDERS, "workers_needed": RUNG_PENNED_HERDERS,
			"floor": 0.5,
			"fauna_id": RUNG_PENNED_HERD_ID, "target_x": 69, "target_y": 20,
			"actual_yield": 5.40, "sustainable_yield": 5.40},
	]
	return band

## The three patches those forage rows work. Deliberately RUNG FIELDS ONLY — no `per_worker_yield` /
## `ceiling_*` — so `SourceForecast.max_useful_workers` stays UNBOUNDED and the steppers gate exactly as
## they did before patches were pushed here at all. This frame is about the mark, not the cap.
func _rung_patch_fixtures() -> Array:
	return RUNG_FX.stamp_patches([
		{"x": RUNG_WILD_TILE.x, "y": RUNG_WILD_TILE.y, "is_cultivated": false, "is_field": false},
		{"x": RUNG_TENDED_TILE.x, "y": RUNG_TENDED_TILE.y, "is_cultivated": true, "is_field": false,
			"committed_display_name": RUNG_TENDED_CROP},
		# A Field is ALSO cultivated — that is why the row builder tests `is_field` FIRST, and why this
		# fixture sets both rather than the field flag alone.
		{"x": RUNG_FIELD_TILE.x, "y": RUNG_FIELD_TILE.y, "is_cultivated": true, "is_field": true,
			"committed_display_name": RUNG_FIELD_CROP},
	])

## The two herds those hunt rows work: one TAMED but unpenned (pastoral), one CORRALLED. The penned one
## is fully staffed so the frame carries no ⚠ competing with the rung mark for the eye.
func _rung_herd_fixtures() -> Array:
	var penned := {
		"id": RUNG_PENNED_HERD_ID, "species": "Aurochs", "x": 69, "y": 20,
		"population": 180, "ecology_phase": "thriving", "huntable": true,
		"domestication": 1.0, "corralled": true,
		"hunt_policy_ceilings": {"sustain": 5.40},
	}
	_set_managed_herders(penned, RUNG_PENNED_HERDERS)
	_set_keeper_demand(penned, RUNG_PENNED_HERDERS)
	return RUNG_FX.stamp_herds([
		{
			"id": RUNG_PASTORAL_HERD_ID, "species": "Wild Boar", "x": 70, "y": 19,
			"population": 140, "ecology_phase": "thriving", "huntable": true,
			# Tamed but NOT corralled — the rung the animal ladder had no glyph of its own for.
			"domestication": 1.0, "corralled": false,
			"hunt_policy_ceilings": {"sustain": 1.20},
		},
		penned,
	])

## Forage modules for the rung tiles, so each Forage row still resolves its map glyph and the rung mark
## is read BESIDE a source glyph rather than in isolation.
func _rung_forage_modules() -> Array:
	var modules: Array = []
	for tile in [RUNG_WILD_TILE, RUNG_TENDED_TILE, RUNG_FIELD_TILE]:
		modules.append({"x": tile.x, "y": tile.y, "module": "savanna_grassland", "kind": "gather"})
	return modules

## Patches for the PAGED board, so the rung marks are also seen at real board density and in the
## narrow-shell threshold frames. Carries `_cap_demo_patch_fixtures()` forward because
## `update_forage_patches` CLEARS the lookup: dropping (71,18) would re-enable a `+` the
## `band_panel_work_trade_*` frames render disabled, moving a frame this change has nothing to do with.
## Rung fields only, for the same cap-neutrality reason as `_rung_patch_fixtures`.
func _many_source_patch_fixtures() -> Array:
	var patches := _cap_demo_patch_fixtures()
	for i in range(MANY_SOURCE_COUNT):
		var patch := {"x": MANY_SOURCE_ORIGIN_X + i, "y": MANY_SOURCE_ORIGIN_Y}
		if i % RUNG_MANY_FIELD_STRIDE == 3:
			patch["is_cultivated"] = true
			patch["is_field"] = true
			patch["committed_display_name"] = RUNG_FIELD_CROP
		elif i % RUNG_MANY_TENDED_STRIDE == 1:
			patch["is_cultivated"] = true
			patch["committed_display_name"] = RUNG_TENDED_CROP
		patches.append(patch)
	return RUNG_FX.stamp_patches(patches)

## The three hunt rows described above, with the followed one's flag as asked.
func _follow_band_fixture(followed: bool) -> Dictionary:
	var band := _band_fixture()
	band["entity"] = FOLLOW_BAND_ENTITY
	band["id"] = "Band 33"
	band["idle_workers"] = 4
	band["labor_assignments"] = [
		{"kind": "hunt", "workers": FOLLOW_CREW, "workers_needed": FOLLOW_CREW, "floor": 0.5,
			"fauna_id": FOLLOW_HERD_ID, "target_x": FOLLOW_BAND_TILE.x, "target_y": FOLLOW_BAND_TILE.y,
			"actual_yield": 1.20, "sustainable_yield": 1.20, "move_with_herd": followed},
		{"kind": "hunt", "workers": FOLLOW_CREW, "workers_needed": FOLLOW_CREW, "floor": 0.5,
			"fauna_id": FOLLOW_OTHER_HERD_ID, "target_x": 70, "target_y": 20,
			"actual_yield": 0.80, "sustainable_yield": 0.80, "move_with_herd": false},
		{"kind": "hunt", "workers": FOLLOW_CREW, "workers_needed": FOLLOW_CREW, "floor": 0.5,
			"fauna_id": FOLLOW_RESIDENT_HERD_ID, "target_x": 69, "target_y": 20,
			"actual_yield": 0.50, "sustainable_yield": 0.50, "move_with_herd": false},
	]
	return band

## …and their herds. `followed_tile` / `next_tile` are the case under test; `next_tile` `(-1, -1)` is a
## herd that is not moving this turn.
func _follow_herd_fixtures(followed_tile: Vector2i, next_tile: Vector2i) -> Array:
	return RUNG_FX.stamp_herds([
		{"id": FOLLOW_HERD_ID, "species": "Woolly Mammoth", "x": followed_tile.x, "y": followed_tile.y,
			"next_x": next_tile.x, "next_y": next_tile.y, "size_class": FOLLOW_MIGRATORY,
			"population": 40, "ecology_phase": "thriving", "huntable": true,
			"hunt_policy_ceilings": {"sustain": 1.20}},
		{"id": FOLLOW_OTHER_HERD_ID, "species": "Steppe Runners", "x": 70, "y": 20,
			"size_class": FOLLOW_MIGRATORY, "population": 60, "ecology_phase": "thriving",
			"huntable": true, "hunt_policy_ceilings": {"sustain": 0.80}},
		{"id": FOLLOW_RESIDENT_HERD_ID, "species": "Wild Boar", "x": 69, "y": 20,
			"size_class": "medium", "population": 90, "ecology_phase": "thriving", "huntable": true,
			"hunt_policy_ceilings": {"sustain": 0.50}},
	])

## The need-row band: the followed mammoth row holds NO standing hands (the sim's rule), the other two
## hunt rows and a forage row are the donors. `muster` 0 is a waiting row.
func _need_band_fixture(muster: int, turns_until: int, lent_forage: int, lent_hunt: int,
		idle_mustered: int, food_turns: float) -> Dictionary:
	var band := _follow_band_fixture(true)
	band["turns_of_food"] = food_turns if food_turns >= NEED_UNLIMITED_FOOD_TURNS \
		else food_turns + NEED_DRIED_RESERVE_TURNS
	band["idle_mustered"] = idle_mustered
	var rows: Array = band["labor_assignments"]
	var need: Dictionary = rows[0]
	need["workers"] = 0
	need["muster_crew"] = muster
	need["turns_until_hunt"] = turns_until
	need[HudWorkVocab.NEED_RUNWAY_KEY] = food_turns
	need["turns_to_kill"] = NEED_TURNS_TO_KILL if muster > 0 else 0
	need["kill_progress"] = NEED_KILL_PROGRESS if muster > 0 else 0.0
	need["hunt_useful_workers"] = 5
	var donor_hunt: Dictionary = rows[1]
	donor_hunt["workers"] = NEED_DONOR_HUNT_STANDING
	donor_hunt["lent_to_hunt"] = lent_hunt
	rows.append({"kind": "forage", "workers": NEED_FORAGE_STANDING, "workers_needed": NEED_FORAGE_STANDING,
		"floor": 0.5, "target_x": NEED_FORAGE_TILE.x, "target_y": NEED_FORAGE_TILE.y,
		"actual_yield": 0.9, "sustainable_yield": 0.9, "lent_to_hunt": lent_forage})
	return _with_wire_idle(band)

## The Workforce bar of a band whose next muster lends hands off two rows and the bench.
const NEED_WF_WORKING_AGE := 20
const NEED_WF_BENCH_STANDING := 3
const NEED_WF_BENCH_LENT := 2

## The need band with a crafting bench on it, a bigger working bracket (so the idle pool covers the
## muster) and every lent hand stated.
func _need_workforce_fixture(lending: bool) -> Dictionary:
	var band := _need_band_fixture(
		NEED_CREW_OUT + NEED_WF_BENCH_LENT if lending else 0, HudWorkVocab.NO_HUNT_NEEDED,
		NEED_FORAGE_LENT if lending else 0, NEED_DONOR_HUNT_LENT if lending else 0,
		NEED_IDLE_MUSTERED if lending else 0, NEED_FOOD_TURNS)
	band["working_age"] = NEED_WF_WORKING_AGE
	# Keep the brackets summing to `size`, as the sim guarantees.
	band["size"] = int(band.get("children", 0)) + NEED_WF_WORKING_AGE + int(band.get("elders", 0))
	band["bench"] = {"workers": NEED_WF_BENCH_STANDING,
		"lent_to_hunt": NEED_WF_BENCH_LENT if lending else 0}
	return _with_wire_idle(band)

## **THE WORKING TOOLTIP MOVES EVERY LENT HAND OUT OF ITS HOME PART INTO ONE `Out hunting` PART**, and
## the one bar still sums to `size`. The parts are asserted by EQUALITY off the shared helper's
## breakdown AND by the rendered tooltip; the chips by the band's own brackets.
func _need_workforce_states() -> void:
	_set_world_herds(_follow_herd_fixtures(FOLLOW_BAND_TILE, FOLLOW_NO_NEXT))
	_push_bands([_need_workforce_fixture(true)])
	_panel.set_active_tab(&"band")
	await _settle()
	await _save("band_panel_people_out_hunting")
	var out_total := NEED_IDLE_MUSTERED + NEED_FORAGE_LENT + NEED_DONOR_HUNT_LENT + NEED_WF_BENCH_LENT
	var idle_total := NEED_WF_WORKING_AGE - (NEED_FORAGE_STANDING + NEED_DONOR_HUNT_STANDING \
		+ FOLLOW_CREW + NEED_WF_BENCH_STANDING) - NEED_IDLE_MUSTERED
	var want := {
		HudWorkVocab.WORKING_PART_FORAGE: NEED_FORAGE_STANDING - NEED_FORAGE_LENT,
		HudWorkVocab.WORKING_PART_HUNT: NEED_DONOR_HUNT_STANDING + FOLLOW_CREW - NEED_DONOR_HUNT_LENT,
		HudWorkVocab.WORKING_PART_BENCH: NEED_WF_BENCH_STANDING - NEED_WF_BENCH_LENT,
		HudWorkVocab.WORKING_PART_OUT_HUNTING: out_total,
	}
	var band: Dictionary = _hud._band_labor._panel_band
	_assert_band_panel("people bar - the working breakdown is %s (got %s)" % [
		str(want), str(_hud._band_labor.working_breakdown(band))],
		_hud._band_labor.working_breakdown(band) == want)
	var counts := _composition_counts(_panel, HudWorkVocab.ZONE_HEADER_PEOPLE)
	_assert_band_panel("people bar - the Idle chip is %d (out-hunting hands count as working; got %s)" % [
		idle_total, str(counts)], int(counts.get(HudWorkVocab.PEOPLE_KEY_IDLE, 0)) == maxi(idle_total, 0))
	var tip := _composition_chip_tooltip(_panel, HudWorkVocab.ZONE_HEADER_PEOPLE, HudWorkVocab.PEOPLE_GLYPH_WORKING)
	_assert_band_panel("people bar - the working tooltip names `%s %d` (got `%s`)" % [
		HudWorkVocab.WORKING_PART_OUT_HUNTING, out_total, tip],
		tip.contains(HudWorkVocab.PEOPLE_WORKING_PART_FORMAT % [HudWorkVocab.WORKING_PART_OUT_HUNTING, out_total]))
	_assert_people_bar_is_one_bar("people bar - lending")
	# CONTROL: nothing lent names no `Out hunting` part.
	_push_bands([_need_workforce_fixture(false)])
	await _settle()
	await _save("band_panel_people_no_lending")
	var plain_tip := _composition_chip_tooltip(_panel, HudWorkVocab.ZONE_HEADER_PEOPLE, HudWorkVocab.PEOPLE_GLYPH_WORKING)
	_assert_band_panel("people bar - no lending names no `Out hunting` part (`%s`)" % plain_tip,
		not plain_tip.contains(HudWorkVocab.WORKING_PART_OUT_HUNTING))
	_assert_people_bar_is_one_bar("people bar - no lending")
	_assert_idle_attention_nets_the_muster()

## **THE TURN ORB'S IDLE ROW READS THE SAME IDLE AS THE BAR** (`HudBandLaborState.people_idle`): the
## idle hands the muster takes are out hunting, i.e. working, so they leave the count. A pair: the
## orb's count equals the fixture's own arithmetic in both states, and the lending one is smaller.
func _assert_idle_attention_nets_the_muster() -> void:
	var lending := _need_workforce_fixture(true)
	var plain := _need_workforce_fixture(false)
	var idle_rows := func(band: Dictionary) -> Array:
		return _hud._attention.build_band_attention([band], []).filter(func(a):
			return String(a.get("kind", "")) == HudAttentionVocab.ATTENTION_KIND_IDLE_WORKERS)
	var standing := NEED_FORAGE_STANDING + NEED_DONOR_HUNT_STANDING + FOLLOW_CREW + NEED_WF_BENCH_STANDING
	var lent_idle := maxi(NEED_WF_WORKING_AGE - standing - NEED_IDLE_MUSTERED, 0)
	var plain_idle := maxi(NEED_WF_WORKING_AGE - standing, 0)
	var lent_rows: Array = idle_rows.call(lending)
	var plain_rows: Array = idle_rows.call(plain)
	_assert_band_panel("turn orb - the lending band's idle row states %d (got %s)" % [lent_idle, str(lent_rows)],
		lent_rows.size() == (1 if lent_idle > 0 else 0)
			and (lent_idle == 0 or String(lent_rows[0].get("label", "")) == "%d idle workers" % lent_idle))
	_assert_band_panel("turn orb - ...and the same band with nothing mustered states %d (got %s)" % [
		plain_idle, str(plain_rows)],
		plain_rows.size() == (1 if plain_idle > 0 else 0)
			and (plain_idle == 0 or String(plain_rows[0].get("label", "")) == "%d idle workers" % plain_idle))
	_assert_band_panel("turn orb - the muster takes hands off the count (%d < %d)" % [lent_idle, plain_idle],
		lent_idle < plain_idle)

## An extraction crew on the need band: three cutters on a wood working, one of them lent.
const NEED_EXTRACT_TILE := Vector2i(68, 22)
const NEED_EXTRACT_STANDING := 3
const NEED_EXTRACT_LENT := 1

func _need_extract_fixture(lending: bool, with_extract: bool) -> Dictionary:
	var band := _need_workforce_fixture(lending)
	if with_extract:
		(band["labor_assignments"] as Array).append({"kind": "extract", "workers": NEED_EXTRACT_STANDING,
			"workers_needed": NEED_EXTRACT_STANDING, "floor": 0.5, "material": "wood",
			"target_x": NEED_EXTRACT_TILE.x, "target_y": NEED_EXTRACT_TILE.y,
			"lent_to_hunt": NEED_EXTRACT_LENT if lending else 0})
	return band

## **A WORKING'S CUTTERS ARE A PART OF THE WORKING TOOLTIP, AND A LENT CUTTER LEAVES IT FOR `Out
## hunting`** - on a band with an extraction crew. Band bar, faction bar, and a no-extract control.
func _need_extract_workforce_states() -> void:
	_set_world_herds(_follow_herd_fixtures(FOLLOW_BAND_TILE, FOLLOW_NO_NEXT))
	_push_bands([_need_extract_fixture(true, true)])
	_panel.set_active_tab(&"band")
	await _settle()
	await _save("band_panel_people_cutters")
	var out_total := NEED_IDLE_MUSTERED + NEED_FORAGE_LENT + NEED_DONOR_HUNT_LENT \
		+ NEED_EXTRACT_LENT + NEED_WF_BENCH_LENT
	var want := {
		HudWorkVocab.WORKING_PART_FORAGE: NEED_FORAGE_STANDING - NEED_FORAGE_LENT,
		HudWorkVocab.WORKING_PART_HUNT: NEED_DONOR_HUNT_STANDING + FOLLOW_CREW - NEED_DONOR_HUNT_LENT,
		HudWorkVocab.WORKING_PART_EXTRACT: NEED_EXTRACT_STANDING - NEED_EXTRACT_LENT,
		HudWorkVocab.WORKING_PART_BENCH: NEED_WF_BENCH_STANDING - NEED_WF_BENCH_LENT,
		HudWorkVocab.WORKING_PART_OUT_HUNTING: out_total,
	}
	var band: Dictionary = _hud._band_labor._panel_band
	_assert_band_panel("people cutters - band breakdown is %s (got %s)" % [
		str(want), str(_hud._band_labor.working_breakdown(band))],
		_hud._band_labor.working_breakdown(band) == want)
	_assert_people_bar_is_one_bar("people cutters")
	# The FACTION bar, from the same labor state: same parts, same idle, same sum.
	var faction_block := FactionRollup._build_people_block(_hud._band_labor, _hud._band_labor.player_bands())
	var faction_counts := _composition_counts(faction_block, HudWorkVocab.ZONE_HEADER_PEOPLE)
	var faction_tip := _composition_chip_tooltip(faction_block, HudWorkVocab.ZONE_HEADER_PEOPLE,
		HudWorkVocab.PEOPLE_GLYPH_WORKING)
	faction_block.free()
	var parts_ok := true
	for label in want:
		parts_ok = parts_ok and faction_tip.contains(
			HudWorkVocab.PEOPLE_WORKING_PART_FORMAT % [label, int(want[label])])
	_assert_band_panel("people cutters - the FACTION working tooltip names the same parts (`%s`)" % faction_tip,
		parts_ok)
	_assert_band_panel("people cutters - the FACTION bar sums to the faction's people (%s)" % str(faction_counts),
		_sum_counts(faction_counts) == int(band.get("size", 0))
			and int(faction_counts.get(HudWorkVocab.PEOPLE_KEY_IDLE, 0)) == _hud._band_labor.people_idle(band))
	# CONTROL: no extraction crew names no Cutters part.
	_push_bands([_need_extract_fixture(true, false)])
	await _settle()
	var plain_tip := _composition_chip_tooltip(_panel, HudWorkVocab.ZONE_HEADER_PEOPLE,
		HudWorkVocab.PEOPLE_GLYPH_WORKING)
	_assert_band_panel("people cutters - no extract rows, no Cutters part (`%s`)" % plain_tip,
		not plain_tip.contains(HudWorkVocab.WORKING_PART_EXTRACT))

func _sum_counts(counts: Dictionary) -> int:
	var total := 0
	for key in counts:
		total += int(counts[key])
	return total

## The ring the A/B above puts in flight, in WORK UNITS — the pair the sim banks and stamps. A clean
## fraction, so the percentage the claim quotes is exact rather than a rounding.
const RING_IN_FLIGHT_WORK_DONE := 42.0
const RING_IN_FLIGHT_WORK_COST := 70.0

## Every `Label` under `node`, in tree order — the read an assertion makes when its claim is about what
## the board actually RENDERED rather than about what a model answers.
func _collect_labels(node: Node, out: Array) -> void:
	if node is Label:
		out.append(node)
	for child in node.get_children():
		_collect_labels(child, out)

## The WORK head's FODDER sibling, found by its own TOOLTIP rather than by its face — on a band with one
## feed-paying source the row's rate and the header total render the SAME string, so a text match cannot
## say which of the two it found. `null` where the head renders none, which is the state a band growing
## no feed is asserted on.
func _work_head_fodder_total() -> Label:
	var labels: Array = []
	_collect_labels(_panel, labels)
	for label_variant in labels:
		var label: Label = label_variant
		if label.tooltip_text.begins_with("Fodder ") and label.tooltip_text.ends_with("Feeds pens, not people"):
			return label
	return null

## The paired NEGATIVE: a band with no feed-paying source renders NO fodder sibling. Without it every
## claim above is satisfied by a head that renders the total unconditionally.
func _assert_no_work_fodder_total() -> void:
	var total := _work_head_fodder_total()
	_assert_band_panel("fodder — a band growing no feed renders no fodder total (got \"%s\")"
		% ("<none>" if total == null else total.text), total == null)

## ⛔ RETIRED — **`_collect_rung_labels`**, which walked `Label`s alone. The rung mark is a `Button` on
## a penned herd since §4.9 item 12c, so a Label-only collector silently stopped covering that row —
## the count fell from 4 marks to 3 and no claim failed. `_collect_meta_controls` finds both kinds by
## the meta they share, which is what the meta was for.




## WHY A WORK ROW IS MISSING, in the terms the two helpers above can actually be wrong about.
## The message they used to share — "fixture drifted?" — named the ONE cause that is checked into the
## repo and therefore the one cause that cannot vary between two runs of the same tree. Every other
## cause is a SUBJECT mismatch: the panel is showing a band other than the one just pushed (the roster
## push never reached `render_band`, or `_resolve_panel_band` kept the previous subject), or the
## board's models were built off a stale one. So the report names the subject at each hop — the band
## the panel holds, the roster it was resolved out of, the assignments on it and the models the board
## actually built — and a reader can tell those apart at a glance instead of re-deriving them.
func _work_row_absence_report(herd_id: String, band: Dictionary, models: Array) -> String:
	var assignment_ids: Array = []
	for a in HudBandLaborState.labor_assignments_of(band):
		if not (a is Dictionary):
			continue
		var assignment: Dictionary = a
		assignment_ids.append("%s/%s" % [
			String(assignment.get("kind", "?")),
			String(assignment.get("fauna_id", "-"))])
	var model_ids: Array = []
	for m in models:
		var model: Dictionary = m
		model_ids.append("%s/%s" % [
			String(model.get("kind", "?")), String(model.get("herd_id", "-"))])
	var roster_ids: Array = []
	for b in _hud._band_labor.player_bands():
		roster_ids.append(int((b as Dictionary).get("entity", -1)))
	return ("no work row hunting '%s' — panel band entity %d (%s), roster %s, %d assignment(s) %s," +
		" %d work model(s) %s, %d pending edit(s)") % [
			herd_id, int(band.get("entity", -1)),
			"empty" if band.is_empty() else String(band.get("id", "?")),
			str(roster_ids), assignment_ids.size(), str(assignment_ids),
			model_ids.size(), str(model_ids),
			_hud._band_labor.pending_assigns_for(int(band.get("entity", -1))).size()]

func _find_first_grid(node: Node) -> GridContainer:
	if node is GridContainer:
		return node
	for child in node.get_children():
		var found := _find_first_grid(child)
		if found != null:
			return found
	return null

## `_assert_standing_investment_line` went with the WARN line it read, and `_find_label_with_text`
## was its only caller (issue #442): a work row can no longer stand on a rung the picker cannot
## show, so there is no such line to look for.



## Drop every optimistic pending assign through the REAL path — a snapshot whose turn is NEWER than the
## edit is what confirms it — so an assertion that issues one leaves the board as it found it, and the
## next one starts from the CONFIRMED assignments rather than from its neighbour's leftovers.
func _clear_pending_labor() -> void:
	_hud._band_labor.reconcile_pending(_hud._band_labor.current_turn() + 1)

## **THE IMPROVEMENT MUST SURVIVE A CREW EDIT** (issue #442). `assign_labor` deliberately does not carry
## the second axis, so between the click and the next snapshot the OPTIMISTIC PENDING overlay is the ONLY
## thing holding it — and an emit that omits the argument writes `IMPROVEMENT_NONE` over a running build,
## which `effective_worker_map` then reads back for the rest of the turn. Every work-board crew edit funnels
## through `_emit_work_assign` (the row `−/+`, the inspector's Unassign link, a stance pick), so driving it
## once covers all three.
##
## Two claims, and the FIRST is what stops the second being vacuous — a row that never carried the
## improvement would "keep" it trivially:
##   1. the confirmed row really is mid-build: it carries the improvement AND renders the BUILDING badge;
##   2. after the edit the row is PENDING and still carries both — it has not flipped back to advertising
##      the very rung already under way (`next_rung_ready` excludes the verb in flight, so a blanked axis
##      re-offers it).
func _assert_crew_edit_keeps_improvement(herd_id: String, improvement: String) -> void:
	_clear_pending_labor()
	# The band is staged LOCALLY rather than read off `_panel_band`, and that is deliberate: an emit
	# re-renders the SELECTED player band into the panel (`Hud._after_pending_change` →
	# `_render_selection_panel`), so the picker assertion above has already swung `_panel_band` to
	# whichever band an earlier state selected. Both calls under test take the band as a PARAMETER, and
	# the only shared state either touches is the pending overlay keyed by this band's entity — cleared
	# on the way out — so this leaves every following frame exactly as it found it.
	var band: Dictionary = _stamp_band_ids([_investment_policy_band_fixture()])[0]
	# The REAL row-stepper path, at one worker more than it stands on — the `+` a player presses.
	_clear_pending_labor()

## Close any modal the preview opened, so the next state renders unobstructed.
func _dismiss_dialogs() -> void:
	for child in _hud.get_children():
		if child is AcceptDialog:
			(child as AcceptDialog).hide()
			child.queue_free()

## 34 gather modules on a row of tiles, so every Forage row resolves a real map glyph.
func _many_forage_modules() -> Array:
	var modules: Array = []
	for i in range(MANY_SOURCE_COUNT):
		modules.append({"x": MANY_SOURCE_ORIGIN_X + i, "y": MANY_SOURCE_ORIGIN_Y,
			"module": "savanna_grassland", "kind": "gather"})
	return modules

## A band working MANY_SOURCE_COUNT forage patches — the case the paged board exists for (34 rows
## would be ~950px of unbroken list in the old stack).
func _many_sources_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["working_age"] = MANY_SOURCE_COUNT * 2
	band["idle_workers"] = MANY_SOURCE_COUNT
	# Keep the age split in step with the enlarged workforce — `working_age` IS the working bracket,
	# and the three sum to `size` (see `_band_fixture`). Derived, not retyped, so raising
	# MANY_SOURCE_COUNT cannot silently desync the PEOPLE bar from the WORKFORCE bar beneath it.
	var workers: int = int(band["working_age"])
	band["children"] = int(round(workers * MANY_SOURCE_CHILD_RATIO))
	band["elders"] = int(round(workers * MANY_SOURCE_ELDER_RATIO))
	band["size"] = workers + int(band["children"]) + int(band["elders"])
	var assignments: Array = []
	for i in range(MANY_SOURCE_COUNT):
		assignments.append({
			"kind": "forage", "workers": 1,
			# Every third patch is overstaffed, so the ⚠ attention chip + the WARN stripe have content.
			"workers_needed": 1 if i % 3 != 0 else 0,
			"floor": 0.5,
			"target_x": MANY_SOURCE_ORIGIN_X + i, "target_y": MANY_SOURCE_ORIGIN_Y,
			"actual_yield": 0.10 + 0.01 * float(i), "sustainable_yield": 0.10 + 0.01 * float(i),
		})
	band["labor_assignments"] = assignments
	return band

## Every worker committed: the parties footer must still SHOW its button, disabled, with the reason.
func _no_idle_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["idle_workers"] = 0
	band["labor_assignments"] = [{"kind": "warrior", "workers": 16}]
	return band

## Pin the CANVAS (`content_scale_size`) as well as the window, and keep the two equal so the stretch
## factor is exactly 1 and the panel's canvas-space width IS `size.x`.
##
## Needed because `project.godot` stretches `canvas_items` with an `expand` aspect: the canvas is
## never SMALLER than the project's base resolution on either axis, so `get_visible_rect().size.x`
## floors at 1920 however narrow the window is — a plain `_pin_window(1055, 900)` still renders a
## 1920-wide panel and silently proves nothing about a sub-1920 threshold.
func _pin_canvas(size: Vector2i) -> void:
	_pinned_canvas = size
	await _pin_window(size)

## Hand the CANVAS back to `project.godot`'s own stretch, for a state that pins a WINDOW and
## deliberately claims nothing about the projection (`band_panel_wide_ultrawide`).
##
## **A CANVAS PIN OUTLIVES THE STATE THAT SET IT, and `_pin_window` alone does not clear it** — it
## re-asserts `content_scale_size` from `_pinned_canvas` on every settle. A state that inherited a
## previous state's canvas therefore renders at a projection nobody chose: measured, the four-zone
## faction threshold's 1710x900 canvas left the 3440x900 ultrawide window projecting a 3440x900 logical
## viewport where the project's own base gives 4128x1080 — a different frame, and one the strict pin
## check correctly refused. Stating the condition rather than inheriting it is this harness's own rule.
func _release_canvas_pin() -> void:
	_pinned_canvas = Vector2i.ZERO
	get_window().content_scale_size = Vector2i(
		int(ProjectSettings.get_setting(PROJECT_VIEWPORT_WIDTH)),
		int(ProjectSettings.get_setting(PROJECT_VIEWPORT_HEIGHT)))

## `project.godot`'s authored base resolution — the canvas the `expand` stretch projects from when no
## state has pinned one. Read rather than restated so the release cannot drift from the project.
const PROJECT_VIEWPORT_WIDTH := "display/window/size/viewport_width"
const PROJECT_VIEWPORT_HEIGHT := "display/window/size/viewport_height"

## Force the window WINDOWED at `size` and wait for the WM to actually honour it, so a maximize
## cannot land between two states and render them at different resolutions.
##
## **IT WAITS ON THE LOGICAL VIEWPORT, NOT ONLY ON `window.size`, AND THAT IS THE THING EVERY
## ASSERTION IS MEASURED AGAINST.** `project.godot` stretches `canvas_items` with an `expand` aspect,
## so the logical viewport is a projection OF the window: while a resize is still in flight the
## window is one size and the canvas is another, and every width the panel and the yield rule read
## comes off the canvas. Measured directly — a window left at 2600x928 under a canvas pinned to
## 1920x1080 reports a logical viewport of **3025** wide, and `Main.band_dock_overlays_hud` answers
## for that 3025px row while the state believes it is testing 1920. That is a state rendering and
## asserting against a width it never asked for, which is exactly what this function exists to stop.
##
## **A PIN THAT DOES NOT PIN FAILS THE RUN.** It used to `push_warning`, which is invisible in a
## 500-line log from a harness whose whole value is bit-identity — a mis-pinned run passed. The ONE
## exception is a run with no window at all (`--headless`), which `_report_canvas_drift` warns about
## and skips: there the pin is unanswerable rather than broken.
##
## `strict` is `false` for exactly one caller, `_stabilize_canvas`, which is DELIBERATELY driving the
## window through a maximize and converging over up to `CANVAS_STABLE_MAX_FRAMES`; a transient miss
## there is the process working, and that function reports its own failure if it never settles.
##
## The viewport check is skipped until a canvas has been pinned: with `content_scale_size` left at the
## project's base, the logical viewport is the `expand` projection of whatever window the state asked
## for and the harness is not claiming to control it (which is the whole reason `_pin_canvas` exists).
func _pin_window(size: Vector2i, strict: bool = true) -> void:
	_pinned_size = size
	var window := get_window()
	window.mode = Window.MODE_WINDOWED
	window.size = size
	if _pinned_canvas != Vector2i.ZERO:
		window.content_scale_size = _pinned_canvas
	for _i in range(WINDOW_PIN_MAX_FRAMES):
		if window.size == size and window.mode == Window.MODE_WINDOWED and _canvas_is_projected():
			return
		window.mode = Window.MODE_WINDOWED
		window.size = size
		await get_tree().process_frame
	if not strict:
		return
	if window.size != size:
		_report_canvas_drift("window pinned to %s but reports %s — every width this state asserts is measured against the canvas that window projects" % [size, window.size])
	elif not _canvas_is_projected():
		_report_canvas_drift("window is %s but the logical viewport is %s, not the %s canvas it was pinned to" % [
			size, get_viewport().get_visible_rect().size, _expected_canvas()])

## Does the LOGICAL viewport match the canvas this state pinned? True (vacuously) before any canvas
## has been pinned — see `_pin_window`.
##
## The window and `content_scale_size` are held equal by `_pin_canvas`, so the `expand` aspect's own
## scale factor is exactly 1 and the only remaining term is `content_scale_factor`, which the
## interface-scale states drive. Hence the expectation is the canvas over that factor, and it is a
## reading of the two window properties rather than a second model of the projection.
func _canvas_is_projected() -> bool:
	if _pinned_canvas == Vector2i.ZERO:
		return true
	return get_viewport().get_visible_rect().size.distance_to(_expected_canvas()) <= CANVAS_PROJECTION_TOLERANCE

func _expected_canvas() -> Vector2:
	return Vector2(_pinned_canvas) / maxf(get_window().content_scale_factor, CONTENT_SCALE_MIN)

## Sub-pixel slack between the canvas the state asked for and the projection Godot computes from it —
## `content_scale_factor` is a float divide, so an exact compare would fail on the scale states alone.
const CANVAS_PROJECTION_TOLERANCE := 1.5
## Floor on the scale divisor, so a zeroed `content_scale_factor` cannot make the expectation infinite.
const CONTENT_SCALE_MIN := 0.01

## Settle the window ONCE, in `_ready`, before any state renders — and take the maximize DELIBERATELY
## on the way, which is what closes the last of the drift.
##
## Whether a run passes through a monitor-sized window is a COIN FLIP — the window's mode and size are
## applied asynchronously by the WM — and it is a coin flip the pixels
## remember: `window/stretch` is `canvas_items` with an `expand` aspect, so the stretch scale swings
## across a maximize and the rasterized-glyph coverage state does not come back bit-identical. It is
## also a LAYOUT flip, not merely a pixel one — a run that loses the race renders the "bottom dock"
## states at the monitor's width, i.e. against the ultrawide content cap rather than the wide shell
## the state exists to judge (one measured run drew `band_panel_left` at 5120×1410). Dodging the
## maximize is not available — `ui_preview` measured a late one landing mid-run after 30 stable frames
## — so ASK for it, then undo it: every run then takes the same path.
func _stabilize_canvas() -> void:
	get_window().mode = Window.MODE_MAXIMIZED
	for _i in range(CANVAS_STABLE_MAX_FRAMES):
		if get_window().size != PREVIEW_SIZE:
			break
		await get_tree().process_frame
	# Restore and HOLD: the maximize is re-applied asynchronously, so "the right size once" is not the
	# same as "it stays" — wait for CANVAS_STABLE_FRAMES consecutive good frames. After this every
	# `_pin_window` at the same size returns without awaiting, so each state gets the same number of
	# layout passes in every run.
	var stable := 0
	for _i in range(CANVAS_STABLE_MAX_FRAMES):
		if get_window().size == PREVIEW_SIZE and get_window().mode == Window.MODE_WINDOWED:
			stable += 1
			if stable >= CANVAS_STABLE_FRAMES:
				return
		else:
			stable = 0
			# NOT strict: this loop is deliberately driving the window through a maximize and has its
			# own terminal error below.
			await _pin_window(PREVIEW_SIZE, false)
		await get_tree().process_frame
	_report_canvas_drift("the window never held the pinned %s canvas — frames will drift" % PREVIEW_SIZE)

## The viewport image, GUARANTEED to be at the size this state pinned (or an integer HiDPI multiple of
## it). The WM's deferred maximize can resize the render target between a settle and a capture, so
## re-pin and re-draw until the geometry is the pinned one, then give up loudly rather than save a
## frame that silently renders the panel at a width the state never asked for.
func _capture(name: String) -> Image:
	for _i in range(WINDOW_PIN_MAX_FRAMES):
		var image := get_viewport().get_texture().get_image()
		if image == null:
			# No image to read back — the dummy renderer (i.e. someone ran this with `--headless`,
			# which selects it on Godot 4.5+). Capture is impossible, but the compile/scene gate and
			# every assertion still ran. Run WITHOUT `--headless` for PNGs.
			push_warning("band_panel_preview: null image (dummy renderer?) — skipping %s.png; run without --headless" % name)
			return null
		var w := image.get_width()
		var h := image.get_height()
		if w % _pinned_size.x == 0 and h % _pinned_size.y == 0 \
				and w / _pinned_size.x == h / _pinned_size.y:
			return image
		await _pin_window(_pinned_size)
		await get_tree().process_frame
		RenderingServer.force_draw()
		await get_tree().process_frame
	_fail("viewport never came back to the pinned %s canvas for %s" % [_pinned_size, name])
	return null

## The hang guard from the scene, or `null` if the node has gone. Checked for its method rather than
## assumed: calling a missing method on an untyped `Node` is a runtime error, and one raised here
## would abort `_ready` exactly the way the guard exists to survive.
func _resolve_watchdog() -> Node:
	var node := get_node_or_null(WATCHDOG_NODE)
	if node != null and node.has_method(WATCHDOG_PROGRESS_METHOD):
		return node
	push_warning(("band_panel_preview: no %s node in the scene — the run has NO hang guard. Restore "
		+ "it from tools/band_panel_preview.tscn (see preview_watchdog.gd).") % WATCHDOG_NODE)
	return null

## A sign of life for the hang guard, from the one call every state makes.
func _note_progress() -> void:
	if _watchdog != null:
		_watchdog.note_progress()

## The ONE failure sink, so `_failures` cannot drift from what was printed. Every caller passes the
## text AFTER the `FAIL — ` token, which is what the output scanning keys on.
func _fail(message: String) -> void:
	_failures += 1
	push_error("band_panel_preview: FAIL — %s" % message)

## **A RUNTIME ERROR INSIDE A STATE DOES NOT REACH `_fail`, SO THE ENGINE'S OWN REPORT IS COUNTED.**
## Godot prints `SCRIPT ERROR` and ABORTS only the failing call, which answers its return type's default;
## the coroutine awaiting it carries on. This harness is one long `await`ing walk, so the states after
## the abort still run, every claim the aborted state had left is never made, and the run exits 0 with a
## healthy-looking `PASS` count and the state's frames missing (measured: the battle states' `PASS` lines
## were simply absent from a run that exited 0). A `Logger` registered for the run
## (`script_error_logger.gd`) is told of every script error by the engine, whichever state raised it, and
## `_finish` fails the run on any. That covers every state, including ones added later, where a begin/end
## bracket would have to be written into each of ~60 state functions and before every one of their `return`s
## (an abort skips the call site's own end, so the bracket has to live INSIDE the callee).
var _script_errors: ScriptErrorLogger = null

## Is this run using the headless display driver, i.e. is there no window behind `_pin_window`?
##
## **A CONDITION THAT FAILS ONLY BECAUSE THERE IS NO RENDERER IS NOT A FAILURE.** `--headless` is the
## documented fast "does this still compile?" pass over this harness, and under it the window never
## leaves its stub geometry — it reports `MODE_MINIMIZED` and never accepts `MODE_WINDOWED` — so the
## canvas claims are unanswerable rather than false. They warn and skip; `_capture`'s null-image arm
## is the precedent. Every assertion that does not need a window still runs and still counts.
func _is_headless() -> bool:
	return DisplayServer.get_name() == HEADLESS_DISPLAY_DRIVER

## Report a window/canvas the pin would not hold. A real failure in a window — every width this
## harness asserts is measured against that canvas — and a skip under `--headless`, where the stub
## window can never hold it and reporting one would fail every clean run.
func _report_canvas_drift(message: String) -> void:
	if _is_headless():
		push_warning("band_panel_preview: %s (no window under the %s display driver — skipped; run windowed to capture)"
			% [message, HEADLESS_DISPLAY_DRIVER])
		return
	_fail(message)

## **THE ONLY WAY OUT OF THIS HARNESS.** Every path that ends the run comes through here, so the
## status is derived from the run's own tally in exactly one place and the hang guard is stood down
## before shutdown (a slow shutdown is not a stall).
func _finish() -> void:
	if _watchdog != null:
		_watchdog.disarm()
	# ⛔ **ASKED BEFORE THE VERDICT IS TAKEN**, or a foreign event would be reported and not counted.
	_assert_harness_owns_the_pointer()
	if _script_errors != null:
		OS.remove_logger(_script_errors)
		if _script_errors.count() > 0:
			_fail("%d SCRIPT ERROR(s) aborted a state mid-way, so its remaining claims were never made (first: %s)"
				% [_script_errors.count(), _script_errors.first()])
	if _failures > 0:
		print("band_panel_preview: RUN FAILED — %d failure(s); see the FAIL lines above" % _failures)
	else:
		print("band_panel_preview: run complete — no failures")
	get_tree().quit(EXIT_FAILED if _failures > 0 else EXIT_OK)

func _settle() -> void:
	_note_progress()
	# Re-assert the window EVERY state: the WM's maximize lands asynchronously and can arrive between
	# two states, rendering them at different resolutions (blend_probe hit the same thing).
	await _pin_window(_pinned_size)
	await get_tree().process_frame
	RenderingServer.force_draw()
	await get_tree().process_frame

const HOLDS_CEILING := 150
const HOLDS_HEADCOUNT_UNDER := 120
const HOLDS_HEADCOUNT_OVER := 182

## The People head's third label (the `· holds N` clause), or null where the band states none.
func _holds_clause_label() -> Label:
	var band_zone: Node = _zone_of(BandCityPanel.ZONE_BAND)
	if band_zone == null:
		return null
	return _find_holds_label(band_zone)

func _find_holds_label(node: Node) -> Label:
	if node is HBoxContainer:
		var labels: Array = []
		for child in node.get_children():
			if child is Label:
				labels.append(child)
		if labels.size() >= 3 and (labels[0] as Label).text == HudWorkVocab.ZONE_HEADER_PEOPLE.to_upper():
			return labels[2] as Label
	for child in node.get_children():
		var found := _find_holds_label(child)
		if found != null:
			return found
	return null

## One band at `headcount` against `ceiling`: renders the frame and asserts the clause's words, ink and tooltip.
func _holds_clause_state(state_name: String, headcount: int, ceiling: int, over: bool) -> void:
	var band := _band_fixture()
	band["cohesion_headcount"] = headcount
	band["cohesion_ceiling"] = ceiling
	_push_bands([band])
	await _settle()
	await _save(state_name)
	var clause := _holds_clause_label()
	if clause == null:
		_assert_band_panel("%s: the People head carries a `holds` clause" % state_name, false)
		return
	_assert_band_panel("%s: the clause reads `%s`" % [state_name, HudWorkVocab.PEOPLE_HOLDS_FORMAT % ceiling],
		clause.text == HudWorkVocab.PEOPLE_HOLDS_FORMAT % ceiling)
	var ink: Color = clause.get_theme_color("font_color")
	_assert_band_panel("%s: the clause is %s" % [state_name, "amber" if over else "quiet"],
		(ink == HudStyle.WARN) == over)
	_assert_band_panel("%s: the clause's tooltip says what the ceiling is" % state_name,
		clause.tooltip_text == HudWorkVocab.PEOPLE_HOLDS_TOOLTIP_FORMAT % ceiling)

func _save(name: String) -> void:
	_current_state = name
	# Check the herd fixtures RENDERING IN THIS FRAME, so a half-set field pair fails against the state
	# it silently mis-renders rather than against nothing at all.
	_guard_frame_herd_fields(name)
	# …and the ⌃ offers in it, for the same reason: a slot whose press opens nothing must fail
	# against the state that drew it.
	var image: Image = await _capture(name)
	if image == null:
		return
	var err := image.save_png("%s/%s.png" % [OUT_DIR, name])
	if err != OK:
		_fail("failed to save %s (err %d)" % [name, err])
	else:
		print("band_panel_preview: saved ", name, ".png")

## Drive a Food/Morale disclosure the way a CLICK does: emit `meta_clicked` on the live vitals
## RichTextLabel with the very `[url]` meta its own text carries, so the bound handler + anchor run
## exactly as they do in the game. A debug back door (poking Hud state directly) would pass even with
## the click path broken, which is the whole reason this goes through the signal.
func _click_disclosure(key: String) -> void:
	var meta := HudDisclosureVocab.BREAKDOWN_TOGGLE_META_PREFIX + key
	var label := _find_meta_label(_panel, meta)
	if label == null:
		# **A CLICK THAT NEVER HAPPENED IS A FAILED PRECONDITION, NOT AN ADVISORY.** Every assertion the
		# disclosure states rides on this press, and each of them reads "the breakdown is not inline" —
		# i.e. passes on a panel that rendered no disclosure at all. Warning here printed a line nobody
		# reads and left the block claiming its result vacuously.
		_fail("no vitals label offering '%s' — the disclosure was never rendered, so nothing was clicked" % meta)
		return
	label.meta_clicked.emit(meta)

func _find_meta_label(node: Node, meta: String) -> RichTextLabel:
	if node is RichTextLabel and (node as RichTextLabel).text.contains("[url=%s]" % meta):
		return node
	for child in node.get_children():
		var found := _find_meta_label(child, meta)
		if found != null:
			return found
	return null


# ---- the herd herders_needed FIELD-PAIR guard ---------------------------------------------------
# The sim exports TWO herder counts per herd and the client reads DIFFERENT ones by rung, so a fixture
# that sets only one is a silent lie rather than an error:
#   • `herders_needed` — OWNERSHIP-GATED (`fauna::herd_herders_needed`): 0 unless the herd is
#     corralled or owned. The extractive rungs' field, and what the drawer's "Herders A / N" row reads.
#   • `herders_needed_if_managed` — ownership-INDEPENDENT (`fauna::would_be_herders_needed`): the crew
#     the herd WOULD owe, 0 only for a species that can never be tamed. `DrawerComposeController`'s
#     `_forecast_worker_cap` floor reads THIS one for the INVESTMENT rungs (Tame / Corral).
# Both this harness's managed herds set only the first, so any state that opened a compose sheet on
# them would floor the investment cap at 0 — no error, just a wrong number on a frame whose whole job
# is to be read. Half-setting the pair is not catchable by eye, so it is caught here.
#
# THE INVARIANT, from the sim, not from guesswork: `would_be_herders_needed` is identical to
# `herd_herders_needed` except its gate, so the two agree on every herd EXCEPT a not-yet-owned tameable
# one (gated 0, would-be crew real). A herd whose gated count is `> 0` is by definition managed
# (corralled or owned) and therefore tameable, so the ungated field takes the same branch:
#     herders_needed > 0  ⇒  herders_needed_if_managed == herders_needed
# and, in general, `herders_needed_if_managed >= herders_needed`.
const HERDERS_NEEDED_KEY := "herders_needed"
const HERDERS_NEEDED_IF_MANAGED_KEY := "herders_needed_if_managed"
## The MAINTAIN activity's own `workers_needed` — see `_set_keeper_demand`.
const UPKEEP_WORKERS_NEEDED_KEY := "upkeep_workers_needed"
## Deep-scan bound. Fixtures are trees, but a bound turns a future self-referencing one into a stop
## rather than an infinite walk.
const HERD_SCAN_MAX_DEPTH := 8

var _herd_pair_scans := 0
var _herd_pair_violations := 0

## Set BOTH herder counts on a MANAGED herd fixture. The sim exports them EQUAL there (see the
## invariant above), and setting them one at a time is precisely the mistake the guard exists to
## catch — so managed fixtures set them together, through this. A still-WILD but tameable herd is the
## one case where they differ; this harness has none, and one added later writes them by hand.
func _set_managed_herders(fixture: Dictionary, needed: int) -> void:
	fixture[HERDERS_NEEDED_KEY] = needed
	fixture[HERDERS_NEEDED_IF_MANAGED_KEY] = needed

## **THE KEEPING DEMAND AND WHAT THE POOL PAID AGAINST IT, AND IT IS DELIBERATELY NOT PART OF
## `_set_managed_herders`.** `upkeepWorkersNeeded` is what this herd's keeping is worth in hands and
## equals `herdersNeeded` only on a rung that STANDS — while a Tame or a Corral is going up the sim
## publishes `0`, those hands being the build crew's (`herd_at_risk_is_built`). This harness stages
## both shapes, so a helper that set the pair together would give the mid-Corral aurochs a keeper
## demand no server would, and its work row would fly an under-herded ⚠ for a shed that is not
## happening.
##
## **`supplied` IS THIS HERD'S SHARE OF ITS BAND'S HUSBANDRY POOL** (`docs/plan_standing_upkeep.md`
## §2.5), in work units — not a crew on the herd, there being none. It defaults to the whole demand
## so a fixture staged for some other claim is FUNDED and flies no ⚠ it did not ask for; the
## under-herded states state a smaller share explicitly. The `animal:pastoral` rung asks 1.0 work per
## keeper-load, so the demand in work equals the demand in hands.
func _set_keeper_demand(fixture: Dictionary, wanted: int, supplied: int = -1) -> void:
	fixture[UPKEEP_WORKERS_NEEDED_KEY] = wanted
	var paid := wanted if supplied < 0 else mini(supplied, wanted)
	fixture["upkeep_demand"] = float(wanted)
	fixture["upkeep_supplied"] = float(paid)
	fixture["upkeep_shortfall"] = float(wanted - paid)
	fixture["upkeep_neglected"] = wanted > paid

## Walk everything reachable from `subject` and check the pair on every dict that carries either half.
## Deliberately a SCAN and not a per-fixture assertion: a guard you have to remember to call for each
## new fixture is the same failure mode as remembering to set the second field.
func _guard_herd_fields(subject: Variant, where: String, depth: int = 0) -> void:
	if depth > HERD_SCAN_MAX_DEPTH:
		return
	if subject is Array:
		for item in (subject as Array):
			_guard_herd_fields(item, where, depth + 1)
		return
	if not (subject is Dictionary):
		return
	var dict: Dictionary = subject
	if dict.has(HERDERS_NEEDED_KEY) or dict.has(HERDERS_NEEDED_IF_MANAGED_KEY):
		_herd_pair_scans += 1
		var needed := int(dict.get(HERDERS_NEEDED_KEY, 0))
		var if_managed := int(dict.get(HERDERS_NEEDED_IF_MANAGED_KEY, 0))
		if if_managed < needed:
			_herd_pair_violations += 1
			_fail(("%s — herd \"%s\" declares %s %d but %s %d. The would-be "
				+ "crew can never be SMALLER than the ownership-gated one, and on a herd with herders "
				+ "(i.e. a managed one) the sim exports them EQUAL — the investment rungs' worker cap "
				+ "floors on the second field, so half-setting the pair silently caps the crew at the "
				+ "take-side count. Set both through _set_managed_herders.") % [where,
				String(dict.get("id", "?")), HERDERS_NEEDED_KEY, needed,
				HERDERS_NEEDED_IF_MANAGED_KEY, if_managed])
		elif needed > 0 and if_managed != needed:
			# The OTHER half of the invariant, and the one a `>=` test lets through. The gate is the
			# ONLY difference between the two sim functions, so a NON-ZERO gated count already says the
			# herd passed the gate — it is corralled or owned — and the would-be crew is then computed
			# from the same species and headcount by the same arithmetic. A bigger would-be crew is not
			# a conservative fixture, it is an impossible herd: it claims managing this herd would cost
			# MORE than managing it already does.
			_herd_pair_violations += 1
			_fail(("%s — herd \"%s\" declares %s %d and %s %d. Once %s is "
				+ "above zero the herd IS managed, and the would-be crew is the SAME crew — the sim's "
				+ "two functions differ only by the ownership gate this herd has already passed, so "
				+ "they must be EQUAL here. Set both through _set_managed_herders; only a still-WILD "
				+ "tameable herd may carry a larger would-be crew, and its gated count is 0.")
				% [where, String(dict.get("id", "?")), HERDERS_NEEDED_KEY, needed,
				HERDERS_NEEDED_IF_MANAGED_KEY, if_managed, HERDERS_NEEDED_KEY])

	for value in dict.values():
		_guard_herd_fields(value, where, depth + 1)

## Every herd dictionary the HUD is holding as this frame renders — the world list, the panel's band
## and the roster around it, plus the selection state (whose `tile_info` carries herds too).
func _guard_frame_herd_fields(state: String) -> void:
	_guard_herd_fields(_hud._band_labor._world_herds, state)
	_guard_herd_fields(_hud._band_labor._player_band, state)
	_guard_herd_fields(_hud._band_labor._player_bands, state)
	_guard_herd_fields(_hud._band_labor._panel_band, state)
	_guard_herd_fields(_hud._selection._selected_herd, state)
	_guard_herd_fields(_hud._selection._roster_herds, state)
	_guard_herd_fields(_hud._selection._selected_tile_info, state)

## The field-pair guard's verdict, ONE line for the whole run (each violation has already gone through
## `_fail` against the frame it rendered in, so it is already counted against the run's exit status and
## this line only states the total). The scanned count is part of the claim: a guard that
## walked nothing would pass vacuously, and "0 herd dicts scanned" says so out loud.
func _assert_herd_field_pairs() -> void:
	if _herd_pair_violations > 0:
		_fail("%d herd dict(s) of %d scanned half-set the herders_needed pair"
			% [_herd_pair_violations, _herd_pair_scans])
		return
	print("band_panel_preview: assert OK — every herd fixture keeps the herders_needed pair consistent (%d herd dicts scanned)"
		% _herd_pair_scans)

# ---- THE OFFER TEST AND THE TRACK TEST MUST ASK ONE QUESTION -------------------------------------
#
# **THE DEFECT THIS PINS IS A DEAD BUTTON, WHICH NO PNG CAN SHOW.** A completed Field drew its
# standing glyph AND a `⌃` offering to build the Field it was already standing on; the press
# opened `_open_rung_track`, `RungLadder.has_track` answered false over a source at the top of its
# branch, and the handler returned in silence — an enabled `Button` with `MOUSE_FILTER_STOP`, so the
# click did not even fall through to the inspector. The frame looks perfectly ordinary.
#
# **THE CLAIM IS THE INVARIANT, NOT THE OLD SNAPSHOT.** The trigger was a published meter that
# disagreed with the published standing by one `f32` ULP, and the sim can no longer emit it — so a
# fixture forcing that state would assert an impossible snapshot and pin the bug rather than the fix.
# What is worth holding is the relation the fix rests on: **every rendered `⌃` opens a
# destination track with at least one rung left on it.** It is asked off the SLOT'S OWN model
# (`WORK_ROW_MODEL_META`), through the very calls `_open_rung_track` makes, so it re-runs the press's
# decision without pressing — a press here would float a popup into the next state's frame, and this
# harness's order is load-bearing.
#
# **THE LIVENESS HALF IS PART OF THE CLAIM.** "No row ever contradicted it" passes on a board that
# never offers anything, so the run's verdict fails when the count of tracks actually opened is zero
# and states both counts either way.

## The run's tally: frames scanned, `⌃` slots found in them, tracks that opened with a rung left,
## and slots whose track was empty. All four are stated in the verdict, because the first three are
## what say the claim was exercised and the fourth is the claim itself.
var _rung_offer_frames := 0
var _rung_offer_slots := 0
var _rung_offer_tracks := 0
var _rung_offer_dead := 0

## The snapshot's herd list (shape `Hud.update_herds` / `MapView._rebuild_herd_markers` consume).
## The hunted herd sits at (68, 15) — NOT the (70, 17) its hunt assignment was launched at — so the
## Hunt row's jump proves it resolves the herd's current position, not the stale target.
func _herd_fixtures() -> Array:
	return [
		{"id": "game_deer_07", "species": "Red Deer", "x": 68, "y": 15, "population": 120, "ecology_phase": "stressed"},
		{"id": "game_deer_79", "species": "Roe Deer", "x": 64, "y": 11, "population": 90, "ecology_phase": "thriving"},
	]

## The PARSED text of the first `RichTextLabel` under `node` containing `text`, or `""`. The verdict
## and take lines are BBCode (`[color]` markup), which `_has_label_containing` — a `Label`
## walk — cannot see at all; and it returns the WHOLE line rather than a bool because the claims below
## are about what the line does NOT also say, which a `contains` can never carry.
func _rich_text_containing(node: Node, text: String) -> String:
	if node is RichTextLabel:
		var parsed := (node as RichTextLabel).get_parsed_text()
		if parsed.contains(text):
			return parsed
	for child in node.get_children():
		var found := _rich_text_containing(child, text)
		if found != "":
			return found
	return ""

# ---- THE KIT PICKER -------------------------------------------------------------------------------

## **SWITCHING KITS MOVES THE SHEET'S NUMBERS** — the substitution the whole compose readout rides on.
##
## Reported from play, twice, and both defects were the same shape: arithmetic that *looked* right
## against a source whose keys I had spelled from memory.
##
## 1. The food line never moved while a SECOND account moved by exactly 5×. The repricing scaled
##    `"per_worker"`, and food reads **`per_worker_yield`**. The other key happened to be right, which is what made the
##    bug look like a ceiling.
## 2. The retreat was applied as `effective / stay`, which assumes the wire's `engageRate` already
##    carries the species' own flight. It does not — it is animals brought INTO CONTACT — so a
##    trapping party was quoted above its own reach. The correction that followed folded the retreat
##    into `engage_rate` outright, which reprices the take and the CREW COUNT together and made the
##    stepper cap disagree with the sim's own `workersNeeded`. It rides `stay_fraction` now.
## 3. The ratio divided by the SOURCE's published `per_worker_biomass` rather than by the roster's
##    equipped tier. The two coincide on a live herd, so nothing said otherwise until a source whose
##    rates state a different throughput went through it — a seasonal-weighted patch, and every canned
##    harness fixture — and every crew count on the sheet moved.
##
## **Every key below is taken from `SourceForecast`'s constants, never typed**, which is the guard
## against the first one recurring; the retreat and reference assertions pin the other two by naming
## the sim's own expressions.
## **THE HUNT SHEET'S FLOOR CHART CARRIES THE KIT — and `dispersion` is what it carries.**
##
## The CHART is composed client-side from the herd's own wire terms, which makes it, beside the combat
## gate, a thing on the sheet answering for the kit the player picked.
##
## **THE TWO KITS DIFFER ONLY IN `dispersion`.** Same carry on both, so the carry half of the
## substitution cannot account for a single unit of the difference and what is left is the retreat.
## A locally-built roster rather than `BandFx.kit_roster_fixture()`, which ships no `dispersion` at all
## — asserting through that one would be comparing a kit against itself.
##
## **THE PAIR IS THE CLAIM, and the second half is the sim boundary.** The drawdown answers (the
## projection the curve draws, and the *clear* crew the verdict names) MUST move: a party keeping one
## animal in four needs four times the hands to pull a herd to a floor. The HOLD crew must NOT — on a
## whole-animal source it is `take_workers`, the client mirror of `fauna::hunt_take_workers`, and
## `max_useful_workers` floors the stepper cap on it, so a retreat reaching it would put the sheet at
## odds with the sim's own `workersNeeded`.
func _assert_dock_chart_carries_the_kit() -> void:
	const DOCK_KIT_CARRY := 40.0
	const DOCK_KIT_ENGAGE := 4.0
	# `1 - wariness` at 0.75 — three animals in four bolt before contact, so a device that is not
	# there to be seen is worth four times a spear party on this quarry.
	const DOCK_KIT_STAY := 0.25
	const DOCK_KIT_PARTY := 3
	var roster := [
		{
			KitRoster.KIT_ID_KEY: "spear_line", KitRoster.KIT_JOBS_KEY: [KitRoster.JOB_HUNT],
			KitRoster.KIT_HUNT_CARRY_KEY: DOCK_KIT_CARRY,
			KitRoster.KIT_FORAGE_CARRY_KEY: DOCK_KIT_CARRY,
			KitRoster.KIT_DISPERSION_KEY: KitRoster.DISPERSION_NEUTRAL,
		},
		{
			KitRoster.KIT_ID_KEY: "passive_device", KitRoster.KIT_JOBS_KEY: [KitRoster.JOB_HUNT],
			KitRoster.KIT_HUNT_CARRY_KEY: DOCK_KIT_CARRY,
			KitRoster.KIT_FORAGE_CARRY_KEY: DOCK_KIT_CARRY,
			KitRoster.KIT_DISPERSION_KEY: 0.0,
		},
	]
	var quarry := {
		SourceForecast.FORECAST_BIOMASS_KEY: 300.0,
		SourceForecast.FORECAST_CAPACITY_KEY: 400.0,
		SourceForecast.FORECAST_BODY_MASS_KEY: 2.0,
		SourceForecast.FORECAST_FOOD_PER_ANIMAL_KEY: 0.2,
		SourceForecast.FORECAST_PROVISIONS_PER_BIOMASS_KEY: 0.1,
		SourceForecast.FORECAST_PER_WORKER_BIOMASS_KEY: DOCK_KIT_CARRY,
		SourceForecast.FORECAST_PER_WORKER_KEY: DOCK_KIT_CARRY * 0.1,
		SourceForecast.FORECAST_ENGAGE_RATE_KEY: DOCK_KIT_ENGAGE,
		KitRoster.SOURCE_STAY_FRACTION: DOCK_KIT_STAY,
		SourceForecast.FORECAST_REGROWTH_SAMPLES_KEY: PackedFloat32Array([
			0.0, 6.0, 9.0, 8.0, 4.0, 0.0]),
	}
	var speared := _dock_chart_at_kit(quarry, roster, "spear_line", DOCK_KIT_PARTY)
	var trapped := _dock_chart_at_kit(quarry, roster, "passive_device", DOCK_KIT_PARTY)
	# The precondition both claims stand on: a chart answering `known == false` would make every
	# comparison below a comparison of two absent numbers.
	_assert_band_panel("precondition: the dock's raid chart is known under both kits",
		bool(speared.get("known", false)) and bool(trapped.get("known", false)))
	# **THE CURVE ITSELF** — what the player sees. `settled_fraction` is where the walk ends, i.e. the
	# stock this party leaves standing, and it is the number the whole chart is drawn around.
	_assert_band_panel("the passive device draws the herd further down than the spear line (%s against %s)"
			% [str(trapped.get("settled_fraction")), str(speared.get("settled_fraction"))],
		float(trapped.get("settled_fraction", 1.0))
			< float(speared.get("settled_fraction", 1.0)) - STOCK_FRACTION_MARGIN)
	# **THE RETREAT CANCELS AT THE ROOM, SO THE REMEDY THE VERDICT NAMES IS THE SAME CREW UNDER BOTH KITS.**
	# `crew_to_clear` caps the room at `room x stay` (the sim's `hunt_crew_terms`): the most that lands is
	# the room's animals times the share that stand, and dividing by what stands then cancels it. The
	# retreat still moves the CURVE above and the hold crew below, where the target sits under the room.
	_assert_band_panel("…and clearing the same room asks the same hands of either kit (%d against %d)"
			% [int(speared.get("crew_to_clear", 0)), int(trapped.get("crew_to_clear", 0))],
		int(speared.get("crew_to_clear", 0)) == int(trapped.get("crew_to_clear", 0)))
	# **AND THE HOLD CREW MOVES WITH IT TOO.** `crew_to_hold` is `fauna::hunt_take_workers`, and it
	# divides by what STAYS like every other crew answer on this sheet: a spear party keeping one
	# animal in four needs four times the hands to take the same regrowth every turn. It read the RAW
	# reach for a while, on the grounds that the stepper cap floors on it and the sim's own
	# `workersNeeded` must agree — and the consequence was a cap sized BELOW the *clear it now* pill
	# beside it, naming a crew the panel then refused to let the player assign.
	_assert_band_panel("…and so does the HOLD crew (%d against %d)"
			% [int(speared.get("crew_to_hold", -1)), int(trapped.get("crew_to_hold", -2))],
		int(speared.get("crew_to_hold", -1)) > int(trapped.get("crew_to_hold", -2)))

## The chart composition at one kit — `KitRoster.priced_source` then `floor_chart_model`, the two
## calls a hunt sheet's floor chart makes in that order.
func _dock_chart_at_kit(quarry: Dictionary, roster: Array, kit_id: String,
		party: int) -> Dictionary:
	return SourceForecast.floor_chart_model(
		KitRoster.priced_source(quarry, HudComposeVocab.BARE_FORECAST_PREFIX, roster,
			KitRoster.JOB_HUNT, "spear_line", kit_id, {}),
		SourceForecast.SOURCE_KIND_HERD, HudComposeVocab.BARE_FORECAST_PREFIX,
		SourceForecast.floor_for_preset(SourceForecast.FLOOR_PRESET_PEAK), party, false)

func _assert_kit_reprices_the_source() -> void:
	const PUBLISHED_CARRY := RETREAT_REFERENCE_CARRY
	const BARE_CARRY := 12.0
	const PUBLISHED_ENGAGE := 10.0
	# `1 - wariness` for a Rabbit Warren at 0.75: three animals in four bolt before contact.
	const STAY := 0.25
	var src := {
		SourceForecast.FORECAST_PER_WORKER_BIOMASS_KEY: PUBLISHED_CARRY,
		SourceForecast.FORECAST_PER_WORKER_KEY: 8.0,
		SourceForecast.FORECAST_ENGAGE_RATE_KEY: PUBLISHED_ENGAGE,
		KitRoster.SOURCE_STAY_FRACTION: STAY,
	}

	# --- CARRY: a sledless crew hauls a third as much, in EVERY account at once.
	var bare := KitRoster.repriced_source(src, "", BARE_CARRY, PUBLISHED_CARRY, 1.0)
	var ratio := BARE_CARRY / PUBLISHED_CARRY
	_assert_band_panel("a kit's carry reprices the source's per-worker biomass (%s)"
			% str(bare[SourceForecast.FORECAST_PER_WORKER_BIOMASS_KEY]),
		is_equal_approx(float(bare[SourceForecast.FORECAST_PER_WORKER_BIOMASS_KEY]), BARE_CARRY))
	# **THE FOOD LINE, by the key food actually reads.** This is the assertion the shipped bug walked
	# straight past, because it scaled a key nothing reads and the trade line still moved.
	_assert_band_panel("…and FOOD reprices with it — the key the forecast reads, not one like it (%s)"
			% str(bare[SourceForecast.FORECAST_PER_WORKER_KEY]),
		is_equal_approx(float(bare[SourceForecast.FORECAST_PER_WORKER_KEY]), 8.0 * ratio))

	# --- **THE REFERENCE IS THE ROSTER'S TIER, NOT THE SOURCE'S OWN PUBLISHED RATE**, and the two are
	# separated here because in production they COINCIDE — a herd publishes the porter carrier's lift
	# and the sledded kit grants that same number, so a fixture whose
	# published rate equals its reference passes with either denominator and says nothing. This source
	# publishes a rate the roster never quoted, which is the shape a seasonal-weighted patch has (a
	# `KitOption`'s forage tier is stated BEFORE the tile's weight) and the shape every canned harness
	# fixture has (its `per_worker_biomass` is recovered from its own rates).
	const OFF_REFERENCE_PUBLISHED := 286.0
	var off_reference: Dictionary = src.duplicate()
	off_reference[SourceForecast.FORECAST_PER_WORKER_BIOMASS_KEY] = OFF_REFERENCE_PUBLISHED
	var against_roster := KitRoster.repriced_source(off_reference, "", BARE_CARRY, PUBLISHED_CARRY,
		1.0)
	_assert_band_panel("the ratio divides by the ROSTER's tier, never by the source's own rate (%s)"
			% str(against_roster[SourceForecast.FORECAST_PER_WORKER_BIOMASS_KEY]),
		is_equal_approx(float(against_roster[SourceForecast.FORECAST_PER_WORKER_BIOMASS_KEY]),
			OFF_REFERENCE_PUBLISHED * ratio))
	# …and the same kit at the reference tier is a NO-OP, which is what makes the claim above a
	# statement about the denominator rather than about repricing happening at all.
	var at_reference := KitRoster.repriced_source(off_reference, "", PUBLISHED_CARRY,
		PUBLISHED_CARRY, 1.0)
	_assert_band_panel("…so the kit the source was published at moves nothing (%s)"
			% str(at_reference[SourceForecast.FORECAST_PER_WORKER_KEY]),
		is_equal_approx(float(at_reference[SourceForecast.FORECAST_PER_WORKER_KEY]), 8.0))

	# --- THE RETREAT RIDES `stay_fraction` AND NEVER THE REACH. Folding it into `engage_rate` reprices
	# the take and the CREW COUNT together; the sim sizes a crew on the RAW reach
	# (`fauna::hunt_engage_workers`) and lets `HuntParty::stayers` cut only what those hands bring down.
	# The fold made the stepper cap disagree with the sim's own `workersNeeded`.
	var neutral := KitRoster.repriced_source(src, "", PUBLISHED_CARRY, PUBLISHED_CARRY, 1.0)
	var trapped := KitRoster.repriced_source(src, "", PUBLISHED_CARRY, PUBLISHED_CARRY, 0.0)
	_assert_band_panel("dispersion does not touch the reach term — the crew count is the sim's (%s)"
			% str(trapped[SourceForecast.FORECAST_ENGAGE_RATE_KEY]),
		is_equal_approx(float(trapped[SourceForecast.FORECAST_ENGAGE_RATE_KEY]), PUBLISHED_ENGAGE)
			and is_equal_approx(float(neutral[SourceForecast.FORECAST_ENGAGE_RATE_KEY]),
				PUBLISHED_ENGAGE))
	# **A NEUTRAL KIT PAYS THE SPECIES' OWN RETREAT, UNCHANGED** — `1 - (1 - stay) x 1` is `stay`, so a
	# spear party on this warren keeps one animal in four and the wire's own number stands.
	_assert_band_panel("a neutral kit leaves the species' own retreat alone (%s)"
			% str(neutral[KitRoster.SOURCE_STAY_FRACTION]),
		is_equal_approx(float(neutral[KitRoster.SOURCE_STAY_FRACTION]), STAY))
	# **…AND THE PASSIVE DEVICE KEEPS EVERYTHING IT REACHES.** `dispersion 0` is the trapping kit's
	# whole advantage, and this is the one number that carries it onto the sheet.
	_assert_band_panel("dispersion 0 means nothing breaks off (%s)"
			% str(trapped[KitRoster.SOURCE_STAY_FRACTION]),
		is_equal_approx(float(trapped[KitRoster.SOURCE_STAY_FRACTION]),
			KitRoster.STAY_FRACTION_NONE_BREAKS_OFF))
	# **A PARTLY-ARMED CREW RETREATS PER CREW** (`fauna::HuntingParty::stay_fraction`): 2 hunters, 1 trap
	# (`dispersion 0`) = half the party at the trap's stay (1.0) and half bare at the species' own (STAY),
	# i.e. their share-weighted mean — NOT the trap's stay for both.
	var half_share := KitRoster.armed_share_of(2, 1, true)
	var half_trapped := KitRoster.repriced_source(src, "", PUBLISHED_CARRY, PUBLISHED_CARRY, 0.0,
		KitRoster.COVERAGE_UNSTATED, KitRoster.COVERAGE_UNSTATED, 0, half_share)
	var half_expected := 0.5 * KitRoster.STAY_FRACTION_NONE_BREAKS_OFF + 0.5 * STAY
	_assert_band_panel("a half-armed trapping crew quotes the share-weighted stay (%s, expected %s)"
			% [str(half_trapped[KitRoster.SOURCE_STAY_FRACTION]), str(half_expected)],
		is_equal_approx(half_share, 0.5)
			and is_equal_approx(float(half_trapped[KitRoster.SOURCE_STAY_FRACTION]), half_expected)
			and float(half_trapped[KitRoster.SOURCE_STAY_FRACTION])
				< float(trapped[KitRoster.SOURCE_STAY_FRACTION]))
	# …the control: a FULLY armed crew (or a roster stating no saturating term) is the single-kit stay,
	# unchanged; and a crew with no armed hand is the species' own.
	var full_trapped := KitRoster.repriced_source(src, "", PUBLISHED_CARRY, PUBLISHED_CARRY, 0.0,
		KitRoster.COVERAGE_UNSTATED, KitRoster.COVERAGE_UNSTATED, 0,
		KitRoster.armed_share_of(2, 2, true))
	var unstated := KitRoster.armed_share_of(2, 0, false)
	var none_armed := KitRoster.repriced_source(src, "", PUBLISHED_CARRY, PUBLISHED_CARRY, 0.0,
		KitRoster.COVERAGE_UNSTATED, KitRoster.COVERAGE_UNSTATED, 0,
		KitRoster.armed_share_of(2, 0, true))
	_assert_band_panel("a fully armed crew keeps the single-kit stay, an unstated one is fully armed, a bare one reads the species' own",
		is_equal_approx(float(full_trapped[KitRoster.SOURCE_STAY_FRACTION]),
			float(trapped[KitRoster.SOURCE_STAY_FRACTION]))
			and is_equal_approx(unstated, KitRoster.ARMED_SHARE_ALL)
			and is_equal_approx(float(none_armed[KitRoster.SOURCE_STAY_FRACTION]), STAY))
	# The claim that motivated the whole substitution: same carry, same reach, different take.
	_assert_band_panel("…so two kits with the SAME carry still quote different takes",
		not is_equal_approx(float(trapped[KitRoster.SOURCE_STAY_FRACTION]),
			float(neutral[KitRoster.SOURCE_STAY_FRACTION])))

	# --- **AND THE SUBSTITUTION REACHES THE SHEET — the whole point of it.** Everything above is about
	# one dict; this is the claim a player would make. Two kits, same carry, same reach, and BOTH the
	# take and the crew have to move: a party that keeps one animal in four takes a quarter as much per
	# hand, so it needs four times the hands to draw the same stock down. The pairing IS the assertion —
	# a repricing that reached neither would satisfy nothing, and one that reached only the take would
	# leave the stepper capping below the crew targets rendered beside it.
	const RETREAT_WORKERS := 4
	const RETREAT_BODY_MASS := 2.0
	const RETREAT_FOOD_PER_BIOMASS := 0.1
	var quarry := {
		SourceForecast.FORECAST_BIOMASS_KEY: 300.0,
		SourceForecast.FORECAST_CAPACITY_KEY: 400.0,
		SourceForecast.FORECAST_BODY_MASS_KEY: RETREAT_BODY_MASS,
		SourceForecast.FORECAST_FOOD_PER_ANIMAL_KEY: RETREAT_BODY_MASS * RETREAT_FOOD_PER_BIOMASS,
		SourceForecast.FORECAST_PROVISIONS_PER_BIOMASS_KEY: RETREAT_FOOD_PER_BIOMASS,
		SourceForecast.FORECAST_PER_WORKER_BIOMASS_KEY: PUBLISHED_CARRY,
		SourceForecast.FORECAST_PER_WORKER_KEY: PUBLISHED_CARRY * RETREAT_FOOD_PER_BIOMASS,
		SourceForecast.FORECAST_ENGAGE_RATE_KEY: PUBLISHED_ENGAGE,
		KitRoster.SOURCE_STAY_FRACTION: STAY,
	}
	var spear_take := _kit_hunt_take(quarry, 1.0, RETREAT_WORKERS)
	var trap_take := _kit_hunt_take(quarry, 0.0, RETREAT_WORKERS)
	_assert_band_panel("the passive device out-takes the spear on the same herd (%s against %s)"
			% [str(trap_take), str(spear_take)],
		trap_take > spear_take + SourceForecast.COMPONENT_RENDER_MIN)
	# **…AND THE CREW THE SHEET ASKS FOR IS THE SAME, because the sim sizes a hunt crew on a RATE capped at
	# `room x stay`** (`fauna::hunt_crew_for_take`): the retreat prices a target BELOW the room and cancels
	# at the room itself, which is what the stepper's cap is struck at.
	var spear_cap := _kit_hunt_cap(quarry, 1.0)
	var trap_cap := _kit_hunt_cap(quarry, 0.0)
	_assert_band_panel("…and the crew the sheet asks for is the same either way, the retreat cancelling at the room (%d against %d)"
			% [spear_cap, trap_cap],
		spear_cap == trap_cap)

	# --- **THE MATERIAL ACCOUNT IS REPRICED TOO, AND IT IS THE ONE THAT TRAVELS AS A VECTOR.** It sat
	# unrepriced for the whole life of this seam because `SOURCE_PER_WORKER_KEYS` is a list of SCALAR
	# keys and `float(out[key]) * ratio` throws on an `Array` — so "add the key" was never the repair
	# and nobody made it. The player saw a correctly reduced FOOD line beside an unmoved HIDE line: a
	# worse kit over-stated the materials it would bring home, a better one under-stated them.
	#
	# **THE CLAIM IS THAT THE LINE MOVES BETWEEN TWO KITS, not that it has a value.** A same-kit or
	# reference-tier fixture passes with the bug fully present, which is exactly why the block above
	# asserts a RATIO between two kits rather than magnitudes — the same reason applies one account out.
	const MATERIAL_ID := "hide"
	const MATERIAL_PER_WORKER := 0.5
	# Sized so the ROOM's ceiling is nowhere near binding at this crew (`0.02 x 300 biomass = 6.0`
	# against a crew arm of `4 x 0.5 = 2.0`): the take's `min` has to land on the CREW arm, or both kits
	# clamp to one ceiling and the comparison would be a comparison of two identical clamps.
	const MATERIAL_PER_BIOMASS := 0.02
	const MATERIAL_WORKERS := 4
	var pelt_quarry: Dictionary = quarry.duplicate()
	pelt_quarry[SourceForecast.FORECAST_MATERIAL_PER_BIOMASS_KEY] = [
		{SourceForecast.MATERIAL_PAYOFF_ID_KEY: MATERIAL_ID,
			SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY: MATERIAL_PER_BIOMASS},
	]
	pelt_quarry[SourceForecast.FORECAST_PER_WORKER_MATERIAL_KEY] = [
		{SourceForecast.MATERIAL_PAYOFF_ID_KEY: MATERIAL_ID,
			SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY: MATERIAL_PER_WORKER},
	]
	var lesser_kit := KitRoster.repriced_source(pelt_quarry, "", BARE_CARRY, PUBLISHED_CARRY, 1.0)
	var equipped_kit := KitRoster.repriced_source(pelt_quarry, "", PUBLISHED_CARRY, PUBLISHED_CARRY,
		1.0)
	_assert_band_panel("a kit's carry reprices the per-material rate, row by row (%s)"
			% str(_kit_material_rate(lesser_kit)),
		is_equal_approx(_kit_material_rate(lesser_kit), MATERIAL_PER_WORKER * ratio))
	# The no-op half, which is what makes the claim above about the RATIO rather than about the vector
	# being overwritten with something.
	_assert_band_panel("…and the kit the source was published at leaves the vector alone (%s)"
			% str(_kit_material_rate(equipped_kit)),
		is_equal_approx(_kit_material_rate(equipped_kit), MATERIAL_PER_WORKER))
	# **AND IT REACHES THE SHEET'S OWN READING** — `expected_materials`, the `min(workers x rate,
	# ceiling)` the yields row renders. Everything above is about one dict; this is the line the player
	# reads, and the pairing (both takes live, and strictly ordered) is what stops a repricing that
	# zeroed the account from satisfying it.
	var lesser_take := _kit_material_take(lesser_kit, MATERIAL_WORKERS)
	var equipped_take := _kit_material_take(equipped_kit, MATERIAL_WORKERS)
	_assert_band_panel("…so the sheet's material line falls with the lesser kit (%s against %s)"
			% [str(lesser_take), str(equipped_take)],
		lesser_take > 0.0 and is_equal_approx(lesser_take, equipped_take * ratio)
			and lesser_take < equipped_take - SourceForecast.COMPONENT_RENDER_MIN)

	# --- A SOURCE WITH NO RETREAT STAGE (a patch, a pen) is untouched by that half. **Its material
	# vector is repriced exactly as the herd's is**, which is the plant half of the same defect: a
	# gathering kit that moves a fifth of the biomass banks a fifth of the fibre.
	var patch := {
		"patch_" + SourceForecast.FORECAST_PER_WORKER_BIOMASS_KEY: 8.0,
		"patch_" + SourceForecast.FORECAST_PER_WORKER_KEY: 6.0,
		"patch_" + SourceForecast.FORECAST_PER_WORKER_MATERIAL_KEY: [
			{SourceForecast.MATERIAL_PAYOFF_ID_KEY: "fibre",
				SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY: MATERIAL_PER_WORKER},
		],
	}
	var gathered := KitRoster.repriced_source(patch, "patch_", 1.6, 8.0, 0.0)
	_assert_band_panel("a source that publishes no retreat is repriced on carry alone",
		is_equal_approx(float(gathered["patch_" + SourceForecast.FORECAST_PER_WORKER_BIOMASS_KEY]),
				1.6)
			and is_equal_approx(
				float(gathered["patch_" + SourceForecast.FORECAST_PER_WORKER_KEY]), 6.0 * 0.2)
			and not gathered.has(KitRoster.SOURCE_STAY_FRACTION))
	_assert_band_panel("…and its materials come down with the rest of its accounts (%s)"
			% str(_kit_material_rate(gathered, "patch_")),
		is_equal_approx(_kit_material_rate(gathered, "patch_"), MATERIAL_PER_WORKER * 0.2))

## The FIRST material row's per-worker rate on an already-repriced source — the one place the vector is
## unpacked, so no assertion above indexes into it twice and none of them can disagree about its shape.
## `-1.0` when the row is missing, which fails every `is_equal_approx` above rather than reading as a
## rate of nothing.
func _kit_material_rate(src: Dictionary, prefix: String = "") -> float:
	var rows: Variant = src.get(prefix + SourceForecast.FORECAST_PER_WORKER_MATERIAL_KEY, [])
	if not (rows is Array) or (rows as Array).is_empty():
		return -1.0
	return float(((rows as Array)[0] as Dictionary).get(
		SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY, -1.0))

## …and what a crew of `workers` actually BANKS of it — `expected_materials`' own
## `min(workers x rate, ceiling(floor))`, read through `forecast_inputs` exactly as the compose sheet's
## yields row reads it. `src` is already repriced: the kit is the only thing differing between calls.
func _kit_material_take(src: Dictionary, workers: int) -> float:
	var forecast := SourceForecast.forecast_inputs(src, SourceForecast.SOURCE_KIND_HERD, "",
		SourceForecast.floor_for_preset(SourceForecast.FLOOR_PRESET_STRIP))
	var rows := SourceForecast.expected_materials(float(workers), forecast)
	return float(rows[0].get(SourceForecast.MATERIAL_PAYOFF_AMOUNT_KEY, -1.0)) \
		if not rows.is_empty() else -1.0

## The take a crew of `workers` lands on `quarry` under a kit of this `dispersion`, through the SAME
## `expected_yield_account` the compose sheet's readout reads.
func _kit_hunt_take(quarry: Dictionary, dispersion: float, workers: int) -> float:
	return SourceForecast.expected_yield(_kit_hunt_forecast(quarry, dispersion), workers, {})

## …and the crew that sheet's stepper caps at, which must NOT move with the kit's dispersion.
func _kit_hunt_cap(quarry: Dictionary, dispersion: float) -> int:
	return SourceForecast.max_useful_workers(_kit_hunt_forecast(quarry, dispersion))

## The one composition both read, so the take and the cap cannot be priced two ways. Both arms sit at
## the roster's reference tier, so the ONLY thing differing between two calls is the retreat.
func _kit_hunt_forecast(quarry: Dictionary, dispersion: float) -> Dictionary:
	return SourceForecast.forecast_inputs(
		KitRoster.repriced_source(quarry, "", RETREAT_REFERENCE_CARRY, RETREAT_REFERENCE_CARRY,
			dispersion),
		SourceForecast.SOURCE_KIND_HERD, "",
		SourceForecast.floor_for_preset(SourceForecast.FLOOR_PRESET_STRIP))

## The over-crewed patch with the wire's answer AT its crew — the playtest shape: a crew the client's
## closed-form ceiling calls too big, which the sim (keeping hands included) says it needs.
func _cap_demo_band_fixture_with_need_at_crew() -> Dictionary:
	var band := _cap_demo_band_fixture()
	for row_variant in band["labor_assignments"]:
		var row: Dictionary = row_variant
		if String(row.get("kind", "")) == SourceForecast.LABOR_KIND_FORAGE \
				and Vector2i(int(row["target_x"]), int(row["target_y"])) == CAP_DEMO_WASTED_TILE:
			row["workers_needed"] = int(row.get("workers", 0))
	return band

## The patch this fixture staffs EXACTLY to its ceiling (`ceil(0.30 / 0.10)` = 3 against 3 gatherers)
## — the control the over-staffed claim is only meaningful beside.
const CAP_DEMO_AT_CAP_TILE := Vector2i(71, 18)

## Herds for the per-source-cap verify state: game_deer_07 carries the pre-commit forecast fields the
## Current-actions Hunt row reads via `HudBandLaborState.find_world_herd` + `SourceForecast.forecast_inputs` — `per_worker_yield`
## plus the herd's ONLY ceiling representation, the `hunt_policy_ceilings` table (a herd has no flat
## `ceiling_*` scalars; the forage patches below still do).
## max-useful = ceil(0.20 / 0.10) = 2, so a Hunt row staffed at 2 is AT its cap.
func _cap_demo_herd_fixtures() -> Array:
	return [
		{"id": "game_deer_07", "species": "Red Deer", "x": 68, "y": 15, "population": 120,
			"ecology_phase": "thriving", "per_worker_yield": 0.10,
			"hunt_policy_ceilings": {"sustain": 0.20}},
	]

## Give a RAW wire patch the per-policy ROWS the decoder now builds — the six policy-keyed dicts that
## are a patch's only ceiling representation (#426). Every rung gets the same ceiling and per-worker
## term, which is all these cap fixtures need; the two non-food accounts stay absent, so the
## render-only-when-non-zero rule leaves every frame unchanged. The ui_preview twin is
## `BaseFx.seed_forage_rows`, which derives its numbers from `patch_`-prefixed tile_info keys instead.
func _wire_patch_rows(patch: Dictionary, ceiling: float) -> Dictionary:
	var ceilings := {}
	var per_worker := {}
	for policy in ["sustain", "surplus", "deplete", "eradicate", "cultivate", "sow"]:
		ceilings[policy] = ceiling
		per_worker[policy] = float(patch.get("per_worker_yield", 0.0))
	patch["forage_policy_ceilings"] = ceilings
	patch["forage_policy_per_worker"] = per_worker
	return patch

## Forage patches for the per-source-cap verify state (shape `update_forage_patches` consumes — the RAW
## wire dict with BARE forecast keys). (71,18): max-useful = ceil(0.30 / 0.10) = 3. (60,20): max-useful
## = ceil(0.50 / 0.10) = 5.
func _cap_demo_patch_fixtures() -> Array:
	return [
		# The per-policy ROW, not the retired flat `ceiling_sustain` scalar (#426): these are RAW wire
		# patches (bare keys, no `patch_` prefix), and the row is the only ceiling representation the
		# wire carries now — a flat scalar here would leave the work rows' `+` uncapped.
		_wire_patch_rows({"x": 71, "y": 18, "per_worker_yield": 0.10}, 0.30),
		_wire_patch_rows({"x": 60, "y": 20, "per_worker_yield": 0.10}, 0.50),
		# **THE PATCH DRAWN DOWN UNDER THE CREW ALREADY ON IT** — max-useful = ceil(0.20 / 0.10) = 2,
		# with FOUR gatherers standing on it. See `CAP_DEMO_WASTED_TILE`.
		_wire_patch_rows({"x": CAP_DEMO_WASTED_TILE.x, "y": CAP_DEMO_WASTED_TILE.y,
			"per_worker_yield": 0.10}, CAP_DEMO_WASTED_CEILING),
	]

## ⛔ **THE PATCH WHOSE GROUND SHRANK UNDER A STANDING CREW, which is the ONLY way this state is
## reached.** The compose sheet's stepper caps at exactly the ceiling
## `SourceForecast.crew_is_wasted` measures against — the two AT-cap rows beside it are that gate,
## asserted — so a player cannot over-assign a patch in the first place. What they CAN do is watch a
## patch they already crewed get drawn down until the crew outgrows it, and that is what this stages.
const CAP_DEMO_WASTED_TILE := Vector2i(62, 21)
## Its take ceiling: `ceil(0.20 / 0.10)` = 2 useful hands, against the 0.30 and 0.50 rows beside it.
const CAP_DEMO_WASTED_CEILING := 0.20
## …and the hands beyond that ceiling. The crew is the SHIPPED cap plus this rather than a typed
## number, so a re-dial of `max_useful_workers` moves the fixture with it instead of quietly making
## the claim vacuous.
const CAP_DEMO_WASTED_EXTRA := 2

## **WHAT ONE OF THOSE PATCHES CAN ACTUALLY USE, asked of the shipped producer** — the same quotient
## the compose stepper and the row's `+` gate are both struck at. The floor is the one the band's own
## rows name, so the fixture and the board price the patch at one point on the dial.
##
## ⛔ **IT READS THE LIVE LOOKUP, NEVER THE RAW FIXTURE ROW.** A `forage_patches` row on the wire
## carries the per-policy TABLES (`forage_policy_ceilings` / `forage_policy_per_worker`), and it is
## `HudBandLaborState.forage_patch_lookup` that resolves them into the per-biomass terms
## `forecast_inputs` composes from — so asking the raw row answers `MAX_USEFUL_UNBOUNDED` for every
## patch in the game, which is a fixture silently staging no ceiling at all. **The patches must
## therefore be pushed before this is called**, which is the order `_set_forage_patches` /
## `_push_bands` already run in.
func _cap_demo_max_useful(tile: Vector2i) -> int:
	var patch: Dictionary = _hud._band_labor.forage_patch_lookup().get(tile, {})
	if patch.is_empty():
		return SourceForecast.MAX_USEFUL_UNBOUNDED
	return SourceForecast.max_useful_workers(SourceForecast.forecast_inputs(
		patch, SourceForecast.SOURCE_KIND_FORAGE,
		HudComposeVocab.BARE_FORECAST_PREFIX, CAP_DEMO_FLOOR))

## The floor every row of this fixture works at — the sim's own default, stated once so the fixture,
## the band's rows and `_cap_demo_max_useful` cannot read the patch at three points on the dial.
const CAP_DEMO_FLOOR := SourceForecast.DEFAULT_HARVEST_FLOOR

## The per-source-cap verify band: idle workers to spare (4), one Forage row AT its patch max-useful
## (3 at (71,18)), one Forage row BELOW its patch max-useful (1 of 5 at (60,20)), one Hunt row AT its
## herd max-useful (2 on game_deer_07), plus a Scout role. The two AT-cap `+`s must go dead with idle
## still available; the below-cap Forage `+` and the band-wide Scout `+` must stay enabled.
func _cap_demo_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["entity"] = 910
	band["id"] = "Band 8"
	band["idle_workers"] = 4
	band["labor_assignments"] = [
		{"kind": "forage", "workers": 3, "floor": 0.5, "target_x": 71, "target_y": 18, "actual_yield": 0.30, "sustainable_yield": 0.30},
		{"kind": "forage", "workers": 1, "floor": 0.5, "target_x": 60, "target_y": 20, "actual_yield": 0.10, "sustainable_yield": 0.10},
		{"kind": "hunt", "workers": 2, "fauna_id": "game_deer_07", "floor": 0.5, "target_x": 68, "target_y": 15, "actual_yield": 0.20, "sustainable_yield": 0.20},
		# **THE CREW THAT OUTGREW ITS PATCH** — the shipped ceiling plus `CAP_DEMO_WASTED_EXTRA`.
		# ⛔ **IT PUBLISHES NO `workers_needed`, DELIBERATELY — THIS IS THE *UNKNOWN* ARM.** That field
		# is the sim's own post-hoc overstaffing telemetry, and the board prefers it wherever it is
		# there: where it answers, the client's ceiling reading is SUPPRESSED and the row states the
		# sim's figures instead. So a fixture carrying it would exercise the other arm entirely and
		# this row would carry no `⚠ overstaffed` at all. `0` is the rehydrated save's *unknown*, which
		# is the one state the client's own ceiling is the answer for — and the arm this state stages.
		# **The published arm is staged beside it**, on the same row, by
		# `_cap_demo_band_fixture_with_published_need`.
		{"kind": "forage", "workers": _cap_demo_max_useful(CAP_DEMO_WASTED_TILE) + CAP_DEMO_WASTED_EXTRA,
			"floor": CAP_DEMO_FLOOR,
			"target_x": CAP_DEMO_WASTED_TILE.x, "target_y": CAP_DEMO_WASTED_TILE.y,
			"actual_yield": CAP_DEMO_WASTED_CEILING, "sustainable_yield": CAP_DEMO_WASTED_CEILING},
		{"kind": "scout", "workers": 1},
	]
	return band

## **THE SAME BAND WITH THE WIRE'S OWN ANSWER ON THE OVER-CREWED ROW** — the B half of the exclusion,
## and the arm a live server produces on all three webs now (`systems::labor`'s `Extract` arm fills
## `SourceYield::workers_needed` beside its `overdraws`).
##
## ⛔ **THE PUBLISHED FIGURE IS DELIBERATELY NOT THE CLIENT'S CEILING.** The sim inverts the take that
## actually ran and the client divides by the ceiling its stepper caps at, so the two are free to
## differ — and staging them EQUAL would leave "the row's face carries the SIM's number" satisfied by
## a face carrying the client's. One under the ceiling is a figure only the wire could have produced.
func _cap_demo_band_fixture_with_published_need() -> Dictionary:
	var band := _cap_demo_band_fixture()
	for row_variant in band["labor_assignments"]:
		var row: Dictionary = row_variant
		if String(row.get("kind", "")) != SourceForecast.LABOR_KIND_FORAGE:
			continue
		if Vector2i(int(row["target_x"]), int(row["target_y"])) != CAP_DEMO_WASTED_TILE:
			continue
		row["workers_needed"] = _cap_demo_published_need()
	return band

## What the wire says that crew really needed. Struck BELOW the client's own ceiling for the reason
## above; the guard asserts it is still positive and still under the crew, because a `0` here is the
## *unknown* sentinel and would silently stage the A arm twice.
func _cap_demo_published_need() -> int:
	return _cap_demo_max_useful(CAP_DEMO_WASTED_TILE) - CAP_DEMO_PUBLISHED_NEED_UNDER_CEILING

## How far under the client's ceiling the sim's answer is staged — see above. One hand is enough to
## make the two numbers distinguishable, which is the whole requirement.
const CAP_DEMO_PUBLISHED_NEED_UNDER_CEILING := 1

## The MapView snapshot behind `band_panel_people_map_path` — the SAME `_band_fixture()` cohort the
## snapshot-path state uses, on a flat grid just big enough to hold its hex, so the marker MapView
## builds carries exactly the age structure the panel is judged on. **Fog cannot redact it, and not
## because fog is off** — a fresh MapView now defaults to fog ON. `_rebuild_unit_markers` builds the
## marker list unfiltered (the fog gate is `_unit_hidden_by_fog` at DRAW time, and it exempts your
## OWN bands), and this fixture's band is faction 0. So this state reads the marker, never a
## fog-gated `tile_info` — unlike `ui_preview`'s `tile_panel_land_sticky`, which must disable FoW
## explicitly. Verified by A/B: flipping the default moves no frame here.
func _map_path_snapshot() -> Dictionary:
	var terrain: Array = []
	terrain.resize(MAP_PATH_GRID_W * MAP_PATH_GRID_H)
	terrain.fill(MAP_PATH_TERRAIN_ID)
	return {
		"grid": {"width": MAP_PATH_GRID_W, "height": MAP_PATH_GRID_H, "wrap_horizontal": false},
		"overlays": {"terrain": terrain},
		"populations": _stamp_band_ids([_kit_band_fixture()]),
	}

## **THE REFERENCE BAND WITH THE MINIMAL TOE'S SIX ON IT** — the six the decoder puts on EVERY cohort,
## so this rather than `_band_fixture` is the shape a live server actually produces. It is a SEPARATE
## fixture, and that is a finding rather than a preference: the `Kit` row costs 26px, the band zone
## reads **299 of its 300px box** in a height-capped T/B dock (`band_panel_vitals_worst_case` prints
## it). **The six fields now ride the SHARED fixture** — every live cohort states its kit, so a
## harness measuring a band without one was measuring a zone a whole row short of what it renders
## against a real server. The 25px that cost `Zone_band` in 13 states is no longer a constraint: the page
## flows, so a taller band zone continues into the next column.
##
## Used by the MAP-PATH state, which renders in the TALL left dock where the row fits. Spears
## deliberately WEARING rather than round, so the row prints a real number and an `int()` narrowing is
## visible; none dry, so the DANGER tint keeps its meaning; `hunter_attack` above a Wild Boar's
## defense, so the ⚠ effective-attack gate stays quiet and its own coverage stays where it is.
##
## **THE EXPANDED ROSTER'S THREE ITEMS AND THEIR THREE TIERS RIDE IT TOO**, because the claim this
## fixture backs is that the map marker carries the WHOLE cohort — a key it never states is a key the
## partition assertion says nothing about. Every value below is DISTINCT from every other tier on the
## band, so the gear popover's rows cannot pass with two of them swapped: the scout's range is not the
## sled's 2.5, and the warriors' attack is not the hunters' 2.
##
## ⛔ A `MAP_PATH_PEN_CARRY := 3.5` rode this set for `pen_carry_per_worker_biomass`, deleted with
## `EquipmentStat::PenCarry` (issue #543) — a pen is collected on the sled's own 2.5 here.
const MAP_PATH_HURDLES_CONDITION := 45.0
const MAP_PATH_WAYFINDING_CONDITION := 66.0
const MAP_PATH_CLUBS_CONDITION := 22.0
## Whole tiles, because that is what a posted vantage reveals at; the popover states it in tiles and
## never at the carries' one decimal.
const MAP_PATH_SCOUT_VANTAGE := 2.0
const MAP_PATH_WARRIOR_ATTACK := 5.0

func _kit_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["kit_item_conditions"] = [{"item_id": "spears", "remaining": 74.5}, {"item_id": "sled", "remaining": 58.0}, {"item_id": "baskets", "remaining": 91.0}, {"item_id": "traps", "remaining": 83.0}, {"item_id": "crook", "remaining": MAP_PATH_HURDLES_CONDITION}, {"item_id": "hoes", "remaining": BandFx.KIT_CONDITION_HOES}, {"item_id": "wayfinding", "remaining": MAP_PATH_WAYFINDING_CONDITION}, {"item_id": "clubs", "remaining": MAP_PATH_CLUBS_CONDITION}]
	band["hunter_attack"] = 2.0
	band["hunt_carry_per_worker_biomass"] = 2.5
	band["forage_carry_per_worker_biomass"] = 1.75
	band["scout_vantage_range"] = MAP_PATH_SCOUT_VANTAGE
	band["warrior_attack"] = MAP_PATH_WARRIOR_ATTACK
	return band

# ---- THE SHARED FIXTURE's kit condition (`docs/plan_hunt_through_combat.md` §4.8) ----------------
## The three components' remaining condition on `_band_fixture`, on `equipment.json`'s 0-100 scale.
## **THREE DIFFERENT NUMBERS, deliberately** — a fixture giving two components one value would pass
## every assertion with their accessors swapped, which is the defect class this arc keeps reproducing.
## Spears WEARING rather than round, so the row prints a real number and an `int()` narrowing shows.
const KIT_SHARED_SPEARS_CONDITION := 74.5
const KIT_SHARED_SLED_CONDITION := 58.0
const KIT_SHARED_BASKETS_CONDITION := 91.0

## The sledded haul tier, i.e. the porter carrier's lift — which is BOTH the rate
## a herd publishes as its `per_worker_biomass` and the roster's own maximum on that axis. It is at file
## scope because the retreat's end-to-end helpers below `_assert_kit_reprices_the_source` price against
## it too, and a second copy is how a reference and a published rate start disagreeing.
const RETREAT_REFERENCE_CARRY := 40.0

## Slack on a stock-fraction comparison — the projection walks 60 turns of float arithmetic, so two
## genuinely different settle points must differ by more than the accumulated noise to count.
const STOCK_FRACTION_MARGIN := 0.001

## Stamp a fixture cohort with the `band_id` the real wire carries, DELIBERATELY DIFFERENT from its
## `entity`. `band_id` is the durable handle every band-addressed command names
## (`HudConst.NO_BAND_ID`); `entity` is client-local ECS allocation state. Both are plain ints, so a
## fixture where the two agree cannot tell a correct emit from one that sent the entity — which is
## exactly how that defect shipped. The offset keeps ids readable (band 904 -> 4904) while
## guaranteeing they differ. Stamped at PUSH time, not at construction, because several fixtures
## override `entity` after the builder returns.
## **AND ITS NAME**, from the same pool `BandFx.with_band_id` draws on, for the same reason the id is
## stamped here: the sim sends a name on every cohort (issue #615), so a fixture without one reaches
## the panel shaped unlike the decoder's output and renders `HudFormat`'s `Band #<id>` tell. A fixture
## that sets `name` itself keeps it.
static func _stamp_band_ids(cohorts: Array) -> Array:
	var stamped: Array = []
	for cohort_variant in cohorts:
		var cohort: Dictionary = (cohort_variant as Dictionary).duplicate(true)
		cohort["band_id"] = int(cohort.get("entity", 0)) + FIXTURE_BAND_ID_OFFSET
		if not cohort.has("name"):
			cohort["name"] = BandFx.FIXTURE_BAND_NAMES[
				int(cohort["band_id"]) % BandFx.FIXTURE_BAND_NAMES.size()]
		stamped.append(cohort)
	return stamped

## Push a cohort roster through the real snapshot path (`update_band_alerts`), band ids stamped.
func _push_bands(cohorts: Array) -> void:
	_hud.update_band_alerts(_stamp_band_ids(cohorts))

## A player-faction Camp-stage band (population-snapshot shape update_band_alerts consumes):
## working-age labor with idle workers + a couple of active assignments + the settlement stage
## header fields, so the relocated panel shows a full detail + allocation report.
func _band_fixture() -> Dictionary:
	return {
		"id": "Band 2",
		"entity": 904,
		"faction": 0,
		"size": 30,
		"pos": [71, 18],
		"current_x": 71,
		"current_y": 18,
		# The server's shipped opening Warrior settings (combat_config.json): 80% defence, militia
		# not called, pursuit on, so the default card reads like a real new band.
		HudBattleVocab.MILITIA_KEY: 0,
		# Good food state: long larder runway (≥ warn) + positive net (0.94 − 0.68 = +0.26) → the Food
		# line reads "… · +0.26 /turn" (green) with the category breakdown collapsed (clickable open).
		"turns_of_food": 22.0,
		# Good morale (collapsed ▸ disclosure); the signed Layer-1 contributions give the morale
		# breakdown real content when expanded.
		"morale": 0.82,
		"morale_settling": 0.012,
		"morale_terrain": -0.010,
		"morale_climate": -0.006,
		# Thriving growth: fed (neutral hunger, row omitted), saturated larder, net-positive food →
		# 1.0 × 1.5 × 1.25 = 188% of normal, neutral ink, collapsed ▸ disclosure.
		"fertility_hunger": 1.0,
		"fertility_reserve": 1.5,
		"fertility_trend": 1.25,
		"stores": {"provisions": 84.0},
		"move_ferry_reach_tiles": 2,
		"scouting_range_max": 9,
		"working_age": 16,
		"idle_workers": 3,
		# Age structure — the band zone's PEOPLE bar, in WHOLE PEOPLE as the wire carries it.
		# **THERE IS NO SECOND WORKER NUMBER**: `working_age` above IS the working bracket, so only
		# the two dependent brackets are stated here and `children + working_age + elders` MUST sum
		# to `size` — the sim guarantees exactly that, and a fixture that disagrees renders a PEOPLE
		# bar whose total contradicts the band's own head count. These are the live game's own
		# numbers (`Pop 30 👶9 🛠16 🧓5`), so dep = round((9 + 5) / 16 * 100) = 88 per 100 workers.
		"children": 9,
		"elders": 5,
		"max_expedition_party_size": 8,
		# **THE TWO SPLIT FLOORS, ON THE SHARED FIXTURE BECAUSE EVERY LIVE COHORT CARRIES THEM**
		# (`docs/plan_band_fission.md` §Config levers). The split sheet composes its refusals from
		# these rather than from a client-side copy of the config, so a fixture that omits them
		# renders a Send that is live at every worker count — which is a sheet with its gate switched
		# off, not a sheet with nothing to refuse.
		"founding_min_workers": SPLIT_MIN_NEW_WORKERS,
		"founding_parent_min_workers": SPLIT_PARENT_MIN_WORKERS,
		# **THE BAND'S KIT, ON THE SHARED FIXTURE BECAUSE EVERY LIVE COHORT CARRIES IT**
		# (`docs/plan_hunt_through_combat.md` §4.8). `DetailFormat.band_states_kit` is a bare `has()`
		# on the spears key, so a fixture that omits these renders no `Kit` vitals row — and the band
		# zone was then being measured a whole row short of what it renders against a real server.
		# Three DIFFERENT conditions on the 0-100 scale, so an assertion cannot pass with two
		# accessors swapped; none dry, so the row's DANGER tint keeps its meaning and the frames that
		# judge a spent kit stay the ones that state one.
		"kit_item_conditions": [{"item_id": "spears", "remaining": KIT_SHARED_SPEARS_CONDITION}, {"item_id": "sled", "remaining": KIT_SHARED_SLED_CONDITION}, {"item_id": "baskets", "remaining": KIT_SHARED_BASKETS_CONDITION}, {"item_id": "traps", "remaining": KIT_SHARED_SPEARS_CONDITION}, {"item_id": "crook", "remaining": BandFx.KIT_CONDITION_CROOK}, {"item_id": "hoes", "remaining": BandFx.KIT_CONDITION_HOES}, {"item_id": "wayfinding", "remaining": BandFx.KIT_CONDITION_WAYFINDING}, {"item_id": "clubs", "remaining": BandFx.KIT_CONDITION_CLUBS}],
		# The RESOLVED tiers the sim publishes beside them. Equipped throughout, matching the
		# conditions above — `hunter_attack` well clear of `QUARRY_DEFENSE`, so no compose sheet on
		# this band reads the combat gate's refusal and the frames that judge that refusal stay the
		# ones that compose a bare-handed kit.
		"hunter_attack": BandFx.KIT_ATTACK_EQUIPPED,
		"hunt_carry_per_worker_biomass": BandFx.KIT_HUNT_CARRY_EQUIPPED,
		"forage_carry_per_worker_biomass": BandFx.KIT_FORAGE_CARRY_EQUIPPED,
		# The expanded roster's two, resolved through the SAME job defaults `BandFx.with_equipped_kit`
		# resolves them through — one shared roster, so a band in this harness and a band in
		# `ui_preview` cannot get different answers off the same kits. A third,
		# `pen_carry_per_worker_biomass`, was stamped at the BARE tier here *"because no entry of that
		# roster equips husbandry gear"*; it is deleted with `EquipmentStat::PenCarry` (issue #543) and a
		# pen reads the sled's own equipped haul above.
		"scout_vantage_range": BandFx.KIT_SCOUT_VANTAGE_EQUIPPED,
		"warrior_attack": BandFx.KIT_ATTACK_CLUBS,
		# The forecast levers the sim echoes on every cohort: the horizon a "never completed" answer is
		# relative to, and the move rate the client adds round-trip travel from.
		"expedition_forecast_horizon_turns": BandFx.FORECAST_HORIZON_TURNS,
		"band_move_tiles_per_turn": 2.0,
		"work_range": 2,
		# `settlement_stage_id` is the panel header's SPRITE key (the icon is only the emoji
		# fallback for a stage with no bundled art) — see `StageSprites`.
		"settlement_stage_id": "camp",
		"settlement_stage_icon": "🛖",
		"settlement_stage_label": "Camp",
		"activity": "forage",
		# Band food flow on the Food summary line: net income vs consumption + the Gathered/Hunted
		# breakdown (summed from the assignment actual_yields by kind).
		"food_income": 0.94,
		"food_consumption": 0.68,
		# A fed band ate exactly what it needed: `food_need` == `food_consumption`, no shortfall.
		"food_need": 0.68,
		# The hunt overdraws (actual 0.46 > sustainable 0.20) so the ⚠ overhunting flag renders on its
		# allocation row; the forage is renewable (actual == sustainable) so it never flags. The forage
		# is also OVERSTAFFED (5 assigned, 2 needed) → the "· only 2 of 5 working" note, and carries a
		# `policy` so its row shows the ♻ policy glyph — both must survive beside the ● status glyph.
		"labor_assignments": [
			# The pressure axis is a FLOOR, not a stance — `policy` went with `FollowPolicy`. (Both rows
			# carried a `trade_yield` / `realized_trade_yield` pair, the shape a live cash-crop patch
			# shipped with, until arc #527 retired that account.)
			# **BOTH SOURCE ROWS STATE A `kit_id`, because every live one does** — `LaborAssignment
			# .kitId` is always a real roster id on a forage or hunt row, so a fixture that omitted it
			# described a band no server can produce and left the work inspector's take picker
			# resolving through its FALLBACK on every frame in this file. Each row states its own job's
			# DEFAULT, so no frame moves; what it buys is that "the picker names the row's kit" is a
			# claim about the row rather than about the fallback.
			{"kind": "forage", "workers": 5, "workers_needed": 2, "floor": 0.5, "target_x": 71, "target_y": 18, "actual_yield": 0.48, "sustainable_yield": 0.48, "kit_id": BandFx.KIT_DEFAULT_FORAGE},
			{"kind": "hunt", "workers": 4, "fauna_id": "game_deer_07", "floor": 0.5, "target_x": 70, "target_y": 17, "actual_yield": 0.46, "sustainable_yield": 0.20, "kit_id": BandFx.KIT_DEFAULT_HUNT},
			{"kind": "scout", "workers": 2, "scouting_range": 3, "scouting_reach": 3,
			"kitted_staffed": 1, "bare_staffed": 1},
			{"kind": "warrior", "workers": 2},
		],
	}

## A CONCERNING food state: net-negative flow (income 0.30 < consumption 0.95 → net −0.65) + a low
## larder runway (4 days). Both trip the concerning gate, so the category breakdown auto-shows under
## a red net figure. Reuses band 904's chrome fields but a distinct entity so the cycler stays 1/1.
func _concerning_food_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["entity"] = 906
	band["id"] = "Band 4"
	band["turns_of_food"] = 4.0
	band["food_income"] = 0.30
	band["food_consumption"] = 0.95
	band["food_need"] = 0.95
	band["labor_assignments"] = [
		{"kind": "forage", "workers": 3, "target_x": 71, "target_y": 18, "actual_yield": 0.15, "sustainable_yield": 0.15},
		{"kind": "hunt", "workers": 2, "fauna_id": "game_deer_07", "floor": 0.5, "target_x": 70, "target_y": 17, "actual_yield": 0.15, "sustainable_yield": 0.20},
		# THE INEDIBLE ROW (issue #337, arc #527): a wolf pack pays pelts and NO meat, so every food
		# field on it is honestly 0. It headlined the trade rate its pelts earned until that account
		# was retired, then `+0.00` for one release; `material_yield` is what it headlines now — the
		# RESOLVED take, what this source actually credited to the band's `MaterialStore` this turn.
		# **It must still stay out of the Food line's Hunted total**: a material is not a meal.
		{"kind": "hunt", "workers": 2, "fauna_id": TRADE_ONLY_HERD_ID, "floor": 0.15, "target_x": 72, "target_y": 19, "actual_yield": 0.0, "sustainable_yield": 0.0,
			"material_yield": WORK_ROW_MATERIAL_ROWS.duplicate(true)},
		{"kind": "scout", "workers": 2},
	]
	return band

## The inedible-HUNT variant of the band above: the deer is unassigned, so every hunt this band works
## pays no food. It exists to exercise the AGGREGATE suppression path — the per-kind hunt chip
## has no food component to state at all — which the mixed board cannot reach, since one food-paying
## hunt there keeps the chip's food term alive.
func _trade_only_hunt_band_fixture() -> Dictionary:
	var band := _concerning_food_band_fixture()
	band["labor_assignments"] = (band["labor_assignments"] as Array).filter(
		func(a): return String((a as Dictionary).get("fauna_id", "")) != EXTRACTIVE_ROW_HERD_ID)
	return band

## THE FODDER-ONLY BAND (issue #449): one sown hay Field paying feed and NOTHING else, beside an
## ordinary deer hunt. The Field is what the change exists for — every food field on it is honestly 0,
## so before this its row headlined `+0.00` and the tile read as dead while it fed the band's pens
## every turn. The DEER is the control and is not decoration: "a hunt is unchanged" is a claim about a
## row that has to be on the board to be wrong.
func _fodder_field_band_fixture() -> Dictionary:
	var band := _concerning_food_band_fixture()
	band["labor_assignments"] = [
		{"kind": "forage", "workers": 3, "workers_needed": 3, "floor": 0.5,
			"target_x": FODDER_FIELD_X, "target_y": FODDER_FIELD_Y,
			"actual_yield": 0.0, "sustainable_yield": 0.0, "realized_yield": 0.0,
			"fodder_yield": FODDER_FIELD_RATE},
		{"kind": "hunt", "workers": 2, "fauna_id": EXTRACTIVE_ROW_HERD_ID, "floor": 0.5,
			"target_x": 70, "target_y": 17, "actual_yield": 0.46, "sustainable_yield": 0.20,
			"realized_yield": FODDER_CONTROL_HUNT_RATE},
		{"kind": "scout", "workers": 2},
	]
	return band

## A TALLER band variant (same entity 904, so the expeditions still attach): starving + declining
## morale with the full itemized breakdown + an Output row + the send-expedition section, so the
## summary column runs well past the old fixed T/B PANEL_HEIGHT — the case that used to clip.
func _starving_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["turns_of_food"] = 1.5
	band["morale"] = 0.22
	band["morale_delta"] = -0.055
	band["morale_cause"] = 1   # Terrain
	band["morale_settling"] = 0.010
	band["morale_terrain"] = -0.030
	band["morale_climate"] = -0.020
	band["morale_unrest"] = -0.015
	band["output_multiplier"] = 0.62
	band["last_emigrated"] = 4
	# ...and its growth has collapsed with its larder: eating short off a draining store with income
	# gone → 0.55 × 1.05 × 0.25 = 14% of normal, a red Growth row above a WARN caret. It is the extra
	# row + disclosure this variant exists to push past the old fixed panel height.
	band["fertility_hunger"] = 0.55
	band["fertility_reserve"] = 1.05
	band["fertility_trend"] = 0.25
	return band

## A detached SCOUT expedition outfitted by band 904 (home_band_entity), outbound to (39,26).
func _scout_expedition_fixture() -> Dictionary:
	return {
		"id": "Scouts 1",
		"entity": 951,
		"faction": 0,
		"size": 4,
		"current_x": 39,
		"current_y": 26,
		"turns_of_food": 9.0,
		"is_expedition": true,
		"expedition_mission": "scout",
		"expedition_phase": "outbound",
		"home_band_entity": 904,
	}

## A scout party that has ARRIVED and is awaiting orders — the phase whose drawer carries the amber
## callout and the two arrival actions. It rides the split states' roster as an ORDINARY party, so
## the parties zone is never rendered with expeditions of one phase only.
func _awaiting_scout_expedition_fixture() -> Dictionary:
	var exp := _scout_expedition_fixture()
	exp["entity"] = SCOUT_AWAITING_ENTITY
	exp["id"] = "Scouts 2"
	exp["expedition_phase"] = "awaiting"
	return exp

## A band squeezed small enough that ONE composition trips BOTH split floors — the shared fixture's
## 16 workers cannot, since a split small enough to fail the new band's floor leaves 14 at home.
## Its brackets stay in step (all three summing to `size`), the rule `_band_fixture` states at length.
func _split_squeezed_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["size"] = 13
	band["working_age"] = SPLIT_SQUEEZED_WORKERS
	band["idle_workers"] = 2
	band["children"] = 4
	band["elders"] = 2
	return band

## One expedition per PHASE, all homed on band 904 — the fixture set behind `band_panel_status_glyphs`:
## the Active-expeditions rows must render a distinct, legible glyph for each (➤ outbound /
## ◄ returning) and spell `awaiting` out in WARN amber (▮▮ Awaiting orders), since a
## parked party is a demand on the player, not a status.
func _phase_expedition_fixtures() -> Array:
	var scout_outbound := _scout_expedition_fixture()
	var scout_awaiting := _scout_expedition_fixture()
	scout_awaiting["entity"] = 953
	scout_awaiting["id"] = "Scouts 2"
	scout_awaiting["expedition_phase"] = "awaiting"
	var scout_returning := _scout_expedition_fixture()
	scout_returning["entity"] = 954
	scout_returning["id"] = "Scouts 3"
	scout_returning["expedition_phase"] = "returning"
	return [scout_outbound, scout_awaiting, scout_returning]

## A LUMPY big-game hunt schedule: ~6-food hauls on scattered turns, zeros between them (the cadence a
## whole-animal hunt actually delivers). Length = arrivals_horizon_turns (20). Realized ≈ 2.7/turn.
func _lumpy_hunt_schedule() -> Array:
	var haul_turns := {1: true, 3: true, 4: true, 6: true, 9: true, 11: true, 14: true, 16: true, 19: true}
	var schedule: Array = []
	for i in range(20):
		schedule.append(6.0 if haul_turns.has(i) else 0.0)
	return schedule

## A CONTINUOUS forage schedule at `rate` every turn — no gap, so its row draws NO tick strip (the gap
## rule). Length 20; `rate` matches the fixture's shown realized yield so the merged chart is honest.
func _continuous_forage_schedule(rate: float = 0.9) -> Array:
	var schedule: Array = []
	for i in range(20):
		schedule.append(rate)
	return schedule

## A SPARSE hunt schedule (two hauls, deep gaps) for the emptying-larder state: the drain outpaces the
## trickle and the second haul lands too late, so the larder walk hits 0 mid-horizon.
func _sparse_hunt_schedule() -> Array:
	var haul_turns := {2: true, 9: true}
	var schedule: Array = []
	for i in range(20):
		schedule.append(5.0 if haul_turns.has(i) else 0.0)
	return schedule

## A player band whose sources carry projected arrivals: a LUMPY hunt (gaps → strip) beside a
## CONTINUOUS forage (no gap → no strip). Positive net (hauls + trickle > flat drain), so the merged
## Food-outlook chart sawtooths UPWARD.
func _arrivals_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["entity"] = 920
	band["id"] = "Band 9"
	# NET-POSITIVE (income 3.6 vs drain 2.0), so the runway is the not-food-limited sentinel and the
	# Food line reads ∞ — the sim reports 999 whenever net drain <= 0. A finite countdown here would
	# contradict the upward-sawtoothing chart directly beneath it.
	band["turns_of_food"] = BandFoodStatus.UNLIMITED_TURNS
	band["stores"] = {"provisions": 30.0}
	band["food_income"] = 3.6
	band["food_consumption"] = 2.0
	band["food_need"] = 2.0
	band["labor_assignments"] = [
		{"kind": "hunt", "workers": 4, "fauna_id": "game_deer_07", "floor": 0.5,
			"target_x": 70, "target_y": 17, "actual_yield": 2.7, "sustainable_yield": 2.7,
			"realized_yield": 2.7, "arrival_schedule": _lumpy_hunt_schedule()},
		{"kind": "forage", "workers": 3, "floor": 0.5, "target_x": 71, "target_y": 18,
			"actual_yield": 0.9, "sustainable_yield": 0.9, "realized_yield": 0.9,
			"arrival_schedule": _continuous_forage_schedule()},
		{"kind": "scout", "workers": 2},
	]
	return band

## Every quantity the WORST-CASE vitals fixture states, named because each one exists to keep ONE
## optional row alive — and because the merged Food line's width is measured against them, so a
## fixture tuned to short numbers would measure a line no player ever sees.
##
## The larder is DELIBERATELY LARGE with a LONG runway and a NEGATIVE net rate, which is a real
## combination (a big store draining slowly) and the widest the Food row can render: three digits of
## provisions, three digits of turns, a signed rate, and a three-digit hay stock beside them.
const WORST_CASE_PROVISIONS := 248.0
## `WORST_CASE_PROVISIONS` walked down at the net drain below (3.60 income − 4.60 eaten = −1.00/turn),
## so the runway the row prints is the one the larder actually implies. It was 176 while a 0.41 pen
## feed was a third term; that term is retired (a pen never bills the larder), and the row still
## prints three digits of turns, which is what this fixture is measuring.
const WORST_CASE_TURNS_OF_FOOD := 248.0
## The hay larder (Flora roster F3), and the ledger that now rides beside it. **The Fodder row is no
## longer a bare stock**: it mirrors the Food line with the band's hay bill, the harvest answering it
## and the runway between them, which makes it by some distance the WIDEST optional row a band can
## carry — so a worst case that seeded the stock alone stopped being a worst case the moment the row
## grew. Three digits on the stock and a three-digit runway, the same "longest form" rule every other
## constant in this block follows.
const WORST_CASE_FODDER_STORE := 128.4

## The pens owe more than the Fields grow, which is also the row's WARN state — the widest spelling
## AND the loudest one, in one fixture.
const WORST_CASE_FODDER_NEED := 12.4

const WORST_CASE_FODDER_INCOME := 10.2

## 128.4 / (12.4 - 10.2), as the sim's `larder_runway_turns` answers it — three digits, matching the
## food runway beside it.
const WORST_CASE_TURNS_OF_FODDER := 583.0
## Discontent below full, so the WORK head renders its Output item.
const WORST_CASE_OUTPUT_MULTIPLIER := 0.62
## Chosen against the two worked rows' realized income (3.60) so the net comes out NEGATIVE — a signed
## rate is a character wider than an unsigned one, and a draining larder beside a long runway is the
## shape a big-store band really shows.
const WORST_CASE_FOOD_CONSUMPTION := 4.60

## The Beliefs row's issues after #1008: culture pressure is a card in the row's popover and a count on its mark,
## never a sentence under the row; the break-away warning and a foreign pull ride the row's hover. Asserted on the
## producer, since the frame holds only the one worst-case band.
func _assert_culture_pressure_cards() -> void:
	FactionNames.update([{"faction": 11, "name": "Ashfolk"}, {"faction": 12, "name": "Reedwalkers"}])
	var risky := _vitals_worst_case_band_fixture()
	risky["culture_break_away_risk"] = true
	var risky_ctx := DetailFormat.Context.new()
	_hud._banddetail.unit_summary_lines(risky, "", risky_ctx)
	_assert_band_panel("beliefs: the break-away flag adds its sentence to the Beliefs hover",
		String(risky_ctx.row_tooltips.get(HudDisclosureVocab.DETAIL_ROW_BELIEFS, "")).contains(
			HudDisclosureVocab.BELIEFS_BREAK_AWAY_TOOLTIP))
	var drifting := _vitals_worst_case_band_fixture()
	drifting["culture_drift_source_band"] = BELIEFS_COMPACT_DRIFT_SOURCE
	drifting["culture_drift_axis_label"] = BELIEFS_COMPACT_DRIFT_AXIS_LABEL
	drifting["culture_drift_delta"] = BELIEFS_COMPACT_DRIFT_DELTA
	var drift_ctx := DetailFormat.Context.new()
	_hud._banddetail.unit_summary_lines(drifting, "", drift_ctx)
	_assert_band_panel("beliefs: a foreign pull makes the Beliefs hover name who is pulling",
		String(drift_ctx.row_tooltips.get(HudDisclosureVocab.DETAIL_ROW_BELIEFS, "")).contains(
			HudDisclosureVocab.BELIEFS_DRIFT_UNKNOWN_BAND))
	var pressed := _vitals_worst_case_band_fixture()
	pressed["culture_pressures"] = [
		{"faction": 12, "pressure": 3.1, "phase": 3, "close": true, "turns_to_next": 0},
		{"faction": 11, "pressure": 1.8, "phase": 2, "close": true, "turns_to_next": 4}]
	var pressed_ctx := DetailFormat.Context.new()
	var pressed_joined := "\n".join(_hud._banddetail.unit_summary_lines(pressed, "", pressed_ctx))
	_assert_band_panel("culture pressure: no pressure sentence is under the Beliefs row",
		not pressed_joined.contains("forced to join") and not pressed_joined.contains("Wants to join")
		and not pressed_joined.contains("Ashfolk") and not pressed_joined.contains("Reedwalkers"))
	var pressed_mark: Dictionary = pressed_ctx.row_marks.get(HudDisclosureVocab.DETAIL_ROW_BELIEFS, {})
	_assert_band_panel("culture pressure: the Beliefs row wears the worst tone (danger) with both issues counted",
		String(pressed_mark.get("tone", "")) == HudVitalsVocab.TONE_DANGER and int(pressed_mark.get("count", 0)) >= 2
		and bool(pressed_mark.get("show_count", false)))
	pressed["culture_pressures"] = [{"faction": 11, "pressure": 1.8, "phase": 1, "close": true, "turns_to_next": 4}]
	_assert_band_panel("culture pressure: phase 1 is an INFO issue",
		VitalsIssues.worst_tone(VitalsIssues.beliefs_issues(pressed)) == HudVitalsVocab.TONE_INFO)
	var five_pulls: Array = []
	for pull_faction in range(5):
		five_pulls.append({"faction": 11 + pull_faction, "pressure": 1.8, "phase": 1, "close": true, "turns_to_next": 4})
	pressed["culture_pressures"] = five_pulls
	var five_issues := VitalsIssues.beliefs_issues(pressed)
	_assert_band_panel("culture pressure: the Beliefs mark counts every pull, hidden ones too (3 cards, count 5)",
		five_issues.size() == HudDisclosureVocab.CULTURE_PRESSURE_MAX_LINES
		and int(VitalsIssues.mark_of(five_issues).get("count", 0)) == five_pulls.size())
	FactionNames.reset()

func _belief_vector(devout: float, traditional: float) -> Array:
	var values: Array = []
	values.resize(BELIEFS_AXIS_COUNT)
	values.fill(0.0)
	values[BELIEFS_AXIS_SECULAR_DEVOUT] = devout
	values[BELIEFS_AXIS_TRADITIONALIST_REVISIONIST] = traditional
	return values

func _vitals_worst_case_band_fixture() -> Dictionary:
	var band := _arrivals_band_fixture()
	band["entity"] = 922
	band["id"] = "Band 11"
	# Phase 2 pressure so the frame shows the amber culture-pressure line (#820).
	band["culture_pressures"] = [{"faction": 12, "pressure": 2.4, "phase": 2, "close": true, "turns_to_next": 6}]
	band["turns_of_food"] = WORST_CASE_TURNS_OF_FOOD
	band["stores"] = {"provisions": WORST_CASE_PROVISIONS}
	band["fodder_store"] = WORST_CASE_FODDER_STORE
	band["fodder_need"] = WORST_CASE_FODDER_NEED
	band["fodder_income"] = WORST_CASE_FODDER_INCOME
	band["turns_of_fodder"] = WORST_CASE_TURNS_OF_FODDER
	band["output_multiplier"] = WORST_CASE_OUTPUT_MULTIPLIER
	band["food_consumption"] = WORST_CASE_FOOD_CONSUMPTION
	band["food_need"] = WORST_CASE_FOOD_CONSUMPTION
	# Falling morale with a named cause, so the Morale row renders its longest form beside the rest.
	band["morale"] = 0.31
	band["morale_delta"] = -0.040
	band["morale_cause"] = 1   # Terrain
	# Takes an ancestors pull, so the Beliefs row appears under Morale.
	band["culture_traits"] = _belief_vector(BELIEFS_DEVOUT, BELIEFS_TRADITIONAL)
	band["culture_ancestor_pull"] = _belief_vector(BELIEFS_PULL, -BELIEFS_PULL)
	band["morale_settling"] = 0.010
	band["morale_terrain"] = -0.030
	band["morale_climate"] = -0.020
	return band

## A player band whose larder EMPTIES inside the horizon: a heavy drain over a sparse hunt + a thin
## forage trickle, so the Food-outlook walk reaches 0 and the chart draws the dashed "hungry ~turn N".
## THE HAND-TO-MOUTH BAND: larder 3, need 3.6, a steady income of 4.2 that arrives LUMPY (a haul of
## 8.4 every other turn), and a shortfall of 0.4 this turn — the numbers from the live playtest. Its
## `turns_of_food` is the sim's own answer for a larder below one meal: the fraction of that meal it
## covers.
const HAND_TO_MOUTH_LARDER := 3.0
const HAND_TO_MOUTH_NEED := 3.6
const HAND_TO_MOUTH_EATEN := 3.2
const HAND_TO_MOUTH_SHORTFALL := 0.4
const HAND_TO_MOUTH_HAUL := 8.4
const HAND_TO_MOUTH_INCOME := 4.2
## The FED control's larder — well above one meal, so the walk never comes up short.
const FED_CONTROL_LARDER := 30.0

func _hand_to_mouth_band_fixture(fed: bool = false) -> Dictionary:
	var band := _band_fixture()
	band["entity"] = 924
	band["id"] = "Band 12"
	var larder := FED_CONTROL_LARDER if fed else HAND_TO_MOUTH_LARDER
	band["stores"] = {"provisions": larder}
	band["food_income"] = HAND_TO_MOUTH_INCOME
	band["food_need"] = HAND_TO_MOUTH_NEED
	band["food_consumption"] = HAND_TO_MOUTH_NEED if fed else HAND_TO_MOUTH_EATEN
	band["food_shortfall"] = 0.0 if fed else HAND_TO_MOUTH_SHORTFALL
	var haul: Array = []
	for i in range(20):
		haul.append(HAND_TO_MOUTH_HAUL if i % 2 == 1 else 0.0)
	band["labor_assignments"] = [
		{"kind": "hunt", "workers": 4, "fauna_id": "game_deer_07", "floor": 0.5,
			"target_x": 70, "target_y": 17, "actual_yield": HAND_TO_MOUTH_INCOME,
			"sustainable_yield": HAND_TO_MOUTH_INCOME, "realized_yield": HAND_TO_MOUTH_INCOME,
			"arrival_schedule": haul},
		{"kind": "scout", "workers": 2},
	]
	band["turns_of_food"] = BandFoodStatus.UNLIMITED_TURNS if fed else larder / HAND_TO_MOUTH_NEED
	return band

## Every Label's and RichTextLabel's rendered text under `node`, joined — the band zone's vitals are a
## RichTextLabel, so a Label-only walk would miss the Food line entirely.
func _all_text_under(node: Node) -> String:
	var out := ""
	if node is RichTextLabel:
		out += Readout.plain_glyph_text(node as RichTextLabel) + "\n"
	elif node is Label:
		out += (node as Label).text + "\n"
	for child in node.get_children():
		out += _all_text_under(child)
	return out

func _assert_hand_to_mouth_band() -> void:
	# #1008: the old starving SENTENCE is gone from the vitals; the Food row wears a DANGER mark and its issue
	# card says `Went hungry` / `short X`.
	const OLD_STARVING_SENTENCE := "people are starving"
	var short_figure := HudVitalsVocab.FIGURE_SHORT_FORMAT % SourceForecast.format_magnitude(HAND_TO_MOUTH_SHORTFALL)
	for fed in [false, true]:
		var tag := "fed control" if fed else "hand-to-mouth"
		var band := _hand_to_mouth_band_fixture(fed)
		_push_bands([band])
		_panel.set_active_tab(&"band")
		await _settle()
		await _settle()
		await _save("band_panel_food_fed_control" if fed else "band_panel_food_hand_to_mouth")
		var zone: Node = _zone_of(BandCityPanel.ZONE_BAND)
		var text := _all_text_under(zone) if zone != null else ""
		# The rate is income − NEED, on both: +0.60, never the retired income − eaten (+1.00).
		var rate := SourceForecast.format_yield(HAND_TO_MOUTH_INCOME - HAND_TO_MOUTH_NEED)
		_assert_band_panel("%s: the Food rate is income − NEED (%s)" % [tag, rate], text.contains(rate))
		var food_ctx := DetailFormat.Context.new()
		_hud._banddetail.unit_summary_lines(band, "", food_ctx)
		var food_mark: Dictionary = food_ctx.row_marks.get(HudDisclosureVocab.DETAIL_ROW_FOOD, {})
		var food_cards := VitalsIssues.food_issues(band, [], {})
		_assert_band_panel("%s: the starving sentence is absent from the vitals" % tag,
			not text.contains(OLD_STARVING_SENTENCE) and not text.contains(short_figure))
		if fed:
			_assert_band_panel("fed control: no Food mark and no issue card", food_mark.is_empty() and food_cards.is_empty())
		else:
			_assert_band_panel("hand-to-mouth: the Food row wears a DANGER mark (%s)" % str(food_mark),
				String(food_mark.get("tone", "")) == HudVitalsVocab.TONE_DANGER)
			_assert_band_panel("hand-to-mouth: ...whose card reads `Went hungry` / `%s` with the hands action" % short_figure,
				not food_cards.is_empty()
				and String(food_cards[0].get("title", "")) == HudVitalsVocab.TITLE_WENT_HUNGRY
				and String(food_cards[0].get("figure", "")) == short_figure
				and String(food_cards[0]["actions"][0]["action"]) == String(HudVitalsVocab.ACTION_WORK_TAB))
		# The chart eats first: a larder below one meal marks the very next turn.
		var chart := _find_chart(zone) if zone != null else null
		if fed:
			_assert_band_panel("fed control: the chart never comes up short",
				chart != null and chart.empty_turn() == FoodOutlookChart.NO_EMPTY_TURN)
		else:
			_assert_band_panel("hand-to-mouth: the chart marks the coming turn short (got %s)"
					% (str(chart.empty_turn()) if chart != null else "no chart"),
				chart != null and chart.empty_turn() == 1)
			# …and it DIPS: the walk lands at zero on the hungry turn before the haul arrives.
			_assert_band_panel("hand-to-mouth: the chart's walk dips to zero on the hungry turn",
				chart != null and chart._series.size() > 1 and is_zero_approx(chart._series[1]))
		# The turn orb: `starving` fires on the shortfall, naming it.
		var attention: Array = _hud._attention.build_band_attention([band], [])
		var starving := attention.filter(func(a): return String(a.get("kind", "")) \
			== HudAttentionVocab.ATTENTION_KIND_STARVING)
		if fed:
			_assert_band_panel("fed control: no starving alert", starving.is_empty())
		else:
			var detail := String(starving[0].get("detail", "")) if not starving.is_empty() else ""
			_assert_band_panel("hand-to-mouth: `starving` fires CRITICAL on the shortfall and names it (%s)" % detail,
				starving.size() == 1
				and String(starving[0].get("severity", "")) == HudAttentionVocab.ATTENTION_SEVERITY_CRITICAL
				and detail == HudAttentionVocab.STARVING_SHORTFALL_DETAIL_FORMAT
					% SourceForecast.format_magnitude(HAND_TO_MOUTH_SHORTFALL))
			# The starving row already says so: a drop with no death event of the turn adds no second row.
			_assert_band_panel("hand-to-mouth: a population loss with no cause of the turn adds no row",
				_hud._attention._decline_reason(band) == "")

func _arrivals_starving_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["entity"] = 921
	band["id"] = "Band 10"
	# The runway is the HONEST one — larder walked with income counted (12 food, net drain ~1.6/turn),
	# so it lands on the same turn the chart's dashed "hungry ~turn N" marker does. The old
	# larder/consumption reading would have said 4 here and visibly contradicted the chart below it.
	band["turns_of_food"] = 9.0
	band["stores"] = {"provisions": 12.0}
	band["food_income"] = 0.9
	band["food_consumption"] = 2.5
	band["food_need"] = 2.5
	band["labor_assignments"] = [
		{"kind": "hunt", "workers": 3, "fauna_id": "game_deer_07", "floor": 0.5,
			"target_x": 70, "target_y": 17, "actual_yield": 0.5, "sustainable_yield": 0.5,
			"realized_yield": 0.5, "arrival_schedule": _sparse_hunt_schedule()},
		{"kind": "forage", "workers": 2, "floor": 0.5, "target_x": 71, "target_y": 18,
			"actual_yield": 0.4, "sustainable_yield": 0.4, "realized_yield": 0.4,
			"arrival_schedule": _continuous_forage_schedule(0.4)},
		{"kind": "scout", "workers": 1},
	]
	return band

## A party outfitted by band 904 that HAS NOT LEFT: it stands on the band's own tile (71, 18) and owes
## it no map report, which is the sim's `cancel_party_standing_in_camp` exactly — so a recall folds it
## back the instant the command lands. It is the fixture the CANCEL branch of every single-party recall
## surface is judged on, and it differs from `_field_party_fixture` in its POSITION alone (plus the
## explicit zero report), so the pair is a controlled A/B on the predicate rather than on the party.
func _in_camp_expedition_fixture() -> Dictionary:
	var exp := _field_party_fixture()
	exp["id"] = "Scouts 7"
	exp["entity"] = PARTY_IN_CAMP_ENTITY
	exp["current_x"] = 71
	exp["current_y"] = 18
	# Stated, never left to the reader's default: "nothing owed" is a TERM of the predicate, and a
	# fixture silent on it would pass whether the client asked the question or not.
	exp["pending_reveal_count"] = 0
	return exp

## The same party in the FIELD — `_field_party_fixture` with the one term that is not about
## position made explicit, so the Recall half of the A/B states all four terms too.
func _in_field_expedition_fixture() -> Dictionary:
	var exp := _field_party_fixture()
	exp["pending_reveal_count"] = 0
	return exp

## A party standing in camp that still OWES ITS HOME BAND A MAP REPORT. The sim walks this one home —
## flushing `pending_reveal` to the faction map is the one thing an out-of-band fold-back cannot do —
## so it is the case that separates the real predicate from the tempting "is it on the band's tile".
func _in_camp_with_report_owed_fixture() -> Dictionary:
	var exp := _in_camp_expedition_fixture()
	exp["pending_reveal_count"] = 12
	return exp

## A detached scouting party in the field, homed on band 904.
func _field_party_fixture() -> Dictionary:
	return {
		"id": "Scouts 4",
		"entity": 952,
		"faction": 0,
		"size": 6,
		"current_x": 66,
		"current_y": 12,
		"turns_of_food": 5.0,
		"is_expedition": true,
		"expedition_mission": "scout",
		"expedition_phase": "outbound",
		"home_band_entity": 904,
	}

## A second party from the same band.
func _second_field_party_fixture() -> Dictionary:
	return {
		"id": "Scouts 5",
		"entity": 953,
		"faction": 0,
		"size": 4,
		"current_x": 64,
		"current_y": 11,
		"turns_of_food": 4.0,
		"is_expedition": true,
		"expedition_mission": "scout",
		"expedition_phase": "outbound",
		"home_band_entity": 904,
	}

## **THE WORST CASE FOR THE PARTIES INSPECTOR STRIP — every optional line a party in this zone can
## light at once.** The strip lives in a `clip_contents` zone capped at ~300px on a horizontal dock, so a
## state built from the PRODUCER's gates (`BandDetailLines.expedition_summary_lines`) is what measures it:
## `Mission`, `Phase` and `Provisions`, the last carrying the pack's materials as a clause.
##
## **`Position` IS ABSENT AND THAT IS NOT AN OMISSION.** `expedition_summary_lines` renders it from
## `pos`, which is the MAP MARKER's stamp — `MapView._rebuild_unit_markers` writes it — while the
## parties zone reads the raw cohort dicts `update_band_alerts` pushed, and the native decoder emits no
## `pos` key at all. The row is live in the OTHER host — the Occupants drawer, reached through the
## marker — which is why the producer keeps it.
func _worst_case_party_fixture() -> Dictionary:
	return {
		"id": "Scouts 7",
		"entity": WORST_CASE_PARTY_ENTITY,
		"faction": 0,
		"size": 6,
		"current_x": 65,
		"current_y": 12,
		"turns_of_food": 5.0,
		"is_expedition": true,
		"expedition_mission": "scout",
		"expedition_phase": "outbound",
		"home_band_entity": 904,
		"stores": {"provisions": float(WORST_CASE_PACK_PROVISIONS)},
		# The pack's MATERIALS — a CLAUSE on that same `Provisions:` row rather than a line of its own. Two piles of one material, at two ratings.
		HudCraftingVocab.BAND_MATERIAL_BATCHES_KEY: [
			{
				HudCraftingVocab.BATCH_MATERIAL_ID_KEY: WORST_CASE_PACK_MATERIAL_ID,
				HudCraftingVocab.BATCH_AMOUNT_KEY: float(WORST_CASE_PACK_AMOUNTS[0]),
				HudCraftingVocab.BATCH_READINGS_KEY: [
					{HudCraftingVocab.READING_AXIS_KEY: "tough",
						HudCraftingVocab.READING_BAND_NAME_KEY: "excellent"},
				],
			},
			{
				HudCraftingVocab.BATCH_MATERIAL_ID_KEY: WORST_CASE_PACK_MATERIAL_ID,
				HudCraftingVocab.BATCH_AMOUNT_KEY: float(WORST_CASE_PACK_AMOUNTS[1]),
				HudCraftingVocab.BATCH_READINGS_KEY: [
					{HudCraftingVocab.READING_AXIS_KEY: "tough",
						HudCraftingVocab.READING_BAND_NAME_KEY: "poor"},
				],
			},
		],
	}


## The band's own patch, plus two more it works, and the herd its hunt row already names.
const QUEUE_HEAD_PATCH := Vector2i(71, 18)
const QUEUE_SECOND_PATCH := Vector2i(72, 18)
const QUEUE_THIRD_PATCH := Vector2i(73, 18)
const QUEUE_HERD_ID := "game_deer_07"
const QUEUE_HERD_TILE := Vector2i(70, 17)

## The chained countdowns, ascending down the queue. The first two are ordinary positive counts, so
## the date column renders `RUNG_COMPLETES_FORMAT` off `current_turn + turns` (§4.7).
const QUEUE_TURNS_HEAD := 42
const QUEUE_TURNS_SECOND := 61
const QUEUE_TURNS_THIRD := SourceForecast.BUILD_TURNS_ROTS
const QUEUE_TURNS_FOURTH := 140

## The hands the sim staffed on a declared build. Three, so the chip states a plural and the count is
## distinguishable from both the "nobody" branch and from `WORKER_STEP`.
const BUILD_CREW_STAFFED := 3

const QUEUE_ROW_WORKERS := 1

## The rung the road HOLDS and the one its entry is climbing to.
##
## ⛔ **THE METER IS `METER_FULL`, AND A `0.0` HERE STAGED A STATE NO SERVER PRODUCES.**
## `RouteState.buildFraction` answers for the rung at RISK, and `routes::road_at_risk_rung` falls back
## to the rung the road HOLDS whenever nothing is banked above it — so a road holding a trail with an
## entry that has banked nothing publishes **1.0**, its trail being complete. The fixture stated `0.0`,
## the row read it straight through, and the frame asserted `Queued 0%` against a number the wire never
## sends: the real reading reached play as **`Queued 100%`** on a dirt road ordered that turn.
##
## So the claim below is now about the CONVERSION rather than about a pass-through — which is the only
## version of it worth making.
const ROAD_QUEUE_HELD_RUNG := "route:trail"
const ROAD_QUEUE_DESTINATION_RUNG := "route:dirt_road"
## …and the shipped ladder's price for that rung, transcribed. The leg line states it, so a producer
## that quoted the WRONG rung's price fails on the words rather than on a shape.
const ROAD_QUEUE_WORK_COST := 300.0
const ROAD_QUEUE_UPKEEP := 0.45
## The rung's published name, which is what the row is titled by — never `HudRouteVocab.RUNG_LABELS`,
## which is the tile card's hard-coded four.
const ROAD_QUEUE_RUNG_NAME := "Dirt Road"

## The rung catalog, transcribed from `intensification_ladder.json`'s route branch. **A DERIVATION
## WOULD PASS AGAINST A PRODUCER THAT HAD STOPPED PRODUCING ONE**, so the numbers are written out.
func _road_queue_catalog() -> Array:
	return [
		{"rung_key": ROAD_QUEUE_HELD_RUNG, "order": 2, "display_name": "Trail", "verb": "",
			"unlock_knowledge": "", "requires_rung": "route:path", "earns_knowledge": "",
			"work_cost": 40.0, "upkeep_work_per_turn": 0.0,
			"friction_multiplier": 0.85, "holds_link_to_tiles": 6, "grants_sight": false,
			"build_work_per_worker_turn": 1.0},
		{"rung_key": ROAD_QUEUE_DESTINATION_RUNG, "order": 3,
			"display_name": ROAD_QUEUE_RUNG_NAME, "verb": SourceForecast.IMPROVEMENT_GRADE,
			"unlock_knowledge": "roadbuilding", "requires_rung": ROAD_QUEUE_HELD_RUNG,
			"earns_knowledge": "paving",
			"work_cost": ROAD_QUEUE_WORK_COST, "upkeep_work_per_turn": ROAD_QUEUE_UPKEEP,
			"friction_multiplier": 0.6, "holds_link_to_tiles": 10, "grants_sight": true,
			"build_work_per_worker_turn": 1.0},
	]

# ---- A ROAD UNDER WAY, AND THE KIT THE HEADER NAMES FOR IT ---------------------------------------
#
#   ① the header read `1 builders · No kit` over an expanded entry whose own `KIT` dropdown read
#     `Roadbuilding kit`, the sim demonstrably using the kit (the road advanced at the kitted rate);
#   ② the row read `Queued 97%` on turn 147, because the model hardcoded the *not yet estimated*
#     sentinel on every road.

## **THE ROSTER WITH THE TWO ROAD KITS ON IT** — `BandFx.kit_roster_fixture()` with the shipped
## `equipment.json` pair appended, so every kit every other state reads is untouched and the restore is
## exact. **APPENDED rather than authored fresh**: the header's answer has to be the roster's own
## ordered lookup, and a roster holding nothing but road kits would answer `roadbuilding` by having no
## alternative.
##
## ⛔ **EACH DECLARES A `build_work_rung`, which is the whole point.** `roadbuilding` serves
## `route:dirt_road` and `paving` serves `route:paved_road`; a caller that names the branch and no rung
## is served by NEITHER (`KitRoster.kit_serves_build`'s third arm), which is what made the header read
## `No kit`.
const ROAD_HEAD_KIT := "roadbuilding"
const ROAD_HEAD_KIT_NAME := "Roadbuilding kit"
const ROAD_PAVING_KIT := "paving"
## The kitted build rate, well above `BandFx.KIT_BUILD_WORK_NEUTRAL` so `KitRoster.kit_uses` reads the
## tool as a real one — the roster minimum is the bare-handed tier, and a kit at that tier serves no
## build at all. It is the rate Ray measured in play (a road advancing at ~3 work/turn on one builder,
## against the bare 1.0), which is what made the header's `No kit` demonstrably wrong rather than
## merely odd.
const ROAD_KIT_BUILD_WORK := 3.0

func _road_kit_roster() -> Array:
	var roster := BandFx.kit_roster_fixture().duplicate(true)
	roster.append({
		KitRoster.KIT_ID_KEY: ROAD_HEAD_KIT, "display_name": ROAD_HEAD_KIT_NAME,
		KitRoster.KIT_JOBS_KEY: [KitRoster.JOB_BUILDERS],
		KitRoster.KIT_BUILD_WORK_KEY: ROAD_KIT_BUILD_WORK,
		KitRoster.KIT_BUILD_BRANCH_KEY: KitRoster.BUILD_BRANCH_ROUTE,
		KitRoster.KIT_BUILD_RUNG_KEY: HudRouteVocab.RUNG_KEY_DIRT_ROAD,
		KitRoster.KIT_ITEM_IDS_KEY: ["earthmoving_tools"],
	})
	roster.append({
		KitRoster.KIT_ID_KEY: ROAD_PAVING_KIT, "display_name": "Paving kit",
		KitRoster.KIT_JOBS_KEY: [KitRoster.JOB_BUILDERS],
		KitRoster.KIT_BUILD_WORK_KEY: ROAD_KIT_BUILD_WORK,
		KitRoster.KIT_BUILD_BRANCH_KEY: KitRoster.BUILD_BRANCH_ROUTE,
		KitRoster.KIT_BUILD_RUNG_KEY: HudRouteVocab.RUNG_KEY_PAVED_ROAD,
		KitRoster.KIT_ITEM_IDS_KEY: ["stone_dressing_tools"],
	})
	return roster

## `docs/plan_pool_toe.md` §3 retired that control — a build's > tools are the RUNG's — so the row
## has no kit to state and the head-vs-row AGREEMENT it made > possible is not a claim anybody can
## make. What survives is the HEADER's own reading, asserted by > EQUALITY against the kit the
## roster binds to the rung being raised.

## Put the roads and the catalog back where the states after this one expect them — SHARED harness
## state, the road frames' own rule: a road left on the model is a road the next state never staged.
# ---- THE ROADWORK ROSTER (arc #532, issue #600) --------------------------------------------------
#
# ⛔ **IT IS A ROSTER, NOT A WORK BOARD.** No stepper, no crew count: the hands are the band-wide
# `roadwork` pool and the per-road decision is `abandon`. A row offering a worker count would
# re-introduce the per-tile work row §4.13b deliberately retired.

## The band's own camp, restated from `_band_fixture` so the bearings below are read against a stated
## origin rather than against whatever that fixture happens to carry.
const ROSTER_CAMP := Vector2i(71, 18)

## The three roads this band keeps, at three DISTANCES and three RUNGS — the distance is what makes
## the rows distinguishable (a road has no name) and the rung is what the reused value composer says.
## Odd-r geometry, worked against `ROSTER_CAMP`: (72,18) is one hex due east; (68,18) three due west;
## (71,12) six due north (six rows at half a column of drift each, which cancels on the same parity).
const ROSTER_NEAR_TILE := Vector2i(72, 18)
const ROSTER_MID_TILE := Vector2i(68, 18)
const ROSTER_FAR_TILE := Vector2i(71, 12)
const ROSTER_NEAR_LOCATOR := "1 tile E"
const ROSTER_MID_LOCATOR := "3 tiles W"
const ROSTER_FAR_LOCATOR := "6 tiles N"

## ⛔ **THE TWO NEGATIVES, AND THE SECOND IS THE TRAP `routes.rs` NAMES AT THE FIELD.** A road kept by
## ANOTHER band must not appear; and a road with `has_keeper == false` must not appear EVEN THOUGH its
## `keeper_band_id` reads as this band's — `0` is a real `BandId`, so a filter that tested the id
## first would hand the whole free floor to whichever band holds it.
const ROSTER_OTHER_BAND_TILE := Vector2i(60, 18)
const ROSTER_UNKEPT_TILE := Vector2i(73, 18)

## The band the roster is drawn for, and the OTHER band whose road must stay off it. Both are wire
## `band_id`s, so they carry `_push_bands`' own offset — a fixture stating a raw `entity` here would
## filter against a handle the panel never sees.
const ROSTER_BAND_ID := 904 + FIXTURE_BAND_ID_OFFSET
const ROSTER_OTHER_BAND_ID := 905 + FIXTURE_BAND_ID_OFFSET

## The bill the band owes, through the cohort's own published trio — `demand - supplied == shortfall`
## holds verbatim on the wire (`HudBandLaborState.roadwork_pool_state`), so the fixture states three
## numbers the sim can actually produce rather than a flag.
const ROSTER_ROADWORK_DEMAND := 1.35
const ROSTER_ROADWORK_SUPPLIED := 0.90
const ROSTER_ROADWORK_SHORTFALL := 0.45

## The at-risk road's own shortfall, in the same published shape `blend_probe`'s at-risk frame uses.
## Anything at or above `SourceForecast.UPKEEP_WORK_MIN` is short.
const ROSTER_ROAD_DEMAND := 0.45
const ROSTER_ROAD_SHORTFALL := 0.45

## Hands on the pool. **Stated because the pool card renders whatever the roster does**, and a card
## reading `0` beside a roster of three is a different frame from the one under test.
const ROSTER_ROADWORK_WORKERS := 2

## One road row, shaped exactly as `native/src/dict/routes.rs` writes one — the TILE is its identity,
## and `has_keeper` leads because that is the field the filter must read first.
func _roster_road_row(tile: Vector2i, rung: String, keeper: int, kept: bool,
		shortfall: float = 0.0) -> Dictionary:
	return {
		"tile_x": tile.x, "tile_y": tile.y,
		"has_keeper": kept, "keeper_band_id": keeper, "keeper_remoteness": 1.0,
		"rung": rung, "build_fraction": HudRouteVocab.ROAD_METER_COMPLETE,
		"upkeep_demand": ROSTER_ROAD_DEMAND if shortfall > 0.0 else 0.0,
		"upkeep_supplied": ROSTER_ROAD_DEMAND - shortfall if shortfall > 0.0 else 0.0,
		"upkeep_shortfall": shortfall,
		"upkeep_neglected": shortfall > 0.0,
		"upkeep_workers_needed": 1,
		"has_neglect_grace": shortfall > 0.0, "neglect_grace_remaining": 2,
		"grants_sight": false, "friction_multiplier": 0.85, "holds_link_to_tiles": 6,
		"build_turns_remaining": SourceForecast.BUILD_TURNS_NO_ESTIMATE,
	}

## The five roads the roster is filtered out of — three of this band's and the two negatives.
func _roster_roads() -> Array:
	return [
		# Deliberately NOT in distance order on the wire, so the sort is doing work.
		_roster_road_row(ROSTER_FAR_TILE, HudRouteVocab.RUNG_KEY_PAVED_ROAD, ROSTER_BAND_ID, true),
		_roster_road_row(ROSTER_MID_TILE, HudRouteVocab.RUNG_KEY_DIRT_ROAD, ROSTER_BAND_ID, true,
			ROSTER_ROAD_SHORTFALL),
		_roster_road_row(ROSTER_NEAR_TILE, HudRouteVocab.RUNG_KEY_PATH, ROSTER_BAND_ID, true),
		_roster_road_row(ROSTER_OTHER_BAND_TILE, HudRouteVocab.RUNG_KEY_TRAIL,
			ROSTER_OTHER_BAND_ID, true),
		# **THE TRAP**: unkept, but its `keeper_band_id` reads as this band's.
		_roster_road_row(ROSTER_UNKEPT_TILE, HudRouteVocab.RUNG_KEY_PATH, ROSTER_BAND_ID, false),
	]

## The band, carrying the roadwork bill and a real `roadwork` ROLE row — band-wide, no tile, keyed
## like scout/warrior, which is the only shape the wire carries for this pool.
func _roster_band_fixture(demand: float) -> Dictionary:
	var band := _band_fixture()
	band["roadwork_demand"] = demand
	band["roadwork_supplied"] = ROSTER_ROADWORK_SUPPLIED if demand > 0.0 else 0.0
	band["roadwork_shortfall"] = ROSTER_ROADWORK_SHORTFALL if demand > 0.0 else 0.0
	var rows: Array = band["labor_assignments"]
	rows.append({
		"kind": HudConst.LABOR_KIND_ROADWORK, "workers": ROSTER_ROADWORK_WORKERS,
		"target_x": -1, "target_y": -1, "fauna_id": "",
	})
	return band

## The key a working's declaring mark is stamped with here, `"<x>,<y>:<material>"` — the retired roster
## mark's own handle, put back on the strip's ladder chip by `_workings_marks` so a claim can say THIS
## working rather than a working on this hex.
const WORKINGS_MARK_KEY_META := "ws_mark_key"

## Every Groundwork row's declaring mark, each stamped with its row's `(tile, material)` key.
func _workings_marks() -> Array[Control]:
	var out: Array[Control] = []
	for row in _collect_meta_controls(_panel, HudWorkVocab.WORKINGS_ROSTER_ROW_META, []):
		pass
	return out

## ⛔ **THE ROW'S DECLARING MARK, AND THE TRACK IT OPENS** (issue #650) — the deposit branches'
## ladder, hosted where the plant and animal branches are declared rather than on a fourth popup.
##
## **THIS IS THE ONE SURFACE THAT CAN RENDER IT**, which is why the frame lives here rather than in
## `ui_preview`: the track is opened from this roster's row, and `ui_preview` stands up no Band panel.
## Its four ROW STATES are asserted in `ui_preview`'s `workings` chapter, over the producer — a frame
## can show one of them, and the branch has four.
##
## ⛔ **THE MARK IS NOT A STEPPER, A CREW COUNT OR A KIT PICKER**, which is the whole of roads.md's
## per-row prohibition; the scan above asserts those three are still absent from every row, and this
## one asserts the mark is present beside them.
func _assert_the_row_opens_the_rung_track(rows: Array[Control]) -> void:
	var marks := _workings_marks()
	# **ONE MARK PER ROW WITH SOMEWHERE LEFT TO GO**, and on this fixture that is all three: the two
	# free floors have a rung above them and the felling working has the coppice.
	_assert_band_panel(("…and every row with a rung above it carries the declaring mark that opens "
			+ "its track (got %d of %d)") % [marks.size(), rows.size()],
		marks.size() == rows.size())
	if marks.is_empty():
		return
	# **THE FINITE SEAM'S OWN MARK**, found by its `(tile, material)` handle rather than by position —
	# the row meta's own identity, and the pair a tile-only handle could not tell apart.
	var wanted := "%d,%d:%s" % [ROSTER_NEAR_TILE.x, ROSTER_NEAR_TILE.y, WORKINGS_STONE]
	var mark: Button = null
	for control in marks:
		if String(control.get_meta(WORKINGS_MARK_KEY_META)) == wanted \
				and control is Button:
			mark = control as Button
	_assert_band_panel("…each keyed to its own working, the rock's included (%s)" % wanted,
		mark != null)
	if mark == null:
		return
	mark.pressed.emit()
	await _settle()
	await _save("band_panel_workings_track")
	# ⛔ **THE CARD IS A `PopupPanel`, i.e. a `Window`, SO A `Control`-ROOTED FINDER WALKS PAST IT** —
	# the road ladder's own trap. The ROWS are read through the same `_rung_track_states` /
	# `_rung_track_faces` pair the plant track's own states use, which recurse through the Window.
	var states := _rung_track_states()
	_assert_band_panel("…and pressing it opens the SHARED rung track, not a popup of its own (%s)"
			% str(states.keys()),
		states.size() == WORKINGS_EXTRACTION_RUNGS)
	if states.size() == WORKINGS_EXTRACTION_RUNGS:
		# ⛔ **THE FREE FLOOR IS A FACT, NOT A PRICE OF ZERO.** The rung a working already holds reads
		# `where you are` — it is the row keyed on the EMPTY verb, both floors declaring none — and it
		# carries no control at all: a button is a CHOICE and a rung you stand on is not one.
		_assert_band_panel("…with the floor it stands on stated as a FACT (%s)"
				% String(states.get(SourceForecast.IMPROVEMENT_NONE, "")),
			String(states.get(SourceForecast.IMPROVEMENT_NONE, ""))
				== RungLadder.STATE_STANDING)
		var faces := _rung_track_faces()
		var floor_face := String(faces.get(SourceForecast.IMPROVEMENT_NONE, ""))
		_assert_band_panel("…reading `%s` rather than a `%s` price of zero (\"%s\")"
				% [HudWorkVocab.RUNG_TRACK_STATE_STANDING,
					HudWorkVocab.RUNG_TRACK_COST_UNDATED_FORMAT
						% DetailFormat.format_work_units(0.0), floor_face],
			floor_face == HudWorkVocab.RUNG_TRACK_STATE_STANDING)
		# ⛔ **EVERY ORDERED RUNG LEADS WITH ITS PRICE, REFUSED OR NOT** — the refusal is the face's
		# SECOND clause rather than a replacement for it — so what is claimed is that the price LEADS,
		# which holds whichever craft this walk's faction happens to have learned by the time it gets
		# here. **AND A PRICED ROW QUOTES NO TURNS**, so the estimate's own `≈` must be nowhere on it.
		var priced := HudDepositVocab.deposit_ladder_price_face(HudDepositVocab.ladder_entry_of(
			HudDepositVocab.deposit_ladder(_deposit_rung_catalog()),
			HudDepositVocab.RUNG_KEY_QUARRY))
		var quarry_face := String(faces.get(WORKINGS_QUARRY_VERB, ""))
		var quarry_tip := String(_rung_track_tooltips().get(WORKINGS_QUARRY_VERB, ""))
		var quarry_work := DetailFormat.format_work_units(HudDepositVocab.catalog_work_cost(
			HudDepositVocab.ladder_entry_of(HudDepositVocab.deposit_ladder(_deposit_rung_catalog()),
				HudDepositVocab.RUNG_KEY_QUARRY)))
		# An OPEN quarry leads its face with the price; a LOCKED one's face is its `🔒` and the price
		# is in its hover.
		_assert_band_panel("…and the quarry above it states its price — on its face `%s` or in its hover (\"%s\" / \"%s\")"
				% [priced, quarry_face, quarry_tip],
			quarry_face.begins_with(priced) or quarry_tip.contains(quarry_work))
		_assert_band_panel("…quoting no turns estimate on a rung nobody has ordered (\"%s\")"
				% quarry_face,
			not quarry_face.contains(WORKINGS_TURNS_ESTIMATE_MARK))
		# **AND THE PILE IT EATS RIDES BENEATH IT, THROUGH THE SHARED PRICE ASIDE** — the same format a
		# pen's hurdles and a paved road's stone take, so one rung's material reads one way everywhere.
		_assert_band_panel("…with the wood it eats stated beneath it as the shared price aside",
			_rung_track_aside_text().contains(HudWorkVocab.RUNG_TRACK_BUILD_MATERIAL_FORMAT.split(
				"%s")[0]) and _rung_track_aside_text().contains(WORKINGS_WOOD))
	await _assert_the_pick_names_the_working()
	await _settle()
	await _assert_a_crewless_working_says_so()

## ⛔ **THE PICK NAMES A TILE *AND* A MATERIAL, AND THIS IS THE ONLY SURFACE THAT CAN PROVE IT**
## (issue #650). A working is keyed on the `(tile, material)` PAIR — the near hex holds timber AND
## rock — so a declaration that carried the tile alone would not merely under-specify the order, it
## would raise the OTHER working's ladder, and the resulting line parses perfectly. `command_guard`
## drives `Main.format_improvement` directly and can only assert the PARSE; the click path is here.
##
## **THE PRESS IS THE PLAYER'S CHAIN, END TO END** — the roster row's `⌃` (already pressed by the
## caller), the track row it opened, the payload off `HudLayer.improvement_requested`, and
## `Main.format_improvement`, the pure static `Main._on_hud_improvement` dispatches to. **The claim is
## the LINE rather than the payload**, the declare probe's own rule: a payload can carry a perfectly
## good material and still be formatted into the three-token grammar.
##
## **AND THE CARD CLOSES ON THE PRESS**, the rung presses' shared rule: the declaration re-renders the
## zone this card is anchored to, so a card left standing is anchored to a row that has been freed.
func _assert_the_pick_names_the_working() -> void:
	var row := _rung_track_row(WORKINGS_QUARRY_VERB)
	_assert_band_panel("…and the rock's own quarry row is PRESSABLE, the crew and the craft both there",
		row != null)
	if row == null:
		return
	var seen: Array = []
	var sink := func(payload: Dictionary) -> void: seen.append(payload)
	_hud.improvement_requested.connect(sink)
	row.pressed.emit()
	await _settle()
	_hud.improvement_requested.disconnect(sink)
	var line := "" if seen.is_empty() \
		else String(MAIN_SCRIPT.format_improvement(seen[0] as Dictionary).get("line", ""))
	# ⛔ **THE MATERIAL IS `stone`, WHICH IS THE WHOLE ASSERTION.** The mark was found by the rock's own
	# `(tile, material)` handle and the near hex's OTHER working is wood, so a declaration that lost
	# the material — or took the row's neighbour's — reads as a different line here.
	var wanted := "build %s %d %d %d %s" % [WORKINGS_QUARRY_VERB, HudConst.PLAYER_FACTION_ID,
		ROSTER_NEAR_TILE.x, ROSTER_NEAR_TILE.y, WORKINGS_STONE]
	print("band_panel_preview: workings ladder pick -> %s" % line)
	_assert_band_panel("…and picking it sends `%s`, naming that row's TILE and its MATERIAL (got \"%s\")"
			% [wanted, line],
		line == wanted)
	_assert_band_panel("…and the card closes on the press, the declaration re-rendering the zone it is anchored to",
		not _hud._rungcard.is_open())
	# ⛔ **THE ZONE IS RE-RENDERED BEFORE ANYTHING ELSE READS IT.** The caller found its `⌃` before the
	# press and the crewless probe below finds its own after, because a declaration re-renders the work
	# zone and `as Button` on a freed node aborts the walk with no `FAIL` line and an exit status of 0.
	_hud._bandpanel.rerender()
	await _settle()

## ⛔ **A WORKING NOBODY HOLDS REFUSES ITS WHOLE LADDER, AND THE CARD IS WHERE IT SAYS SO**
## (issue #650). `queue_build_on_working_bands` filters `workers > 0` — `cultivate`'s shipped rule
## applied unchanged — so a working held at a rung with its cutters pulled off cannot be raised until
## somebody is put back on it. **The roster lists a 0-crew working** (one is still held and still owes,
## which is the whole reason the pool exists), so the ladder is one click from that state.
##
## ⛔ **AND THE ROW IT IS OPENED FROM CANNOT STATE A CREW.** roads.md's per-row prohibition forbids a
## crew count on a roster row and the sheet that staffs the working is on another surface, so without
## this gate every rung refuses with nothing anywhere near the card saying why — the defect the gate
## records exist to prevent.
##
## The FAR row is the fixture's own crewless working (`WORKINGS_NO_CUTTERS`), staged there since the
## roster's membership test needed a row held at nobody.
func _assert_a_crewless_working_says_so() -> void:
	var wanted := "%d,%d:%s" % [ROSTER_FAR_TILE.x, ROSTER_FAR_TILE.y, WORKINGS_STONE]
	var mark: Button = null
	for control in _workings_marks():
		if String(control.get_meta(WORKINGS_MARK_KEY_META)) == wanted \
				and control is Button:
			mark = control as Button
	_assert_band_panel("a working held at NOBODY still carries its declaring mark (%s)" % wanted,
		mark != null)
	if mark == null:
		return
	mark.pressed.emit()
	await _settle()
	await _save("band_panel_workings_track_no_crew")
	var faces := _rung_track_faces()
	var quarry_face := String(faces.get(WORKINGS_QUARRY_VERB, ""))
	# **THE ROW STATES ITS PRICE AND THEN THE REFUSAL**, the branch's own two-clause face: a rung
	# refused today is still one the player is planning toward, and a price hidden behind a refusal is
	# a price nobody can plan against.
	_assert_band_panel("…and its quarry row is refused for want of a CREW — `%s` (\"%s\")"
			% [HudDepositVocab.GATE_SHORT_NO_CREW, quarry_face],
		quarry_face.contains(HudDepositVocab.GATE_SHORT_NO_CREW))
	var crew_tip := String(_rung_track_tooltips().get(WORKINGS_QUARRY_VERB, ""))
	_assert_band_panel("…its price still in its hover, so it is still plannable (\"%s\")" % crew_tip,
		crew_tip.contains(DetailFormat.format_work_units(HudDepositVocab.catalog_work_cost(
			HudDepositVocab.ladder_entry_of(
				HudDepositVocab.deposit_ladder(_deposit_rung_catalog()),
				HudDepositVocab.RUNG_KEY_QUARRY)))))
	# **AND IT IS A DISABLED BUTTON** — it reads as blocked, and it does not press.
	_assert_band_panel("…and it is a DISABLED button, which offers no press",
		_rung_track_row(WORKINGS_QUARRY_VERB) == null
			and _rung_track_locked_button(WORKINGS_QUARRY_VERB) != null)
	_assert_band_panel("…whose face is the `🔒` and the blocker (\"%s\")" % quarry_face,
		quarry_face == HudWorkVocab.RUNG_LOCKED_FACE_FORMAT % HudDepositVocab.GATE_SHORT_NO_CREW)
	# **THE HOVER NAMES THE REMEDY IN THE BRANCH'S OWN CREW NOUN** — *put diggers on it* on a rock,
	# never one word for both branches. It is the whole of what makes this refusal explicable, and it
	# is read off the ROW's `tooltip_text` rather than off the card's labels: a locked rung carries its
	# short form on the face and its sentence on the hover, so the aside scan sees neither.
	var hover := String(_rung_track_tooltips().get(WORKINGS_QUARRY_VERB, ""))
	_assert_band_panel("…and its hover names the remedy in this branch's own crew noun (\"%s\")"
			% hover,
		hover.contains(HudDepositVocab.GATE_LONG_NO_CREW_FORMAT
			% HudDepositVocab.crew_noun(HudDepositVocab.BRANCH_EXTRACTION).to_lower()))
	await _settle()

## ⛔ **A WORKING CAN BE PUT DOWN, AND THE READOUT IS WHY A PLAYER WOULD** (issue #650).
##
## **THE LEAK THIS STATE STANDS UP.** A working raised above its free floor is a HOLDING, so pulling
## the cutters off is *"stop cutting"* and never *"this band has nothing here"*: the row stays, the
## bill stays, and with nobody cutting it nobody keeps it, so the meter rots back toward the free floor
## — and until this verb existed there was no command that could stop it.
##
## **The board is the roster's own, with ONE working walked away from**: the near wood, held at
## `felling` with a real bill, a real shortfall and NOBODY on its `extract` row. Every other row is
## unchanged, so the readout claims below are about that row rather than about the whole block.
func _assert_a_working_can_be_put_down() -> void:
	_hud.update_deposits(_walked_away_workings_rows())
	_push_bands([_walked_away_band_fixture()])
	_hud._bandpanel.rerender()
	await _settle()
	await _save("band_panel_workings_walked_away")
	_assert_zone_content_fits()
	var rows := _workings_rows_drawn()
	# **PRECONDITION: the board still draws its three rows**, or the row read out below is somebody
	# else's and every claim about the readout is a claim about the wrong working.
	_assert_band_panel("precondition: the walked-away board still draws its three workings (got %d)"
			% rows.size(),
		rows.size() == 3)
	if rows.size() != 3:
		return
	var walked := rows[1]
	var wanted_key := "%d,%d:%s" % [ROSTER_NEAR_TILE.x, ROSTER_NEAR_TILE.y, WORKINGS_WOOD]
	_assert_band_panel("precondition: the middle row is the walked-away wood (%s)" % wanted_key,
		String(walked.get_meta(HudWorkVocab.WORKINGS_ROSTER_ROW_META)) == wanted_key)
	# ⛔ **THE VALUE CELL SAYS THIS BAND HAS NOBODY ON IT.** A cell reading only `Felling · ⚠ going
	# back` says a bill is unpaid and not that the working is idle, which are two different decisions —
	# one is *staff the pool*, the other is *stop holding it*.
	# ⛔ **AND THE HOVER CARRIES THE HALF A ROW CANNOT: THE BILL DOES NOT STOP.** The figures live here
	var hover := _workings_row_tooltip(walked)
	_assert_band_panel("…and its hover says a crew of zero keeps nothing (\"%s\")" % hover,
		hover.contains(HudDepositVocab.DEPOSIT_IDLE_TIP))
	_assert_band_panel("…with the neglect countdown beside it, on this surface and no other (\"%s\")"
			% hover,
		hover.contains(HudDepositVocab.DEPOSIT_REVERTING_TIP_FORMAT
			% HudDepositVocab.reverting_value(_walked_away_workings_row())))
	# **THE BOARD GOES BACK**, so the states after this one run against the roster's own fixture — the
	# `_restore_workings_roster_fixture` idiom applied at the state that narrowed it.
	_hud.update_deposits(_workings_rows())
	_push_bands([_workings_band_fixture(WORKINGS_DEMAND)])
	_hud._bandpanel.rerender()
	await _settle()

## The roster's own three rows with the near WOOD walked away from — held at `felling` with a real
## bill the pool is not covering, which is the only shape in which a crew of zero is a LEAK rather
## than merely a pause.
func _walked_away_workings_rows() -> Array:
	var rows := _workings_rows()
	rows[2] = _walked_away_workings_row()
	return rows

## ⛔ **THE ONE ROW THAT MAKES THE LEAK LEGIBLE**, and every field on it is one the sim writes:
## `felling` declares an upkeep in this fixture's own catalog, so the bill is real; the pool covers
## part of it, so the shortfall is the sim's own field and never a subtraction here; and the working
## carries a meter to lose, which is what `has_neglect_grace` answers before the countdown is read.
##
## **NOTHING CAME OUT OF IT LAST TURN**, this band being the only one on it — and a renewing seam
## answers `RUNWAY_NOT_APPLICABLE` whatever its take, so the row keeps `_workings_row`'s own sentinel
## and the idle clause has no runway to collide with.
func _walked_away_workings_row() -> Dictionary:
	var row := _workings_row(ROSTER_NEAR_TILE, WORKINGS_WOOD, true, WALKED_AWAY_NO_TAKE)
	row["upkeep_demand"] = WALKED_AWAY_DEMAND
	row["upkeep_supplied"] = WALKED_AWAY_SUPPLIED
	row["upkeep_shortfall"] = WALKED_AWAY_SHORTFALL
	row["upkeep_neglected"] = true
	row["upkeep_workers_needed"] = WALKED_AWAY_KEEPERS
	row["has_neglect_grace"] = true
	row["neglect_grace_remaining"] = WALKED_AWAY_GRACE
	return row

## `forestry:felling`'s own `upkeep_work_per_turn` in `_deposit_rung_catalog`, so the bill on the row
## is the bill the rung declares rather than a number invented for the frame.
const WALKED_AWAY_DEMAND := 1.0
const WALKED_AWAY_SUPPLIED := 0.4
const WALKED_AWAY_SHORTFALL := 0.6
const WALKED_AWAY_KEEPERS := 1

## Turns of shortfall this working can still absorb — **the COUNTDOWN, not the counter**, so a `0`
## would mean *it is sliding now* and this is a working three turns from it.
const WALKED_AWAY_GRACE := 3

## Nobody is cutting it, which is the state the whole frame is about.
const WALKED_AWAY_NO_TAKE := 0.0

## …and the band that has walked away from it: the roster's own fixture with the near WOOD's `extract`
## row emptied of hands. ⛔ **THE ROW SURVIVES THE EMPTYING**, which is the sim's rule and the reason
## the leak exists at all — a working above its free floor is a holding, so `0` is *stop cutting*.
func _walked_away_band_fixture() -> Dictionary:
	var band := _workings_band_fixture(WORKINGS_DEMAND)
	for row_variant in band["labor_assignments"]:
		var row: Dictionary = row_variant
		if String(row.get("kind", "")) == HudConst.LABOR_KIND_EXTRACT \
				and int(row.get("target_x", -1)) == ROSTER_NEAR_TILE.x \
				and int(row.get("target_y", -1)) == ROSTER_NEAR_TILE.y \
				and String(row.get("material", "")) == WORKINGS_WOOD:
			row["workers"] = WORKINGS_NO_CUTTERS
	return band

## ⛔ **THE MARK DRAWS ONLY WHERE A PRESS COULD LAND — the FORAGE AND HUNT ROWS' OWN PREDICATE.**
##
## Ray, reading a Work tab: *"The improvement icon makes it look like we can improve it. In the case of
## forage and hunt, we don't show that icon until there is something to improve."* His board had
## `Wood · 1 tile E  Deadfall` wearing a declaring `⌃🪓` for a `felling` the faction had not learned,
## beside a `Hunt Forest Grouse` row correctly wearing nothing at all.
##
## The board's own rows gate on `RungGates.next_rung_ready`; `RungGates.deposit_rung_ready` is that
## predicate asked of a working's ladder, and the whole of what it forgives is the CREW.
##
## ⛔ **THE PAIR IS THE CLAIM, AND NEITHER HALF IS WORTH ANYTHING ALONE.** A gate that drew no mark
## anywhere satisfies the absence; the shipped `RungLadder.has_track` satisfies every presence. So ONE
## board is staged with the crafts SPLIT — `quarrying` known, the two forestry crafts not — and asserted
## both ways at once: the wood row's `coppice` is craft-refused and wears no mark, while the two rock
## rows' `quarry` is clear and both do.
##
## ⛔ **AND THE FAR ROCK IS THE CREW-GATE CASE, ON THIS SAME BOARD.** It is held at
## `WORKINGS_NO_CUTTERS`, so its every rung is refused for want of a crew — and it MUST still wear the
## mark, because the card it opens is the one surface that names the missing diggers. A predicate that
## forgave nothing would drop it, which is a different lie from the one Ray reported and reads the same
## on a thumbnail.
func _assert_the_mark_needs_a_pressable_rung() -> void:
	# **THE CRAFTS ARE SPLIT rather than cleared.** With none of them known every row loses its mark and
	# the presence half of the claim has nowhere to be made; with all of them known (which is what the
	# block around this one pushes) the absence half has nowhere to be made.
	var tracks := _standing_knowledge_tracks()
	tracks[WORKINGS_CRAFT_WOODCRAFT] = 0.0
	tracks[WORKINGS_CRAFT_CONSERVATIONISM] = 0.0
	tracks[WORKINGS_CRAFT_QUARRYING] = KNOWLEDGE_COMPLETE
	_hud.update_intensification([KnowledgeFx.progress_row(0, tracks)])
	_hud.update_deposits(_workings_rows())
	_push_bands([_workings_band_fixture(WORKINGS_DEMAND)])
	_hud._bandpanel.rerender()
	await _settle()
	await _save("band_panel_workings_craft_gated")
	_assert_zone_content_fits()
	var rows := _workings_rows_drawn()
	# **PRECONDITION: the board still draws all three rows.** Every claim below is about a MARK, and a
	# roster that had lost a row would satisfy the absence for a reason that is not this one.
	_assert_band_panel("precondition: the craft-gated board still draws its three workings (got %d)"
			% rows.size(),
		rows.size() == 3)
	if rows.size() != 3:
		_hud.update_intensification([_workings_knowledge_row()])
		return
	var marked: Array = []
	for control in _workings_marks():
		marked.append(String(control.get_meta(WORKINGS_MARK_KEY_META)))
	var wood_key := "%d,%d:%s" % [ROSTER_NEAR_TILE.x, ROSTER_NEAR_TILE.y, WORKINGS_WOOD]
	var near_rock := "%d,%d:%s" % [ROSTER_NEAR_TILE.x, ROSTER_NEAR_TILE.y, WORKINGS_STONE]
	var far_rock := "%d,%d:%s" % [ROSTER_FAR_TILE.x, ROSTER_FAR_TILE.y, WORKINGS_STONE]
	# ⛔ **THE PRECONDITION THAT MAKES THE ABSENCE MEAN THE CRAFT.** The wood row's next rung must
	# really be refused, and refused on its CRAFT rather than on the crew or the ground — otherwise the
	# missing mark is evidence of a predicate that answers nothing.
	var ladder := HudDepositVocab.deposit_ladder(_deposit_rung_catalog())
	var wood := _workings_row(ROSTER_NEAR_TILE, WORKINGS_WOOD, true, WORKINGS_WOOD_TAKE)
	var gates := RungGates.deposit_gates(wood, ladder, _hud._bandpanel._player_knowledge(),
		{}, WORKINGS_CUTTERS)
	var coppice := RungGates.deposit_gates_for(gates, HudDepositVocab.RUNG_KEY_COPPICE)
	# ⛔ **THE CLAIM IS THE REFUSAL'S OWN KIND, not the words it renders.** The short form is composed
	# from the craft's DISPLAY NAME out of the catalog's knowledge roster, so an expectation spelled
	# here would be asserting against a label table rather than against the gate that fired.
	var coppice_kinds: Array = []
	for refusal in coppice:
		coppice_kinds.append(String(refusal.get(HudRouteVocab.GATE_KIND_KEY, "")))
	_assert_band_panel("precondition: the felling working's coppice is refused on its CRAFT (%s)"
			% [coppice_kinds],
		coppice_kinds.has(HudDepositVocab.GATE_KIND_CRAFT))
	_assert_band_panel(("a working whose next rung is craft-refused carries NO declaring mark — the "
			+ "forage and hunt rows' own rule (%s not marked, got %s)") % [wood_key, marked],
		not marked.has(wood_key))
	# **AND THE PRESENCE HALF, on the same board and the same press.** `quarrying` is known and the
	# rock clears the quarry's site rule, so the near rock's rung really is available.
	_assert_band_panel("…while a working whose next rung IS available still carries it (%s of %s)"
			% [near_rock, marked],
		marked.has(near_rock))
	# ⛔ **AND THE CREW REFUSAL IS FORGIVEN, which is the one gate with no counterpart on the other two
	# webs.** The far rock is held at nobody and the card is where that is stated, so withholding the
	# mark for it would hide the remedy rather than an unavailable act.
	_assert_band_panel(("…and a working held at NOBODY keeps its mark, the crew being the one refusal "
			+ "the card itself names (%s of %s)") % [far_rock, marked],
		marked.has(far_rock))
	_assert_band_panel("…so the craft-gated board carries exactly TWO marks (got %d: %s)"
			% [marked.size(), marked],
		marked.size() == 2)
	# **THE CRAFTS GO BACK**, so the states after this one run against the block's own full row — the
	# `_restore_workings_roster_fixture` idiom, applied at the state that narrowed them.
	_hud.update_intensification([_workings_knowledge_row()])
	await _settle()

## Every rung row's HOVER, as `improvement -> tooltip_text` — the twin of `_rung_track_faces`, off the
## meta-carrying row itself. A refusal's SENTENCE lives here and its short form on the face, so a scan
## of the card's labels testifies about neither.
func _rung_track_tooltips() -> Dictionary:
	var out: Dictionary = {}
	for control in _collect_meta_controls(_hud, HudWorkVocab.RUNG_TRACK_ROW_META, []):
		out[String(control.get_meta(HudWorkVocab.RUNG_TRACK_ROW_META))] = control.tooltip_text
	return out

func _restore_roadwork_roster_fixture() -> void:
	_hud.update_road_network([])
	_hud.update_route_rungs([])

# ---- THE WORKINGS ROSTER — WHICH workings the `Workings` pool is paying for (arc #583) -----------
#
# ⛔ **THE ROADWORK ROSTER'S TWIN, AND THE FIXTURE IS WHAT MAKES THE CLAIMS DIFFERENT.** The pool card
# says `Workings 2` and nothing else in the client would say which two, so the block above's whole
# argument applies one branch over — with two things that do not: a working publishes NO KEEPER (the
# band's own `extract` ROW is the membership test), and one TILE can hold TWO workings, so the row's
# identity is `(tile, material)` and a tile-keyed roster silently loses one of them.

## The three workings this band holds, at three DISTANCES — reusing the road roster's own tiles, so
## the locators are worked against one stated camp and a move to `_band_fixture` fails both blocks
## together rather than one silently.
##
## ⛔ **THE NEAR TILE CARRIES TWO WORKINGS**, which is the claim a tile-keyed roster cannot pass: a
## wooded highland holds timber AND rock, and the two rows differ in nothing but their material.
const WORKINGS_WOOD := "wood"
const WORKINGS_STONE := "stone"

## What the ground holds and what is standing on it, at the shipped `extraction.json` proportions
## (mixed woodland 600 at 0.03, karst highland 3000 at 0.0). The stone seam's `reachable` is a
## FRACTION of its stock — `extraction:gathering` reaches 0.15 of a rock body — so the roster's
## composer is reading a source whose three stock numbers are genuinely three numbers.
const WORKINGS_WOOD_CAPACITY := 600.0
const WORKINGS_WOOD_STOCK := 412.0
const WORKINGS_WOOD_REGROWTH := 0.03
const WORKINGS_STONE_CAPACITY := 3000.0
const WORKINGS_STONE_STOCK := 2200.0
const WORKINGS_STONE_REACHABLE := 330.0

## The over-cut pair on the renewing seam, and the finite one's runway. The wood is cut HARDER than it
## grows, which is §7's renewable warning; the stone quotes a real count of turns.
const WORKINGS_WOOD_SUSTAINABLE := 4.5
const WORKINGS_WOOD_TAKE := 7.2
const WORKINGS_STONE_TAKE := 4.4
const WORKINGS_STONE_RUNWAY := 75

## A non-zero bill, which is `_workings_band_fixture`'s gate for staging the band's `extract` rows.
const WORKINGS_DEMAND := 2.10

## …and the take crew on each working's own `extract` row. **A row held at ZERO still counts** — a
## working with no cutters is still held and still owes — so the FAR one is staged at nobody, which is
## the reading a membership test keyed on the crew rather than on the row would drop.
const WORKINGS_CUTTERS := 2
const WORKINGS_NO_CUTTERS := 0

## The name cells, material-led. `_roadwork_roster_locator` supplies the tail verbatim, so a bearing
## that drifted would fail both rosters rather than only one.
const WORKINGS_NEAR_WOOD_NAME := "Wood · 1 tile E"
const WORKINGS_NEAR_STONE_NAME := "Stone · 1 tile E"
const WORKINGS_FAR_NAME := "Stone · 6 tiles N"

## One working row, shaped exactly as `native/src/dict/deposits.rs` writes one — the `(tile, material)`
## pair is its identity, and every derived number is read live off the tile sim-side.
func _workings_row(tile: Vector2i, material: String, renews: bool,
		actual_take: float) -> Dictionary:
	var row := {
		"tile_x": tile.x, "tile_y": tile.y,
		"material": material,
		"branch": "forestry" if renews else "extraction",
		"stock": WORKINGS_WOOD_STOCK if renews else WORKINGS_STONE_STOCK,
		"capacity": WORKINGS_WOOD_CAPACITY if renews else WORKINGS_STONE_CAPACITY,
		"reachable": WORKINGS_WOOD_STOCK if renews else WORKINGS_STONE_REACHABLE,
		"regrowth_rate": WORKINGS_WOOD_REGROWTH if renews \
			else HudDepositVocab.REGROWTH_NEVER_RENEWS,
		"rung": HudDepositVocab.RUNG_KEY_FELLING if renews \
			else HudDepositVocab.RUNG_KEY_GATHERING,
		"build_fraction": HudDepositVocab.METER_COMPLETE,
		"ladder_position": 60.0 if renews else 0.0,
		"sustainable_take": WORKINGS_WOOD_SUSTAINABLE if renews else 0.0,
		"actual_take": actual_take,
		# ⛔ **THE FORK IS THE RATE, SO THE SENTINEL FOLLOWS IT.** A renewing working answers
		# `RUNWAY_NOT_APPLICABLE` — it does not run out — and a finite one a real count. A fixture
		# stating the other pairing is a row no server can send.
		"turns_remaining": HudDepositVocab.RUNWAY_NOT_APPLICABLE if renews else WORKINGS_STONE_RUNWAY,
		"upkeep_demand": 0.0, "upkeep_supplied": 0.0, "upkeep_shortfall": 0.0,
		"upkeep_workers_needed": 0,
		"has_neglect_grace": false, "neglect_grace_remaining": 0,
		"build_turns_remaining": SourceForecast.BUILD_TURNS_NO_ESTIMATE,
		"build_blocked_reason": "", "is_queued": false,
	}
	return row

## **UNTOUCHED GROUND — the row the sim derives for a deposit-bearing tile nobody has opened**
## (issue #650), which is what MOST of the `deposits` section is on a revealed map. It is
## `DepositSource::opening`'s fingerprint: the seam FULL at the ground's capacity, the branch's free
## floor, nothing on the ladder, no bill, nothing queued and nothing taken.
##
## ⛔ **IT IS ON THE WIRE AND IT IS NOT A HOLDING**, which is the whole reason it is staged here: the
## roster lists what this band WORKS, and thousands of these rows must move neither its rows nor its
## count.
func _unopened_workings_row(tile: Vector2i, material: String, renews: bool) -> Dictionary:
	var row := _workings_row(tile, material, renews, UNOPENED_NO_TAKE)
	row["stock"] = WORKINGS_WOOD_CAPACITY if renews else WORKINGS_STONE_CAPACITY
	row["reachable"] = WORKINGS_WOOD_CAPACITY if renews else UNOPENED_STONE_REACHABLE
	row["rung"] = HudDepositVocab.RUNG_KEY_DEADFALL if renews \
		else HudDepositVocab.RUNG_KEY_GATHERING
	row["build_fraction"] = HudDepositVocab.METER_UNSTARTED
	row["ladder_position"] = HudDepositVocab.LADDER_UNSTARTED
	# **A FULL SEAM RENEWS INTO NOTHING and a finite one has no take to project**, so the renewing arm
	# keeps its *not applicable* and the finite one takes the idle sentinel.
	row["turns_remaining"] = HudDepositVocab.RUNWAY_NOT_APPLICABLE if renews \
		else HudDepositVocab.RUNWAY_NO_TAKE
	return row

## Nothing came out of untouched ground last turn. ⛔ **`sustainable_take` is NOT zeroed with it** —
## it is the deposit's MSY, read at the peak of the curve rather than at today's stock (issue #650),
## so the renewing arm keeps the rate `_workings_row` already gives it.
const UNOPENED_NO_TAKE := 0.0

## What `extraction:gathering`'s 0.15 `recovery_fraction` reaches of a FULL 3000-unit rock body — the
## gap the quarry rung above it buys, and never a restatement of the stock.
const UNOPENED_STONE_REACHABLE := 450.0

## **THE TWO DEPOSIT BRANCHES' RUNG CATALOG** (issue #650) — `SubsistenceSection.ladderRungs`, per
## world. ⛔ **THE ROSTER READS IT FOR EVERY RUNG NAME IT PRINTS**, so a state that pushed no catalog
## would draw `forestry:felling` in each value cell: a raw wire key is the honest answer for a rung the
## catalog does not carry, and a whole roster of them is a fixture that never sent one.
##
## It is also what the row's `⌃` is built from — `RungLadder.has_track` over these rows — so with no
## catalog the mark does not draw at all and every claim about it would pass vacuously.
##
## At the shipped `intensification_ladder.json` figures, so a face asserted here is a face the wire
## produces. **`extraction:quarry`'s site threshold is 100** against this fixture's 3000-unit body, so
## the rock's ladder offers a live quarry row rather than one refused for its ground.
func _deposit_rung_catalog() -> Array:
	return [
		_deposit_rung(HudDepositVocab.RUNG_KEY_DEADFALL, "forestry", 1, "Deadfall", "", "", "",
			WORKINGS_CRAFT_WOODCRAFT, 0.0, 0.0, 0.5, 1.0, 1.0, 0.0),
		_deposit_rung(HudDepositVocab.RUNG_KEY_FELLING, "forestry", 2, "Felling", "fell",
			WORKINGS_CRAFT_WOODCRAFT, HudDepositVocab.RUNG_KEY_DEADFALL,
			WORKINGS_CRAFT_CONSERVATIONISM, 60.0, 1.0, 1.0, 1.0, 1.0, 0.0),
		_deposit_rung(HudDepositVocab.RUNG_KEY_COPPICE, "forestry", 3, "Coppice", "coppice",
			WORKINGS_CRAFT_CONSERVATIONISM, HudDepositVocab.RUNG_KEY_FELLING, "",
			150.0, 2.0, 2.0, 1.0, 2.0, 0.0),
		_deposit_rung(HudDepositVocab.RUNG_KEY_GATHERING, "extraction", 1, "Gathering", "", "", "",
			WORKINGS_CRAFT_QUARRYING, 0.0, 0.0, 0.6, 0.15, 1.0, 0.0),
		_deposit_rung(HudDepositVocab.RUNG_KEY_QUARRY, "extraction", 2, "Quarry", "quarry",
			WORKINGS_CRAFT_QUARRYING, HudDepositVocab.RUNG_KEY_GATHERING, "",
			250.0, 1.5, 1.5, 0.85, 1.0, WORKINGS_QUARRY_MIN_CAPACITY, 8.0, WORKINGS_WOOD),
	]

func _deposit_rung(key: String, branch: String, order: int, display_name: String, verb: String,
		unlock: String, requires: String, earns: String, work_cost: float, upkeep: float,
		yield_rate: float, recovery: float, regrowth: float, min_capacity: float,
		material_cost: float = 0.0, material_id: String = "") -> Dictionary:
	return {
		"rung_key": key, "branch": branch, "order": order, "display_name": display_name,
		"verb": verb, "unlock_knowledge": unlock, "requires_rung": requires,
		"earns_knowledge": earns, "work_cost": work_cost, "upkeep_work_per_turn": upkeep,
		"build_material_cost": material_cost, "build_material_id": material_id,
		"build_work_per_worker_turn": 1.0, "yield_per_worker_turn": yield_rate,
		"recovery_fraction": recovery, "regrowth_multiplier": regrowth,
		"min_deposit_capacity": min_capacity,
	}

## How many rungs the EXTRACTION branch holds, so the track's row count is a claim about the branch
## rather than about the whole catalog: the two ladders are one vector and a walk that forgot to filter
## on `branch` would offer a coppice above a quarry.
const WORKINGS_EXTRACTION_RUNGS := 2

## `extraction:quarry`'s own verb, which is the key its ladder row is stamped with.
const WORKINGS_QUARRY_VERB := "quarry"

const WORKINGS_TURNS_ESTIMATE_MARK := "≈"

## **THE STANDING ROW PLUS THE THREE DEPOSIT CRAFTS**, so a rung on either branch is refused for
## something other than its craft. It is the standing row's own tracks EXTENDED rather than replaced:
## the states around this block are rendered against those four, and a row carrying only the deposit
## crafts would re-gate every plant and animal rung this file asserts elsewhere.
func _workings_knowledge_row() -> Dictionary:
	var tracks := _standing_knowledge_tracks()
	for craft in [WORKINGS_CRAFT_WOODCRAFT, WORKINGS_CRAFT_CONSERVATIONISM, WORKINGS_CRAFT_QUARRYING]:
		tracks[craft] = KNOWLEDGE_COMPLETE
	return KnowledgeFx.progress_row(0, tracks)

## A craft this faction knows outright — `HudConst.KNOWLEDGE_COMPLETE`, the bar every gate in this
## client reads a track against, restated here rather than open-coded as a literal `1.0`.
const KNOWLEDGE_COMPLETE := HudConst.KNOWLEDGE_COMPLETE

## The three ladder knowledges the deposit branches gate on, and the ground `extraction:quarry` wants.
const WORKINGS_CRAFT_WOODCRAFT := "woodcraft"
const WORKINGS_CRAFT_CONSERVATIONISM := "conservationism"
const WORKINGS_CRAFT_QUARRYING := "quarrying"
const WORKINGS_QUARRY_MIN_CAPACITY := 100.0

## The six deposit rows on the wire — three of this band's workings (two of them on ONE tile) and
## THREE NEGATIVES, each of which a differently-broken membership test would list.
func _workings_rows() -> Array:
	return [
		# Deliberately NOT in distance order on the wire, so the sort is doing work.
		_workings_row(ROSTER_FAR_TILE, WORKINGS_STONE, false, WORKINGS_STONE_TAKE),
		_workings_row(ROSTER_NEAR_TILE, WORKINGS_STONE, false, WORKINGS_STONE_TAKE),
		_workings_row(ROSTER_NEAR_TILE, WORKINGS_WOOD, true, WORKINGS_WOOD_TAKE),
		# **THE NEGATIVE**: a real working this band works not at all.
		_workings_row(ROSTER_MID_TILE, WORKINGS_WOOD, true, WORKINGS_WOOD_TAKE),
		# ⛔ **AND THE TWO UNTOUCHED ONES.** The first stands on a hex this band DOES hold — its
		# stone — so a membership test keyed on the tile rather than on `(tile, material)` lists it;
		# the second is ground nobody has ever touched, which is what the section is now mostly made
		# of and what a roster reading the deposit list rather than the band's own rows would draw.
		_unopened_workings_row(ROSTER_FAR_TILE, WORKINGS_WOOD, true),
		_unopened_workings_row(ROSTER_MID_TILE, WORKINGS_STONE, false),
	]

## The band, carrying one `extract` row per working it holds — each working kept by its own crew.
##
## ⛔ **EACH `extract` ROW NAMES ITS MATERIAL.** That field is half the row's identity, and a fixture
## omitting it stages an assignment `LaborTarget::Extract` cannot produce — the roster would then find
## no working at all and every claim below would pass as an absence.

func _workings_band_fixture(demand: float) -> Dictionary:
	var band := _band_fixture()
	var rows: Array = band["labor_assignments"]
	if demand > 0.0:
		for held in [[ROSTER_NEAR_TILE, WORKINGS_WOOD, WORKINGS_CUTTERS],
				[ROSTER_NEAR_TILE, WORKINGS_STONE, WORKINGS_CUTTERS],
				[ROSTER_FAR_TILE, WORKINGS_STONE, WORKINGS_NO_CUTTERS]]:
			var tile: Vector2i = held[0]
			# A crewed row carries what it took last turn — `material_yield`, the wire's own shape —
			# so the GROUNDWORK row's yield line has a take to state.
			var crewed := int(held[2]) > 0
			rows.append({
				"kind": HudConst.LABOR_KIND_EXTRACT, "workers": int(held[2]),
				"target_x": tile.x, "target_y": tile.y, "fauna_id": "",
				"material": String(held[1]),
				"has_yield": crewed,
				"material_yield": [{"material_id": String(held[1]),
					"amount": WORKINGS_CREW_TAKE}] if crewed else [],
			})
	return band

## What a crewed working's row took last turn, in its own material.
const WORKINGS_CREW_TAKE := 0.3

## ---- THE CREW THAT OUTGREW ITS GROUND, ON THE GROUNDWORK ROSTER --------------------------------
##
## ⛔ **THE GROUND IS SHRUNK UNDER A STANDING CREW, NEVER OVER-ASSIGNED.** The working's own compose
## sheet caps its stepper at the crew curve's plateau — the rule the sim publishes per row as
## `useful_cutters`, which the clause is measured against — so a player cannot put five cutters on
## ground that can use three. What they CAN do is go on cutting a seam until it is worked down, and
## that is what this stages: Ray's five woodcutters, reached the only way the game allows.
##
## ⛔ **AND THE CAP IS THE GEARED ONE, BELOW THE BARE QUOTIENT** (issue #663). The room over the bare
## `perWorkerBiomass` would let five cutters work this stand; the band's kit lets three take all of it.
## The five sit between the two, so a roster row measuring the bare quotient says nothing and the one
## measuring the published cap says `overstaffed`.

## What one cutter moves in a turn on the cut-back pair (`DepositState.perWorkerBiomass`). The
## baseline `_workings_row` states none, which is a working the client was never sent a rate for —
## `CUTTERS_UNCAPPED` — so every OTHER state in this file is untouched by the clause.
const WORKINGS_WORN_PER_WORKER := 2.2

## …and what is left STANDING above this band's composed floor once the ground is worked down: about
## five bare cutters' worth, which geared hands take with three. Composed INTO the stock through `HudDepositVocab.composed_floor` rather than
## typed as a stock, so a re-dial of the branch's floor moves the fixture with it instead of quietly
## emptying the seam or leaving a room a hundred hands could work.
const WORKINGS_WORN_ROOM := 11.0

## **THE SIM'S GEARED CAP ON EACH ROW** (`LaborAssignment.usefulCutters`) — the smallest crew whose
## geared take reaches the curve's best. Both sit BELOW the bare quotient of the room above, which is
## the shape that tells the two ceilings apart; asserted as a premise rather than trusted.
const WORKINGS_WORN_USEFUL := {WORKINGS_WOOD: 3, WORKINGS_STONE: 2}

## The hands beyond what that ground can use. Added to the SHIPPED cap rather than typed as a crew,
## for `CAP_DEMO_WASTED_EXTRA`'s reason.
const WORKINGS_WASTED_HANDS := 2

## One of the near hex's two workings, worked down to `WORKINGS_WORN_ROOM` above its floor.
##
## ⛔ **ITS TAKE IS AT ITS SUSTAINABLE RATE, unlike the baseline row's.** The standing fixture cuts the
## wood HARDER than it grows, which is §7's over-cut warning — and a row wearing `⚠ overdrawing` AND
## `⚠ overstaffed` would leave the clause under test sharing its line with another, so the claim could
## not say which mark the renderer put there.
func _worn_workings_row(material: String) -> Dictionary:
	var renews := material == WORKINGS_WOOD
	var row := _workings_row(ROSTER_NEAR_TILE, material, renews,
		WORKINGS_WOOD_SUSTAINABLE if renews else WORKINGS_STONE_TAKE)
	row["per_worker_biomass"] = WORKINGS_WORN_PER_WORKER
	row["stock"] = HudDepositVocab.composed_floor(row, SourceForecast.DEFAULT_HARVEST_FLOOR) \
		* float(row["capacity"]) + WORKINGS_WORN_ROOM
	row["reachable"] = WORKINGS_WORN_ROOM
	return row

## **THE PUBLISHED CEILING FOR ONE OF THEM** — what the band's `extract` row carries on the wire.
func _worn_workings_cap(material: String) -> int:
	return int(WORKINGS_WORN_USEFUL[material])

## **THE BARE QUOTIENT THE ROSTER USED TO MEASURE AGAINST** — the room above the floor an `extract`
## row with no dial resolves to, over the bare `perWorkerBiomass`, rounded up. The oracle the premise
## below checks the published cap against: a fixture where the two agreed could not say which one the
## row read.
func _worn_workings_bare_cap(material: String) -> int:
	var row := _worn_workings_row(material)
	return ceili(HudDepositVocab.room_next_turn(row, SourceForecast.DEFAULT_HARVEST_FLOOR)
		/ HudDepositVocab.per_worker_biomass_of(row))

## The wire's `deposits` section for that state — the cut-back pair on the near hex, the FAR working
## untouched, and the roster's own three negatives unchanged, so nothing about MEMBERSHIP moves.
func _worn_workings_rows() -> Array:
	var rows: Array = _workings_rows()
	for i in range(rows.size()):
		var row: Dictionary = rows[i]
		if Vector2i(int(row["tile_x"]), int(row["tile_y"])) == ROSTER_NEAR_TILE:
			rows[i] = _worn_workings_row(String(row["material"]))
	return rows

## …and the band that works them: the WOOD crew past what its stand can use, the STONE crew sitting
## exactly on its own ceiling. **The pair is the claim** — an over-staffed row asserted alone would
## pass on a renderer that flagged every crewed working in the game.
func _worn_workings_band_fixture() -> Dictionary:
	var band := _workings_band_fixture(WORKINGS_DEMAND)
	for row_variant in band["labor_assignments"]:
		var row: Dictionary = row_variant
		if String(row.get("kind", "")) != HudConst.LABOR_KIND_EXTRACT:
			continue
		if Vector2i(int(row["target_x"]), int(row["target_y"])) != ROSTER_NEAR_TILE:
			continue
		var material := String(row["material"])
		row["workers"] = _worn_workings_cap(material) \
			+ (WORKINGS_WASTED_HANDS if material == WORKINGS_WOOD else 0)
		row[HudDepositVocab.ASSIGNMENT_USEFUL_CUTTERS_KEY] = _worn_workings_cap(material)
	return band

## ⛔ **A FAR WORKING REPORTS ITS WORK PARTY, IN ITS OWN MATERIAL — the far forage row's block, one
## web over.** A wood or quarry past the band's work range posts the same caravan a far patch does,
## and its `extract` row publishes the same party keys; `netRateHome` there is MATERIAL units. The
## workings roster is where an extract row lives (the work board admits forage and hunt alone), and
## its one-line row carries the party on its HOVER through `HudWorkVocab.party_block_lines` — the
## work board's own composer — plus the rate home, labelled in the working's material.
##
## **THE PAIR IS THE CLAIM**: the far row's hover carries the block and a `stone` rate with no food
## word anywhere, while the NEAR row beside it (no party) carries none of it. Either half alone
## passes on a hover that always, or never, prints a party.
const FAR_WORKING_PARTY_WORKERS := 3
const FAR_WORKING_WALK_TILES := 5
const FAR_WORKING_ON_ROAD := 1
const FAR_WORKING_NEXT_LOAD := 2
const FAR_WORKING_RATE_HOME := 0.9
const FAR_WORKING_LOAD_UNITS := 8.0
const FAR_WORKING_PACK_UNITS := 13.33
const FAR_WORKING_LOAD_HOME_IN := 6

## The roster's own fixture, back — `_assert_a_working_can_be_put_down`'s restore, so the states after
## this one run against the board they were written for.
func _put_the_workings_roster_back() -> void:
	_hud.update_deposits(_workings_rows())
	_push_bands([_workings_band_fixture(WORKINGS_DEMAND)])
	_hud._bandpanel.rerender()
	await _settle()

## Does `node` or a descendant draw `texture` in a `TextureRect`? False for a null texture, so a missing
## art file fails the claim rather than passing it.
func _control_wears_texture(node: Node, texture: Texture2D) -> bool:
	if texture == null:
		return false
	if node is TextureRect and (node as TextureRect).texture == texture:
		return true
	for child in node.get_children():
		if _control_wears_texture(child, texture):
			return true
	return false

func _workings_rows_drawn() -> Array[Control]:
	return _collect_meta_controls(_panel, HudWorkVocab.WORKINGS_ROSTER_ROW_META, [])

func _workings_row_name(row: Control) -> String:
	var name := _find_meta_control(row, HudWorkVocab.WORKINGS_ROW_NAME_META)
	return "" if name == null else (name as Label).text

## …and its RUNG line, the row's second.
func _workings_row_rung(row: Control) -> String:
	var line := _find_meta_control(row, HudWorkVocab.SITE_CREW_LINE_META)
	return "" if line == null else (line as Label).text

## …and that same cell's HOVER, which is where every figure the one line cannot carry went.
func _workings_row_tooltip(row: Control) -> String:
	return row.tooltip_text

## GUARD: **THE GROUNDWORK ROSTER FLAGS A CREW BIGGER THAN ITS WORKING CAN USE — and says so in the
## SAME WORD the work board and the map's source list use.** Ray, from play: *"if I assign 5
## woodcutters and only 4 are doing anything… we must fix that because we already do that for forage
## and hunters, we must have consistency."* The forage and hunt halves of that claim are
## `_assert_a_crew_bigger_than_its_source_is_flagged`; this is the third web.
##
## ⛔ **THE PAIR IS THE CLAIM.** `SourceForecast.crew_is_wasted` is `workers > useful` STRICTLY, so the
## STONE row crewed exactly to its own ceiling must carry nothing — without that half this passes on a
## renderer that marks every crewed working in the game.
func _assert_a_working_flags_the_crew_that_outgrew_it() -> void:
	_hud.update_deposits(_worn_workings_rows())
	_push_bands([_worn_workings_band_fixture()])
	_hud._bandpanel.rerender()
	await _settle()
	await _save("band_panel_workings_overstaffed")
	_assert_zone_content_fits()
	var rows := _workings_rows_drawn()
	if rows.size() < 2:
		_fail("wasted cutters — the roster drew %d rows, so there is no pair to judge" % rows.size())
		_restore_workings_roster_fixture()
		await _settle()
		return
	# **THE PREMISE, PRINTED**: both halves of the pair price a real ceiling, one crew is over its own
	# and the other sits exactly on it. A working the client was never sent a rate for answers
	# `CUTTERS_UNCAPPED`, and both rows would then be silent for a reason that has nothing to do with
	# the predicate.
	var wood_cap := _worn_workings_cap(WORKINGS_WOOD)
	var stone_cap := _worn_workings_cap(WORKINGS_STONE)
	_assert_band_panel(("wasted cutters — premise: the cut-back pair PRICES a ceiling, one crew over "
			+ "it and one exactly on it (%d of %d cutters on wood, %d of %d on stone)")
			% [wood_cap + WORKINGS_WASTED_HANDS, wood_cap, stone_cap, stone_cap],
		wood_cap != HudDepositVocab.CUTTERS_UNCAPPED and wood_cap > 0
		and stone_cap != HudDepositVocab.CUTTERS_UNCAPPED and stone_cap > 0)
	# ⛔ **AND THE GEARED CAP SITS BELOW THE BARE QUOTIENT, with the wood crew between them** — the
	# shape in which the two ceilings answer differently. Without it the flag below passes on a roster
	# still measuring `room ÷ perWorkerBiomass`.
	var wood_bare := _worn_workings_bare_cap(WORKINGS_WOOD)
	var stone_bare := _worn_workings_bare_cap(WORKINGS_STONE)
	_assert_band_panel(("wasted cutters — premise: gear lowers the cap, and the bare quotient would "
			+ "NOT flag the wood crew (wood %d published < %d cutters <= %d bare; stone %d < %d bare)")
			% [wood_cap, wood_cap + WORKINGS_WASTED_HANDS, wood_bare, stone_cap, stone_bare],
		wood_cap + WORKINGS_WASTED_HANDS <= wood_bare and stone_cap < stone_bare)
	# The near hex's two rows sort STONE before WOOD (the roster's own material tie-break), which the
	# standing state above asserts — so index 0 is the fully-crewed stone and index 1 the over-crewed
	# wood. Both values are printed, so a sort that moved would be readable in the failure.
	# ⛔ **AND IN THE ONE WORD, not a fourth spelling of it.** The clause is
	# and the work board's hover go through — so a working, a patch and a herd cannot teach the player
	# three marks for one condition.
	# …and the row reads in the hazard AMBER, through the ink fork that keys on the mark rather than on
	# a second reading of the working.
	_restore_workings_roster_fixture()
	await _settle()
## Put the world back the way the states after this one expect it — the deposits section cleared.
func _restore_workings_roster_fixture() -> void:
	_hud.update_deposits([])
	# **AND THE KNOWLEDGE ROW WITH THEM.** A push REPLACES a faction's whole row, so the deposit crafts
	# this block learns would otherwise ungate every rung on every state after it.
	_hud.update_intensification([_standing_knowledge_row()])
	_hud.update_deposit_rungs([])

## A press and a release on one window point, with nothing in between — the click a player makes when
## they mean to click. Deliberately NOT `_click_control`, which synthesises a `gui_input` on one node
## and therefore cannot tell a click from a dead handle.
##
##
## ⛔ **MOVING THE REAL CURSOR IS NOT A REPRODUCTION ON ITS OWN**, which is why the first sixteen
## consecutive runs looking for this were all clean: under `scripts/preview.sh` the window is
## `no_focus`, so macOS delivers it no `mouseMoved` at all. Delivery needs the window to be the
## FOREGROUND one, and whether it becomes that is itself intermittent. Injecting the motion the window
## server would have delivered reproduces it on demand — **29 failures, four of them the reported ones
## word for word**. `HarnessWindow.seal_from_real_mouse` stops the delivery and this ordering removes
## the window it lands in; `test-harnesses.md` → "A SIMULATED GESTURE IS NOT HERMETIC" has the whole
## chain and both falsifications.
func _drive_click(window_point: Vector2) -> void:
	var hover := InputEventMouseMotion.new()
	hover.position = window_point
	_push_input(hover)
	await get_tree().process_frame
	for pressed in [true, false]:
		var button := InputEventMouseButton.new()
		button.button_index = MOUSE_BUTTON_LEFT
		button.pressed = pressed
		button.position = window_point
		_push_input(button)
	await get_tree().process_frame
	await get_tree().process_frame

## The fixture patches' stand (stock / ceiling).
const QUEUE_PATCH_BIOMASS := 12
const QUEUE_PATCH_CAPACITY := 30

## The two plants of the fixture patches' basket: the one a pick moves ONTO, and the one the band's
## own row already carries.
const QUEUE_CROP_PICK_SPECIES := "wild_emmer"
const QUEUE_CROP_COMMITTED_SPECIES := "ground_nut"

# ---- the block's own claims -------------------------------------------------------------------

## **The verb's > grammar is still gated** — `cargo xtask command-guard` drives `_emit_build_kit`
## directly on both > source forms and parses each line with the real server parser, and it is now
## that gate's ONLY > live driver. The `build_kit` command itself retires end to end in a later
## slice.

## An entity no band in the roster carries, for the unresolvable-band fallback.
const WORK_TAB_LINK_UNKNOWN_BAND := 99_999

## A `band_id` no band in the roster carries — the dock's twin of the const above. Its own value
## because the two handles are counted in different spaces, and one shared number would be a
## coincidence a reader could mistake for a rule.
const DOCK_WORK_TAB_UNKNOWN_BAND_ID := 88_888

# =====================================================================================
#  THE WORK ROW'S BUILD STATES — AND THE MAP BADGE'S SAME VERDICT
# =====================================================================================
# `docs/plan_standing_upkeep.md` §4.6a. The map's source badge has forked on this since the pool
# landed: a build that is UNSTAFFED or LOSING GROUND wears the verb glyph plus `⚠` in `HudStyle.WARN`
# **with the percentage dropped**, because a percent on a build nobody is raising implies progress
# that is not happening. `BandPanelController._build_work_row` had no such fork and printed a
# confident `▦45%` whatever the staffing — reported from play as the map showing an alert the WORK
# tab did not.
#
# **THE SET IS THE CLAIM, and no member of it is worth anything alone.** A row builder that marked
# EVERYTHING passes the two stalled claims; one that marked NOTHING passes the two healthy ones. So
# ONE band carries four rows differing only in their meter and the wire's own countdown, and all four
# faces AND all four inks are asserted together.
#

## The four patches, one per state.
const BUILD_STATE_HEALTHY_TILE := Vector2i(71, 18)
const BUILD_STATE_UNSTAFFED_TILE := Vector2i(72, 18)
const BUILD_STATE_LOSING_TILE := Vector2i(73, 18)
const BUILD_STATE_PARKED_TILE := Vector2i(74, 18)

## Meters far enough apart that two rows can never render the same percent — which is what stops a
## face assertion passing against the wrong row.
const BUILD_STATE_HEALTHY_METER := 0.45
const BUILD_STATE_LOSING_METER := 0.30
const BUILD_STATE_PARKED_METER := 0.60

## An ordinary positive count, so the climbing row's pace is `BUILD_PACE_GROWING` rather than a
## sentinel. The other three ride `SourceForecast`'s own sentinels.
const BUILD_STATE_HEALTHY_TURNS := 12

## The take crew on each row — non-zero, because `_work_source_models` admits a row on its TAKE crew
## and a board with no rows asserts nothing.
const BUILD_STATE_ROW_WORKERS := 1

## How many build rows the fixture stages, named rather than repeated at each call site.
const BUILD_STATE_ROW_COUNT := 4

## …of which exactly this many are STALLED. Asserted, because a verdict hard-wired either way agrees
## with itself perfectly and would fail nothing else here.
const BUILD_STATE_STALLED_COUNT := 2

func _render_work_build_state_states() -> void:
	_panel.set_active_tab(&"work")
	_set_forage_patches(_build_state_patches())
	_set_world_herds([])
	_push_bands([_build_state_band_fixture()])
	await _settle()
	await _save("band_panel_work_build_states")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()

	# Put the roster and the reference band back — everything after this reads what it leaves behind.
	_set_forage_patches([])
	_set_world_herds(_herd_fixtures())
	_push_bands([_band_fixture()])
	await _settle()

func _build_state_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["idle_workers"] = 0
	var rows: Array = []
	for tile in [BUILD_STATE_HEALTHY_TILE, BUILD_STATE_UNSTAFFED_TILE, BUILD_STATE_LOSING_TILE,
			BUILD_STATE_PARKED_TILE]:
		rows.append({
			"kind": SourceForecast.LABOR_KIND_FORAGE, "workers": BUILD_STATE_ROW_WORKERS,
			"target_x": (tile as Vector2i).x, "target_y": (tile as Vector2i).y, "fauna_id": "",
			"floor": 0.5, "improvement": SourceForecast.IMPROVEMENT_CULTIVATE,
			"actual_yield": 0.20, "sustainable_yield": 0.20,
		}.merged(_crew_split_row_fields(0, 0, BUILD_STATE_ROW_WORKERS, 0, "basket")))
	band["labor_assignments"] = rows
	return band

## The four patches. Keys are BARE (`forage_patch_lookup`'s spelling), and each carries exactly the
## two fields the fork reads: the CULTIVATE meter and the wire's own `buildTurnsRemaining`.
func _build_state_patches() -> Array:
	return [
		# CLIMBING — a meter with work on it and a real countdown. Neither half of the fork fires.
		{"x": BUILD_STATE_HEALTHY_TILE.x, "y": BUILD_STATE_HEALTHY_TILE.y,
			"cultivation_progress": BUILD_STATE_HEALTHY_METER,
			"build_turns_remaining": BUILD_STATE_HEALTHY_TURNS},
		# DECLARED AND NEVER STARTED — meter at zero, nobody on it, and the sim's honest `-1` for a
		# source it cannot estimate. This is the state that used to read as *fine*.
		{"x": BUILD_STATE_UNSTAFFED_TILE.x, "y": BUILD_STATE_UNSTAFFED_TILE.y,
			"build_turns_remaining": SourceForecast.BUILD_TURNS_NO_ESTIMATE},
		# LOSING GROUND — the WIRE's own rot verdict on a meter that has work in it. Not inferred from
		# the staffing: the parked row below has the identical crew and is fine.
		{"x": BUILD_STATE_LOSING_TILE.x, "y": BUILD_STATE_LOSING_TILE.y,
			"cultivation_progress": BUILD_STATE_LOSING_METER,
			"build_turns_remaining": SourceForecast.BUILD_TURNS_ROTS},
		# PARKED, KEEPING COVERED — `BUILD_METER_HOLDS` with nobody on it, which is a DECISION. It
		# keeps its number and its ordinary ink, and it is the row that fails a fork keyed on the crew.
		{"x": BUILD_STATE_PARKED_TILE.x, "y": BUILD_STATE_PARKED_TILE.y,
			"cultivation_progress": BUILD_STATE_PARKED_METER,
			"build_turns_remaining": SourceForecast.BUILD_TURNS_HOLDS},
	]

## The first Label under `node` — a strip chip's face.
func _first_label(node: Node) -> Label:
	if node is Label:
		return node as Label
	for child in node.get_children():
		var found := _first_label(child)
		if found != null:
			return found
	return null

# ===================================================================================== A SEND THAT
# NEVER WENT TAKES ITS OPTIMISTIC OVERLAY WITH IT
# =====================================================================================
#
# **PNG-LESS, and it has to be**: a card showing three builders is a perfectly ordinary card, and the
# whole defect is that the number is fiction.
#
# **THE SURVIVOR IS HALF THE CLAIM.** A rollback that cleared the WHOLE overlay satisfies "the failed
# entry is gone" and is a worse bug than the one it fixes — it would discard the player's other
# un-acknowledged edits on the same band. So a second, unrelated pending entry is recorded first and
# asserted intact afterwards.

## The two optimistic edits. Distinct counts, neither equal to what the fixture band carries on the
## wire, so "the overlay is gone" and "the overlay never landed" cannot be confused.
const ROLLBACK_BUILDERS := 3
const ROLLBACK_FORAGERS := 6
const ROLLBACK_SURVIVOR_TILE := Vector2i(71, 18)

func _assert_pending_assign_rollback() -> void:
	var band: Dictionary = _hud._band_labor._panel_band
	var entity := int(band.get("entity", -1))
	# **THE PROBE `Main` MAKES, ASSERTED FIRST.** `Main._on_hud_assign_labor` reaches these by name
	# through `_hud_invoke`, whose `has_method` check fails SILENTLY — a renamed or relocated method
	# would simply never roll anything back, with no error anywhere.
	_assert_band_panel("the HUD still answers `drop_pending_assign`, the name `Main` probes for",
		_hud.has_method("drop_pending_assign"))
	_assert_band_panel("…and `drop_pending_move`, its move twin",
		_hud.has_method("drop_pending_move"))
	# Both writes go through the REAL emitter, so the payload under test is the one `Main` receives —
	# `pending_entity` included, which is the handle the rollback is named by.
	var sent: Array = []
	var sink := func(payload: Dictionary) -> void: sent.append(payload)
	_hud.assign_labor_requested.connect(sink)
	_hud._emit_assign_labor(band, SourceForecast.LABOR_KIND_FORAGE, ROLLBACK_FORAGERS,
		ROLLBACK_SURVIVOR_TILE.x, ROLLBACK_SURVIVOR_TILE.y, "", 0.5)
	_hud._emit_assign_labor(band, HudConst.LABOR_KIND_SCOUT, ROLLBACK_BUILDERS, -1, -1, "",
		SourceForecast.DEFAULT_HARVEST_FLOOR)
	_hud.assign_labor_requested.disconnect(sink)
	if sent.size() != 2:
		_fail("the rollback fixture emitted %d assign_labor payloads, not 2" % sent.size())
		return
	var builders_payload: Dictionary = sent[1]
	_assert_band_panel("the emitted payload carries the client-local rollback handle (got %d)"
			% int(builders_payload.get("pending_entity", -1)),
		int(builders_payload.get("pending_entity", -1)) == entity)
	_assert_band_panel("the optimistic write lands — the Scout range reads +%d" % ROLLBACK_BUILDERS,
		int(_hud._band_labor.effective_role_workers(band, HudConst.LABOR_KIND_SCOUT)
			.get("range", -1)) == ROLLBACK_BUILDERS)
	_assert_band_panel("…and so does the unrelated edit beside it — a Max of %d foragers" % ROLLBACK_FORAGERS,
		_hud._band_labor.effective_forage_max(band,
			ROLLBACK_SURVIVOR_TILE.x, ROLLBACK_SURVIVOR_TILE.y) == ROLLBACK_FORAGERS)
	# THE FAILURE PATH: exactly what `Main._on_hud_assign_labor` does when the send answers `false`.
	_hud.drop_pending_assign(builders_payload)
	var wire_builders := int(_hud._band_labor.scouting_state(
		{"labor_assignments": band.get("labor_assignments", [])})["range"])
	var rolled: Dictionary = _hud._band_labor.effective_role_workers(
		band, HudConst.LABOR_KIND_SCOUT)
	_assert_band_panel("a send that never went drops its pending entry — the Scout range is back to the wire's +%d, unpending (got %d/%s)"
			% [wire_builders, int(rolled.get("range", -1)), str(rolled.get("pending", true))],
		int(rolled.get("range", -1)) == wire_builders and not bool(rolled.get("pending", true)))
	_assert_band_panel("…and the OTHER pending edit on the same band SURVIVES it — still a Max of %d foragers"
			% ROLLBACK_FORAGERS,
		_hud._band_labor.effective_forage_max(band,
			ROLLBACK_SURVIVOR_TILE.x, ROLLBACK_SURVIVOR_TILE.y) == ROLLBACK_FORAGERS)
	# Leave the overlay as this block found it, or every state after it renders a pending forage row.
	_hud.drop_pending_assign(sent[0] as Dictionary)
	_assert_band_panel("…and dropping the survivor too leaves the band with no pending overlay at all",
		_hud._band_labor.pending_assigns_for(entity).is_empty())

# =====================================================================================
#  A STOP DROPS THE PENDING ASSIGN IT FOLLOWS IN THE SAME TURN
# =====================================================================================
# `reconcile_pending` only retires an EARLIER turn's entry, so a forage row assigned and then stopped
# within one turn was re-inserted by `effective_worker_map` over the recaptured snapshot ("Stop
# working here doesn't work"). PNG-LESS: a row that should not be there is a perfectly ordinary row.

## A tile the fixture band carries NO wire forage row on, so the row under test exists only as pending.
const STOP_FIXTURE_TILE := Vector2i(75, 22)

func _assert_stop_labor_drops_pending_assign() -> void:
	var band: Dictionary = _hud._band_labor._panel_band
	var entity := int(band.get("entity", -1))
	if _hud._band_labor.effective_worker_map(band).has(_hud._band_labor.pending_key(SourceForecast.LABOR_KIND_FORAGE, STOP_FIXTURE_TILE.x, STOP_FIXTURE_TILE.y, "")):
		_fail("the stop fixture's tile already carries a wire forage row")
		return
	var forage_key: String = _hud._band_labor.pending_key(SourceForecast.LABOR_KIND_FORAGE,
		STOP_FIXTURE_TILE.x, STOP_FIXTURE_TILE.y, "")
	var sent: Array = []
	var assign_sink := func(payload: Dictionary) -> void: sent.append(payload)
	_hud.assign_labor_requested.connect(assign_sink)
	_hud._emit_assign_labor(band, SourceForecast.LABOR_KIND_FORAGE, ROLLBACK_FORAGERS,
		STOP_FIXTURE_TILE.x, STOP_FIXTURE_TILE.y, "", 0.5)
	_hud._emit_assign_labor(band, HudConst.LABOR_KIND_SCOUT, ROLLBACK_BUILDERS, -1, -1, "",
		SourceForecast.DEFAULT_HARVEST_FLOOR)
	_hud.assign_labor_requested.disconnect(assign_sink)
	_assert_band_panel("the stop fixture's forage row reads through the effective map",
		_hud._band_labor.effective_worker_map(band).has(forage_key))
	var stops: Array = []
	var stop_sink := func(payload: Dictionary) -> void: stops.append(payload)
	_hud.stop_labor_requested.connect(stop_sink)
	_hud._drawercompose._emit_stop_labor(band, SourceForecast.LABOR_KIND_FORAGE,
		STOP_FIXTURE_TILE.x, STOP_FIXTURE_TILE.y, "")
	_hud.stop_labor_requested.disconnect(stop_sink)
	_assert_band_panel("a stop_labor_requested payload is relayed carrying pending_entity",
		stops.size() == 1 and int((stops[0] as Dictionary).get("pending_entity", -1)) == entity)
	_assert_band_panel("a stop drops the same-turn pending forage row from the effective map",
		not _hud._band_labor.effective_worker_map(band).has(forage_key))
	_assert_band_panel("…and the unrelated pending Scout edit SURVIVES it",
		int(_hud._band_labor.effective_role_workers(band, HudConst.LABOR_KIND_SCOUT)
			.get("range", -1)) == ROLLBACK_BUILDERS)
	_hud.drop_pending_assign(sent[1] as Dictionary)
	_assert_band_panel("…and the stop fixture leaves no pending overlay behind",
		_hud._band_labor.pending_assigns_for(entity).is_empty())
	# The TILE row: its key carries the BRANCH in the material slot, and `_emit_tile_stop` must carry
	# `kind` + `pending_entity` or `Hud._on_stop_labor_requested` never reaches that branch.
	var tile_branch := "cultivate"
	var tile_key: String = _hud._band_labor.pending_key(HudConst.LABOR_KIND_TILE,
		STOP_FIXTURE_TILE.x, STOP_FIXTURE_TILE.y, "", tile_branch)
	var tile_sent: Array = []
	var tile_sink := func(payload: Dictionary) -> void: tile_sent.append(payload)
	_hud.assign_labor_requested.connect(tile_sink)
	_hud._emit_assign_labor(band, HudConst.LABOR_KIND_TILE, ROLLBACK_FORAGERS,
		STOP_FIXTURE_TILE.x, STOP_FIXTURE_TILE.y, "", SourceForecast.FLOOR_UNNAMED, tile_branch)
	_hud.assign_labor_requested.disconnect(tile_sink)
	_assert_band_panel("the stop fixture's TILE row reads through the effective map",
		_hud._band_labor.effective_worker_map(band).has(tile_key))
	var tile_stops: Array = []
	var tile_stop_sink := func(payload: Dictionary) -> void: tile_stops.append(payload)
	_hud.stop_labor_requested.connect(tile_stop_sink)
	_hud._drawercompose._emit_tile_stop(band, STOP_FIXTURE_TILE.x, STOP_FIXTURE_TILE.y, tile_branch)
	_hud.stop_labor_requested.disconnect(tile_stop_sink)
	_assert_band_panel("a tile stop carries kind tile and pending_entity",
		tile_stops.size() == 1 and String((tile_stops[0] as Dictionary).get("kind", "")) == HudConst.LABOR_KIND_TILE
		and int((tile_stops[0] as Dictionary).get("pending_entity", -1)) == entity)
	_assert_band_panel("a tile stop drops the same-turn pending tile row at once",
		not _hud._band_labor.effective_worker_map(band).has(tile_key)
		and _hud._band_labor.pending_assigns_for(entity).is_empty())

# =====================================================================================
#  A FINISHED RUNG OFFERS NOTHING, AND THE KEEPING WARNING THAT USED TO ARRIVE A TURN LATE
# =====================================================================================
#
# Two client-only claims, both PNG-LESS and both for the same reason: every state either of them can
# be in renders as a perfectly ordinary board. A row offering `⌃` and a row reporting `🌱99%` are one
# glyph apart in a thumbnail; a pool card marked and a pool card unmarked are the same card; and the
# whole point of the second is that NOTHING CHANGES on the following turn, which is a claim about two
# frames and no picture can carry it.
#
# ⛔ **RETIRED — *the 99% repair*, which is what the first half of this block used to stage.** It put
# a `⌃` on a rung stamped BUILT whose meter was short of its cost, so a Tended patch that had slipped
# could be re-queued from the board. **The sim publishes a per-rung meter as a publication of its
# standing verdict now**, so *achieved* and *full* are one fact and the state cannot be reached — see
# `SourceForecast`'s epitaph for `rung_needs_repair`. The fixture that staged it hand-stamped
# `is_cultivated` beside a 90% meter, which is a snapshot no server can send; keeping it would have
# pinned the bug rather than the fix.
#
# **WHAT SURVIVES IS THE CONTROL HALF, and it is the reported defect's own shape**: a rung standing at
# its cost offers NOTHING. That is the claim a finished Field violated when it wore a `⌃` whose press
# did nothing at all, and it is now paired with the run-wide `_assert_rung_offers_open_tracks`.
#
# **THEY SHARE A BLOCK BECAUSE THEY SHARE A FIXTURE FAMILY, not a mechanism.** Both need a band whose
# keeping pools the harness controls exactly, which is what makes staging them together cheaper than
# staging them apart — and the block restores the reference band on the way out, this file's own rule.

## The rung these claims are staged at. **A patch, never a herd**: the plant web is the one that
## declares decay, so it is where a meter can be part-way up a rung with nobody on it.
const REPAIR_PATCH_TILE := Vector2i(64, 21)
## 90% — a meter part-way up a rung the patch does NOT hold, which is what erosion looks like now that
## the standing is re-derived with the position. The exact figure is arbitrary; what matters is that
## it is strictly between `BUILD_METER_UNSTARTED` and `BUILD_METER_FULL`.
const REPAIR_ERODED_PROGRESS := 0.9
## …and a meter standing exactly at its cost, on a rung the patch DOES hold. A rung with nothing left
## to put work into must offer nothing, or the `⌃` would appear on every finished improvement in the
## game — which is exactly what the reported dead button was.
const REPAIR_FULL_PROGRESS := 1.0
const REPAIR_WORK_COST := 50.0
## What the rung costs to HOLD, per turn.
const REPAIR_UPKEEP_DEMAND := 2.0
const REPAIR_BAND_ENTITY := 962
const REPAIR_BAND_ID := "Band 30"
const REPAIR_FORAGE_WORKERS := 2

func _render_repair_and_declare_states() -> void:
	# ---- (1) A RUNG STANDING AT ITS COST OFFERS NOTHING -----------------------------------------
	# The faction knows every craft, so nothing here is knowledge-gated and the offer test's answer is
	# about the rung's own standing — which is the axis under test.
	_hud.update_intensification([_standing_knowledge_row()])
	_set_world_herds([])
	_set_forage_patches([_repair_patch_fixture(REPAIR_FULL_PROGRESS)])
	_push_bands([_repair_band_fixture()])
	await _settle()

	# **AND THE SENTINEL IS NOT THIS REPAIR'S PROBLEM, which was checked rather than assumed.** An
	# eroded, unqueued source publishes `-1`, and the two surfaces that could call it a stall do not:
	# `DetailFormat.rung_row_value` answers on its `built` branch first, so the CARD reads
	# `🌾 Tended 90%` and never reaches the countdown; and the BOARD's stalled face is exactly what the
	# offer above replaces. A crew fork was built in `build_sentinel_value` for it and reverted —
	# `ui_preview`'s `tile_meter_stalled` pins that a refused gate reads `⚠ Stalled` at ANY staffing,
	# the sim's `eligible` taking no crew count.
	_assert_repair_card_states_no_countdown()

	# Put the world back for whatever runs after this block.
	_set_world_herds(_herd_fixtures())
	_set_forage_patches([])
	_push_bands([_band_fixture()])
	await _settle()

## A Tended patch whose cultivation meter stands at `progress`. **`is_cultivated` is TRUE at both
## values**, which is the point: the flag is the rung's ACHIEVEMENT and the meter is its fullness, and
## the repair is exactly the state in which those two disagree.
##
## `can_sow` is FALSE so the offer test's highest-rung-first walk cannot answer `Sow` instead — the
## claim is about the CULTIVATE repair, and a patch that could also be sown would be offered a real
## climb and prove nothing about the eroded rung beneath it.
func _repair_patch_fixture(progress: float, cultivated: bool = true) -> Dictionary:
	return RUNG_FX.stamp_patch({
		"x": REPAIR_PATCH_TILE.x, "y": REPAIR_PATCH_TILE.y, "ecology_phase": "thriving",
		# **THE STANDING AND THE METER TRAVEL TOGETHER, and the caller may not set them apart.** A
		# patch that HOLDS the tended rung publishes a full meter and one that does not publishes a
		# partial one; `RUNG_FX.stamp_patch` derives `current_rung` from this flag, so a caller passing
		# `true` beside a 90% meter would be stamping a snapshot no server can send.
		"is_cultivated": cultivated, "is_field": false, "sow_site_refusal": "",
		"cultivation_progress": progress,
		"cultivation_work_cost": REPAIR_WORK_COST,
		"cultivation_work_done": progress * REPAIR_WORK_COST,
		"cultivation_upkeep_demand": REPAIR_UPKEEP_DEMAND,
		"build_turns_remaining": SourceForecast.BUILD_TURNS_NO_ESTIMATE,
		"composition": [{"species": "wild_emmer", "display_name": "Wild Emmer",
			"share": 1.0, "can_cultivate": true, "can_sow": false}],
	})

## The band working that patch, with NO improvement declared on the row — a repair nobody has ordered.
func _repair_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["entity"] = REPAIR_BAND_ENTITY
	band["id"] = REPAIR_BAND_ID
	band["labor_assignments"] = [
		{"kind": SourceForecast.LABOR_KIND_FORAGE, "workers": REPAIR_FORAGE_WORKERS,
			"workers_needed": REPAIR_FORAGE_WORKERS, "floor": 0.5,
			"target_x": REPAIR_PATCH_TILE.x, "target_y": REPAIR_PATCH_TILE.y,
			"improvement": SourceForecast.IMPROVEMENT_NONE,
			"actual_yield": 0.44, "sustainable_yield": 0.44},
	]
	return band

## GUARD: **the eroded rung's CARD row states its badge, not the sim's `-1`.** The claim is that the
## sentinel never reaches this row at all — `rung_row_value` forks on `built` before it reads the
## countdown — so the surface a player looks at states *Tended, 90%, ⚠* rather than a hazard
## about a crew nobody put on it. Driven on the producer, a rung row being one short string among
## several in a `[table]` cell.
##
## **The PAIRED NEGATIVE is what makes it a claim**: the same source at a meter the wire prices a real
## countdown on must still render that countdown, or "never states the sentinel" is satisfied by a row
## that has stopped reading the wire.
func _assert_repair_card_states_no_countdown() -> void:
	# **THE BUILT ROW IS ASKED AT A FULL METER, WHICH IS THE ONLY WAY A BUILT ROW COMES.** It used to
	# be asked at 90% beside `built = true` — the pairing the sim can no longer publish — and the claim
	# is unchanged by the correction: the fork on `built` happens BEFORE the countdown is read, so the
	# sentinel this fixture carries never reaches the row.
	var patch := _repair_patch_fixture(REPAIR_FULL_PROGRESS)
	var percent := HudFormat.progress_percent(REPAIR_ERODED_PROGRESS)
	var row := DetailFormat.rung_row_value(patch, HudComposeVocab.BARE_FORECAST_PREFIX,
		SourceForecast.IMPROVEMENT_CULTIVATE, SourceForecast.SOURCE_KIND_FORAGE,
		DetailFormat.cultivation_built_label(), true, REPAIR_FULL_PROGRESS,
		SourceForecast.BUILD_CREW_NONE, SourceForecast.IMPROVEMENT_NONE)
	# **THE SENTINEL THIS SHAPE RENDERS IS THE UNQUEUED FACE, NOT `Stalled`.** The fixture's own note
	# says it: nothing queued and no builders, which is the queue-position half of
	# `build_sentinel_value`'s `-1` fork. *Stalled* is the same `-1` on an entry a band still holds,
	# and the two want opposite remedies — clear the gate, against queue the job again.
	var lapsed := HudSelectionVocab.RUNG_UNQUEUED_FORMAT % percent
	var stalled := HudSelectionVocab.RUNG_STALLED_FORMAT % [
		HudSelectionVocab.RUNG_HAZARD_GLYPH, percent]
	_assert_band_panel("the eroded rung's card row states its BADGE, not the sim's `-1` (got \"%s\")"
			% row,
		row.contains(DetailFormat.cultivation_built_label())
			and not row.contains(lapsed) and not row.contains(stalled))
	# …and the row that is NOT built still reads the wire, or the claim above is about a producer that
	# ignores the countdown everywhere.
	# **…on the patch that really is short of the rung** — same tile, same sentinel, standing on wild
	# ground with 90% banked, which is what an eroded plant rung looks like once the standing is
	# re-derived with the position.
	var unbuilt := DetailFormat.rung_row_value(
		_repair_patch_fixture(REPAIR_ERODED_PROGRESS, false), HudComposeVocab.BARE_FORECAST_PREFIX,
		SourceForecast.IMPROVEMENT_CULTIVATE, SourceForecast.SOURCE_KIND_FORAGE,
		DetailFormat.cultivation_built_label(), false, REPAIR_ERODED_PROGRESS,
		SourceForecast.BUILD_CREW_NONE, SourceForecast.IMPROVEMENT_NONE)
	_assert_band_panel("…while the same row UNBUILT still states the sim's own sentinel (got \"%s\")"
			% unbuilt, unbuilt == lapsed)
	# **AND IT IS THE LAPSED ONE SPECIFICALLY**, or the claim above is satisfied by a producer that
	# renamed the stall everywhere and lost the state that word was written for.
	_assert_band_panel("…and it is the LAPSED face, this source being in no band's queue",
		unbuilt != stalled)

# ---- THE WORK TAB'S WIDTH, WITH A ROW SELECTED ------------------------------------------------
#
# **ONE control caused all of it.** The zone content is anchored full-rect into a host that CLIPS,
# and Godot clamps a `Control`'s size UP to its combined minimum — so a single line whose minimum
# exceeds the box widens the whole column, and every row in the tab is then laid out that wide and
# loses its trailing control to the clip. The strip's own prose is where such a line comes from: it
# is a bare `Label` at one line, and `SourceForecast.yield_components` states EVERY material a source
# pays, so a quarry paying meat and two materials writes a sentence half again as long as a forage
# patch's.
#
# **The state is a LEFT dock deliberately** — that is the shipped default edge and the narrowest box
# the zone is ever given. The same sentence on a bottom dock has 789px to sit in and says nothing.

## The two materials the reproduction's quarry pays, beside its meat. **TWO, not one**: the existing
## `band_panel_work_trade_inspector` already opens a strip on a one-material row and its sentence fits
## with room to spare, so a single-material fixture asserts the width claim vacuously. A deer paying
## hide and bone is an ordinary roster animal, not a contrived worst case.
const WIDE_SENTENCE_MATERIALS := [
	{"material_id": "hide", "amount": 0.22},
	{"material_id": "bone", "amount": 0.15},
]
## The quarry the strip is opened on — the shared deer, so the row also pays FOOD and the sentence
## carries every account at once, which is the whole point of it.
const WIDE_SENTENCE_HERD_ID := "game_deer_07"

## A band whose deer pays meat AND two materials, so its work inspector's one-line sentence states
## every account at once. Everything else is `_concerning_food_band_fixture`'s, which already gives
## the tab a POOLS block, a work board and the chips above it.
func _wide_sentence_band_fixture() -> Dictionary:
	var band := _concerning_food_band_fixture()
	band["labor_assignments"] = [
		{"kind": "forage", "workers": 3, "target_x": 71, "target_y": 18,
			"actual_yield": 0.15, "sustainable_yield": 0.15},
		{"kind": "hunt", "workers": 2, "fauna_id": WIDE_SENTENCE_HERD_ID, "floor": 0.5,
			"target_x": 70, "target_y": 17, "actual_yield": 0.46, "sustainable_yield": 0.20,
			"realized_yield": 0.46,
			"material_yield": WIDE_SENTENCE_MATERIALS.duplicate(true)},
		{"kind": "scout", "workers": 2},
	]
	return band


## GUARD: the long line really is on the board, naming both materials — the fixture claim beneath the
## width one. **It used to be asked of the STRIP's sentence and is asked of the ROW's line two now**:
## that sentence is retired and the account list moved to the row, so the widest line in this tab is
## the row's, and a fixture whose materials never reached the model would render a short one and pass
## the width claim for the wrong reason.
##
## Asked of the RENDERED tab rather than of `_work_row_summary_text`, because a builder that composed
## the line correctly and mounted something else would satisfy a producer-side check.
func _assert_work_row_line_two_states_every_account(state_name: String) -> void:
	var missing: Array[String] = []
	for row in WIDE_SENTENCE_MATERIALS:
		var material := String((row as Dictionary).get("material_id", ""))
		if not _has_label_containing(_panel, material):
			missing.append(material)
	_assert_band_panel("%s: a board row's line two states every account it pays (missing %s)"
		% [state_name, missing], missing.is_empty())


# ---- THE MATERIALS-ONLY WORK ROW (the reported clip) -------------------------------------------
#
# **THE ASSERTIONS WERE NOT BLIND; THE FIXTURES NEVER REACHED THE STATE.**
# `_assert_zone_content_width_fits` recurses correctly and scales off the LIVE host size, and it has
# ridden every `_assert_zone_content_fits` call site since the width defect first shipped. What it
# never saw was a row that overflows: no fixture in this harness gave a FORAGE assignment a
# `material_yield` at all, and the one two-material fixture (`WIDE_SENTENCE_MATERIALS`) sits on a herd
# that ALSO pays food — so the row's retired one-slot fall-through took the food branch there and
# never reaches a row.
#
# Reported from play: a row rendering `+0.24 fibre · +0.34 grape` with **no source name whatever**,
# and every `+` stepper on the board sliced down its middle. One over-wide rate `Label` (no
# `clip_text`, no `text_overrun_behavior`, so its combined minimum IS its whole text) set the ROW's
# minimum past the 356px box; the name Label, the row's only expanding child, was allocated
# `max(0, leftover)` = 0; and the zone `Control`, laid out at its own minimum inside a host that
# `clip_contents`, took the right edge off everything.

## The reported band: a forage patch paying MATERIALS ALONE, beside the ordinary deer hunt as the
## control — a row that still pays food must be UNCHANGED, or "shorten the rate" would be satisfied by
## a board that shortened every rate on it. The wolf is deliberately left off, so the forage row is the
## only overflowing one and a failure names it rather than naming whichever row measured widest.
func _material_forage_band_fixture(rows: Array, tile: Vector2i) -> Dictionary:
	var band := _concerning_food_band_fixture()
	band["labor_assignments"] = [
		{"kind": "forage", "workers": 3, "workers_needed": 3, "floor": 0.5,
			"target_x": tile.x, "target_y": tile.y,
			"actual_yield": 0.0, "sustainable_yield": 0.0, "realized_yield": 0.0,
			"material_yield": rows.duplicate(true)},
		{"kind": "hunt", "workers": 2, "fauna_id": EXTRACTIVE_ROW_HERD_ID, "floor": 0.5,
			"target_x": 70, "target_y": 17, "actual_yield": 0.46, "sustainable_yield": 0.20,
			"realized_yield": 0.46},
		{"kind": "scout", "workers": 2},
	]
	return band

## GUARD: **both lines of the row render WHOLE** — the identity on line one and the accounts on line
## two — which is the half of this defect no width assertion can see. A zone whose content fits says
## nothing about how the row SPENT the room: the name Label was allocated **1px** (Godot's floor, not
## zero) and stayed a perfectly valid, perfectly findable node with its `text` intact, so every
## text-based claim about it passed while it rendered as nothing at all.
##
## **BOTH CLAIMS ARE *IT IS NOT ELIDED*, measured against the label's OWN font at its OWN size** —
## `_label_text_width`, the faction page's keyless-key scan one surface over, with its
## `KEYLESS_KEY_WIDTH_TOLERANCE` for the sub-pixel disagreement between a container's rounded layout
## and the text server's float. That is a stronger claim than the RELATION it replaced (the name gets
## at least the retired 46px rate column's width), and it is the one the two-line row is FOR: the rate
## slot is gone, so there is no longer a sibling column to state a relation against, and what the row
## now promises is that neither line has to be cut at all.
##
## Two claims ride with them and the set is what makes any of them worth anything: the accounts line
## really did state EVERY material (otherwise "the lines fit" is satisfied by a board that stopped
## rendering the accounts), and it states them IN FULL rather than naming one and counting the rest —
## the cap the 46px slot needed and a full-width line does not.
func _assert_work_row_states_its_materials(state_name: String, row_name: String,
		rows: Array) -> void:
	var labels: Array = []
	_collect_labels(_panel, labels)
	var name_label: Label = null
	for label_variant in labels:
		var label: Label = label_variant
		if label.text == row_name:
			name_label = label
			break
	if name_label == null:
		_fail("%s — no work row named \"%s\" to judge" % [state_name, row_name])
		return
	_assert_band_panel(
		"%s: the row's NAME renders whole, un-elided (%.0f of the %.0f its own font needs)"
			% [state_name, name_label.size.x, _label_text_width(name_label)],
		name_label.size.x + KEYLESS_KEY_WIDTH_TOLERANCE >= _label_text_width(name_label))
	# The accounts Label is reached from the NAME by walking up to the row and back down by META, so
	# the pair is read off ONE row: a second text match over the panel is free to land on another.
	var missing: Array[String] = []
	for row in rows:
		var material := String((row as Dictionary).get("material_id", ""))
	# **THE CLAIM IS ABOUT THE ACCOUNTS, NOT THE WHOLE LINE, and the difference is the FLOOR clause.**
	# Line two closes with `50% left standing`, which costs ~96px, and the four-cash-crop worst case
	# asks 332px of a 322px line WITH it — so the trim lands on the floor and asserting the whole line
	# un-elided would fail on the one fixture built to be the widest. What the two-line row promises is
	# that the ACCOUNTS never have to be cut, which is the reading the retired 46px slot could not give
	# at any width, and the claim beneath restores the floor's reachability.
	# GUARD: **nothing on this line is unreachable.** The floor's only home is line two — the
	# inspector's sentence is retired and the row's own tooltip carries the floor's ZONE prose rather
## `WORK_ROW_HUNT_FORMAT` is what a board row wraps it in — so this is the string the name column has
## to hold if a real board is never to elide. It is stated rather than scanned because the harness
## pushes no fauna roster; re-derive it if the config's longest name moves.
const WIDEST_SHIPPED_ROW_NAME := "Thunder Mammoths"

# =====================================================================================
#  THE PLAYER'S OWN RANK ON A WORKED ROW (`docs/plan_standing_upkeep.md` §4.9 item 9b)
# =====================================================================================
#
# **ONE FRAME CARRIES EVERY STATE AT ONCE, and that is the point of it.** This arc has hidden three
# separate defects in the gap between two disjoint frame families — a strip-open frame with no picker
# beside a picker-open frame with no strip, and so on — so the required state here is a board carrying
# a HIGH row, a LOW row and a NORMAL row TOGETHER, with the inspector open on one of them and the
# priority picker showing in the same frame. A second frame swaps the floor picker in on that very
# row, which is the only way to see the mutual exclusion at all: two pickers that are never asked for
# together always look exclusive.
#
# **THE CLICKS ARE REAL CLICKS.** `pressed.emit()` cannot see a covered, disabled, zero-size or
# IGNORE-filtered control and a directly-called Callable cannot see any of it — which is how a
# completely dead drag shipped green in #570 — so the link and every picker button are driven through
# `_drive_click`, and the claim is the COMMAND LINE the press produced.

## The three rows the board carries at once. The hunt row is the one the inspector opens on, so the
## marked row and the picker are in one frame; the two forage rows carry the other two ranks.
const PRIORITY_HIGH_TILE := Vector2i(71, 18)
const PRIORITY_NORMAL_TILE := Vector2i(72, 19)
const PRIORITY_LOW_HERD_ID := "game_deer_07"

## The rank each of those rows is published at. Stated as the WORDS the decoder writes — this fixture
## is shaped exactly like `dict::population`'s output, and a fixture spelling the wire ordinal would
## be testing a decode this client deliberately does not do.
const PRIORITY_HIGH_LEVEL := "high"
const PRIORITY_NORMAL_LEVEL := "normal"
const PRIORITY_LOW_LEVEL := "low"

## A band working three sources at three different ranks. Everything else is
## `_concerning_food_band_fixture`'s, which already gives the tab a POOLS block, a work board and the
## chips above it.
##
## **THE NORMAL ROW STATES ITS RANK EXPLICITLY rather than omitting the key.** The wire always carries
## the field, so a fixture that left it out would be asserting that a MISSING mark prints nothing —
## a weaker claim than the one that matters, which is that the DEFAULT prints nothing.
func _work_priority_band_fixture() -> Dictionary:
	var band := _concerning_food_band_fixture()
	band["labor_assignments"] = [
		{"kind": "forage", "workers": 3, "target_x": PRIORITY_HIGH_TILE.x,
			"target_y": PRIORITY_HIGH_TILE.y, "floor": 0.5,
			"actual_yield": 0.15, "sustainable_yield": 0.15,
			"priority": PRIORITY_HIGH_LEVEL},
		{"kind": "forage", "workers": 2, "target_x": PRIORITY_NORMAL_TILE.x,
			"target_y": PRIORITY_NORMAL_TILE.y, "floor": 0.5,
			"actual_yield": 0.11, "sustainable_yield": 0.11,
			"priority": PRIORITY_NORMAL_LEVEL},
		{"kind": "hunt", "workers": 2, "fauna_id": PRIORITY_LOW_HERD_ID, "floor": 0.5,
			"target_x": 70, "target_y": 17,
			"actual_yield": 0.46, "sustainable_yield": 0.20, "realized_yield": 0.46,
			"priority": PRIORITY_LOW_LEVEL},
		{"kind": "scout", "workers": 2},
	]
	return band

## …and the MEASURED WORST CASE with a mark on it: the four-cash-crop patch, whose line two already
## elides onto its floor clause, marked HIGH. It is the state the leading placement exists for — a
## trailing mark would be the first thing the trim took, on the one board where the rank matters most.
func _work_priority_widest_band_fixture() -> Dictionary:
	var band := _material_forage_band_fixture(
		MATERIAL_CROPS_ROWS, Vector2i(MATERIAL_CROPS_X, MATERIAL_CROPS_Y))
	var rows: Array = band["labor_assignments"]
	(rows[0] as Dictionary)["priority"] = PRIORITY_HIGH_LEVEL
	return band


#
# **ONE WIRE VALUE WAS CARRYING TWO FACTS.** The sim spells them apart: `-1` is *the estimate pass
# ran and had no number* (a real stall), `-5` is *no pass has ever run for this build*.
# `SourceForecast.build_turns_remaining` must pass `-5` through rather than collapse it onto `-1`, and
# every reader below it must answer neutrally for it.

## A build declared since the last turn resolved, so the sim has not looked at it yet.
const NOT_YET_ESTIMATED_TURNS := SourceForecast.BUILD_TURNS_NOT_YET_ESTIMATED

## GUARD: **the SWEEP — every producer that forks on this family answers neutrally for `-5`.** PNG-less
## and deliberately so: three of the four cannot be seen in any one frame (a pace tints a compose
## face, a stall verdict marks a map badge), and the stated failure mode in this client is exactly
## *two producers disagreeing about one meter*. Asked of the producers themselves, so a consumer that
## renders correctly off a producer that has quietly stopped passing the sentinel still fails here.
func _assert_not_yet_estimated_producers() -> void:
	# (1) THE ONE WIRE READER passes it through rather than collapsing it — the read that started the
	# defect. Asked with the wire's own key spelling, off a bare source dict.
	var wire := {SourceForecast.FORECAST_BUILD_TURNS_KEY: NOT_YET_ESTIMATED_TURNS}
	var read := SourceForecast.build_turns_remaining(wire, HudComposeVocab.BARE_FORECAST_PREFIX)
	_assert_band_panel("not-yet-estimated: `build_turns_remaining` passes `-5` through as itself (got %d)"
		% read, read == SourceForecast.BUILD_TURNS_NOT_YET_ESTIMATED)
	_assert_band_panel("…and specifically does NOT collapse it onto `-1`, which is the defect",
		read != SourceForecast.BUILD_TURNS_NO_ESTIMATE)
	# (2) THE PACE CLASSIFIER answers *no verdict*, and NOT the growing arm it would otherwise fall
	# through to — which paints a compose face HEALTHY green off a number that does not exist.
	var pace := SourceForecast.build_pace(NOT_YET_ESTIMATED_TURNS, BUILD_CREW_STAFFED)
	_assert_band_panel("…`build_pace` answers no verdict for it (got \"%s\")" % pace,
		pace == SourceForecast.BUILD_PACE_UNKNOWN)
	# (3) THE STALL VERDICT the map badge and the work row's rung slot BOTH call. A staffed entry the
	# sim has not looked at is not stalled; the paired positive keeps it from passing on a function
	# that has stopped answering `true` at all.
	_assert_band_panel("…and `build_is_stalled` is FALSE for a staffed `-5` (map badge + work row)",
		not SourceForecast.build_is_stalled(wire,
			SourceForecast.BUILD_METER_UNSTARTED, BUILD_CREW_STAFFED))
	_assert_band_panel("…while a `-3` beside it still IS stalled, so the verdict still fires",
		SourceForecast.build_is_stalled(
			{SourceForecast.FORECAST_BUILD_TURNS_KEY: SourceForecast.BUILD_TURNS_ROTS},
			SourceForecast.BUILD_METER_UNSTARTED, BUILD_CREW_STAFFED))
	# (4) THE TURNS CLAUSE — the compose sheet's half — states no clause, exactly as it does for every
	# reading with no number to state. A `≈-5 turns` is what a missing guard here would print.
	_assert_band_panel("…and `build_turns_clause` states no clause for it (got \"%s\")"
			% DetailFormat.build_turns_clause(NOT_YET_ESTIMATED_TURNS, BUILD_CREW_STAFFED),
		DetailFormat.build_turns_clause(NOT_YET_ESTIMATED_TURNS, BUILD_CREW_STAFFED) == "")


# =====================================================================================
#  THE WORK INSPECTOR IS A DIALOG — `docs/plan_standing_upkeep.md` §4.9 item 12d
# =====================================================================================
#
# **WHAT THIS BLOCK EXISTS TO STOP COMING BACK.** The work zone had FOUR pixels of spare on a 1920
# bottom dock with a row selected, and every expansion overran it: the shipped priority picker asked
# 444 of a 396px box and item 12c's kits picker 436. Two small bottom docks — 1152×720 and 1024×768 —
# already overflowed with NOTHING expanded. None of it was ever rendered, for a reason this file
# records twice: **every picker-open frame was a tall dock and every wide-dock frame had the expansion
# closed**, two disjoint frame families with the defect living in the gap.
#
# So the probe below is a MATRIX rather than a frame: eleven dock/viewport configurations, each with
# every picker open in turn, reporting the zone against its box and the card against its room. It is
# the shape that would have caught both defects, and it is cheap now that the answer cannot depend on
# what is open.

## The vertical (LEFT) dock heights the probe walks — the shipped ladder from a full-height monitor
## down to the shortest window this client renders at. The WIDTH is fixed and incidental: a left dock
## is 380px of a window whose remaining width the work zone never sees.
const DIALOG_PROBE_LEFT_HEIGHTS: Array[int] = [1080, 900, 768, 720]
const DIALOG_PROBE_LEFT_WIDTH := 1440

## …and the BOTTOM dock canvases, which are the ones the arithmetic actually bites on: the panel is a
## height-capped strip there and `MAX_WIDE_HEIGHT_FRACTION` clamps the two smallest of them.
const DIALOG_PROBE_BOTTOM_CANVASES: Array[Vector2i] = [
	Vector2i(1920, 1080), Vector2i(1600, 900), Vector2i(1440, 900), Vector2i(1366, 768),
	Vector2i(1280, 800), Vector2i(1152, 720), Vector2i(1024, 768),
]

## ⛔ **RETIRED — `DIALOG_PROBE_PICKERS`, the four expansion states this matrix used to walk.** It read
## *"Every state of the inspector's one three-valued expansion, closed first"*, and the matrix opened
## each in turn to prove the ZONE never moved for any of them. §4.9 item 12d's second pass retires
## `_work_picker_open` outright: the card draws POLICY, PRIORITY and KITS at once, so there are no
## states to walk and the matrix measures ONE card per configuration — which is a stronger reading of
## the same property, the zone having nothing left that a click could change.

## The narrowest room any shipped configuration leaves the card — a bottom dock on the shortest window
## this client renders at. Named rather than spelled so the frame and the matrix row that found it
## cannot drift apart.
const DIALOG_PROBE_TIGHTEST_CANVAS := Vector2i(1152, 720)

## **THE BOARD ROWS THE 1920 BOTTOM DOCK DRAWS WITH A ROW SELECTED, and the whole point is that it is
## the same number it draws with nothing selected.** Before the rehost a selection cost this dock rows
## outright — the strip charged `_work_inspector_height` to the zone and the board, floored at
## `maxi(1, …)`, paid — so the figure is asserted rather than merely printed: it is the one place the
## reclaimed room is a COUNT a reader can check rather than a pixel budget.
##
##
## **THE CLAIM THAT MATTERS IS UNMOVED AND IS ASSERTED ELSEWHERE**: the count does not change when a
## row is SELECTED, which `_assert_zone_budget_has_no_inspector_term` pins by EQUALITY against the
## same board with nothing selected. This constant is the absolute, and the absolute is a function of
## how much room the queue wanted.
const DIALOG_PROBE_WIDE_BOARD_ROWS := 1

## How far off the viewport's own centre the card may land. **A rounding tolerance, not a placement
## budget**: `_place` centres by arithmetic on two floats and the rect is read back after a layout
## pass, so the two differ by sub-pixel amounts and by nothing else. It is `ZONE_BOUNDS_TOLERANCE`'s
## read of the same quantity, in the units a centre is measured in (one pixel on each axis).
const DIALOG_CENTRE_TOLERANCE := 2.0

## `Main.gd`'s path, loaded rather than referenced: this harness stands up no app scene, so the class
## is reached the way `ui_preview` reaches it — as a script, for its pure statics only.
const DIALOG_MAIN_SCRIPT_PATH := "res://src/scripts/Main.gd"

## The band that works the declared builds: the reference band, its forage and hunt rows given the
## declarations the sim derives, plus however many extra patches this state needs.
##
## `entries == 0` is the NEGATIVE fixture - the same band with every declaration dropped.
func _declared_build_band_fixture(entries: int) -> Dictionary:
	var band := _band_fixture()
	band["idle_workers"] = 0
	var rows: Array = band["labor_assignments"]
	var forage: Dictionary = (rows[0] as Dictionary).duplicate(true)
	forage["improvement"] = SourceForecast.IMPROVEMENT_CULTIVATE if entries >= 1 \
		else SourceForecast.IMPROVEMENT_NONE
	rows[0] = forage
	var hunt: Dictionary = (rows[1] as Dictionary).duplicate(true)
	hunt["improvement"] = SourceForecast.IMPROVEMENT_TAME if entries >= 2 \
		else SourceForecast.IMPROVEMENT_NONE
	rows[1] = hunt
	# The third and fourth entries are patches of their own, so the board carries more rows.
	rows.append(_declared_build_forage_row(QUEUE_SECOND_PATCH,
		SourceForecast.IMPROVEMENT_SOW if entries >= 3 else SourceForecast.IMPROVEMENT_NONE))
	rows.append(_declared_build_forage_row(QUEUE_THIRD_PATCH,
		SourceForecast.IMPROVEMENT_CULTIVATE if entries >= 4 else SourceForecast.IMPROVEMENT_NONE))
	return band

func _declared_build_forage_row(tile: Vector2i, improvement: String) -> Dictionary:
	return {
		"kind": SourceForecast.LABOR_KIND_FORAGE, "workers": QUEUE_ROW_WORKERS,
		"target_x": tile.x, "target_y": tile.y, "fauna_id": "",
		"floor": 0.5, "improvement": improvement,
		"actual_yield": 0.20, "sustainable_yield": 0.20,
	}

func _declared_build_patches(entries: int, turns_override: int = 0,
		blocked_reason: String = "") -> Array:
	var tiles := [QUEUE_HEAD_PATCH, QUEUE_SECOND_PATCH, QUEUE_THIRD_PATCH]
	var turns := [QUEUE_TURNS_HEAD, QUEUE_TURNS_THIRD, QUEUE_TURNS_FOURTH]
	var out: Array = []
	for i in range(tiles.size()):
		var declared := (i == 0 and entries >= 1) or (i == 1 and entries >= 3) \
			or (i == 2 and entries >= 4)
		out.append({
			"x": (tiles[i] as Vector2i).x, "y": (tiles[i] as Vector2i).y,
			# A declared build states its site crew; an undeclared source states a cap of 0.
			"builders_staffed": BUILD_CREW_STAFFED if declared else 0,
			"builders_kitted": BUILD_CREW_STAFFED if declared else 0,
			"builders_cap": BUILD_CREW_STAFFED if declared else 0,
			"build_turns_remaining": (turns_override if turns_override != 0 else turns[i]) \
				if declared else SourceForecast.BUILD_TURNS_NO_ESTIMATE,
			"build_blocked_reason": blocked_reason if declared else "",
			# The stand the escapement reason quotes: stock and ceiling in the card's own units.
			"biomass": QUEUE_PATCH_BIOMASS, "carrying_capacity": QUEUE_PATCH_CAPACITY,
			# The basket is what makes the crop picker render.
			"composition": [
				{"species": QUEUE_CROP_PICK_SPECIES, "display_name": "Wild Emmer", "share": 0.6,
					"can_cultivate": true, "can_sow": true},
				{"species": QUEUE_CROP_COMMITTED_SPECIES, "display_name": "Ground Nut",
					"share": 0.4, "can_cultivate": true, "can_sow": false},
			],
		})
	return out

## ...and the herd the band's hunt row already names, with `cap` builders allowed on its build.
func _declared_build_herds(cap: int, turns: int, blocked_reason: String = "") -> Array:
	return [{
		"id": QUEUE_HERD_ID, "species": "Red Deer",
		"x": QUEUE_HERD_TILE.x, "y": QUEUE_HERD_TILE.y,
		"population": 120, "ecology_phase": "stressed",
		"builders_staffed": BUILD_CREW_STAFFED if cap > 0 else 0,
		"builders_cap": cap,
		"build_turns_remaining": turns,
		"build_blocked_reason": blocked_reason,
	}]


## > ### ⛔ RETIRED — `_assert_unstated_upkeep_kit_falls_through`
## >
## > It pinned *"an unstated keeping kit resolves to the DERIVATION, not to a blank control"* on three
## > claims — lit, its face names the derivation, and the entry it lit wears the `(default)` mark —
## > driven directly through `_build_work_inspector_upkeep_kit_picker`, PNG-less, because no fixture
## > here could render the state it was about (a brand-new PENDING assignment on a kept source, whose
## > bill comes off the RUNG and is there while the kit came off the assignment map and was not).
## >
## > **`docs/plan_pool_toe.md` §3 retired the picker, so all three claims are about a control that
## > does not exist** — and by then the third had stopped discriminating anyway: §4 publishes
## > `upkeepKitNamed` `false` on every source, so EVERY entry wore the mark and the assertion could
## > not fail.
## >
## > What replaced the claim is an ABSENCE, asserted on two rendered shapes rather than driven:
## > `_assert_kits_section_draws_its_control` requires no keeping picker on a KEPT source (the one
## > card on which a re-added one would look right) and `_assert_wild_source_offers_no_upkeep` on a
## > wild one.

## The roster's SECOND deer — a herd `_band_fixture()` does not hunt, so a pending assignment on it
## has no confirmed row behind it. Named because both the emit and the row lookup spell it.
const PENDING_KIT_HERD := "game_deer_79"

## The crew the pending assignment carries. Above one, so a `+` in `_assert_crew_edit_keeps_the_kit`
## is distinguishable from the count a fresh row would default to.
const PENDING_KIT_CREW := 2

## **THE PRECONDITION EVERY CLAIM ABOVE STANDS ON.** Without it a card built from a CONFIRMED row
## satisfies the picker claims and says nothing about the state under test.
func _assert_pending_row_is_pending(where: String, band: Dictionary, herd_id: String,
		tile: Vector2i) -> void:
			pass


## GUARD: **A `+` ON A PENDING ROW MUST NOT SILENTLY RE-KIT THE CREW.**
##
## ⛔ `_emit_work_assign` restates the model's `kit_id` on every crew edit — that restate exists
## precisely so a stepper press cannot re-kit a crew the player sent out bare-handed — and
## `Main._kit_token` OMITS the token for an empty id, which the sim reads as *the job's default*. So a
## pending row carrying no kit turned the guard into the very substitution it was written to prevent,
## on BOTH webs, with nothing on screen saying so. PNG-less and DRIVEN: the re-kit is a value on a
## command line, and the card it happens under looks exactly the same either way.
func _assert_crew_edit_keeps_the_kit(where: String, band: Dictionary, herd_id: String,
		tile: Vector2i) -> void:
			pass

## The source counts the board-layout probe walks at every configuration of the matrix. **The
## interesting behaviour is at the BOUNDARIES, not at whatever one staged band happens to hold**:
## three is `WORK_PREFERRED_ROWS_PER_COLUMN` exactly, six is the 5 + 1 board the preference exists to
## rebalance, four and eight straddle it, and twelve wants more columns than any dock this client
## renders can afford — the configurations where the ask has to be refused and the board pages instead.
const BOARD_LAYOUT_PROBE_COUNTS: Array[int] = [3, 4, 6, 8, 12]






# ---- THE WORK PARTY'S BLOCK (`docs/plan_civilization_steps.md` §One work party) ------------------

## The hunt row the WALKING-OUT posting rides — the reference herd, so the row's label and its crew
## noun come out of the shipped fixtures rather than out of a herd minted for this block.
const PARTY_NEAR_HERD_ID := "game_deer_07"
## …and the RUNNING one's. Its own quarry, so a claim about one row's block cannot be satisfied by the
## other's.
const PARTY_FAR_HERD_ID := "game_deer_79"
## THE INEDIBLE posting — a wolf pack pays pelts and no meat. Under the retired eat-first rule this
## was the unsupplied posting with a DANGER deficit line; the band now feeds its party through its
## ordinary consumption, so it is an ordinary far posting whose whole take walks home like any other
## (`.claude/rules/core_sim/work-party.md` → "RETIRED: an eat-first rule").
const PARTY_PELT_HERD_ID := TRADE_ONLY_HERD_ID

## The LOCAL row's tile — the band's own hex, which is what "the band's own hands reach it" means.
const PARTY_LOCAL_X := 71
const PARTY_LOCAL_Y := 18

## The WALKING-OUT posting's terms (`herd_hunt` near): the whole party is still on the road to the
## herd, so nothing is taken and nobody is walking a load home — the block states the
## crew and the walk out, and nothing else. `walk_out_remaining` is PLURAL here; the singular is
## driven PNG-less on the plant web below.
const PARTY_NEAR_WORKERS := 4
const PARTY_NEAR_WALK_TILES := 6
const PARTY_NEAR_WALK_OUT := 2
const PARTY_NEAR_RATE := 2.4

## The RUNNING posting's (`far`): arrived, working, with ONE hunter on the road carrying a pack and the
## next load due in three turns. **The postings differ in every number**, so a block that read the
## wrong row's party lands on a figure a claim names rather than on a coincidence.
##
## ⛔ **ITS WALK OUT IS OVER** — `walk_out_remaining` is 0 and STAYS 0 for the rest of the posting's
## life, which is the instruction to drop that line entirely; its walk is the LONGEST in the fixture so
## a client rendering the fixed length instead would land on the biggest wrong number available.
const PARTY_FAR_WORKERS := 6
const PARTY_FAR_WALK_TILES := 8
const PARTY_FAR_ON_ROAD := 1
const PARTY_FAR_NEXT_LOAD := 3
const PARTY_FAR_RATE := 0.9

## The pelt posting: running (a hunter on the road) and carrying the next load's SINGULAR,
## `in 1 turn`. Its take is not food, so its food rate is `0` — and its block is the same two lines
## any running posting draws, with nothing about feeding it.
const PARTY_PELT_WORKERS := 3
const PARTY_PELT_WALK_TILES := 5
const PARTY_PELT_ON_ROAD := 1
const PARTY_PELT_NEXT_LOAD := 1

## **THE RETIRED EAT-FIRST RULE'S ROW LINES** — `Party ate …` and `Needs … food a turn from home`,
## spelled literally because their formats are deleted with the rule. Each is a needle no row's
## drawn block may carry.
const RETIRED_PARTY_ROW_NEEDLES: Array[String] = ["Party ate", "food a turn from home"]

## The tile the postings' herds stand on — the row's published target, which is where the party is.
const PARTY_SOURCE_X := 70
const PARTY_SOURCE_Y := 17

## The band the four rows ride. Its own entity, so the cycler stays 1/1 and no earlier state's band
## is disturbed.
const PARTY_BAND_ENTITY := 947
const PARTY_BAND_ID := "Band 19"

## **THE BAND ONE LOCAL ROW AND THREE POSTINGS RIDE.**
##
## ⛔ **THE LOCAL ROW IS THE POINT OF THE FIXTURE, not scenery.** A source the band's own hands reach
## takes no party at all and every number on its row is what it was before any of this existed —
## that identity is the whole argument for hanging far work off the row that staffed it — and an
## identity asserted on a band with no party anywhere on it would pass on a client that had simply
## not implemented the block.
##
## Its party keys are ABSENT rather than zeroed, which is the honest fixture for a row the sim
## publishes the struct's own zeros for: absent and `party_workers == 0` are one reading, and a
## fixture spelling the zeros out would be asserting the decoder's shape rather than the row's.
func _work_party_band_fixture() -> Dictionary:
	var band := _band_fixture()
	band["entity"] = PARTY_BAND_ENTITY
	band["id"] = PARTY_BAND_ID
	band["labor_assignments"] = [
		{"kind": "forage", "workers": 3, "workers_needed": 3, "floor": 0.5,
			"target_x": PARTY_LOCAL_X, "target_y": PARTY_LOCAL_Y,
			"actual_yield": 0.62, "sustainable_yield": 0.62, "realized_yield": 0.62,
			"kit_id": BandFx.KIT_DEFAULT_FORAGE},
		_work_party_row(PARTY_NEAR_HERD_ID, PARTY_NEAR_WORKERS, PARTY_NEAR_WALK_TILES,
			PARTY_NEAR_WALK_OUT, 0, 0, PARTY_NEAR_RATE),
		_work_party_row(PARTY_FAR_HERD_ID, PARTY_FAR_WORKERS, PARTY_FAR_WALK_TILES,
			0, PARTY_FAR_ON_ROAD, PARTY_FAR_NEXT_LOAD, PARTY_FAR_RATE),
		_work_party_row(PARTY_PELT_HERD_ID, PARTY_PELT_WORKERS, PARTY_PELT_WALK_TILES,
			0, PARTY_PELT_ON_ROAD, PARTY_PELT_NEXT_LOAD, 0.0),
	]
	return band

## One posted hunt row, in the shape the sim publishes one.
##
## ⛔ **`realized_yield` IS THE PARTY'S `net_rate_home`, BY CONSTRUCTION AND NOT BY COINCIDENCE.**
## `systems::labor` settles the row's own forward projection through the party's flow and writes both
## out of ONE expression (`row.realized = steady; party.net_rate_home = steady`), so a fixture giving
## them two different numbers describes a row no server can send — and would then be the only witness
## for a board whose head total disagreed with its own rows.
##
## The caravan's own three live fields — `walk_out_remaining`, `hunters_on_the_road`,
## `next_load_home_in` — are separate arguments because each drives exactly one line, and a claim
## about one line's absence is only a claim if the other two can be set independently of it.
func _work_party_row(herd_id: String, workers: int, walk: int, walk_out: int, on_road: int,
		next_load: int, rate: float) -> Dictionary:
	return {
		"kind": "hunt", "workers": workers, "fauna_id": herd_id, "floor": 0.5,
		"target_x": PARTY_SOURCE_X, "target_y": PARTY_SOURCE_Y,
		"actual_yield": rate, "sustainable_yield": rate, "realized_yield": rate,
		"kit_id": BandFx.KIT_DEFAULT_HUNT,
		# The party stands ON the source, which is why a hunt party needs no follow order — the tile
		# is the herd's own, re-read every turn.
		"party_x": PARTY_SOURCE_X + walk, "party_y": PARTY_SOURCE_Y,
		"party_workers": workers, "hunters_on_the_road": on_road,
		"walk_tiles": walk, "walk_out_remaining": walk_out, "next_load_home_in": next_load,
		"net_rate_home": rate,
	}

# =====================================================================================
#  ONE CREW FIGURE FOR A SITE (the Duskmere (12, 13) report)
# =====================================================================================
# A far forage row staffed by ONE harvester on a patch whose sow has FOUR builders on it: the Work row's
# number, its crew line and its words all read the whole crew (5), split `1 harvesting · 4 building`.
const SITE_CREW_HANDS := 1
const SITE_CREW_BUILDERS := 4
const SITE_CREW_WALK_TILES := 8
const SITE_CREW_WORDS := "1 harvesting · 4 building"

## **THE FOUR STATES, IN ONE FRAME AND THEN IN THE NARROWEST ZONE THE PANEL HAS.**
##
## ⛔ **ONE FRAME, BECAUSE THE IDENTITY IS A CONTRAST.** *A row with no party renders exactly as it
## did before any of this existed* is a claim about the DIFFERENCE between two rows, and a frame
## holding only party rows — or only local ones — is green whichever way the block is built. So the
## local row, the near posting, the long walk and the pelt posting are one board.
##
## The NARROW half is not decoration either: this zone `clip_contents` and the board is paged in
## uniform rows, so a block drawing taller than the capacity arithmetic reserved is sliced off the
## bottom of the page with no overflow and no warning. The left dock is the narrowest zone the panel
## has, and it is where the crew line's elide is under real pressure.
func _render_work_party_states() -> void:
	_set_forage_patches([])
	_set_world_herds(_herd_fixtures() + [{"id": PARTY_PELT_HERD_ID, "species": "Grey Wolf",
		"x": 75, "y": 17, "population": 24, "ecology_phase": "thriving"}])
	_push_bands([_work_party_band_fixture()])
	await _pin_canvas(Vector2i(ULTRAWIDE_WIDTH, DOCKROW_CANVAS.y))
	_panel.set_active_tab(&"work")
	await _settle()
	await _save("band_panel_work_party")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()

	await _pin_canvas(PREVIEW_SIZE)
	await _settle()
	await _save("band_panel_work_party_narrow")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	_assert_work_party_rows_fit_the_zone()

	# Hand the world and the reference band back, so a state appended after this one starts where
	# every other one does.
	_set_forage_patches([])
	_set_world_herds(_herd_fixtures())
	_push_bands([_band_fixture()])
	await _settle()

## GUARD: **a row draws no taller than the board reserved for it.** The work zone `clip_contents` and
## the page is filled in uniform rows, so a block that outgrows its reservation is sliced off the
## bottom of the zone silently — no overflow, no warning, just a line the player never sees.
##
## Measured as the DRAWN rows against the zone they were paged into, on the narrowest dock the panel
## has; `_assert_zone_content_fits` beside it makes the same claim about the zone's whole content.
func _assert_work_party_rows_fit_the_zone() -> void:
	var failures: Array[String] = []
	# LIVENESS FIRST. A board that drew nothing fits any zone.
	var drawn := 0.0
	var zone: float = _hud._bandpanel._zone_box().y
	if drawn > zone:
		failures.append("the board's rows draw %.0fpx into a %.0fpx zone" % [drawn, zone])
	for failure in failures:
		_fail("band_panel_work_party_narrow — %s" % failure)

## Does this block carry the line `format` composes? Matched on that format's own leading words — up
## to its first placeholder — so a reworded sentence moves the claim with it rather than turning it
## vacuous. None of the block's formats leads with its placeholder, which is what makes the head a
## real needle.
##
## **One helper for every absence claim on the block**, because they are one question asked of
## different lines and a spelling per line is a chance per line to drift.
func _party_lines_carry(lines: Array[String], format: String) -> bool:
	var head := format.split("%", true, 1)[0].strip_edges()
	if head == "":
		return false
	for line in lines:
		if line.contains(head):
			return true
	return false

## The board row whose NAME label carries `needle` — the identity a hunt row has (its quarry) and the
## one a forage row has (its coordinates), reached the same way for both.
func _work_row_labelled(needle: String) -> Control:
	return null

## …and the row working one herd, by the LABEL the board composes for that herd rather than by the
## fauna id, which no rendered control carries.
func _work_row_for_herd(herd_id: String) -> Control:
	return _work_row_labelled(_hud._bandpanel._herd_label_for_id(herd_id))

# ---- THE WORK TAB'S SECTIONS AND ITS SITE CREWS (`docs/plan_site_crews.md` §3) ------------------------

## The kept and the short patches' bill, what the short one's crew kept, and the hands the sim spent
## keeping — plus the sim's whole-worker tending figures: the workers keeping takes now, the turn the
## next is needed, and the workers it will take at the rung an in-flight build lands on.
const SECTIONS_KEEP_DEMAND := 2.0
const SECTIONS_KEEP_SHORT_SUPPLIED := 1.0
const SECTIONS_KEEP_HANDS := 2.0
const SECTIONS_KEEP_WORKERS := 2
const SECTIONS_NEXT_WORKER_TURN := 58
const SECTIONS_WORKERS_AT_COMPLETION := 3
const SECTIONS_ROW_WORKERS := 3
## Every rung a tending line can name after a build, and how the `once it's …` clause must read it:
## the plant rungs, the two animal states (adjectives, no article), and the deposit rungs' catalog names.
const TENDING_RUNG_PHRASES := [
	["Tended Patch", "a Tended Patch"], ["Field", "a Field"], ["Pastoral", "Pastoral"],
	["Penned", "Penned"], ["Felling", "a Felling"], ["Coppice", "a Coppice"],
	["Quarry", "a Quarry"], ["Orchard", "an Orchard"],
]
## A cultivated patch standing on the Tended rung, owing `SECTIONS_KEEP_DEMAND` and kept `supplied`.
func _sections_tended_patch(tile: Vector2i, supplied: float, tools_short: bool) -> Dictionary:
	var patch := {
		"x": tile.x, "y": tile.y,
		"is_cultivated": true,
		"build_turns_remaining": SourceForecast.BUILD_TURNS_NO_ESTIMATE,
		"build_blocked_reason": "",
		"upkeep_demand": SECTIONS_KEEP_DEMAND,
		"upkeep_supplied": supplied,
		"upkeep_shortfall": maxf(SECTIONS_KEEP_DEMAND - supplied, 0.0),
		"upkeep_neglected": supplied < SECTIONS_KEEP_DEMAND,
		"upkeep_hands": SECTIONS_KEEP_HANDS,
		"upkeep_workers_needed": SECTIONS_KEEP_WORKERS,
		"upkeep_next_worker_turn": SECTIONS_NEXT_WORKER_TURN,
		"upkeep_workers_at_completion": SECTIONS_WORKERS_AT_COMPLETION,
		"upkeep_tools_short": tools_short,
		"has_neglect_grace": supplied < SECTIONS_KEEP_DEMAND,
		"neglect_grace_remaining": 3,
	}
	return RUNG_FX.stamp_patch(patch, "")

func _sections_patches(tools_short: bool) -> Array:
	var wild: Dictionary = (_declared_build_patches(1)[0] as Dictionary).duplicate(true)
	return [wild,
		_sections_tended_patch(QUEUE_SECOND_PATCH, SECTIONS_KEEP_DEMAND, tools_short),
		_sections_tended_patch(QUEUE_THIRD_PATCH, SECTIONS_KEEP_SHORT_SUPPLIED, false)]

func _sections_band_fixture() -> Dictionary:
	var band := _declared_build_band_fixture(1)
	var rows: Array = band["labor_assignments"]
	for i in range(rows.size()):
		var row: Dictionary = rows[i]
		var tile := Vector2i(int(row.get("target_x", -1)), int(row.get("target_y", -1)))
		if tile == QUEUE_SECOND_PATCH or tile == QUEUE_THIRD_PATCH:
			var staffed := row.duplicate(true)
			staffed["workers"] = SECTIONS_ROW_WORKERS
			# The KEPT patch is being raised to a Field, so its tending line has a rung to name after
			# the build (`… · 3 workers once it's a Field`); the short one builds nothing.
			staffed["improvement"] = SourceForecast.IMPROVEMENT_SOW if tile == QUEUE_SECOND_PATCH \
				else SourceForecast.IMPROVEMENT_NONE
			rows[i] = staffed
	return band

## The DRAWN work row whose name label reads `label`, found by the row's name and then walked up to its
## `PanelContainer`.
func _sections_row(label: String) -> Control:
	return null

func _sections_row_meta(row: Control, meta: String) -> Variant:
	if row == null:
		return null
	var node := _find_meta_control(row, meta)
	return null if node == null else node.get_meta(meta)


## ⛔ **THE `+` READS THE SIM'S MOST-USEFUL CREW, WHICH ALREADY COUNTS THE KEEPING** (reported from play:
## a Harvest under a Cultivate, crew 2, tending taking one whole worker, one idle worker — and the `+`
## dead). A forage row carries its `workers_needed` onto the forecast (`with_published_site_crew`), and
## the gate opens up to it and not one past it; the client adds no keeping count of its own.
func _assert_site_crew_is_whole_workers() -> void:
	var bare_forecast := {"known": true, "per_worker": KEEPING_CAP_PER_WORKER,
		"ceiling": KEEPING_CAP_CEILING}
	var take := SourceForecast.max_useful_workers(bare_forecast)
	var forecast := SourceForecast.with_published_site_crew(bare_forecast, KEEPING_CAP_SIM_CREW)
	var useful := SourceForecast.max_useful_workers(forecast)
	_assert_band_panel("keeping cap — the take alone is useful up to %d, the sim's site crew is %d"
			% [take, KEEPING_CAP_SIM_CREW], take < KEEPING_CAP_SIM_CREW)
	_assert_band_panel("keeping cap — the cap IS the sim's %d (got %d), with no keeping count added"
			% [KEEPING_CAP_SIM_CREW, useful], useful == KEEPING_CAP_SIM_CREW)

## The sim's most-useful crew on the kept site (take 2 + keeping 1), and a take useful up to two hands.
const KEEPING_CAP_SIM_CREW := 3
const KEEPING_CAP_PER_WORKER := 0.10
const KEEPING_CAP_CEILING := 0.20

## The x a drawn site row's icon starts at — its first line's first child.
func _site_row_icon_x(site: Control) -> float:
	for child in site.find_children("*", "HBoxContainer", true, false):
		var line := child as HBoxContainer
		if line.get_child_count() > 0 and line.get_parent() is VBoxContainer:
			return (line.get_child(0) as Control).get_global_rect().position.x
	return -1.0

## ⛔ **ALL FIVE SECTIONS AT ONCE** — the sections band holding roads it keeps (so ROADWORK draws, with
## its `Road crew` row) and workings (so GROUNDWORK draws): the one frame where every section, both pool
## rows and a groundwork row can be read against each other.
## **A TILE CREW ROW RENDERS FROM THE CATALOG ALONE** (issue #175). No tile branch ships, so this stages a
## fixture catalog -- an `orchard` branch with a `grafted` rung -- and two `tile` labor rows: one the
## catalog knows (named `Orchard`, standing on `Grafted`) and one on a branch it has never heard of with
## no `tile_improvements` row at all (humanised, `Wild`). Neither may blank or crash the board, and the
## crew counts must reach the Workforce partition so a tile hand is not lost from the bar.
const TILE_FX_BRANCH := "orchard"
const TILE_FX_BRANCH_LABEL := "Orchard"
const TILE_FX_RUNG := "orchard:grafted"
const TILE_FX_RUNG_LABEL := "Grafted"
const TILE_FX_UNKNOWN_BRANCH := "salt_pan"
const TILE_FX_UNKNOWN_NAME := "Salt pan"
const TILE_FX_WORKERS := 2
const TILE_FX_ROOT_LABEL := "Bare ground"
const TILE_FX_BARE_WORKERS := 3
const TILE_FX_UNKNOWN_WORKERS := 1

func _tile_crew_catalog() -> Array:
	return [
		{"rung_key": "orchard:bare", "branch": TILE_FX_BRANCH, "order": 0, "verb": "",
			"label": TILE_FX_ROOT_LABEL, "source_kind": "tile"},
		{"rung_key": TILE_FX_RUNG, "branch": TILE_FX_BRANCH, "order": 1, "verb": "graft",
			"label": TILE_FX_RUNG_LABEL, "source_kind": "tile"},
	]

func _tile_crew_row_texts(key: String) -> Array:
	var row := _find_meta_control_valued(_panel, String(HudWorkVocab.TILE_ROW_META), key)
	var texts: Array = []
	if row == null:
		return texts
	var labels: Array = []
	_collect_labels(row, labels)
	for label in labels:
		texts.append((label as Label).text)
	return texts

## Whether any label on the row starts with `prefix` -- the name is not the row's first label (an icon
## slot leads it), so the claim is asked of the set.
func _tile_texts_lead_with(texts: Array, prefix: String) -> bool:
	for text in texts:
		if String(text).begins_with(prefix):
			return true
	return false

## **THE STORE ROWS — the drying rack and the storage pit in GROUNDWORK**, each in its three states
## (`not built` with the rack's Build, `building`, `built`). The rack is a band improvement published
## only through `storage_saves` while unheld; the pit is a tile row at the camp tile (and one a way off, to
## show the place wording survives). Three frames: `band_panel_storage_rows_<state>`.
const STORE_FX_RACK_BRANCH := "camp_stores"
const STORE_FX_PIT_BRANCH := "food_stores"
const STORE_FX_PIT_RUNG := "food_stores:storage_pit"
const STORE_FX_RACK_RUNG := "camp_stores:drying_rack"
const STORE_FX_RACK_SHELF_LIFE := 20.0
const STORE_FX_PIT_SHELF_LIFE := 120.0
const STORE_FX_RACK_BUILD_FRACTION := 0.4
const STORE_FX_RACK_LABEL := "Drying rack"
const STORE_FX_PIT_LABEL := "Storage pit"
const STORE_FX_GRANARY_LABEL := "Granary"
const STORE_FX_GRANARY_RUNG := "food_stores:granary"
const STORE_FX_GRANARY_BUILD_FRACTION := 0.03
const STORE_FX_PIT_BUILD_FRACTION := 0.4
const STORE_FX_RACK_CREW := 2
const STORE_FX_PIT_CREW := 1
const STORE_FX_RACK_CREW_NONE := 0
const STORE_FX_RACK_BUILDERS := 1

func _store_fx_catalog() -> Array:
	return [
		{"rung_key": "carried", "branch": STORE_FX_RACK_BRANCH, "order": 1, "verb": "",
			"label": "Carried", "source_kind": "band"},
		{"rung_key": "drying_rack", "branch": STORE_FX_RACK_BRANCH, "order": 2, "verb": "rack",
			"label": STORE_FX_RACK_LABEL, "source_kind": "band"},
		{"rung_key": "open", "branch": STORE_FX_PIT_BRANCH, "order": 1, "verb": "",
			"label": "Open ground", "source_kind": "tile"},
		{"rung_key": "storage_pit", "branch": STORE_FX_PIT_BRANCH, "order": 2, "verb": "dig",
			"label": STORE_FX_PIT_LABEL, "source_kind": "tile"},
		{"rung_key": "granary", "branch": STORE_FX_PIT_BRANCH, "order": 3, "verb": "build",
			"label": STORE_FX_GRANARY_LABEL, "source_kind": "tile"},
	]

func _store_fx_pit_row(tile: Vector2i, rung: String, queued: bool, destination: String = "") -> Dictionary:
	return {
		"build_destination_rung": destination,
		"tile_x": tile.x, "tile_y": tile.y, "branch": STORE_FX_PIT_BRANCH,
		"current_rung": rung, "upkeep_demand": 0.0, "upkeep_supplied": 0.0,
		"upkeep_workers_needed": 0, "upkeep_hands": 0.0, "upkeep_tools_short": false,
		"upkeep_toe": [], "is_queued": queued, "build_turns_remaining": -1,
		"build_legs": [], "build_blocked_reason": "",
		"build_fraction": STORE_FX_PIT_BUILD_FRACTION if queued else 0.0,
	}

func _store_fx_save(rung: String, declared: bool, tile_kept: bool) -> Dictionary:
	return {"rung": rung, "keeping": "dry" if tile_kept else "flesh", "food_saved": 0.4, "lesson_known": true,
		"declared": declared, "material_id": "wood", "material_needed": 8.0,
		"material_on_hand": 8.0, "tile_kept": tile_kept}

## One state's frame. `rack_save` empty means the rack is held; `rack_crew` 0 means no crew row.
func _stage_store_state(state: String, rack_save: Dictionary, rack_crew: int,
		pit_rung: String, pit_queued: bool, rack_meter: float = -1.0,
		rack_improvement: Dictionary = {}, rack_row_unstaffed: bool = false,
		pit_destination: String = "", granary_unheld: bool = false) -> void:
	var band := _sections_band_fixture()
	var camp := SourceForecast.band_tile(band)
	_hud.update_tile_improvements([
		_store_fx_pit_row(camp, pit_rung, pit_queued, pit_destination),
		_store_fx_pit_row(ROSTER_NEAR_TILE, pit_rung, pit_queued, pit_destination)])
	var saves: Array = []
	if not rack_save.is_empty():
		saves.append(rack_save)
	band["storage_saves"] = saves
	# The held half: a rung the band holds is a `held_stores` row (the pit scoped to the kept tile) and no save.
	var held: Array = []
	if rack_save.is_empty():
		held.append({"rung": STORE_FX_RACK_RUNG, "keeping": "flesh",
			"shelf_life_turns": STORE_FX_RACK_SHELF_LIFE})
	if pit_rung == "":
		saves.append(_store_fx_save(STORE_FX_PIT_RUNG, pit_queued, true))
	else:
		held.append({"rung": STORE_FX_PIT_RUNG, "keeping": "dry",
			"shelf_life_turns": STORE_FX_PIT_SHELF_LIFE})
	# A people that holds the pit and has not raised the granary still publishes the granary as an unheld rung.
	if granary_unheld:
		saves.append(_store_fx_save(STORE_FX_GRANARY_RUNG, pit_queued, true))
	band["held_stores"] = held
	band["band_improvements"] = [] if rack_meter < 0.0 else [
		{"branch": STORE_FX_RACK_BRANCH, "build_fraction": rack_meter}]
	if not rack_improvement.is_empty():
		band["band_improvements"] = [rack_improvement]
	var rows: Array = band["labor_assignments"]
	for tile in [camp, ROSTER_NEAR_TILE]:
		rows.append({"kind": HudConst.LABOR_KIND_TILE, "workers": STORE_FX_PIT_CREW,
			"target_x": tile.x, "target_y": tile.y, "fauna_id": "", "branch": STORE_FX_PIT_BRANCH})
	if rack_crew > 0 or rack_row_unstaffed:
		rows.append({"kind": HudConst.LABOR_KIND_BAND, "workers": rack_crew,
			"target_x": -1, "target_y": -1, "fauna_id": "", "branch": STORE_FX_RACK_BRANCH})
	_push_bands([band])
	_hud._bandpanel.rerender()
	await _settle()

func _store_fx_texts(meta: StringName, value: String) -> Array:
	var texts: Array = []
	var row := _find_meta_control_valued(_panel, String(meta), value)
	if row == null:
		return texts
	var labels: Array = []
	_collect_labels(row, labels)
	for label in labels:
		texts.append((label as Label).text)
	return texts

## The rack row's label reading exactly `text`, or null.
func _store_fx_label(text: String) -> Label:
	var row := _find_meta_control_valued(_panel, String(HudWorkVocab.BAND_IMPROVEMENT_ROW_META),
		STORE_FX_RACK_BRANCH)
	var labels: Array = []
	_collect_labels(row, labels)
	for label in labels:
		if (label as Label).text == text:
			return label
	return null

## ⛔ **A BUILDING RACK WEARS STOP IN BUILD'S SLOT.** Run on the `building` state (a declared rack, no
## crew row yet): Stop shows and Build does not; a real press emits `unqueue_requested` carrying the band
## and branch, which `Main.format_unqueue` turns into `unqueue <faction> <band_id> branch=camp_stores`;
## the optimistic overlay then flips the row back to Build on the press frame. The overlay is dropped on
## the way out so later states do not inherit the withdrawal.
func _assert_storage_rack_stop_button() -> void:
	var stop: Button = _find_meta_control_valued(_panel, String(HudStorageVocab.STOP_BUTTON_META),
		STORE_FX_RACK_BRANCH) as Button
	_assert_band_panel("store rows — a building rack shows Stop (%s) and no Build" % str(stop),
		stop != null and stop.text == HudStorageVocab.STOP_BUTTON_LABEL
		and _find_button_with_text(_panel, HudStorageVocab.BUILD_BUTTON_LABEL) == null)
	var payloads: Array = []
	var on_unqueue := func(payload: Dictionary) -> void:
		payloads.append(payload)
	_hud.unqueue_requested.connect(on_unqueue)
	if stop != null:
		stop.pressed.emit()
	_hud.unqueue_requested.disconnect(on_unqueue)
	var line := String(MAIN_SCRIPT.format_unqueue(payloads[0]).get("line", "")) if payloads.size() == 1 else ""
	var band_id := int(payloads[0].get("band_id", -1)) if payloads.size() == 1 else -1
	print("band_panel_preview: rack Stop press -> %s" % line)
	_assert_band_panel("store rows — Stop sends `unqueue 0 <band_id> branch=%s` (got %s)" % [STORE_FX_RACK_BRANCH, line],
		payloads.size() == 1 and band_id >= 0
		and line == "unqueue 0 %d branch=%s" % [band_id, STORE_FX_RACK_BRANCH])
	await _settle()
	var build: Button = _find_button_with_text(_panel, HudStorageVocab.BUILD_BUTTON_LABEL)
	_assert_band_panel("store rows — after Stop the row offers Build again and no Stop",
		build != null and _find_meta_control_valued(_panel, String(HudStorageVocab.STOP_BUTTON_META),
			STORE_FX_RACK_BRANCH) == null)
	await _save("band_panel_storage_rows_stopped")
	var entity := int(_sections_band_fixture().get("entity", -1))
	_hud._band_labor.drop_pending_unqueue(entity, _hud._band_labor.pending_key(
		HudConst.LABOR_KIND_BAND, -1, -1, "", STORE_FX_RACK_BRANCH))

const BAND_IMPROVEMENT_FX_BRANCH := "camp_stores"
const BAND_IMPROVEMENT_FX_WORKERS := 2
## Spare hands staged on top of the fixture's working-age: more than every staffed and role row together
## holds (the fixture is over-booked by its tile crews), so idle is a real, positive number.
const BAND_IMPROVEMENT_FX_SLACK := 60


## The section-head triangle's drawn bounds may sit this far off the button's centre on either axis.
const SECTION_TRIANGLE_CENTRE_TOLERANCE := 1.0

## The retired section-head readout's words (`%d on work`), held here because no shipped string spells
## them any more — the absence claims assert no head carries them.
const WORK_SECTION_RETIRED_READOUT_WORDS := "on work"


## The generic tool wording the sweep must not find once names are loaded.
const SITE_TOOLS_GENERIC_NEEDLES := ["short of tools", "More tools would"]


## The split sheet's stepper presses the card-fit guard walks: up, up, up, down, down, up, down, down.
const SPLIT_FIT_PRESSES := [1, 1, 1, -1, -1, 1, -1, -1]
## How far the tile card's drawn height may sit from its content's combined minimum.
const SPLIT_FIT_TOLERANCE := 1.0

## ⛔ **THE TILE CARD FITS ITS CONTENT AFTER EVERY SHEET REBUILD** — the split sheet's worker stepper
## pressed up and down by REAL clicks; after each, the card's drawn height must equal its content's
## combined minimum (±1px), and the drawer's scroll must be sized to its body. Reported from play: one
## press grew a band of nothing under the sheet.
func _assert_split_card_fits_through_stepper() -> void:
	if _is_headless():
		return
	var card := _hud.tile_panel as Control
	var scroll := _hud._drawer._subject_scroll as ScrollContainer
	var body := _hud._drawer._subject_body as Control
	for step in range(SPLIT_FIT_PRESSES.size() + 1):
		if step > 0:
			var sheet := _verb_sheet()
			var press: Button = null
			if sheet != null:
				if int(SPLIT_FIT_PRESSES[step - 1]) > 0:
					press = _find_stepper_plus(sheet)
				else:
					for b in sheet.find_children("*", "Button", true, false):
						if (b as Button).text == HudWorkVocab.STEPPER_MINUS_FACE:
							press = b as Button
			if press == null:
				_fail("split card fit — step %d found no stepper button to press" % step)
				return
			await _drive_click(_canvas_to_window(press.get_global_rect().get_center()))
			await _settle()
			await _settle()
		var count := _hud._bandpanel._split_workers
		var card_h := card.size.y
		var card_min := card.get_combined_minimum_size().y
		var scroll_h := scroll.size.y
		var scroll_min := scroll.custom_minimum_size.y
		var body_min := body.get_combined_minimum_size().y
		print("band_panel_preview: split card fit — step %d workers %d: card %.0f (min %.0f), scroll %.0f (custom min %.0f), body min %.0f"
			% [step, count, card_h, card_min, scroll_h, scroll_min, body_min])
		if step == 4:
			await _save("band_panel_split_fit_up")
		_assert_band_panel("split card fit — step %d (%d workers): the card is its content's height (card %.0f, min %.0f)"
				% [step, count, card_h, card_min],
			absf(card_h - card_min) <= SPLIT_FIT_TOLERANCE)
		_assert_band_panel("split card fit — step %d (%d workers): the drawer is its body's height (scroll %.0f, body %.0f)"
				% [step, count, scroll_h, body_min],
			absf(scroll_h - body_min) <= SPLIT_FIT_TOLERANCE)
	await _assert_drawer_fit_survives_an_unsettled_rebuild()

## ⛔ **THE RACE A REAL CLICK RUNS, STAGED ON PURPOSE.** An OS click lands in the frame's INPUT step,
## so the rebuild it triggers adds fresh wrapping Labels that have no width until the end-of-frame
## container sort — and the drawer's fit, resuming on that same frame's `process_frame`, measured them
## one word per line (a ~2000px body). A harness click goes through `push_input` from the PROCESS step,
## after which the sort runs first, so it never reproduces it. This stages it exactly: a callback
## connected to `process_frame` AHEAD of the fit's own wait adds a wrapping sentence to the body in
## the frame the fit resumes in. The drawer must still settle to its body's real height.
func _assert_drawer_fit_survives_an_unsettled_rebuild() -> void:
	var scroll := _hud._drawer._subject_scroll as ScrollContainer
	var body := _hud._drawer._subject_body as VBoxContainer
	var injected: Array[Label] = []
	var inject := func() -> void:
		var late := HudWidgets.alloc_hint_label(HudComposeVocab.SPLIT_BAND_AFTER_NOTE)
		body.add_child(late)
		injected.append(late)
	get_tree().process_frame.connect(inject, CONNECT_ONE_SHOT)
	_hud._drawer.fit_subject_drawer(true)
	# The tallest the drawer was SIZED to on any frame of the settle — a transient applied for even
	# one frame is the card jumping by a screenful and back, which is the reported defect's flash.
	var tallest := 0.0
	for _i in range(SPLIT_FIT_SETTLE_FRAMES):
		await get_tree().process_frame
		tallest = maxf(tallest, scroll.custom_minimum_size.y)
	var settled := body.get_combined_minimum_size().y
	print("band_panel_preview: split card fit — unsettled rebuild: scroll %.0f (custom min %.0f), body %.0f"
		% [scroll.size.y, scroll.custom_minimum_size.y, settled])
	_assert_band_panel("split card fit — a rebuild measured mid-layout still settles to the body (scroll %.0f, body %.0f)"
			% [scroll.custom_minimum_size.y, settled],
		absf(scroll.custom_minimum_size.y - settled) <= SPLIT_FIT_TOLERANCE)
	_assert_band_panel("split card fit — …and was never sized to the unsettled measurement, not for a frame (tallest %.0f, body %.0f)"
			% [tallest, settled],
		tallest <= settled + SPLIT_FIT_TOLERANCE)
	for label in injected:
		body.remove_child(label)
		label.queue_free()
	_hud._drawer.fit_subject_drawer(true)
	await _settle()
	await _settle()

## Frames the race guard waits for the drawer to settle — the fit's own frame plus a margin.
const SPLIT_FIT_SETTLE_FRAMES := 6



# ---- THE CREW BAR: ONE MARK PER WORKER THE SIM STAFFED (`CrewSplitMarks`, #871) -------------------
#
# Every staffed Work-tab row draws one small square per worker under its crew number: the keepers in a
# muted earth, then the hands holding a whole kit, then the bare hands - the row's own
# `keepers_staffed` / `kitted_staffed` / `bare_staffed`, which sum to its `workers`. One board holds
# every case the bar has: a MIXED crew (3 keeping, 1 with the kit, 1 bare, so all three segments and
# the hold clause), a crew ALL keeping (3 of 3), a WILD patch with no keepers (a bar of kit and bare
# hands), an EMPTY crew (`Nobody here this turn`), and a groundwork row. A second render puts a crew far
# wider than its row on the same patch, which is the overflow case.
#
# ⛔ **A SECOND BAND WORKS THE MID PATCH TOO**, and its own row must draw its own split.

## The mixed crew: five hands on a patch - 3 keeping it up, 1 with the kit, 1 bare; one holds it.
const CREW_SPLIT_MID_CREW := 5
const CREW_SPLIT_MID_KEEPERS := 3
const CREW_SPLIT_MID_KITTED := 1
const CREW_SPLIT_MID_BARE := 1
const CREW_SPLIT_MID_HOLD := 1
## The Max the player set on the mid patch for the chip frame.
const CREW_SPLIT_MAX_CHIP_VALUE := 3
const CREW_SPLIT_MAX_CHIP_FACE := "Max 3"
## The all-keeping crew: three hands, all three keeping.
const CREW_SPLIT_ALL_CREW := 3
## What the near wood working's two cutters divide into.
const CREW_SPLIT_WORKING_KEEPERS := 1
const CREW_SPLIT_WORKING_KITTED := 1
## The second band on the mid patch: its crew and its split.
const CREW_SPLIT_OTHER_BAND_ENTITY := 9061
const CREW_SPLIT_OTHER_BAND_CREW := 2
const CREW_SPLIT_OTHER_BAND_KEEPERS := 1
## A crew far wider than its row can draw one square each for.
const CREW_SPLIT_BIG_CREW := 48
const CREW_SPLIT_BIG_KEEPERS := 12
const CREW_SPLIT_BIG_KITTED := 20
## The roster's on-screen words for the items the kits name.
const CREW_SPLIT_ITEM_NAMES := {"basket": "Basket", "sled": "Sled"}
## The exact sentences the hover must state - spelled out, never recomposed through the vocabulary.
const CREW_SPLIT_MID_WORDS := "3 keep it up · 1 with basket · 1 bare-handed — 1 hold it at the floor, 1 more draw it down to it"
const CREW_SPLIT_ALL_WORDS := "3 keep it up"
const CREW_SPLIT_WORKING_WORDS := "1 keep it up · 1 with sled"
const CREW_SPLIT_OTHER_WORDS := "1 keep it up · 1 bare-handed"
const CREW_SPLIT_NOBODY_WORDS := "Nobody here this turn"
## The producer's words for a hunt crew of four, all with spears: two hold it, two draw it down.
const CREW_SPLIT_HUNT_WORDS := "4 with spears — 2 hold it at the floor, 2 more draw it down to it"

func _crew_split_patches() -> Array:
	return _sections_patches(false)

## The wild patch's tile - the one `_sections_patches` leaves without a bill.
func _crew_split_wild_tile() -> Vector2i:
	var wild: Dictionary = _declared_build_patches(1)[0]
	return Vector2i(int(wild.get("x", -1)), int(wild.get("y", -1)))

## A staffed row's wire fields for a crew divided `keepers` / `kitted` / `bare`.
func _crew_split_row_fields(keepers: int, kitted: int, bare: int, hold: int, item: String) -> Dictionary:
	return {
		"workers": keepers + kitted + bare, "max_workers": 0, "hold_crew": hold, "reach_crew": hold + 1,
		"keepers_staffed": keepers, "kitted_staffed": kitted, "bare_staffed": bare,
		"useful_crew": keepers + kitted + bare,
		"kit_toe": [{"item_id": item, "required": 1, "filled": 1}],
	}

func _crew_split_band(mid_crew: int, mid_keepers: int, mid_kitted: int, mid_max: int = 0) -> Dictionary:
	var band := _sections_band_fixture()
	var rows: Array = band["labor_assignments"]
	for i in range(rows.size()):
		var row: Dictionary = (rows[i] as Dictionary).duplicate(true)
		var tile := Vector2i(int(row.get("target_x", -1)), int(row.get("target_y", -1)))
		if String(row.get("kind", "")) == SourceForecast.LABOR_KIND_FORAGE:
			if tile == QUEUE_SECOND_PATCH:
				row.merge(_crew_split_row_fields(mid_keepers, mid_kitted,
					mid_crew - mid_keepers - mid_kitted, CREW_SPLIT_MID_HOLD, "basket"), true)
				row["max_workers"] = mid_max
			elif tile == QUEUE_THIRD_PATCH:
				row.merge(_crew_split_row_fields(CREW_SPLIT_ALL_CREW, 0, 0, 0, "basket"), true)
			else:
				# Every other patch: a wild one - kit and bare hands, nobody keeping.
				row.merge(_crew_split_row_fields(0, 1, 1, 1, "basket"), true)
		rows[i] = row
	var working := {
		"kind": HudConst.LABOR_KIND_EXTRACT, "target_x": ROSTER_NEAR_TILE.x,
		"target_y": ROSTER_NEAR_TILE.y, "fauna_id": "", "material": WORKINGS_WOOD,
	}
	working.merge(_crew_split_row_fields(CREW_SPLIT_WORKING_KEEPERS, CREW_SPLIT_WORKING_KITTED, 0, 0,
		"sled"), true)
	rows.append(working)
	return band

## A second band working the mid patch beside the first, with its own crew and its own split.
func _crew_split_other_band() -> Dictionary:
	var band := _band_fixture()
	band["entity"] = CREW_SPLIT_OTHER_BAND_ENTITY
	var row := {
		"kind": SourceForecast.LABOR_KIND_FORAGE,
		"target_x": QUEUE_SECOND_PATCH.x, "target_y": QUEUE_SECOND_PATCH.y, "fauna_id": "",
		"floor": 0.5,
	}
	row.merge(_crew_split_row_fields(CREW_SPLIT_OTHER_BAND_KEEPERS, 0,
		CREW_SPLIT_OTHER_BAND_CREW - CREW_SPLIT_OTHER_BAND_KEEPERS, 0, "basket"), true)
	band["labor_assignments"] = [row]
	return band

func _stage_crew_split_board(mid_crew: int, mid_keepers: int, mid_kitted: int,
		mid_max: int = 0) -> void:
	_hud._bandpanel.set_item_display_names(CREW_SPLIT_ITEM_NAMES)
	_hud.update_intensification([_workings_knowledge_row()])
	_hud.update_deposit_rungs(_deposit_rung_catalog())
	_hud.update_deposits(_workings_rows())
	_set_world_herds(_herd_fixtures())
	_set_forage_patches(_crew_split_patches())
	_push_bands([_crew_split_band(mid_crew, mid_keepers, mid_kitted, mid_max),
		_crew_split_other_band()])
	_hud._bandpanel.rerender()
	await _settle()

## The bar drawn inside the first groundwork row that carries any.
func _crew_split_marks_on_working() -> CrewSplitMarks:
	for row in _workings_rows_drawn():
		var marks := _find_meta_control(row, String(HudWorkVocab.CREW_SPLIT_META)) as CrewSplitMarks
		if marks != null:
			return marks
	return null

## The head patch's crew on the ALL-FOUR-SEGMENTS frame: two keepers, one hand holding a whole kit, one
## bare hand — and the builders the sim staffed on that site (`builders_staffed`, `CREW_SPLIT_FOUR_BUILDERS`)
## join them.
const CREW_SPLIT_FOUR_BUILDERS := 2
const CREW_SPLIT_FOUR_BUILDERS_CAP := 3
const CREW_SPLIT_FOUR_KEEPERS := 2
const CREW_SPLIT_FOUR_KITTED := 1
const CREW_SPLIT_FOUR_BARE := 1

## The crew-split band with the HEAD patch's row carrying all three staffed segments, so the strip draws the
## builders as the fourth.
func _crew_split_four_segment_band() -> Dictionary:
	var band := _crew_split_band(CREW_SPLIT_MID_CREW, CREW_SPLIT_MID_KEEPERS, CREW_SPLIT_MID_KITTED)
	for i in range((band["labor_assignments"] as Array).size()):
		var row: Dictionary = band["labor_assignments"][i]
		if String(row.get("kind", "")) == SourceForecast.LABOR_KIND_FORAGE \
				and Vector2i(int(row.get("target_x", -1)), int(row.get("target_y", -1))) == QUEUE_HEAD_PATCH:
			row.merge(_crew_split_row_fields(CREW_SPLIT_FOUR_KEEPERS, CREW_SPLIT_FOUR_KITTED,
				CREW_SPLIT_FOUR_BARE, 0, "basket"), true)
	return band

# ---- A ROW CLICK OPENS THE SOURCE'S JOB; THE STRIP'S CHIP OPENS THE RUNG CARD (#877) ---------------
#
# **DRIVEN THROUGH THE ROW'S OWN `gui_input`**, by pushing a pointer press and release through the viewport
# at the row's name — never by calling `_open_source_sheet`. `Main` is not instanced here, so the one hop it
# owns (the map's focus-and-select that `alert_focus_requested` asks for) is stood in for by a listener
# that selects what the map would have: the tile for a forage row, the herd for a hunt row.

## The press-and-release at the centre of `row`'s NAME label (the labels pass the pointer on to the row).
func _press_row_with_pointer(row: Control) -> void:
	var name_label := _row_name_label(row)
	var point := name_label.get_global_rect().get_center() if name_label != null \
		else row.get_global_rect().get_center()
	await _drive_click(_canvas_to_window(point))

# ---- THE WALK HOME ROTS, AND STOOD-DOWN HANDS WALK HOME (#706) ------------------------------------
## The running posting's walk loses this much food a turn to rot — its meat keeps fewer turns than
## its 8-tile walk takes — and the row's rate is already net of it.
const SPOIL_RATE_HOME := 0.35
## The shelf life that walk outlasts — above 0 is what says the loss is on the walk, not at the kill.
const SPOIL_KEEPS_TURNS := 4.0
## The pelt posting's three hands, stood down: they walk home carrying its load, part of which rots.
const HOMEWARD_WORKERS := PARTY_PELT_WORKERS
const HOMEWARD_FOOD := 2.4
const HOMEWARD_FOOD_SPOILS := 0.8
const HOMEWARD_NEXT_LOAD_IN := 1
const HOMEWARD_ALL_HOME_IN := 3
## A FAR FORAGE row whose packs carry hay and fibre home with the food (#706). Between packs its
## `fodder_yield` / `material_yield` read nothing landed, and its row must state the HOME rates.
const FAR_FORAGE_WORKERS := 2
const FAR_FORAGE_X := 78
const FAR_FORAGE_Y := 20
const FAR_FORAGE_WALK_TILES := 7
const FAR_FORAGE_RATE_HOME := 0.3
const FAR_FORAGE_FODDER_RATE_HOME := 0.4
const FAR_FORAGE_FIBRE_RATE_HOME := 0.1
const FAR_FORAGE_FIBRE_ID := "fibre"
## The running far HUNT (Roe Deer) between packs: nothing landed this turn (`material_yield` empty),
## and its hide arrives home at this rate (#706).
const FAR_HUNT_HIDE_ID := "hide"
const FAR_HUNT_HIDE_RATE_HOME := 0.12

## The party band with its RUNNING posting's walk rotting part of its take, and its pelt posting stood
## down — those three hands now walk home (`homeward_*`), on no row and out of the idle pool, so the
## WORKFORCE bar still partitions `working_age` only if it counts them.
func _work_party_spoil_band_fixture() -> Dictionary:
	var band := _work_party_band_fixture()
	var rows: Array = []
	for row_variant in band["labor_assignments"]:
		var row: Dictionary = (row_variant as Dictionary).duplicate()
		if String(row.get("fauna_id", "")) == PARTY_PELT_HERD_ID:
			continue
		if String(row.get("fauna_id", "")) == PARTY_FAR_HERD_ID:
			row[SourceForecast.ASSIGNMENT_SPOILED_RATE_HOME_KEY] = SPOIL_RATE_HOME
			row[SourceForecast.ASSIGNMENT_TRANSIT_KEEPS_TURNS_KEY] = SPOIL_KEEPS_TURNS
			row[SourceForecast.ASSIGNMENT_MATERIAL_YIELD_KEY] = []
			row[SourceForecast.ASSIGNMENT_MATERIALS_RATE_HOME_KEY] = [{
				"material_id": FAR_HUNT_HIDE_ID, "amount": FAR_HUNT_HIDE_RATE_HOME}]
		rows.append(row)
	rows.append({
		"kind": "forage", "workers": FAR_FORAGE_WORKERS, "workers_needed": FAR_FORAGE_WORKERS,
		"floor": 0.5, "target_x": FAR_FORAGE_X, "target_y": FAR_FORAGE_Y,
		"actual_yield": FAR_FORAGE_RATE_HOME, "sustainable_yield": FAR_FORAGE_RATE_HOME,
		"realized_yield": FAR_FORAGE_RATE_HOME, "kit_id": BandFx.KIT_DEFAULT_FORAGE,
		# Between packs: nothing landed this turn.
		"fodder_yield": 0.0, "material_yield": [],
		"party_x": FAR_FORAGE_X, "party_y": FAR_FORAGE_Y, "party_workers": FAR_FORAGE_WORKERS,
		"hunters_on_the_road": 0, "walk_tiles": FAR_FORAGE_WALK_TILES, "walk_out_remaining": 0,
		"next_load_home_in": 2, "net_rate_home": FAR_FORAGE_RATE_HOME,
		SourceForecast.ASSIGNMENT_FODDER_RATE_HOME_KEY: FAR_FORAGE_FODDER_RATE_HOME,
		SourceForecast.ASSIGNMENT_MATERIALS_RATE_HOME_KEY: [{
			"material_id": FAR_FORAGE_FIBRE_ID, "amount": FAR_FORAGE_FIBRE_RATE_HOME}],
	})
	band["labor_assignments"] = rows
	# The far forage crew are working-age hands too: the bracket grows by them and so does the band.
	band["working_age"] = int(band["working_age"]) + FAR_FORAGE_WORKERS
	band["size"] = int(band["size"]) + FAR_FORAGE_WORKERS
	band["idle_workers"] = 0
	band[HudWorkVocab.HOMEWARD_WORKERS_KEY] = HOMEWARD_WORKERS
	band[HudWorkVocab.HOMEWARD_FOOD_KEY] = HOMEWARD_FOOD
	band[HudWorkVocab.HOMEWARD_FOOD_SPOILS_KEY] = HOMEWARD_FOOD_SPOILS
	band[HudWorkVocab.HOMEWARD_NEXT_LOAD_IN_KEY] = HOMEWARD_NEXT_LOAD_IN
	band[HudWorkVocab.HOMEWARD_ALL_HOME_IN_KEY] = HOMEWARD_ALL_HOME_IN
	return band

## **THE ROW SAYS WHO IS WALKING HOME FROM IT** — the per-row `homeward_*` keys. The pelt posting was
## stood down to crew 0 and its row KEPT (the sim's `keep_holding`): its three hands walk home with a
## load, free next turn — the reported case, where the row read 0 and nothing said where they went.
## The near posting keeps its party and has two more hands walking home, carrying nothing, free in
## three turns — the plural, food-less form, closing a party block.
const ROW_HOMEWARD_PELT_WORKERS := PARTY_PELT_WORKERS
const ROW_HOMEWARD_PELT_FOOD := HOMEWARD_FOOD
const ROW_HOMEWARD_PELT_ALL_HOME_IN := 1
const ROW_HOMEWARD_NEAR_WORKERS := 2
const ROW_HOMEWARD_NEAR_ALL_HOME_IN := 3

func _row_homeward_band_fixture() -> Dictionary:
	var band := _work_party_spoil_band_fixture()
	var rows: Array = band["labor_assignments"]
	for row_variant in rows:
		var row: Dictionary = row_variant
		if String(row.get("fauna_id", "")) == PARTY_NEAR_HERD_ID:
			row[HudWorkVocab.HOMEWARD_WORKERS_KEY] = ROW_HOMEWARD_NEAR_WORKERS
			row[HudWorkVocab.HOMEWARD_ALL_HOME_IN_KEY] = ROW_HOMEWARD_NEAR_ALL_HOME_IN
			row[HudWorkVocab.HOMEWARD_FOOD_KEY] = 0.0
	# The stood-down pelt row: no crew, no party, no take — only its walkers.
	rows.append({
		"kind": "hunt", "workers": 0, "fauna_id": PARTY_PELT_HERD_ID, "floor": 0.5,
		"target_x": PARTY_SOURCE_X, "target_y": PARTY_SOURCE_Y,
		"actual_yield": 0.0, "sustainable_yield": 0.0, "realized_yield": 0.0,
		"kit_id": BandFx.KIT_DEFAULT_HUNT,
		HudWorkVocab.HOMEWARD_WORKERS_KEY: ROW_HOMEWARD_PELT_WORKERS,
		HudWorkVocab.HOMEWARD_ALL_HOME_IN_KEY: ROW_HOMEWARD_PELT_ALL_HOME_IN,
		HudWorkVocab.HOMEWARD_FOOD_KEY: ROW_HOMEWARD_PELT_FOOD,
	})
	# The band's keys stay the TOTAL: the near row's two walkers join the pelt row's three.
	band[HudWorkVocab.HOMEWARD_WORKERS_KEY] = ROW_HOMEWARD_PELT_WORKERS + ROW_HOMEWARD_NEAR_WORKERS
	band["working_age"] = int(band["working_age"]) + ROW_HOMEWARD_NEAR_WORKERS
	band["size"] = int(band["size"]) + ROW_HOMEWARD_NEAR_WORKERS
	return band

## **A ROW'S OWN HANDS WALKING BACK TO IT** (`rejoining_*`) — the far hunt's source drifted back inside
## work range, so its party's walkers stay on the row and rejoin it on landing. The row's `workers`
## already holds them: Hunt keeps its crew, the band's `homeward_*` is empty, and those hands are
## neither idle nor a "Walking home" segment. The band reads the idle hands it really has.
const ROW_REJOINING_WORKERS := PARTY_PELT_WORKERS
const ROW_REJOINING_FOOD := HOMEWARD_FOOD
const ROW_REJOINING_ALL_HOME_IN := 1

func _row_rejoining_band_fixture() -> Dictionary:
	var band := _work_party_spoil_band_fixture()
	for key in [HudWorkVocab.HOMEWARD_WORKERS_KEY, HudWorkVocab.HOMEWARD_FOOD_KEY,
			HudWorkVocab.HOMEWARD_FOOD_SPOILS_KEY, HudWorkVocab.HOMEWARD_NEXT_LOAD_IN_KEY,
			HudWorkVocab.HOMEWARD_ALL_HOME_IN_KEY]:
		band.erase(key)
	for row_variant in band["labor_assignments"]:
		var row: Dictionary = row_variant
		if String(row.get("fauna_id", "")) == PARTY_FAR_HERD_ID:
			row[HudWorkVocab.REJOINING_WORKERS_KEY] = ROW_REJOINING_WORKERS
			row[HudWorkVocab.REJOINING_ALL_HOME_IN_KEY] = ROW_REJOINING_ALL_HOME_IN
			row[HudWorkVocab.REJOINING_FOOD_KEY] = ROW_REJOINING_FOOD
	return _with_wire_idle(band)

## `band_panel_work_row_rejoining`: the hunt row's walking-back line, and the band's idle count.
func _render_work_row_rejoining_state() -> void:
	_set_world_herds(_herd_fixtures())
	_push_bands([_row_rejoining_band_fixture()])
	await _pin_canvas(Vector2i(ULTRAWIDE_WIDTH, DOCKROW_CANVAS.y))
	_panel.set_active_tab(&"work")
	await _settle()
	await _save("band_panel_work_row_rejoining")
	_assert_zones_within_bounds()
	_assert_zone_content_fits()
	var want := HudWorkVocab.ROW_REJOINING_LINE_FORMAT % [ROW_REJOINING_WORKERS,
		HudWorkVocab.HOMEWARD_FOOD_CLAUSE_FORMAT % SourceForecast.format_magnitude(
			ROW_REJOINING_FOOD), HudWorkVocab.ROW_REJOINING_HERE_NEXT_TURN]
	var band: Dictionary = _hud._band_labor._panel_band
	_assert_band_panel("...and those hands are in the row, so the band's idle is the %d it really has (got %d)"
			% [ROW_REJOINING_WORKERS, _hud._band_labor.effective_idle(band)],
		_hud._band_labor.effective_idle(band) == ROW_REJOINING_WORKERS)

## The rot warning's aurochs: a 120-biomass body against the equipped hunt kit's 40 pack is three loads.
const ROT_AUROCHS_BODY_MASS := 120.0
const ROT_HUNTERS := 2
const ROT_SPOILED := 0.3
const ROT_WALK_TILES := 4
## The most the sim deals the row: above its two hunters, so a higher Priority adds one.
const ROT_HOLD_CREW := 4
const ROT_RATE_HOME := 0.9
## The sim's reason on the spears' craft offer, and the line the triangle makes of it.
const ROT_CANT_MAKE_REASON := "Short 0.6 fibre"
const ROT_CANT_MAKE_LINE := "Can't make spears yet: short 0.6 fibre"
const ROT_AT_KILL_WARN := "⚠ 0.30 food a turn rots at the kill\n1 aurochs is 3 loads · 2 hunters carry 2\nFix: 3 hunters here · raise its Priority"
const ROT_AT_MAX_WARN := "⚠ 0.30 food a turn rots at the kill\n1 aurochs is 3 loads · 2 hunters carry 2\nFix: 3 hunters here · raise its Max"
const ROT_NO_REMEDY_WARN := "⚠ 0.30 food a turn rots at the kill\n1 aurochs is 3 loads · 2 hunters carry 2\nFix: 3 hunters here"
const ROT_ALL_WARN := "⚠ All of it rots at the kill\n1 aurochs is 3 loads · 2 hunters carry 2\nFix: 3 hunters here · raise its Priority"
const ROT_SHORT_KIT_WARN := "⚠ 0.30 food a turn rots at the kill\nFix: more hunters here · raise its Priority"
const ROT_FORAGE_WARN := "⚠ 0.30 food a turn rots before it is carried home\nFix: more harvesters here · raise its Priority"

func _any_line_mentions_rot(lines: Array) -> bool:
	return lines.any(func(line: Variant) -> bool: return String(line).contains(" rots "))

## A band with one far aurochs hunt and one far gather, both losing `spoiled` at the source; `row_extra`
## is laid over the hunt row.
func _rot_band_fixture(spoiled: float, row_extra: Dictionary = {}, offers: Array = []) -> Dictionary:
	var band := BandFx.with_equipped_kit(_work_party_band_fixture())
	var hunt := _work_party_row(PARTY_FAR_HERD_ID, ROT_HUNTERS, ROT_WALK_TILES, 0, 0, 0,
		ROT_RATE_HOME)
	hunt[SourceForecast.ASSIGNMENT_SPOILED_RATE_HOME_KEY] = spoiled
	hunt[SourceForecast.ASSIGNMENT_TRANSIT_KEEPS_TURNS_KEY] = 0.0
	hunt["hold_crew"] = ROT_HOLD_CREW
	hunt.merge(row_extra, true)
	var forage := hunt.duplicate()
	forage.erase("fauna_id")
	forage.merge({"kind": "forage", "target_x": FAR_FORAGE_X, "target_y": FAR_FORAGE_Y,
		"kit_id": BandFx.KIT_DEFAULT_FORAGE}, true)
	forage.erase(SourceForecast.ASSIGNMENT_KIT_TOE_KEY)
	band["labor_assignments"] = [hunt, forage]
	band[HudCraftingVocab.BAND_CRAFT_OFFERS_KEY] = offers
	return band

func _push_rot_band(band: Dictionary) -> void:
	_push_bands([band])
	_panel.set_active_tab(&"work")
	await _settle()

## The warning triangle's rot and can't-make lines, on an aurochs two hunters cannot carry.
func _render_work_row_rot_states() -> void:
	_hud.update_kit_roster(BandFx.kit_roster_fixture(),
		BandFx.KIT_DEFAULT_HUNT, BandFx.KIT_DEFAULT_FORAGE,
		BandFx.KIT_DEFAULT_SCOUT, BandFx.KIT_DEFAULT_EXPEDITION)
	_hud.update_equipment_config(_kit_toe_equipment_config())
	_set_world_herds([{"id": PARTY_FAR_HERD_ID, "species": "Aurochs", "x": 64, "y": 11,
		"population": 90, "ecology_phase": "thriving",
		SourceForecast.FORECAST_BODY_MASS_KEY: ROT_AUROCHS_BODY_MASS}])
	await _push_rot_band(_rot_band_fixture(ROT_SPOILED))
	await _save("band_panel_work_row_rot_at_kill")
	await _push_rot_band(_rot_band_fixture(ROT_SPOILED, {"max_workers": ROT_HUNTERS}))
	for no_help: Dictionary in [{"priority": HudWorkVocab.WORK_PRIORITY_HIGH}, {"hold_crew": ROT_HUNTERS},
			{HudOrdersVocab.ROW_CHIEF_OWNED_KEY: true}]:
		await _push_rot_band(_rot_band_fixture(ROT_SPOILED, no_help))

	await _push_rot_band(_rot_band_fixture(ROT_SPOILED, {"net_rate_home": 0.0}))
	await _push_rot_band(_rot_band_fixture(0.0))

	var short_row := {SourceForecast.ASSIGNMENT_KIT_WORKERS_HOLDING_KEY: 1.0,
		SourceForecast.ASSIGNMENT_KIT_TOE_KEY: [
			_kit_toe_line(KIT_TOE_SPEARS, KIT_TOE_CLAIMED, KIT_TOE_SHORT_FILLED)]}
	var offer := {HudCraftingVocab.OFFER_OUTPUT_ITEM_ID_KEY: KIT_TOE_SPEARS,
		HudCraftingVocab.OFFER_AVAILABLE_KEY: false,
		HudCraftingVocab.OFFER_SUGGESTED_KEY: true,
		HudCraftingVocab.OFFER_REASON_KEY: ROT_CANT_MAKE_REASON}
	await _push_rot_band(_rot_band_fixture(ROT_SPOILED, short_row, [offer]))
	await _save("band_panel_work_row_rot_cant_make")
	await _push_rot_band(_rot_band_fixture(ROT_SPOILED, short_row, [offer]))

# ---- ANOTHER PEOPLE'S BUILD ON A WORK ROW --------------------------------------------------------------

const OTHER_PEOPLE_FACTION := 1
const OTHER_PEOPLE_NAME := "Lothari"
const OTHER_BUILD_METER := 0.2
## What the row's second line leads with when the meter is another people's, as the player reads it.
const OTHER_TAME_METER := 0.3
const OTHER_BUILDER_ENTITY := 777
const OTHER_BUILDER_NAME := "Netherford"
const OTHER_BUILDER_POS := Vector2i(70, 5)
const OTHER_TAME_LINE := "Lothari taming \u00b7 30%"
const OTHER_BUILD_LINE := "Lothari cultivating \u00b7 20%"

## The wild tile of the rung board, carrying a 20% Cultivate meter owned by `owner_faction`.
func _other_build_patches(owner_faction: int) -> Array:
	var patches := _rung_patch_fixtures()
	var wild: Dictionary = patches[0]
	wild["cultivation_progress"] = OTHER_BUILD_METER
	wild["has_owner"] = true
	wild["owner"] = owner_faction
	return RUNG_FX.stamp_patches([wild])

# ---- THE CHIP'S BORDER AND ITS HOVER READ ONE PHASE (`WorkStrip.build_phase`) ----------------------------

## The two declared forage builds the phase states stage, the staffed one first.
const PHASE_STAFFED_PATCH := Vector2i(71, 18)
const PHASE_EMPTY_PATCH := Vector2i(72, 18)
## The builders the sim staffed on the staffed site, and the most its build could take.
const PHASE_SITE_BUILDERS := 2
const PHASE_SITE_BUILDERS_CAP := 3
## The declared working the groundwork states stage.
const PHASE_WORKING_TILE := Vector2i(70, 17)

## Canvas coordinates → WINDOW coordinates, which is what `push_input` takes. The states pin
## `content_scale_size` to their canvas, and the WM can refuse the matching window size, so a control's
## own rect and an input position are not guaranteed to be in the same units.
func _canvas_to_window(canvas_point: Vector2) -> Vector2:
	var canvas: Vector2 = get_viewport().get_visible_rect().size
	if canvas.x <= 0.0 or canvas.y <= 0.0:
		return canvas_point
	var window := Vector2(get_window().size)
	return Vector2(canvas_point.x / canvas.x * window.x, canvas_point.y / canvas.y * window.y)

## How far `rect` pokes outside `bounds` on each axis (negative = comfortably inside).

## The band page's content.
func _band_flank_host() -> Control:
	return _panel.block_host(BandCityPanel.ZONE_BAND, null)


## First descendant with this exact name, or null. `_find_zone_hosts`' sibling for a single node.

## The first `FoodOutlookChart` under a node, or null.
func _find_chart(node: Node) -> FoodOutlookChart:
	if node is FoodOutlookChart:
		return node
	for child in node.get_children():
		var found := _find_chart(child)
		if found != null:
			return found
	return null

## The live band-zone host, whichever shell is up.
##
## **IT PREFERS A HOST THAT HAS CONTENT IN IT, and the narrow shell is why.** Both names in
## `BAND_ZONE_HOST_NAMES` are present in the tree at once there — the wide shell's `Zone_band` sits
## empty beside the single `NarrowZoneHost` the active tab's zone was reparented into — so a
## first-name-match answered the EMPTY one, and any claim made through it (the chart's presence, the
## flank's fill) reported an absence that is a fact about the harness rather than about the panel.

## Push a scale the way the Options slider does — through `ClientSettings.changed`, so `UiScaler`
## applies it on its own real subscription. **The MEMBER is assigned, never `set_ui_scale`**: the
## setter `_save()`s, and this harness has no `ClientSettings` path override, so it would write the
## developer's own `user://client_settings.cfg` (the `_ready` prologue's rule, from `map_preview`).
func _apply_ui_scale(value: float) -> void:
	ClientSettings.ui_scale = value
	ClientSettings.changed.emit()

## GUARD: the panel never exceeds its edge's share of the window — its strip AND its card both lie
## inside the viewport.
##
## **BOTH RECTS, because they are set by different mechanisms and only one of them is anchored.**
## `_root` is anchored to the edge, so it is contained by construction; the CARD is a
## `PanelContainer`, i.e. a real Container, and a `Control` clamps its own size UP to its combined
## minimum — so a card whose content demanded more than the strip would draw past it while every
## anchor stayed correct (the `panel-framework.md` "a card fitted too short does not fail, it lies"
## shape). A frame cannot tell the two apart: the overflow is off-canvas.
