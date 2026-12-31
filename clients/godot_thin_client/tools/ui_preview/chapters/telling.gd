extends RefCounted

## THE WRITTEN TELLING: the hide, the cave wall and the scroll at the top right
## (`.claude/rules/client/telling-panel.md`).
##
## One chapter of the `ui_preview` state walk, run in the order `ui_preview.gd`'s `CHAPTERS`
## lists it. **The order is load-bearing** — states render into one long-lived `HudLayer`, so a
## chapter moved is a set of frames changed. See `.claude/rules/client/test-harnesses.md`.
##
## The clock is frozen, so no pause or tween of the panel's ever runs out on its own: a state parks
## the writing at a character position, holds the rolling-up motion at a time, or steps the pacing by
## hand through the panel's `debug_*` hooks.

## The checkpoints this chapter owes the walk — assertions made plus frames saved, as a FLOOR.
## See `ui_preview.gd`'s `CHAPTER_EXPECTED_CHECKPOINTS` for what it catches and why it lives here.
const EXPECTED_CHECKPOINTS := 130

const InputProbe := preload("res://tools/ui_preview/input_probe.gd")
const WorldFx := preload("res://tools/ui_preview/fixtures_world.gd")
const Vocab := preload("res://src/scripts/ui/hud/hud_telling_vocab.gd")
const LoadoutChapter := preload("res://tools/ui_preview/chapters/starting_loadout.gd")

const MEDIA := ["oral", "painted", "written"]
## The window the player's ultrawide gives, and the sizes the surface must clear the turn orb at.
const WIDE_CANVAS := Vector2i(3840, 1050)
## A window where the outfitting card crosses the picture's edge and stops short of its writing.
const EDGE_CANVAS := Vector2i(2130, 900)
const ORB_CANVASES := [Vector2i(1152, 720), Vector2i(1920, 1080), Vector2i(3840, 1050)]
## A card docked on the right, as the Band/City panel is.
const DOCKED_WIDTH := 420.0
const DOCKED_ID := &"telling_preview_dock"
## Mid-line, as a share of the line.
const MID_LINE := 0.55
## Into the scroll's roll-up: its sheet half closed.
const HALF_CLOSED_SECONDS := 0.34
## A pacing step, in seconds.
const STEP := 0.5
## A line must fit at this share of its hand's full size or more.
const LEAST_SIZE_SHARE := 0.6
## The longest values a noun slot can be filled with are read from the sim's own content.
const SIM_DATA := "../../core_sim/src/data/"
const TERRAIN_SOURCE := "../../sim_schema/src/state/map.rs"
## The last pass over the leader names that has a pronunciation (`SPOKEN_LEADER_NAME_PASSES`).
const LEADER_SUFFIX := " VIII"
const MAX_HEADCOUNT := 500
## A new game's first snapshot, and a turn no opening can still be on.
const OPENING_TURN := 1
const LATER_TURN := 20

const OPENING_LINE := "We are 30. The ground behind us is bone, and we will not go back to it. Ahead lies a country with no names — not the hills, not the waters, not the years to come. Naming it is your work now. Walk well, and be remembered."
const GUIDANCE_LINE := "Food is the first thing. A band eats only from the ground around it, and when that ground thins, the band goes hungry. If we grow too many for one place, split the band and let the new one walk to fresh ground. But first, before we walk: choose what we carry."
const SCOUT_LINE := "The scouts came back thinner and louder than they left. Salt Pillar Reach, they said, over and over, until we all knew the word."
const PORTION_LINE := "The portions grew smaller without anyone deciding it. That is how it always begins."
const SEED_LINE := "A woman pressed seed into the mud to see what it would do. The mud answered. We know a new thing."
const PEN_LINE := "We have stopped catching aurochs and started keeping them. It is a smaller feast and a longer one."
const GLOSS := "turn.index=0 band.count=30 tier=beat"
const PASSING_GLOSS := "provisions.total=%d tier=ambient"

var h

var _spoken: Array = []
var _stops := 0
## The starting_loadout chapter, borrowed for its fixtures.
var _outfit

func run(harness) -> void:
	h = harness
	_outfit = LoadoutChapter.new()
	_outfit.h = h
	var telling: TellingPanel = h._hud._telling
	var speak_sink := func(lines: PackedStringArray) -> void: _spoken.append(Array(lines))
	var stop_sink := func() -> void: _stops += 1
	telling.page_shown.connect(speak_sink)
	telling.narration_stopped.connect(stop_sink)
	h._hud.clear_selection()
	h._hud.update_overlay(LATER_TURN, {})
	await _entry_states(telling)
	await _passing_states(telling)
	await _surface_frames(telling)
	await _player_states(telling)
	await _pacing_states(telling)
	await _opening_states(telling)
	await _place_states(telling)
	await _every_line_fits(telling)
	telling.page_shown.disconnect(speak_sink)
	telling.narration_stopped.disconnect(stop_sink)
	await _fresh("oral")

# ---- a passing remark comes round again -----------------------------------------------------------

func _passing_states(telling: TellingPanel) -> void:
	await _fresh("oral")
	h._hud.ingest_command_events([])
	h._hud.ingest_command_events([_beat(5, PORTION_LINE, PASSING_GLOSS % 90)])
	telling.debug_timeout()
	h._assert_hud("telling/passing: a passing remark opens the panel the first time",
		telling.is_open() and _spoken == [[PORTION_LINE]])
	h._hud.ingest_command_events([_beat(6, SEED_LINE)])
	telling.debug_roll_up()
	await h._settle()
	_spoken.clear()
	h._hud.ingest_command_events([_beat(15, PORTION_LINE, PASSING_GLOSS % 70)])
	await h._settle()
	h._assert_hud("telling/passing: the same words later neither open it, nor are read, nor are kept",
		not telling.is_open() and _spoken.is_empty() and telling.debug_tick() == 6
		and telling.debug_entries() == [PORTION_LINE, SEED_LINE])
	h._hud.ingest_command_events([_beat(16, SEED_LINE)])
	await h._settle()
	h._assert_hud("telling/passing: a real beat in the same words is told again",
		telling.is_open() and telling.debug_tick() == 16)

# ---- what opens it -------------------------------------------------------------------------------

func _entry_states(telling: TellingPanel) -> void:
	await _fresh("oral")
	h._assert_hud("telling: with nothing told, nothing shows", telling.surface_rect() == Rect2())
	h._assert_hud("telling: an empty right dock is hidden, so it takes no width and no mouse",
		not h._hud.right_dock_region.visible and h._hud.right_column_width() == 0.0)

	h._hud.ingest_command_events([_beat(3, SCOUT_LINE), _beat(9, PORTION_LINE)])
	await h._settle()
	h._assert_hud("telling: a backfill does not open the panel", not telling.is_open())
	h._assert_hud("telling: …it shows the small roll alone", telling.debug_roll().visible
		and not telling.debug_picture().visible)
	h._assert_hud("telling: a backfill is not read aloud", _spoken.is_empty())
	h._assert_hud("telling: rolled up, no per-frame work and no viewport updating", telling.debug_is_idle())

	h._hud.ingest_command_events([_beat(14, SEED_LINE)])
	await h._settle()
	h._assert_hud("telling: a new beat opens the panel on it",
		telling.is_open() and telling.debug_leaf_text() == SEED_LINE)
	telling.debug_timeout()   # the pause before the first stroke
	h._assert_hud("telling: the leaf is read aloud as it starts being written",
		_spoken == [[SEED_LINE]] and telling.debug_state() == TellingPanel.State.WRITING
		and telling.is_processing())

	h._hud.ingest_command_events([_beat(14, PEN_LINE)])
	await h._settle()
	h._assert_hud("telling: a same-tick beat joins the telling, leaving the leaf being written",
		telling.debug_leaf_text() == SEED_LINE and telling.debug_tick() == 14)
	telling.debug_park(0.0, 1)
	h._assert_hud("telling: …as its second leaf", telling.debug_leaf_text() == PEN_LINE)

	h._hud.ingest_command_events([_beat(18, PORTION_LINE + " Again.")])
	await h._settle()
	h._assert_hud("telling: a newer tick replaces the telling",
		telling.debug_tick() == 18 and telling.debug_leaf_text() == PORTION_LINE + " Again."
		and telling.debug_leaf_index() == 0)
	h._assert_hud("telling: the gloss is nowhere in the panel",
		not _subtree_text(telling).contains("turn.index")
		and not "\n".join(telling.debug_entries()).contains("turn.index"))

# ---- the three media --------------------------------------------------------------------------------

func _surface_frames(telling: TellingPanel) -> void:
	for canvas: Vector2i in [h.PREVIEW_CANVAS_SIZE, WIDE_CANVAS]:
		await _resize(canvas)
		var tag := "_wide" if canvas == WIDE_CANVAS else ""
		for medium: String in MEDIA:
			await _fresh(medium)
			h._hud.ingest_command_events([])
			h._hud.ingest_command_events([_beat(0, OPENING_LINE)])
			await h._settle()
			telling.debug_park(OPENING_LINE.length() * MID_LINE)
			await h._settle()
			h._assert_hud("telling/%s%s: parked mid-line, part written and no arrows" % [medium, tag],
				telling.debug_state() == TellingPanel.State.WRITING
				and telling.debug_written() < OPENING_LINE.length() and not _any_arrow(telling))
			await h._save("telling_%s_mid%s" % [medium, tag])
			telling.debug_park(OPENING_LINE.length())
			await h._settle()
			h._assert_hud("telling/%s%s: fully written" % [medium, tag],
				telling.debug_written() == OPENING_LINE.length())
			await h._save("telling_%s_written%s" % [medium, tag])
			telling.debug_roll_up()
			h._assert_hud("telling/%s%s: the surface stays in view while it rolls up" % [medium, tag],
				telling.debug_picture().visible and telling.debug_roll().visible)
			await h._settle()
			h._assert_hud("telling/%s%s: rolled up, the small roll alone and idle" % [medium, tag],
				not telling.is_open() and telling.debug_roll().visible and telling.debug_is_idle())
			await h._save("telling_%s_roll%s" % [medium, tag])
	# The longest narration line between both arrows, on the player's ultrawide.
	await _resize(WIDE_CANVAS)
	for medium: String in MEDIA:
		await _fresh(medium)
		h._hud.ingest_command_events([])
		h._hud.ingest_command_events([_beat(2, SCOUT_LINE), _beat(2, GUIDANCE_LINE), _beat(2, SEED_LINE)])
		await h._settle()
		telling.debug_park(GUIDANCE_LINE.length(), 1)
		await h._settle()
		h._assert_hud("telling/%s: the long line stands between both arrows" % medium,
			telling.debug_leaf_text() == GUIDANCE_LINE and telling.debug_arrows()[0].visible
			and telling.debug_arrows()[1].visible)
		await h._save("telling_%s_long_arrows_wide" % medium)
	await _resize(h.PREVIEW_CANVAS_SIZE)

	await _fresh("written")
	h._hud.ingest_command_events([])
	h._hud.ingest_command_events([_beat(0, OPENING_LINE)])
	telling.debug_park(OPENING_LINE.length())
	telling.debug_shut_at(HALF_CLOSED_SECONDS)
	await h._settle()
	var sheet: float = (telling.debug_picture() as TellingSurface).sheet()
	h._assert_hud("telling: the scroll's sheet closes between its rollers (%.2f open)" % sheet,
		telling.debug_picture().is_visible_in_tree() and sheet > 0.1 and sheet < 0.9)
	await h._save("telling_scroll_half_closed")

	# The written book reads back through every telling kept.
	await _fresh("written")
	h._hud.ingest_command_events([_beat(3, SCOUT_LINE), _beat(9, PORTION_LINE), _beat(14, SEED_LINE)])
	await h._settle()
	telling.debug_park(SCOUT_LINE.length(), 1)
	await h._settle()
	h._assert_hud("telling: the scroll shows both arrows between tellings",
		telling.debug_arrows()[0].visible and telling.debug_arrows()[1].visible)
	await h._save("telling_written_arrows")

	# A turn that said two things, on its second leaf.
	await _fresh("painted")
	h._hud.ingest_command_events([])
	h._hud.ingest_command_events([_beat(6, PEN_LINE), _beat(6, SEED_LINE)])
	await h._settle()
	telling.debug_park(SEED_LINE.length(), 1)
	await h._settle()
	h._assert_hud("telling: the second leaf of a turn can only be turned back",
		telling.debug_leaf_index() == 1 and telling.debug_arrows()[0].visible
		and not telling.debug_arrows()[1].visible)
	await h._save("telling_two_lines_second_leaf")

# ---- clicks and arrows ----------------------------------------------------------------------------

func _player_states(telling: TellingPanel) -> void:
	await _fresh("written")
	h._hud.ingest_command_events([_beat(3, SCOUT_LINE)])
	h._hud.ingest_command_events([_beat(9, PORTION_LINE)])
	await h._settle()
	telling.debug_timeout()
	_spoken.clear()
	_stops = 0
	await _press(telling.debug_picture())
	h._assert_hud("telling: a click while a line is being written finishes that line",
		telling.is_open() and telling.debug_written() == PORTION_LINE.length() and _stops == 0)
	await _press(telling.debug_picture())
	h._assert_hud("telling: any other click rolls it up and stops the voice",
		not telling.is_open() and _stops == 1)
	await h._settle()
	await _press(telling.debug_roll())
	h._assert_hud("telling: the small roll opens the last leaf again, fully written and silent",
		telling.is_open() and telling.debug_leaf_text() == PORTION_LINE
		and telling.debug_written() == PORTION_LINE.length() and _spoken.is_empty()
		and telling.debug_state() == TellingPanel.State.SHOWN)
	await h._settle()
	await _press(telling.debug_arrows()[0])
	h._assert_hud("telling: ‹ turns back to the earlier telling, written out and read aloud",
		telling.debug_leaf_text() == SCOUT_LINE and telling.debug_written() == SCOUT_LINE.length()
		and _spoken == [[SCOUT_LINE]] and not telling.debug_arrows()[0].visible
		and telling.debug_arrows()[1].visible)

	# The oral and painted surfaces read back only through the telling on them.
	h._hud.update_voice_medium(_medium("painted"))
	telling.debug_park(PORTION_LINE.length(), 0)
	h._assert_hud("telling: the wall keeps to the current telling's own lines",
		telling.debug_leaf_text() == PORTION_LINE and not _any_arrow(telling))

	h._hud.reset_world_state()
	await h._settle()
	h._assert_hud("telling: a new world clears and hides everything and stops the voice",
		telling.debug_entries().is_empty() and telling.surface_rect() == Rect2()
		and telling.debug_is_idle() and _stops >= 2)

# ---- pacing ----------------------------------------------------------------------------------------

func _pacing_states(telling: TellingPanel) -> void:
	await _fresh("oral")
	var voice := {HudNarratorVocab.STATE_KEY: HudNarratorVocab.LINE_WAITING}
	h._hud._telling.bind_voice(func(_text: String) -> Dictionary: return voice)
	h._hud.ingest_command_events([])
	h._hud.ingest_command_events([_beat(4, PORTION_LINE), _beat(4, SEED_LINE)])
	telling.debug_timeout()
	for i in range(int(Vocab.VOICE_WAIT_SECONDS / STEP)):
		telling.debug_step(STEP)
	h._assert_hud("telling/pace: it holds for a voice that is not ready", telling.debug_written() == 0.0)
	telling.debug_step(STEP)
	h._assert_hud("telling/pace: …and goes on alone after the wait", telling.debug_written() > 0.0)

	voice[HudNarratorVocab.STATE_KEY] = HudNarratorVocab.LINE_SPEAKING
	voice[HudNarratorVocab.POSITION_KEY] = 40.0
	telling.debug_step(STEP)
	h._assert_hud("telling/pace: it uncovers to the voice's position", telling.debug_written() == 40.0)
	voice[HudNarratorVocab.POSITION_KEY] = 10.0
	telling.debug_step(STEP)
	h._assert_hud("telling/pace: the position never goes backwards", telling.debug_written() == 40.0)
	voice[HudNarratorVocab.STATE_KEY] = HudNarratorVocab.LINE_DONE
	telling.debug_step(STEP)
	h._assert_hud("telling/pace: a line read to the end is finished, and the leaf holds",
		telling.debug_written() == PORTION_LINE.length()
		and telling.debug_state() == TellingPanel.State.HOLDING and not telling.is_processing())
	voice[HudNarratorVocab.STATE_KEY] = HudNarratorVocab.LINE_OFF
	telling.debug_timeout()   # the hold
	await h._settle()         # the smudge
	h._assert_hud("telling/pace: the next leaf follows",
		telling.debug_leaf_text() == SEED_LINE and telling.debug_state() == TellingPanel.State.WRITING
		and telling.debug_written() == 0.0)
	telling.debug_step(1.0)
	h._assert_hud("telling/pace: with no voice it writes at the silent pace",
		is_equal_approx(telling.debug_written(), Vocab.CHARS_PER_SECOND))
	for i in range(40):
		telling.debug_step(STEP)
	h._assert_hud("telling/pace: the finished telling rests before it rolls up",
		telling.debug_state() == TellingPanel.State.RESTING)
	for i in range(int(ceil(Vocab.REST_SECONDS / Vocab.REST_TICK_SECONDS))):
		telling.debug_timeout()
	await h._settle()
	h._assert_hud("telling/pace: …then rolls up by itself", not telling.is_open() and telling.debug_is_idle())

	var comma := TellingPanel.silent_advance(",a", 0.0, Vocab.COMMA_WEIGHT / Vocab.CHARS_PER_SECOND)
	var stop := TellingPanel.silent_advance(".a", 0.0, Vocab.COMMA_WEIGHT / Vocab.CHARS_PER_SECOND)
	h._assert_hud("telling/pace: a comma counts as %d characters and a stop as %d (%.2f, %.2f)"
		% [Vocab.COMMA_WEIGHT, Vocab.STOP_WEIGHT, comma, stop],
		is_equal_approx(comma, 1.0) and is_equal_approx(stop, Vocab.COMMA_WEIGHT / Vocab.STOP_WEIGHT))

	var anchors := PackedVector2Array([Vector2(0, 0), Vector2(10, 1.0), Vector2(10, 2.0), Vector2(20, 3.0)])
	h._assert_hud("telling/pace: the voice's position runs between anchors and rests in a pause",
		NarratorController.character_at(anchors, 0.5) == 5.0
		and NarratorController.character_at(anchors, 1.5) == 10.0
		and NarratorController.character_at(anchors, 2.5) == 15.0
		and NarratorController.character_at(anchors, 9.0) == 20.0)
	h._assert_hud("telling/pace: under a harness the narrator will not read, and says so",
		h._hud._narrator.line_progress(PORTION_LINE)[HudNarratorVocab.STATE_KEY]
			== HudNarratorVocab.LINE_OFF)
	_restore_voice()

# ---- the opening of a game ------------------------------------------------------------------------

## The first batch of a new game is not history: it opens on its first line. The same batch on a later
## turn (a loaded save) only shows the roll.
func _opening_states(telling: TellingPanel) -> void:
	var loadout: StartingLoadoutController = h._hud.starting_loadout_panel()
	var opening := [_beat(0, OPENING_LINE), _beat(0, GUIDANCE_LINE)]
	await _new_game(opening)
	h._assert_hud("telling/opening: at %s the outfitting card is drawn over the writing" % h.PREVIEW_CANVAS_SIZE,
		loadout.is_expanded() and _card_over_writing(telling))
	h._assert_hud("telling/opening: …so the opening waits, the small roll alone showing",
		telling.debug_state() == TellingPanel.State.WAITING and not telling.is_open()
		and telling.debug_roll().visible and not telling.debug_picture().visible)
	telling.debug_timeout()
	await h._settle()
	h._assert_hud("telling/opening: …nothing is spoken or written, and no frame work runs",
		_spoken.is_empty() and telling.debug_written() == 0.0 and telling.debug_is_idle())
	await h._save("telling_opening_waiting")

	loadout.collapse()
	await h._settle()
	h._assert_hud("telling/opening: closing the card starts it on its first line, unwritten",
		telling.is_open() and telling.debug_state() == TellingPanel.State.OPENING
		and telling.debug_leaf_text() == OPENING_LINE and telling.debug_written() == 0.0)
	telling.debug_timeout()
	h._assert_hud("telling/opening: …and that line is asked for",
		_spoken == [[OPENING_LINE]] and telling.debug_state() == TellingPanel.State.WRITING)
	var stops := _stops
	loadout.open()
	await h._settle()
	await h._settle()
	h._assert_hud("telling/opening: a card opened while it is writing interrupts nothing",
		loadout.is_expanded() and _card_over_writing(telling)
		and telling.debug_state() == TellingPanel.State.WRITING and _stops == stops)
	loadout.collapse()
	await h._settle()
	telling.debug_park(OPENING_LINE.length())
	await h._settle()
	await h._save("telling_opening")
	await _waiting_states(telling, loadout, opening)

	_new_world(LATER_TURN)
	h._hud.ingest_command_events(opening)
	await h._settle()
	h._assert_hud("telling/opening: on turn %d the same first batch only shows the roll" % LATER_TURN,
		not telling.is_open() and telling.debug_roll().visible and _spoken.is_empty())

	_new_world(OPENING_TURN)
	h._hud.ingest_command_events(opening)
	await h._settle()
	h._assert_hud("telling/opening: a reset and a new world's batch opens again",
		telling.is_open() and telling.debug_leaf_text() == OPENING_LINE)
	h._hud.reset_world_state()
	h._hud.update_overlay(LATER_TURN, {})


## The waiting opening's other ways out, at a window where the card covers the writing and one where
## it does not.
func _waiting_states(telling: TellingPanel, loadout: StartingLoadoutController, opening: Array) -> void:
	await _resize(WIDE_CANVAS)
	await _new_game(opening, false)
	h._assert_hud("telling/opening: a card still being fitted counts as covering",
		telling.debug_state() == TellingPanel.State.WAITING)
	await h._settle()
	await h._settle()
	h._assert_hud("telling/opening: on an ultrawide the card leaves the writing clear and both show",
		loadout.is_expanded() and not _card_over_writing(telling) and telling.is_open()
		and telling.debug_leaf_text() == OPENING_LINE)
	telling.debug_timeout()
	h._assert_hud("telling/opening: …and the first line is asked for", _spoken == [[OPENING_LINE]])
	telling.debug_park(OPENING_LINE.length())
	await h._settle()
	var strip: Control = h._hud.stage().strip()
	h._assert_hud("telling/opening: the stage's strip is showing and does not cover the surface",
		strip.is_visible_in_tree() and not strip.get_global_rect().intersects(telling.surface_rect()))
	await h._save("telling_opening_wide")

	# The card over the picture's edge but clear of the writing.
	await _resize(EDGE_CANVAS)
	await _new_game(opening)
	h._assert_hud("telling/opening: a card over the picture's edge alone does not hold it",
		loadout.panel().card().get_global_rect().intersects(telling.debug_picture_rect())
		and not _card_over_writing(telling) and telling.is_open())

	await _resize(h.PREVIEW_CANVAS_SIZE)
	await _new_game(opening)
	await _resize(WIDE_CANVAS)
	h._assert_hud("telling/opening: a window resized clear of the card starts the waiting telling",
		loadout.is_expanded() and telling.is_open() and telling.debug_leaf_text() == OPENING_LINE)
	await _resize(h.PREVIEW_CANVAS_SIZE)

	await _new_game(opening)
	h._hud.stage().set_suspended(true)
	await h._settle()
	h._assert_hud("telling/opening: a hidden card holds nothing", telling.is_open())
	h._hud.stage().set_suspended(false)

	# The turn ends with the card still open: it closes and a newer telling arrives in the same snapshot.
	await _new_game(opening)
	h._hud.ingest_command_events([_beat(1, SCOUT_LINE)])
	await h._settle()
	h._assert_hud("telling/opening: a newer tick while waiting neither starts nor replaces it",
		telling.debug_state() == TellingPanel.State.WAITING and telling.debug_tick() == 1
		and telling.debug_leaf_text() == OPENING_LINE and _spoken.is_empty())
	await _new_game(opening)
	var band: Dictionary = _outfit._grant_band()
	band.erase(HudLoadoutVocab.WINDOW_KEY)
	h._hud.update_overlay(OPENING_TURN + 1, {})
	h._hud.update_band_alerts([band])
	h._hud.ingest_command_events([_beat(1, SCOUT_LINE)])
	await h._settle()
	h._assert_hud("telling/opening: the turn that shuts the card starts the opening, not the newer line",
		not loadout.is_open() and telling.is_open() and telling.debug_leaf_text() == OPENING_LINE
		and telling.debug_written() == 0.0)
	telling.debug_park(OPENING_LINE.length())
	var leaves: Array = [telling.debug_leaf_text()]
	for i in range(2):
		telling.debug_turn(1)
		leaves.append(telling.debug_leaf_text())
	h._assert_hud("telling/opening: …and the newer line follows as a further leaf of the same telling",
		leaves == [OPENING_LINE, GUIDANCE_LINE, SCOUT_LINE])
	h._hud.ingest_command_events([_beat(2, SEED_LINE)])
	telling.debug_park(SEED_LINE.length())
	telling.debug_turn(-1)
	h._assert_hud("telling/opening: once told, a newer tick replaces it as before",
		telling.debug_leaf_text() == SEED_LINE)

	await _new_game(opening)
	await _press(telling.debug_roll())
	await h._settle()
	h._assert_hud("telling/opening: the small roll starts a waiting telling at once, card and all",
		loadout.is_expanded() and telling.is_open() and telling.debug_leaf_text() == OPENING_LINE)
	telling.debug_timeout()
	h._assert_hud("telling/opening: …and it is not held again", _spoken == [[OPENING_LINE]]
		and telling.debug_state() == TellingPanel.State.WRITING)

	await _new_game(opening)
	loadout.collapse()
	await h._settle()
	loadout.open()
	await h._settle()
	await h._settle()
	telling.debug_timeout()
	h._assert_hud("telling/opening: a card opened in the pause before the first stroke holds it again",
		telling.debug_state() == TellingPanel.State.WAITING and _spoken.is_empty())

	telling.reset()
	loadout.collapse()
	await h._settle()
	h._assert_hud("telling/opening: a reset while waiting leaves nothing to start",
		telling.debug_state() == TellingPanel.State.SHUT and telling.surface_rect() == Rect2()
		and _spoken.is_empty())


## A new world on its opening turn, the outfitting card open, then the opening's lines.
func _new_game(opening: Array, settle: bool = true) -> void:
	_new_world(OPENING_TURN)
	h._hud.update_equipment_config(JSON.stringify(_outfit._equipment_config()))
	h._hud.update_opening_loadout(_outfit._campaign())
	h._hud.update_band_alerts([_outfit._grant_band()])
	h._hud.ingest_command_events(opening)
	if settle:
		# The card fits over two frames, and the release is a frame behind it.
		await h._settle()
		await h._settle()


func _card_over_writing(telling: TellingPanel) -> bool:
	var loadout: StartingLoadoutController = h._hud.starting_loadout_panel()
	return loadout.panel().card().get_global_rect().intersects(telling.debug_writing_rect())


func _new_world(turn: int) -> void:
	h._hud.reset_world_state()
	h._hud.update_overlay(turn, {})
	h._hud.update_voice_medium(_medium("oral"))
	_spoken.clear()

# ---- where it sits --------------------------------------------------------------------------------

func _place_states(telling: TellingPanel) -> void:
	await _fresh("painted")
	h._hud.ingest_command_events([])
	h._hud.ingest_command_events([_beat(5, SEED_LINE)])
	telling.debug_park(SEED_LINE.length())
	for canvas: Vector2i in ORB_CANVASES:
		await _resize(canvas)
		var picture := telling.surface_rect()
		var orb: Rect2 = h._hud.turn_orb.get_global_rect()
		h._assert_hud("telling: at %s the surface %s is clear of the turn orb %s" % [canvas, picture, orb],
			picture.has_area() and orb.has_area() and not picture.intersects(orb))
		h._assert_hud("telling: at %s it is top right of the room, never past its full scale" % canvas,
			picture.size.x <= Vocab.FRAME_SIZE.x * Vocab.FULL_SCALE + 0.5 and is_equal_approx(picture.end.x,
				h._hud.floating_room.get_global_rect().end.x - Vocab.MARGIN))
	await _resize(h.PREVIEW_CANVAS_SIZE)

	var free := telling.surface_rect()
	h._hud.update_victory_state(WorldFx.victory_state_fixture())
	h._hud.toggle_victory()
	await h._settle()
	await h._settle()
	var card: Rect2 = h._hud.victory_panel.get_global_rect()
	h._assert_hud("telling: with a card in the right dock it sits to its left",
		h._hud.right_dock_region.visible and telling.surface_rect().end.x <= card.position.x)
	h._hud.toggle_victory()
	await h._settle()

	h._hud.set_reserved_inset(DOCKED_ID, SIDE_RIGHT, DOCKED_WIDTH)
	await h._settle()
	await h._settle()
	var moved := telling.surface_rect()
	h._assert_hud("telling: a right-docked panel pushes it left (%.0f → %.0f)" % [free.end.x, moved.end.x],
		moved.end.x <= free.end.x - DOCKED_WIDTH + 1.0)
	await h._save("telling_beside_right_dock")
	h._hud.set_reserved_inset(DOCKED_ID, SIDE_RIGHT, 0.0)

	h._hud.open_knowledge_panel()
	await h._settle()
	await h._settle()
	var stage: StageController = h._hud.stage()
	h._assert_hud("telling: an open stage surface is drawn over it",
		stage.root().get_index() > telling.get_index() and telling.get_index() >= 0)
	await h._save("telling_beside_stage")
	h._hud.close_knowledge_panel()
	await h._settle()

# ---- every line the sim can send ------------------------------------------------------------------

## The arrows' rects in frame units, as the buttons are really laid out (a button never goes under its
## glyph's own size).
func _arrow_rects(telling: TellingPanel) -> Array[Rect2]:
	var rects: Array[Rect2] = []
	var unit := Vocab.FRAME_SIZE.x / telling.debug_picture().size.x
	for arrow: Button in telling.debug_arrows():
		var rect := arrow.get_rect()
		rects.append(Rect2(rect.position * unit, rect.size * unit))
	return rects


## Does any word of `line`, laid out on `row`, ink into an arrow?
func _meets_an_arrow(ink: TellingInk, line: String, row: Dictionary, arrows: Array[Rect2]) -> bool:
	ink.set_leaf(line, row)
	for word: Rect2 in ink.word_rects():
		for arrow: Rect2 in arrows:
			if word.intersects(arrow):
				return true
	return false


func _every_line_fits(telling: TellingPanel) -> void:
	var root := ProjectSettings.globalize_path("res://")
	var beats: Array = _json(root.path_join(SIM_DATA + "beat_definitions.json"))
	var values := _noun_values(root)
	h._assert_hud("telling/fit: the noun values were read (%s)" % str(values.keys()),
		values.values().all(func(list: Array) -> bool: return not list.is_empty())
		and (values["biome.current_dominant"] as Array).size() > 30)
	var templates: Array = []
	for beat: Dictionary in beats:
		var voices: Array = [{"all": String((beat.get("soul", {}) as Dictionary).get("question", ""))}]
		for entry: Dictionary in beat.get("wardrobe", []):
			voices.append(entry["voice"])
		for choice: Dictionary in beat.get("choices", []):
			voices.append(choice.get("echo", {}))
		for voice: Dictionary in voices:
			for template: String in voice.values():
				templates.append({"text": template, "nouns": beat.get("nouns", {})})
	# The real pixels a frame unit is drawn at on the player's ultrawide.
	await _resize(WIDE_CANVAS)
	var pixels_per_unit: float = telling.surface_rect().size.x / Vocab.FRAME_SIZE.x \
		* h.get_viewport().get_final_transform().get_scale().x
	var arrows := _arrow_rects(telling)
	await _resize(h.PREVIEW_CANVAS_SIZE)
	var ink := TellingInk.new()
	h.add_child(ink)
	for medium: String in MEDIA:
		var row := Vocab.row(medium)
		var font := TellingInk.font_for(row)
		var least := int(ceil(row[Vocab.KEY_MAX_SIZE] * LEAST_SIZE_SHARE))
		var longest := {}
		for resolver: String in values:
			longest[resolver] = _widest(values[resolver], font, row[Vocab.KEY_MAX_SIZE])
		var smallest := 1000
		var worst := ""
		var all_fit := true
		var on_an_arrow: Array = []
		for line: String in [OPENING_LINE, GUIDANCE_LINE, SCOUT_LINE, PORTION_LINE, SEED_LINE, PEN_LINE]:
			if _meets_an_arrow(ink, line, row, arrows):
				on_an_arrow.append(line)
		for template: Dictionary in templates:
			var line := _fill(template["text"], template["nouns"], longest, beats)
			var laid := TellingInk.layout(line, row, font)
			all_fit = all_fit and laid["fits"] and not line.contains("{")
			if _meets_an_arrow(ink, line, row, arrows):
				on_an_arrow.append(line)
			if int(laid["size"]) < smallest:
				smallest = laid["size"]
				worst = line
		print("ui_preview: telling/fit %s — %d lines, smallest %d of %d: %s"
			% [medium, templates.size(), smallest, row[Vocab.KEY_MAX_SIZE], worst])
		h._assert_hud("telling/fit: every line fits the %s surface at %d%% of full size or more (smallest %d, floor %d)"
			% [medium, int(LEAST_SIZE_SHARE * 100), smallest, least],
			templates.size() > 50 and all_fit and smallest >= least)
		print("ui_preview: telling/fit %s — smallest %.1f px on screen at %s"
			% [medium, smallest * pixels_per_unit, WIDE_CANVAS])
		h._assert_hud("telling/fit: no word of any line meets an arrow on %s (%d do%s)"
			% [medium, on_an_arrow.size(), "" if on_an_arrow.is_empty() else ", first: " + on_an_arrow[0]],
			on_an_arrow.is_empty())
		var low := row.duplicate()
		low[Vocab.KEY_BOX] = Rect2(row[Vocab.KEY_BOX].position,
			Vector2(row[Vocab.KEY_BOX].size.x, 1.0 - row[Vocab.KEY_BOX].position.y))
		h._assert_hud("telling/fit: …and the arrow measure can fail on %s (a box run to the foot)" % medium,
			_meets_an_arrow(ink, (GUIDANCE_LINE + " ").repeat(3), low, arrows))
		var huge := TellingInk.layout((OPENING_LINE + " ").repeat(8), row, font)
		h._assert_hud("telling/fit: …and the measure can fail on %s (a huge line lands at %d)"
			% [medium, huge["size"]], int(huge["size"]) < least)
	ink.queue_free()


func _noun_values(root: String) -> Dictionary:
	var species: Dictionary = _json(root.path_join(SIM_DATA + "fauna_config.json"))["species"]
	var beasts: Array = []
	for entry: Dictionary in species.values():
		for key in ["display_name", "plural", "adjective"]:
			if entry.has(key):
				beasts.append(entry[key])
	var places: Array = []
	for site: Dictionary in _json(root.path_join(SIM_DATA + "sites_config.json"))["catalog"].values():
		places.append(site["display_name"])
	var leaders: Array = (_json(root.path_join(SIM_DATA + "leader_names.json"))["names"] as Array).map(
		func(leader: String) -> String: return leader + LEADER_SUFFIX)
	var source := FileAccess.get_file_as_string(root.path_join(TERRAIN_SOURCE))
	var adjectives := source.substr(source.find("fn as_adjective"))
	adjectives = adjectives.left(adjectives.find("\n    }\n"))
	var pattern := RegEx.create_from_string("=> \"([^\"]+)\"")
	var grounds: Array = pattern.search_all(adjectives).map(
		func(found: RegExMatch) -> String: return found.get_string(1))
	return {
		"band.count": range(1, MAX_HEADCOUNT + 1).map(func(count: int) -> String: return str(count)),
		"biome.current_dominant": grounds,
		"site.last_discovered": places,
		"leadership.newest_chief": leaders,
		"leadership.newest_council": leaders,
		"fauna.most_hunted": beasts,
		"fauna.most_domesticated": beasts,
		"fauna.most_collapsed": beasts,
	}


static func _widest(values: Array, font: Font, size: int) -> String:
	var best := ""
	var best_width := 0.0
	for value: String in values:
		var width := font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		if width > best_width:
			best = value
			best_width = width
	return best


## `template` with every slot given the widest value its resolvers can produce.
func _fill(template: String, nouns: Dictionary, longest: Dictionary, beats: Array) -> String:
	var pattern := RegEx.create_from_string("\\{([a-z_]+)(\\.[a-z]+)?\\}")
	var out := template
	for found in pattern.search_all(template):
		var binding: Dictionary = nouns.get(found.get_string(1), {})
		var value := ""
		for resolver in [binding.get("from", ""), binding.get("fallback", "")]:
			var candidate := _resolve(resolver, longest, beats, {})
			if candidate.length() > value.length():
				value = candidate
		if not value.is_empty():
			out = out.replace(found.get_string(0), value)
	return out


## A `thread.<kind>.*` resolver is filled by whatever writes that kind of thread.
func _resolve(resolver: String, longest: Dictionary, beats: Array, visited: Dictionary) -> String:
	if longest.has(resolver):
		return longest[resolver]
	var parts := resolver.split(".")
	if parts.size() < 2 or parts[0] != "thread" or visited.has(parts[1]):
		return ""
	visited[parts[1]] = true
	var best := ""
	for beat: Dictionary in beats:
		var writes: Array = (beat.get("remembers", []) as Array).duplicate()
		for choice: Dictionary in beat.get("choices", []):
			writes.append_array(choice.get("remembers", []))
		for remembers: Dictionary in writes:
			if remembers.get("kind", "") != parts[1]:
				continue
			var source: Dictionary = (beat.get("nouns", {}) as Dictionary).get(remembers.get("slot", ""), {})
			for from in [source.get("from", ""), source.get("fallback", "")]:
				var candidate := _resolve(from, longest, beats, visited)
				if candidate.length() > best.length():
					best = candidate
	visited.erase(parts[1])
	return best


static func _json(path: String) -> Variant:
	return JSON.parse_string(FileAccess.get_file_as_string(path))

# ---- helpers ---------------------------------------------------------------------------------------

## A clean panel on `medium`: nothing told, and the next batch is the backfill.
func _fresh(medium: String) -> void:
	h._hud._telling.reset()
	h._hud.update_voice_medium(_medium(medium))
	await h._settle()
	_spoken.clear()
	_stops = 0


func _restore_voice() -> void:
	h._hud._telling.bind_voice(h._hud._narrator.line_progress)
	h._hud.reset_world_state()


func _resize(canvas: Vector2i) -> void:
	h._canvas_size = canvas
	await h._settle()
	await h._settle()


func _medium(medium: String) -> Array:
	return [{"faction": 0, "medium_id": medium, "medium_index": MEDIA.find(medium)}]


func _beat(tick: int, line: String, detail: String = GLOSS) -> Dictionary:
	return {"tick": tick, "kind": "narrative_beat", "label": line, "detail": detail}


func _any_arrow(telling: TellingPanel) -> bool:
	return telling.debug_arrows().any(func(arrow: Button) -> bool: return arrow.visible)


## Real pointer input on the control's own centre.
func _press(control: Control) -> void:
	var viewport: Viewport = h.get_viewport()
	var point := InputProbe.canvas_to_window(viewport, h.get_window(), control.get_global_rect().get_center())
	InputProbe.hover(viewport, point)
	await h.get_tree().process_frame
	InputProbe.press_left(viewport, point)
	InputProbe.release_left(viewport, point)


func _subtree_text(node: Node) -> String:
	var out := ""
	if node is Label:
		out += (node as Label).text + "\n"
	elif node is Button:
		out += (node as Button).text + "\n"
	elif node is RichTextLabel:
		out += (node as RichTextLabel).text + "\n"
	for child in node.get_children():
		out += _subtree_text(child)
	return out
