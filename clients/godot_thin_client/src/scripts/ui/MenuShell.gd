extends Control
class_name MenuShell

## The one shared menu surface (DRY). A single registry-driven shell renders BOTH the
## boot landing screen and the in-game ESC pause menu; the only thing that differs is
## `mode` ("landing" | "pause"), which re-filters the nav and re-lays-out the frame.
##
## - landing: full-bleed, no scrim (the owning LandingScreen paints the ground).
## - pause: a centered card floating over a dark scrim.
##
## Styled entirely through `HudStyle` so it matches the in-game command console. Functional
## items (New Game, Resume, Abandon, Exit) emit signals the owner acts on; Map Selection still
## renders an inert placeholder pane.
##
## **The New Game pane's peoples counts are LIVE too**, over the injected `FactionCapacity` seam
## (`set_faction_capacity`): the ceilings belong to the GRID, so the pane asks the server about the
## size and start profile the player has picked and re-asks when either changes. It renders ONE count
## row per start archetype the server reports, in catalog order and under the server's own label.
##
## **The Load and Save panes are LIVE**, over the injected `SaveSlots` seam (`set_save_slots`): they
## list what is on disk, write a slot, delete one, and emit `load_requested` for the one act that
## replaces a world. The seam is injected rather than built here for the same reason the fog row
## writes only `ClientSettings` — this file has no handle to `Main`, the `Inspector` or a
## `CommandClient`, and must not grow one.
##
## Signals out — the owner (LandingScreen / Main's PauseLayer) wires these:
##   new_game_requested(preset_id, width, height, seed, profile_id, archetype_counts)
##   load_requested(slot)
##   scenario_load_requested(path, scenario_name)
##   resume_requested / abandon_requested / exit_requested / apply_theme_requested

const HudStyle = preload("res://src/scripts/ui/HudStyle.gd")
const MapSizes = preload("res://src/scripts/MapSizes.gd")
## **THE ONE "is the player typing?" PREDICATE**, shared with the two polled-input sites it exists
## for (`MapView`'s pan/zoom, `Main`'s toggle hotkeys). Asked here about a single node rather than
## about the viewport, so that "this is a text field" has exactly one spelling in the client.
const TextEntryFocus = preload("res://src/scripts/TextEntryFocus.gd")

## `archetype_counts` is an Array of `{id: String, count: int}`, one per start archetype the player was
## offered, in catalog order. It is EMPTY when they were never offered a choice (the capacity ask went
## unanswered). The two are different requests and the owner must keep them apart: `count: 0` says "I
## play alone", while an empty array says "send no counts at all" — which the server answers with its
## unattended roster.
##
## **`seed` IS A STRING OF DIGITS, and that is not cosmetic.** The server parses the seed as a u64,
## whose top half does not fit a GDScript `int`; carrying the text is what lets the whole range
## survive the handoff. `"0"` means "derive from the run clock". Never emitted with a value this
## shell would refuse — `seed_error` gates the press.
signal new_game_requested(preset_id: String, width: int, height: int, seed: String, profile_id: String, archetype_counts: Array)
signal resume_requested
signal abandon_requested
signal exit_requested
## The Theme row's "Apply now" button. Installing the palette and rebuilding the scene is the
## OWNER's to perform (via the `GameLaunch` autoload) — this file's items emit, they do not act.
signal apply_theme_requested
## The Load pane's "Load selected". **The world handoff is the OWNER's**, exactly as `new_game` is:
## `LandingScreen` stashes the slot and swaps to `Main.tscn`, `Main` re-runs its own `_ready` against
## it, and the reveal gate decides when the loaded world is shown
## (`.claude/rules/core_sim/world-handoff.md`). This file sends `save_game` / `delete_save` itself —
## those change a file and no world — but it never sends `load_game`.
signal load_requested(slot: String)
## The open pane changed (`PANE_NONE` = none: the landing's title state). Owners that paint around
## the shell (the landing's quote) follow it rather than reading shell state.
signal pane_changed(pane_id: String)
## A scenario row loaded from the same Load pane. `path` is exactly what the server listed (a public one
## is `public:<file>.json`) and `scenario_name` is its display name, carried so the loading overlay can
## say which scenario is coming. The handoff is the owner's, as it is for `load_requested`.
signal scenario_load_requested(path: String, scenario_name: String)

const LANDING := "landing"
const PAUSE := "pause"

## The only shipped start profile — the seed the New Game command carries.
const DEFAULT_PROFILE_ID := "late_forager_tribe"

# ---- registry: ONE list drives both surfaces; `modes` is the only per-surface difference ----
const ITEMS := [
	{"id": "resume", "label": "Resume", "hint": "ESC", "modes": ["pause"], "danger": false},
	{"id": "new_game", "label": "New Game", "hint": "N", "modes": ["landing"], "danger": false},
	{"id": "map_selection", "label": "Map Selection", "hint": "M", "modes": ["landing", "pause"], "danger": false},
	{"id": "load", "label": "Load Game", "hint": "L", "modes": ["landing", "pause"], "danger": false},
	{"id": "save", "label": "Save Game", "hint": "S", "modes": ["pause"], "danger": false},
	{"id": "options", "label": "Options", "hint": "O", "modes": ["landing", "pause"], "danger": false},
	# `hint` is a LABEL, not a binding: no MenuShell code reads a key for any row (only the gameplay
	# keys in `KeyboardArbiter.REGISTRY` are real), so "G" claims nothing and is not a registry row.
	{"id": "manuals", "label": "Manuals", "hint": "G", "modes": ["landing", "pause"], "danger": false},
	{"id": "abandon", "label": "Abandon Run", "hint": "", "modes": ["pause"], "danger": true},
	{"id": "exit", "label": "Exit to Desktop", "hint": "", "modes": ["landing"], "danger": true},
]

# The two real world presets (mirrors core_sim/src/data/map_presets.json); blurbs copied from
# the shell prototype. `pinned` presets carry their own seed server-side, so the seed field is
# advisory for them (surfaced as "pinned" in the summary).
const PRESETS := [
	{
		"id": "earthlike",
		"name": "Earthlike (Oceans & Continents)",
		"seed_policy": "uses run seed",
		"pinned": false,
		"blurb": "Large oceans with continental shelves, 2–5 major landmasses, moderate-to-high river density, temperate/tropical mix with polar caps.",
	},
	{
		"id": "polar_contrast",
		"name": "Polar Microplate Contrast",
		"seed_policy": "seed pinned by preset",
		"pinned": true,
		"blurb": "Fragmented microplates under a hard climate gradient. Narrow habitable band, heavy ice at both caps, scarce river networks.",
	},
]

# ---- Load / Save panes ---------------------------------------------------------------------------
# The rows come from the `SaveSlots` seam (a real `list_saves` round trip), never from a fixture. The
# pane is a VIEW over that seam: it reads its state, calls its verbs, and emits `load_requested` for
# the one action that replaces a world.

## The two pane ids the saves builder serves, matched on rather than compared to literals at the
## three call sites that re-open or rebuild them.
## No pane open: the landing opens like this, rail over the painting.
const PANE_NONE := ""
const PANE_LOAD := "load"
const PANE_SAVE := "save"
## The Manuals pane's id: a document list and reader built by `ManualsPane`.
const PANE_MANUALS := "manuals"

## Meta-line separator, the same middot the setup pane's summary uses.
const SLOT_META_SEPARATOR := " · "
## Appended to the timestamp on the slot the game writes itself.
const SLOT_AUTO_TAG := "AUTO"
const SLOT_DIMENSIONS_FORMAT := "%d × %d"
const SLOT_TURN_FORMAT := "Turn %d"
## Shown in place of a campaign title a save did not carry one for.
const SLOT_TITLE_FALLBACK := "Untitled run"

## The Load pane's blurb, in its two modes. **The pause-mode one carries the consequence**, because
## loading from inside a run throws that run away — the same "say it in the surface, not in a modal"
## rule the Abandon pane and the Theme row follow.
const LOAD_BLURB_LANDING := "Pick a saved run to continue. The world is rebuilt exactly as it was written."
const LOAD_BLURB_PAUSE := "Loading rebuilds the world from the save. The run in progress is discarded and is not saved first."
## …and the button labels that go with them. The pause label states the loss in its own text and takes
## the `armed` variant, which is this shell's whole confirmation pattern for a destructive action.
const LOAD_BUTTON_LABEL := "Load selected"
const LOAD_BUTTON_LABEL_IN_RUN := "Load — discards this run"

const SAVE_BLURB := "Write the current run to a slot. The game keeps its own autosave slot, rewritten every few turns — ten by default — and it cannot be saved over by hand."
const SAVE_NAME_FIELD_LABEL := "Slot name"
const SAVE_NAME_PLACEHOLDER := "Name this save"
const SAVE_NAME_HINT := "Pick a slot below to overwrite it, or type a new name."
const SAVE_BUTTON_FORMAT := "Save to “%s”"
const SAVE_BUTTON_OVERWRITE_FORMAT := "Overwrite “%s”"
const SAVE_BUTTON_IDLE := "Save to slot"
const SAVE_NAME_FIELD_MIN_WIDTH := 300.0
## **NOTHING CARRIED A CARET ACROSS THIS REBUILD** — put it at the end of the text, which is where a
## field opened fresh, or just filled from a slot row, should start. Any real column is ≥ 0, so a
## negative sentinel cannot be confused with one.
const SAVE_NAME_CARET_AT_END := -1

## Delete is a two-step in the actions row rather than a modal: press once to arm, and the armed
## button says what it will destroy. Same shape as the Theme row's "Apply now — ends this run".
const DELETE_BUTTON_LABEL := "Delete"
const DELETE_CONFIRM_FORMAT := "Delete “%s” permanently"
const DELETE_CANCEL_LABEL := "Cancel"

## The list's four states, as lines. `LIST_READY` with no rows is the genuine "nothing saved yet" and
## reads as an invitation, not as a failure.
const SLOTS_PENDING_LINE := "Reading the saves folder…"
## The two scenario groups under the saved runs. A group with no entries is not drawn at all.
const SCENARIOS_HEADER := "Scenarios"
const DEV_SCENARIOS_HEADER := "Developer scenarios"
const SCENARIO_ROW_SEPARATION := 4
## The list scroller's own minimum height, so a short window still shows a few rows above the pinned
## actions, and the gap between rows (the pane body's own is 14).
const LIST_MIN_HEIGHT := 140
const LIST_SEPARATION := 10
const SLOTS_EMPTY_LINE := "No saved runs yet."
const SLOTS_EMPTY_LINE_SAVE := "No saved runs yet — this will be the first."
const SLOTS_RETRY_LABEL := "Try again"
const SAVE_IN_FLIGHT_LINE := "Writing the save…"
const LOAD_IN_FLIGHT_LINE := "Loading…"
const DELETE_IN_FLIGHT_LINE := "Deleting…"
const SAVE_DONE_FORMAT := "Saved to “%s”."
const DELETE_DONE_FORMAT := "Deleted “%s”."

# ---- New Game: the peoples counts ----------------------------------------------------------------
# Each control is a COUNT OF OTHERS, and it is worded that way everywhere: the player says how many
# peoples of a kind share the world, never how many factions the world has. The KINDS, their labels
# and their bounds are the server's (`FactionCapacity`): this file names no archetype.

## The setup pane's id, matched on rather than compared to a literal at the four sites that open,
## rebuild or return to it.
const PANE_NEW_GAME := "new_game"

## The row's label while no answer has named the archetypes yet: the one row there is states the
## count the world will be built with (none), under a heading that claims no kind.
const RIVALS_FIELD_LABEL := "Other peoples"

## The slider's readout: `0` is a word, every other count is the number.
const RIVALS_READOUT_NONE := "None"
const RIVALS_READOUT_FORMAT := "%d"
## Holds the readout's column while the word under it changes width, so dragging the slider does not
## make the row breathe.
const RIVALS_READOUT_MIN_WIDTH := 88.0
const RIVALS_SLIDER_STEP := 1.0
## **THE HEIGHT THE CONTROL ROW OCCUPIES, RESERVED BY THE STATES THAT HAVE NO CONTROL.** The caption
## states are shorter than the slider state, so without this the seed field, the summary and the
## actions row all jump every time an answer changes the row's shape. A fixed figure because it is a
## property of the slider at this theme, and `menu_preview`'s `_assert_row_height_is_stable` compares
## the two states' real heights — so a theme that moves the slider fails there rather than silently
## reintroducing the jump.
const RIVALS_CONTROL_ROW_HEIGHT := 18.0

## The caption under the row, in its four states. It is a CAPTION, always on screen, for the same
## reason the Theme row's is: the one thing the control cannot show is why it is offering what it is.
const RIVALS_CAPTION_PENDING := "Asking how many this map can seat…"
## **AN UNANSWERED ASK GETS NO CAPTION AT ALL — the row states its COUNT instead.** There were two
## sentences here, one for a server that replied without a count and one for a server that never
## replied, and both were rejected on sight: the row's question is *how many others?*, its answer is
## *none*, and the readout says that in one word. A player has no model of capacity queries and needs
## none to pick a map size, so the reason a number is missing belongs in the log and in
## `.claude/rules/client/new-game-setup.md` — never on this screen. What an unreachable server costs
## the player is said once, by "Begin the trail" being unavailable, and nowhere else.
## A genuine 0 ceiling: a grid too small to seat a second start at the distance worldgen keeps between
## them. Not a failure, and not rendered as one.
const RIVALS_CAPTION_ALONE := "This map is too small to seat another people apart from yours — you will be alone in the world."
## The working-state caption, one line under all the rows: the per-row ceilings are what the sliders
## stop at, so the sentence states the premise rather than a number.
## The row's caption in its working state carries the BLURB as well as the ceiling, in one line
## rather than two: this is the tallest pane in the shell, and every line added above the actions row
## pushes "Begin the trail" further under the fold on a short window.
const RIVALS_CAPTION_SHARED := "Others share the world, each taking its own start far from you, up to what this map can seat. Nothing drives them yet."

## The summary line's value for a count that was never offered. It stays distinct from an explicit
## `none` because the REQUEST is different — no count is named, and the server answers that with its
## unattended roster — even though both land on a world with no rivals in it.
## **HOW OFTEN AN UNREACHABLE SERVER IS ASKED AGAIN**, while the setup pane is up and only while it
## believes nothing is listening. A clock exists here at all because this state now DISABLES "Begin
## the trail": a latched block has to clear itself, and the alternatives are controls a stuck player
## has no reason to find (leave the pane and come back, or click a different map size). Slow enough
## that the failed connects are not a spin — a refused TCP connect on localhost returns immediately,
## so this interval is the whole cost — and quick enough that a server started after the client is
## picked up before the player has read the caption twice.
const RIVALS_RETRY_SECONDS := 3.0

const RIVALS_SUMMARY_UNSET := "none asked for"
## The summary pair's key while no archetype is known to name.
const RIVALS_SUMMARY_KEY_UNSET := "Others"
const RIVALS_SUMMARY_NONE := "none"

# ---- the rail notice: what is wrong with this session ---------------------------------------------
## **THE ONE SENTENCE FOR "NOTHING IS LISTENING", AND THE ONLY PLACE THIS SCREEN EXPLAINS ITSELF.**
## Raised by two paths that are the same fact — a capacity ask that reached no server (this shell's own
## `_server_unreachable`), and a run that could not start because the seat claim went unanswered
## (`Main._on_seat_refused`, which hands this very constant back through `set_notice`). One statement
## and one thing to do about it: a player has no model of seats, claims or capacity queries, and the
## rival row deliberately says nothing at all, so this line is what stops a greyed-out
## "Begin the trail" being unexplained.
const NOTICE_NO_SERVER := "Unable to connect to the server. Please try restarting the game."
## How solid the notice's DANGER wash sits over the rail. The same weight `HudStyle.SIGNAL_WASH` gives
## a selected nav row, in the other state colour: a notice must read as a condition, never as a
## control the player could press.
const NOTICE_WASH_ALPHA := 0.14
## How solid the landing screen's pane card sits over the title painting. Between the menu rail
## (no card, only LandingScreen's veil at 0.35-0.88) and an opaque card, so the painting shows
## through while the pane still reads as a surface.
const LANDING_PANE_ALPHA := 0.65

# ---- layout constants (named; no bare literals) ----
const LANDING_PAD_X := 72.0
const LANDING_PAD_Y := 56.0
# Cap the landing shell width so the setup pane doesn't stretch edge-to-edge on
# an ultra-wide monitor (rail + gap + ~780px pane + shell padding). Left-aligned;
# shrinks below this on narrower windows.
const LANDING_MAX_WIDTH := 1180.0
const PAUSE_OUTER_MARGIN := 40.0
const PAUSE_MAX_WIDTH := 960.0
const PAUSE_MIN_WIDTH := 520.0
const PAUSE_MAX_HEIGHT := 720.0
const RAIL_WIDTH_LANDING := 330.0
const RAIL_WIDTH_PAUSE := 250.0
const COLUMN_GAP := 40
const RAIL_GAP := 34
const NAV_GAP := 3
const SHELL_PAD := 26
const CARD_RADIUS := 10
const CTRL_RADIUS := 7
const NAV_PAD_X := 13
const NAV_PAD_Y := 10
const CARD_PAD := 13
## Wide enough to show `SEED_MAX_LENGTH` digits in the field's own font plus the stylebox padding
## `HudStyle.apply_line_edit` sets, so a seed pasted back in is READ back rather than scrolled. It
## was 160.0, sized for the 12-character cap below; `menu_preview` MEASURES a full-width seed in the
## field's own font (206px at the shipped one) and fails if this constant is under it, so a theme
## that grows the text cannot quietly start clipping. The slack above the measurement is the caret's
## room after the last digit. The field is `SIZE_FILL` inside a pane far wider than this, so the
## number only bites on a narrow window.
const SEED_FIELD_MIN_WIDTH := 260.0
## **THE FULL DECIMAL WIDTH OF A u64**, which is what a seed is. The cap was 12, so a seed the game
## itself minted — `6186994682829664034`, 19 digits — was TRUNCATED on the way back in and replayed a
## different world. See `SEED_MAX_TEXT` for why the value is carried as text.
const SEED_MAX_LENGTH := 20
## The largest seed the server can parse, **as digits, because that is the only form that holds it**.
## A GDScript `int` is signed 64-bit and stops at 9223372036854775807; roughly half of all
## clock-derived seeds are above that, so a seed round-tripped through an `int` would be accepted,
## silently changed, and generate a different world. The comparison below is made on the text.
const SEED_MAX_TEXT := "18446744073709551615"
## The seed that means "derive from the run clock" — what an empty field sends.
const SEED_UNSEEDED := "0"
## The field's caption while the text can be used, and the two refusals. A u64 has no sign and no
## separators, so anything but digits is a seed the server cannot parse — refused HERE rather than
## discovered by a `new_game` that never answers and a loading overlay that never lifts.
const SEED_NOTE_HINT := "0 = derive from clock"
const SEED_NOTE_NOT_DIGITS := "A seed is digits only."
const SEED_NOTE_TOO_LARGE_FORMAT := "The largest seed is %s."

# ---- font sizes ----
const TITLE_SIZE_LANDING := 44
## The wordmark's serif: the title's own face in every theme, so it is not a HudStyle palette value.
const TITLE_FONT := preload("res://assets/fonts/fraunces/Fraunces.ttf")
const TITLE_FONT_WEIGHT := 600
const TITLE_WEIGHT_AXIS := "wght"
const TITLE_SIZE_PAUSE := 26
const PANE_TITLE_SIZE := 16
const EYEBROW_SIZE := 11
const BODY_SIZE := 14
const NAV_LABEL_SIZE := 17
const HINT_SIZE := 11
const CARD_NAME_SIZE := 14
const CARD_BLURB_SIZE := 13
const SIZE_NAME_SIZE := 13
const SIZE_DIM_SIZE := 11
const SUMMARY_KEY_SIZE := 11
const SUMMARY_VAL_SIZE := 12
const NOTE_SIZE := 11
const SPEED_ROW_SEPARATION := 4
const SPEED_ROW_TITLE_SIZE := 13
const SPEED_READOUT_FORMAT := "%.2f×"
## The interface-scale row reads as a PERCENTAGE (`135%`), the conventional unit for a UI scale,
## rather than the speed rows' `×` multiplier. Whole percent only: `UI_SCALE_STEP` is 0.05, so
## rounding lands exactly on 75, 80, … 150 and float drift can never surface a `134%`.
const PERCENT_READOUT_FORMAT := "%d%%"
## Percent per unit of scale factor — 1.0 is 100%.
const PERCENT_PER_UNIT := 100.0
## Meta key on each speed slider carrying its default, so "Restore defaults" resets it.
const SPEED_DEFAULT_META := "speed_default"
const SPEED_READOUT_META := "speed_readout"
## Meta key carrying the row's readout formatter, so the "Restore defaults" path — which reaches the
## label back through the slider's meta rather than through the builder — renders in the SAME unit
## the row shows while dragging.
const SPEED_FORMATTER_META := "speed_formatter"
## Same default-in-meta pattern for the Options-pane boolean rows.
## Why the fog switch is locked ON; the same sentence the `F` key shows.
const FOG_LOCKED_TOOLTIP := "Fog stays on while other peoples share the world."
const TOGGLE_DEFAULT_META := "toggle_default"

## The Theme row's caption, in its two states. It is a CAPTION, always on screen, not a tooltip: the
## row is the one Options control that does not take effect the instant it is used, and a state the
## player has to hover to discover is one they will not discover.
const THEME_CAPTION_SETTLED := "Applied."
const THEME_CAPTION_PENDING := "Not applied yet."
## The pause-mode pending caption. Applying reloads the current scene, which re-runs `Main._ready` and
## so reconnects and asks for a new world — the run does not survive it, and the caption says so
## beside a button that says so too.
const THEME_CAPTION_PENDING_IN_RUN := "Not applied yet. Applying rebuilds the world and ends this run."
## The button's two labels. The pause-mode one carries its consequence in its own text, the same way
## "Abandon and return to menu" does — that is the house pattern for a destructive action here, and
## it is why this row has no modal confirm.
const THEME_APPLY_LABEL := "Apply now"
const THEME_APPLY_LABEL_IN_RUN := "Apply now — ends this run"

# The masthead title tone — warm parchment, the one place the dark console admits a light accent
# (mirrors the prototype's --parchment / #f2e6bf). Not in HudStyle because nothing else uses it.
const TITLE_COLOR := Color(0.949, 0.902, 0.749, 1.0)

@export var mode: String = LANDING:
	set = set_mode

var _built := false

# structural nodes
var _scrim: ColorRect
var _shell: PanelContainer
var _columns: HBoxContainer
var _rail: VBoxContainer
var _pane_panel: PanelContainer
var _pane_body: VBoxContainer
## The pane's own scroller. The saves panes switch its vertical scrolling OFF and pin their header and
## actions, scrolling only the list (`_list_scroll`); every other pane scrolls as a whole.
var _pane_scroll: ScrollContainer
## **THE SAVES PANES' ONE LIST SCROLLER** — holds the saved runs and both scenario groups, so the Load /
## Save button is never scrolled away however long the list is. `_selected_row` is the selected card,
## kept in view; `_list_scroll_value` carries the scroll position across a rebuild.
var _list_scroll: ScrollContainer = null
var _selected_row: Control = null
var _list_scroll_value := 0
var _list_scroll_pane := ""
var _title_label: Label
var _nav_box: VBoxContainer

# selection state (shared across setup/map_selection panes, like the prototype)
var _active_pane := PANE_NONE
var _selected_preset := "earthlike"
var _selected_size := MapSizes.DEFAULT_KEY
var _seed_edit: LineEdit
## The caption under the seed field, held so it can be RE-WORDED in place on every keystroke. Same
## reason the rival row's nodes are held: rebuilding the pane would take the caret out of the field
## the player is typing into (`.claude/rules/client/save-load-menu.md`).
var _seed_note: Label = null
var _summary_box: HBoxContainer
var _nav_rows := {}   # id -> {row, item, hover}
## The Options-pane speed sliders (rebuilt each time the pane is opened), so
## "Restore defaults" can reset them to their per-slider `SPEED_DEFAULT_META` value.
var _speed_sliders: Array = []
## The Options-pane boolean rows, same lifetime and same reset contract as `_speed_sliders`.
var _option_toggles: Array = []
## The Fog of war switch inside `_option_toggles`, held so a server report (`fog_off_allowed`) can lock
## and unlock it while the pane is open. Freed with the pane, so every use checks validity.
var _fog_toggle: CheckButton = null
## The Theme row's three parts, rebuilt with the pane. Held because "Restore defaults" has to move the
## picker AND re-word the caption, and because caption + button are re-derived together on every pick.
var _theme_picker: OptionButton = null
## The Frame rate row's picker, held so "Restore defaults" can move it.
var _max_fps_picker: OptionButton = null
## The "Swipe" row's picker, kept so "Restore defaults" can reset it.
var _swipe_picker: OptionButton = null
const MAX_FPS_LABEL_FORMAT := "%d fps"
const MAX_FPS_UNLIMITED_LABEL := "Unlimited"
const MAX_FPS_CAPTION_FORMAT := "Lower runs cooler; drops to %d fps when the game is in the background."
const SWIPE_LABELS := ["Pan", "Zoom"]
const SWIPE_MODIFIER_MACOS := "Option"
const SWIPE_MODIFIER := "Alt"
const SWIPE_CAPTION_FORMAT := "Trackpad or Magic Mouse, on the map and the order of battle. Hold %s while swiping to do the other."
var _theme_caption: Label = null
var _theme_apply: Button = null
## The Manuals pane's body, held so Escape can close its reader (`consume_escape`) and re-nulled with
## the pane like the rival-row nodes are.
var _manuals: ManualsPane = null

## **THE FACTION-CAPACITY SEAM, INJECTED** (`set_faction_capacity`), on the same terms as the save
## channel below: this file holds no socket. Null until the owner hands one in — which is exactly the
## state a harness renders in, and the state the pane must still offer a startable game from.
var _faction_capacity: FactionCapacity = null
## The player's count per archetype, keyed by the archetype id the server reported. A row absent here
## has not been seeded from an answer yet.
var _counts: Dictionary = {}
## The server's `display_label` per archetype id, remembered from the last answer.
var _labels: Dictionary = {}
## Has the player MOVED this row's control, by archetype id? An answer that lands before they touch a
## row opens it on the server's default; one that lands after (a map size changed) must keep their pick,
## clamped to the new ceiling, rather than silently resetting it to the default.
var _picked: Dictionary = {}
## The rows' contents, held so an answer landing can update them IN PLACE. The setup pane is not rebuilt
## for it — the seed field lives in that pane, and a rebuild under a player mid-word is the caret defect
## the Save pane already paid for — and neither are these nodes, which is a separate promise: see
## `_refresh_rivals_row`. `_rival_rows` maps an archetype id to `{slider, readout}`.
var _rivals_box: VBoxContainer = null
var _rival_rows: Dictionary = {}
var _rival_caption: Label = null
## The ids the standing rows were built for, joined (`""` before any answer). A row set is rebuilt only
## when this changes, never for a new count or a new ceiling.
var _rivals_shape := ""
## Has this row set ever rendered an ANSWER? It is what makes a re-ask different from a first ask: there
## is something worth keeping on screen only once there is something on screen. Reset with the pane,
## because a freshly built row has nothing to preserve.
var _rivals_answered_once := false
## **THE LATCH THAT SAYS "NOTHING IS LISTENING"**, held ACROSS the retry that would otherwise blink it.
## Set by a transport failure, cleared by any answer that came from a server; a `PENDING` seam
## deliberately leaves it alone, because that pending ask is this screen's own retry and re-rendering
## it as "asking…" would flicker both the caption and the button every `RIVALS_RETRY_SECONDS`. It is
## also why a merely-pending FIRST ask — the normal case for a moment at every startup — never
## disables anything: the latch is false until something has actually failed. See
## `_note_server_reachability`.
var _server_unreachable := false
## The setup pane's primary action, held so the reachability latch can lock and unlock it. Rebuilt and
## re-nulled with the pane, exactly like the rival row's nodes.
var _begin_button: Button = null
## The re-ask clock. Landing mode: runs while `_server_unreachable` or the handed-in notice is
## `NOTICE_NO_SERVER`, on ANY pane (the landing opens on none). Pause mode: only while the setup
## pane is up and the latch holds.
var _capacity_retry: Timer = null

## **THE RAIL NOTICE'S TEXT AND NODES** (`set_notice`). Held rather than passed straight to a label
## because the owner can hand a notice in before this shell has built anything — `LandingScreen`
## reads it out of the `GameLaunch` handoff in its own `_ready`, which runs before nothing at all is
## guaranteed to exist here. Empty text is the healthy case and draws nothing.
var _notice_text := ""
var _notice_panel: PanelContainer = null
var _notice_label: Label = null

## **THE SAVE CHANNEL SEAM, INJECTED** (`set_save_slots`). `MenuShell` holds no socket and no handle
## to `Main` — the same boundary the fog row keeps — so the owner builds the seam over its command
## client and hands it in. Null until then, which is exactly the state a harness renders in.
var _save_slots: SaveSlots = null
## Which row the Load/Save panes are pointed at (`""` = none). Shared across the two panes on purpose:
## a player who just saved over "midwinter" and switches to Load is still talking about that slot.
var _selected_slot := ""
## **THE SCENARIO LISTING SEAM, INJECTED** (`set_scenario_listing`), and the scenario row the Load pane
## is pointed at (`""` = none). ONE selection spans the pane: picking a scenario clears `_selected_slot`
## and picking a save clears this, so the single Load button always loads exactly what is highlighted.
var _scenario_listing: ScenarioListing = null
var _selected_scenario := ""
## The Save pane's name field and its live text, held so a rebuild (an answer landing) restores what
## was typed instead of clearing it under the player's hands.
var _save_name_edit: LineEdit = null
var _save_name_text := ""
## Where the NEXT build of that field puts its caret: the column the editing field reported, or
## `SAVE_NAME_CARET_AT_END` when the text came from somewhere other than typing. Sticky, so a rebuild
## the player did not cause (a list answer landing mid-word) does not move the caret either.
var _save_name_caret := SAVE_NAME_CARET_AT_END
## The slot the Delete button is ARMED for (`""` = not armed). Cleared by any rebuild that is not the
## confirm press itself, so an arm cannot survive a changed selection.
var _delete_armed_slot := ""
## The last finished op, as a line under the actions row: `{"text": String, "ok": bool}`, or `{}`.
var _last_op_note := {}


func active_pane() -> String:
	return _active_pane


func set_mode(value: String) -> void:
	mode = value
	if _built:
		_apply_mode()


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build()
	_built = true
	resized.connect(_on_resized)
	ClientSettings.fog_off_allowed_changed.connect(_refresh_fog_toggle)
	_apply_mode()


func _build() -> void:
	_scrim = ColorRect.new()
	_scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_scrim.color = Color(HudStyle.GROUND.r, HudStyle.GROUND.g, HudStyle.GROUND.b, 0.82)
	_scrim.mouse_filter = Control.MOUSE_FILTER_STOP  # swallow clicks behind the pause card
	add_child(_scrim)

	_shell = PanelContainer.new()
	add_child(_shell)

	var shell_margin := MarginContainer.new()
	shell_margin.add_theme_constant_override("margin_left", SHELL_PAD)
	shell_margin.add_theme_constant_override("margin_right", SHELL_PAD)
	shell_margin.add_theme_constant_override("margin_top", SHELL_PAD)
	shell_margin.add_theme_constant_override("margin_bottom", SHELL_PAD)
	_shell.add_child(shell_margin)

	_columns = HBoxContainer.new()
	_columns.add_theme_constant_override("separation", COLUMN_GAP)
	shell_margin.add_child(_columns)

	_rail = VBoxContainer.new()
	_rail.add_theme_constant_override("separation", RAIL_GAP)
	_rail.size_flags_vertical = Control.SIZE_FILL
	_columns.add_child(_rail)
	_build_rail()

	_pane_panel = PanelContainer.new()
	_pane_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pane_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_columns.add_child(_pane_panel)

	var pane_scroll := ScrollContainer.new()
	_pane_scroll = pane_scroll
	pane_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	pane_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pane_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_pane_panel.add_child(pane_scroll)

	_pane_body = VBoxContainer.new()
	_pane_body.add_theme_constant_override("separation", 14)
	_pane_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Fills the pane's height, which is what lets a saves pane's list scroller take the room between its
	# pinned header and actions. Panes that scroll as a whole are unaffected: their content is taller.
	_pane_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pane_scroll.add_child(_pane_body)

	# The re-ask clock. Built here rather than on demand so it has the shell's lifetime and there is
	# exactly one of it; it is STOPPED unless the setup pane is up and the server is unreachable
	# (`_refresh_capacity_retry`), so a healthy screen never runs it.
	_capacity_retry = Timer.new()
	_capacity_retry.wait_time = RIVALS_RETRY_SECONDS
	_capacity_retry.autostart = false
	_capacity_retry.timeout.connect(_on_capacity_retry_timeout)
	add_child(_capacity_retry)


func _build_rail() -> void:
	var wordmark := VBoxContainer.new()
	wordmark.add_theme_constant_override("separation", 8)
	_rail.add_child(wordmark)

	_title_label = Label.new()
	_title_label.text = "Out of the Cradle"
	var title_font := FontVariation.new()
	title_font.base_font = TITLE_FONT
	title_font.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag(TITLE_WEIGHT_AXIS): TITLE_FONT_WEIGHT}
	_title_label.add_theme_font_override("font", title_font)
	_title_label.add_theme_color_override("font_color", TITLE_COLOR)
	_title_label.add_theme_font_size_override("font_size", TITLE_SIZE_LANDING)
	wordmark.add_child(_title_label)

	# **THE NOTICE SITS ON THE RAIL, ABOVE THE NAV IT POINTS AT.** It is built once with the rail and
	# not with a pane: the thing it reports (a run that could not start) is a fact about the SESSION,
	# so it must survive every pane change and sit beside the two moves that answer it — New Game and
	# Load Game, the rows directly below.
	_notice_panel = PanelContainer.new()
	_notice_panel.visible = false
	_notice_panel.add_theme_stylebox_override("panel", _notice_stylebox())
	# **THE BOX HOLDS ONE SENTENCE AND NOTHING ELSE** — no eyebrow, no heading. The border is what says
	# something is wrong; a label over one line of plain prose only adds a second thing to read.
	_notice_label = Label.new()
	_notice_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_notice_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_notice_label.add_theme_font_size_override("font_size", BODY_SIZE)
	_notice_label.add_theme_color_override("font_color", HudStyle.INK)
	_notice_panel.add_child(_notice_label)
	_rail.add_child(_notice_panel)

	_nav_box = VBoxContainer.new()
	_nav_box.add_theme_constant_override("separation", NAV_GAP)
	_rail.add_child(_nav_box)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_rail.add_child(spacer)


# ---- mode application -------------------------------------------------------
func _apply_mode() -> void:
	var is_pause := mode == PAUSE
	_scrim.visible = is_pause
	_title_label.add_theme_font_size_override(
		"font_size", TITLE_SIZE_PAUSE if is_pause else TITLE_SIZE_LANDING
	)
	_rail.custom_minimum_size.x = RAIL_WIDTH_PAUSE if is_pause else RAIL_WIDTH_LANDING
	if is_pause:
		_shell.add_theme_stylebox_override("panel", HudStyle.card_stylebox())
		_pane_panel.add_theme_stylebox_override("panel", HudStyle.empty_stylebox())
	else:
		_shell.add_theme_stylebox_override("panel", HudStyle.empty_stylebox())
		_pane_panel.add_theme_stylebox_override("panel", _card_stylebox())
	if not _pane_visible_in_mode(_active_pane):
		_active_pane = "resume" if is_pause else PANE_NONE
	_apply_shell_layout()
	_rebuild_nav()
	_apply_notice()
	_show_pane(_active_pane)


func _on_resized() -> void:
	_apply_shell_layout()


func _apply_shell_layout() -> void:
	if _shell == null:
		return
	var sz := size
	_shell.anchor_left = 0.0
	_shell.anchor_top = 0.0
	_shell.anchor_right = 0.0
	_shell.anchor_bottom = 0.0
	if mode == PAUSE:
		var avail_w: float = max(PAUSE_MIN_WIDTH, sz.x - 2.0 * PAUSE_OUTER_MARGIN)
		var w: float = min(PAUSE_MAX_WIDTH, avail_w)
		var h: float = min(PAUSE_MAX_HEIGHT, sz.y - 2.0 * PAUSE_OUTER_MARGIN)
		_shell.position = Vector2((sz.x - w) * 0.5, (sz.y - h) * 0.5)
		_shell.size = Vector2(w, h)
	else:
		var landing_w: float = min(LANDING_MAX_WIDTH, max(0.0, sz.x - 2.0 * LANDING_PAD_X))
		_shell.position = Vector2(max(LANDING_PAD_X, (sz.x - landing_w) * 0.5), LANDING_PAD_Y)
		_shell.size = Vector2(
			landing_w,
			max(0.0, sz.y - 2.0 * LANDING_PAD_Y)
		)


func _pane_visible_in_mode(pane_id: String) -> bool:
	for item in ITEMS:
		if String(item["id"]) == pane_id:
			return mode in item["modes"]
	return false


# ---- nav --------------------------------------------------------------------
func _rebuild_nav() -> void:
	for child in _nav_box.get_children():
		child.queue_free()
	_nav_rows.clear()
	for item in ITEMS:
		if not (mode in item["modes"]):
			continue
		_nav_box.add_child(_make_nav_row(item))
	_refresh_nav_active()


func _make_nav_row(item: Dictionary) -> PanelContainer:
	var row := PanelContainer.new()
	row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var hb := HBoxContainer.new()
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_theme_constant_override("separation", 12)
	row.add_child(hb)

	var tick := Label.new()
	tick.name = "Tick"
	tick.text = "▸"
	tick.add_theme_font_size_override("font_size", HINT_SIZE)
	tick.add_theme_color_override("font_color", Color(0, 0, 0, 0))
	hb.add_child(tick)

	var label := Label.new()
	label.text = String(item["label"])
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_font_size_override("font_size", NAV_LABEL_SIZE)
	label.add_theme_color_override(
		"font_color", HudStyle.DANGER if bool(item["danger"]) else HudStyle.INK_DIM
	)
	hb.add_child(label)

	var hint := Label.new()
	hint.text = String(item["hint"])
	hint.add_theme_font_size_override("font_size", HINT_SIZE)
	hint.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	hb.add_child(hint)

	row.gui_input.connect(_on_nav_input.bind(item))
	row.mouse_entered.connect(_on_nav_hover.bind(item, true))
	row.mouse_exited.connect(_on_nav_hover.bind(item, false))
	_nav_rows[String(item["id"])] = {"row": row, "item": item, "hover": false}
	return row


func _on_nav_input(event: InputEvent, item: Dictionary) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		_activate_item(String(item["id"]))


func _on_nav_hover(item: Dictionary, entered: bool) -> void:
	var record: Variant = _nav_rows.get(String(item["id"]), null)
	if record is Dictionary:
		(record as Dictionary)["hover"] = entered
	_refresh_nav_active()


func _activate_item(id: String) -> void:
	if id == "resume":
		emit_signal("resume_requested")
		return
	_active_pane = id
	_refresh_nav_active()
	if _is_saves_pane(id):
		# The saves panes' content lives on the server, so opening one is also an ASK.
		_open_saves_pane()
		return
	_show_pane(id)
	if id == PANE_NEW_GAME:
		# So does the New Game pane's rival ceiling. Asked from the explicit open rather than from
		# `_show_pane` — which also runs on every rebuild — and this is the one retry a failed
		# capacity ask gets, since a rebuild-driven one would spin the socket while the pane is up.
		if _faction_capacity != null and _faction_capacity.state == FactionCapacity.STATE_FAILED:
			_faction_capacity.retry()
		else:
			_request_faction_capacity()


func _refresh_nav_active() -> void:
	for id in _nav_rows:
		var record: Dictionary = _nav_rows[id]
		var row: PanelContainer = record["row"]
		var item: Dictionary = record["item"]
		var active := String(id) == _active_pane
		var hover := bool(record.get("hover", false))
		row.add_theme_stylebox_override(
			"panel", _nav_stylebox(active, hover, bool(item["danger"]))
		)
		var tick: Label = row.get_node("HBoxContainer/Tick") if row.has_node("HBoxContainer/Tick") else null
		if tick == null:
			# HBox is unnamed; fetch the first Label child's sibling reliably.
			var hb := row.get_child(0)
			tick = hb.get_node("Tick")
		tick.add_theme_color_override(
			"font_color", HudStyle.SIGNAL if active else Color(0, 0, 0, 0)
		)


func _nav_stylebox(active: bool, hover: bool, danger: bool) -> StyleBox:
	if not active and not hover:
		var empty := StyleBoxFlat.new()
		empty.draw_center = false
		empty.set_corner_radius_all(CTRL_RADIUS)
		_pad_stylebox(empty, NAV_PAD_X, NAV_PAD_Y)
		return empty
	var sb := StyleBoxFlat.new()
	sb.set_corner_radius_all(CTRL_RADIUS)
	sb.set_border_width_all(1)
	_pad_stylebox(sb, NAV_PAD_X, NAV_PAD_Y)
	if active:
		sb.bg_color = HudStyle.SIGNAL_WASH
		sb.border_color = HudStyle.SIGNAL_DEEP
	else:  # hover
		# The ghost button's resting fill, READ from the palette rather than repeated as a literal —
		# a hovered nav row and a secondary button are the same "this is actionable" surface.
		sb.bg_color = HudStyle.GHOST_BG
		sb.border_color = HudStyle.DANGER if danger else HudStyle.SIGNAL_DEEP
	return sb


# ---- panes ------------------------------------------------------------------
func _show_pane(pane_id: String) -> void:
	# The outgoing pane may hold the keyboard (the Save pane's name field, the setup pane's seed
	# field). `queue_free` releases focus only when the node actually leaves the tree at the end of
	# the frame, so the release is made HERE, before the rebuild — see `release_text_focus`.
	release_text_focus()
	# No pane = no card: the painting shows through beside the rail. Pause always has a pane.
	_pane_panel.visible = pane_id != PANE_NONE
	pane_changed.emit(pane_id)
	# The rival rows are rebuilt with the pane they live in; a reference to the outgoing ones would have
	# `_refresh_rivals_row` writing into a freed node on the next answer.
	_rivals_box = null
	_rival_rows = {}
	_rival_caption = null
	_rivals_shape = ""
	_rivals_answered_once = false
	_begin_button = null
	_seed_note = null
	_manuals = null
	# A rebuild of the SAME saves pane keeps where the list was scrolled to; another pane starts at top.
	_list_scroll_value = _list_scroll.scroll_vertical \
		if is_instance_valid(_list_scroll) and _list_scroll_pane == pane_id else 0
	_list_scroll = null
	_selected_row = null
	_list_scroll_pane = ""
	_pane_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	for child in _pane_body.get_children():
		child.queue_free()
	match pane_id:
		PANE_NEW_GAME:
			_build_setup_pane()
		"map_selection":
			_build_map_selection_pane()
		PANE_LOAD:
			_build_saves_pane(false)
		PANE_SAVE:
			_build_saves_pane(true)
		"options":
			_build_options_pane()
		PANE_MANUALS:
			_build_manuals_pane()
		"abandon":
			_build_abandon_pane()
		"exit":
			_build_exit_pane()
		"resume":
			pass  # empty pane — the nav Resume row is the whole affordance
	# The re-ask clock belongs to the setup pane, so it starts and stops with the pane that owns it.
	_refresh_capacity_retry()


func _build_setup_pane() -> void:
	_add_pane_header("New Game", "Campaign setup")
	_add_paragraph("Every run begins with one scout band of thirty on unequal land. What the land gives is what you get — choose where that argument starts.")

	_add_field_label("World preset")
	for preset in PRESETS:
		_pane_body.add_child(_make_preset_card(preset))

	_add_field_label("Map size")
	_pane_body.add_child(_make_size_row())

	_pane_body.add_child(_make_rivals_row())

	_add_field_label("Seed")
	_seed_edit = LineEdit.new()
	_seed_edit.text = "0"
	_seed_edit.max_length = SEED_MAX_LENGTH
	_seed_edit.custom_minimum_size.x = SEED_FIELD_MIN_WIDTH
	_seed_edit.size_flags_horizontal = Control.SIZE_FILL
	_style_line_edit(_seed_edit)
	_seed_edit.text_changed.connect(func(_t): _on_seed_changed())
	_pane_body.add_child(_seed_edit)
	_seed_note = _add_note(SEED_NOTE_HINT)
	_refresh_seed_note()

	_summary_box = HBoxContainer.new()
	_summary_box.add_theme_constant_override("separation", 22)
	var summary_panel := PanelContainer.new()
	summary_panel.add_theme_stylebox_override("panel", _summary_stylebox())
	summary_panel.add_child(_summary_box)
	_pane_body.add_child(summary_panel)
	_refresh_summary()

	var actions := _make_actions_row()
	_begin_button = Button.new()
	_begin_button.text = "Begin the trail"
	HudStyle.apply_button(_begin_button, "primary")
	_begin_button.pressed.connect(_on_begin_pressed)
	actions.add_child(_begin_button)
	# A pane built while nothing is listening opens with the action already locked, rather than locking
	# it a frame later when the next answer lands.
	_refresh_begin_enabled()

	var preview := Button.new()
	preview.text = "Preview map"
	HudStyle.apply_button(preview, "ghost")
	preview.pressed.connect(_activate_item.bind("map_selection"))
	actions.add_child(preview)
	_pane_body.add_child(actions)


func _build_map_selection_pane() -> void:
	_add_pane_header("Map Selection", "World preset")
	_add_paragraph("Presets shape the generating inputs — sea level, continent scale, river density — and let the world fall out of them. Nothing here paints a result directly.")
	for preset in PRESETS:
		_pane_body.add_child(_make_preset_card(preset))
	var actions := _make_actions_row()
	var regen := Button.new()
	regen.text = "Regenerate world"
	HudStyle.apply_button(regen, "primary")
	regen.disabled = true  # inert placeholder — regeneration is server-side work
	actions.add_child(regen)
	var back := Button.new()
	back.text = "Back to setup"
	HudStyle.apply_button(back, "ghost")
	back.pressed.connect(_activate_item.bind(PANE_NEW_GAME))
	actions.add_child(back)
	_pane_body.add_child(actions)


## **THE ONE BUILDER FOR BOTH SAVE PANES.** They share the slot list, the selection and every state
## the seam can be in; only the blurb, the field and the action row differ, exactly as the landing and
## pause shells share one nav.
##
## Rebuilt whole on every answer from the seam (`_on_slots_changed` / `_on_save_op_finished`). That is
## cheap here — a pane is a few dozen Labels — and it is what keeps "what is on screen" a pure
## function of the seam's state rather than a set of widgets patched from three directions.
func _build_saves_pane(is_save: bool) -> void:
	var in_run := mode == PAUSE
	# The pane no longer scrolls as a whole: the header and actions are pinned and only the list moves.
	_pane_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_list_scroll_pane = PANE_SAVE if is_save else PANE_LOAD
	if is_save:
		_add_pane_header("Save Game", "This run")
		_add_paragraph(SAVE_BLURB)
	else:
		_add_pane_header("Load Game", "Saved runs")
		_add_paragraph(LOAD_BLURB_PAUSE if in_run else LOAD_BLURB_LANDING)

	if is_save:
		_add_field_label(SAVE_NAME_FIELD_LABEL)
		_save_name_edit = LineEdit.new()
		_save_name_edit.text = _save_name_text
		_save_name_edit.placeholder_text = SAVE_NAME_PLACEHOLDER
		_save_name_edit.max_length = SaveSlots.MAX_SLOT_NAME_LEN
		_save_name_edit.custom_minimum_size.x = SAVE_NAME_FIELD_MIN_WIDTH
		_save_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_save_name_edit.caret_column = _save_name_caret_column()
		_style_line_edit(_save_name_edit)
		_save_name_edit.text_changed.connect(_on_save_name_changed)
		_save_name_edit.text_submitted.connect(func(_t): _on_save_pressed())
		_pane_body.add_child(_save_name_edit)
		# The whitelist's refusal, live under the field — never discovered by pressing a button and
		# getting `invalid_slot` back from a round trip that had no chance of succeeding.
		var problem := SaveSlots.slot_name_error(_save_name_text)
		if _save_name_text.strip_edges().is_empty():
			_add_note(SAVE_NAME_HINT)
		elif problem != "":
			_add_warning_note(problem)
		else:
			_add_note(SAVE_NAME_HINT)

	_build_list_scroller(is_save)
	_pane_body.add_child(_build_saves_actions(is_save))
	if not _last_op_note.is_empty():
		_add_status_line(String(_last_op_note.get("text", "")), bool(_last_op_note.get("ok", false)))


## **THE ONE LIST SCROLLER.** Fills the height between the pinned header and the pinned actions row. The
## rows, the list-state lines and the scenario groups all go inside it; `_pane_body` is swapped for its
## inner box only while they build, because the shared `_add_*` builders append to it.
func _build_list_scroller(is_save: bool) -> void:
	_list_scroll = ScrollContainer.new()
	_list_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_list_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list_scroll.custom_minimum_size.y = LIST_MIN_HEIGHT
	_pane_body.add_child(_list_scroll)
	var list_body := VBoxContainer.new()
	list_body.add_theme_constant_override("separation", LIST_SEPARATION)
	list_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_scroll.add_child(list_body)
	var pane_body := _pane_body
	_pane_body = list_body
	_build_slot_list(is_save)
	_pane_body = pane_body
	_restore_list_scroll.call_deferred(_list_scroll, _list_scroll_value)


## After layout: put the list back where it was, then make sure the selected row is in view.
func _restore_list_scroll(scroll: ScrollContainer, value: int) -> void:
	# One frame for the rows to be laid out; before that the scroller has no extent to scroll within.
	await get_tree().process_frame
	if not is_instance_valid(scroll) or scroll != _list_scroll:
		return
	scroll.scroll_vertical = value
	if is_instance_valid(_selected_row):
		scroll.ensure_control_visible(_selected_row)


## The saved runs, then (Load pane only) the scenario groups beneath them.
func _build_slot_list(is_save: bool) -> void:
	_build_save_rows(is_save)
	if not is_save:
		_build_scenario_groups()


## The two scenario groups, public first. **A group with no entries draws nothing** — no "none" line —
## and a failed or absent listing leaves both empty, because the saves area above already reports the
## connection.
func _build_scenario_groups() -> void:
	if _scenario_listing == null:
		return
	_build_scenario_group(SCENARIOS_HEADER, _scenario_listing.public_scenarios)
	_build_scenario_group(DEV_SCENARIOS_HEADER, _scenario_listing.developer_scenarios)


func _build_scenario_group(header: String, entries: Array) -> void:
	if entries.is_empty():
		return
	_add_field_label(header)
	for entry_variant in entries:
		if entry_variant is Dictionary:
			_pane_body.add_child(_make_scenario_row(entry_variant as Dictionary))


## One scenario: its name, with the file's note as a muted second line — ellipsized, the whole of it in
## the tooltip.
func _make_scenario_row(entry: Dictionary) -> PanelContainer:
	var path := String(entry.get("path", ""))
	var selected := path != "" and path == _selected_scenario
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", _selectable_stylebox(selected))
	card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	card.gui_input.connect(_on_scenario_row_input.bind(path))
	if selected:
		_selected_row = card
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", SCENARIO_ROW_SEPARATION)
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(body)
	var who := Label.new()
	who.text = String(entry.get("name", path))
	who.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	who.add_theme_font_size_override("font_size", CARD_NAME_SIZE)
	who.add_theme_color_override("font_color", HudStyle.SIGNAL if selected else HudStyle.INK)
	body.add_child(who)
	var note := String(entry.get("note", "")).strip_edges()
	if note != "":
		var note_label := Label.new()
		note_label.text = note
		note_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		note_label.add_theme_font_size_override("font_size", HINT_SIZE)
		note_label.add_theme_color_override("font_color", HudStyle.INK_FAINT)
		body.add_child(note_label)
		card.tooltip_text = note
	return card


## The rows, or the one line that honestly describes why there are none.
func _build_save_rows(is_save: bool) -> void:
	if _save_slots == null:
		# No seam at all — the owner never injected one. A harness, or a client whose command bridge
		# is missing; either way there is nothing to ask and nothing to promise.
		_add_status_line(SaveSlots.error_prose(SaveSlots.ERROR_TRANSPORT), false)
		return
	match _save_slots.list_state:
		SaveSlots.LIST_PENDING:
			_add_note(SLOTS_PENDING_LINE)
			return
		SaveSlots.LIST_FAILED:
			_add_status_line(SaveSlots.error_prose(_save_slots.list_error), false)
			# A dead server heals on its own, so the pane offers the ask again rather than making the
			# player leave and come back. `refresh` is NOT re-armed automatically: it emits on failure,
			# and a rebuild that re-asked would spin the socket for as long as the pane is open.
			var retry_row := _make_actions_row()
			var retry := Button.new()
			retry.text = SLOTS_RETRY_LABEL
			HudStyle.apply_button(retry, "ghost")
			retry.pressed.connect(_on_saves_retry_pressed)
			retry_row.add_child(retry)
			_pane_body.add_child(retry_row)
			return
		SaveSlots.LIST_IDLE:
			_add_note(SLOTS_PENDING_LINE)
			return
	if _save_slots.slots.is_empty():
		_add_note(SLOTS_EMPTY_LINE_SAVE if is_save else SLOTS_EMPTY_LINE)
		return
	for slot_variant in _save_slots.slots:
		if slot_variant is Dictionary:
			_pane_body.add_child(_make_slot_row(slot_variant as Dictionary, is_save))


## The action row for whichever pane is up, including the delete two-step and every reason a button
## is unavailable. **A disabled button here always has a visible reason above it** — the status line,
## the empty-list note or the name-field caption — so nothing is inert without saying why.
func _build_saves_actions(is_save: bool) -> HBoxContainer:
	var actions := _make_actions_row()
	var busy := _save_slots != null and _save_slots.is_busy()
	if is_save:
		var typed := _save_name_text.strip_edges()
		var primary := Button.new()
		if typed.is_empty():
			primary.text = SAVE_BUTTON_IDLE
		elif _slot_exists(typed):
			primary.text = SAVE_BUTTON_OVERWRITE_FORMAT % typed
		else:
			primary.text = SAVE_BUTTON_FORMAT % typed
		# Overwriting an existing save destroys what was there, so it takes the `armed` variant and
		# says "Overwrite" — the label IS the confirmation, as everywhere else in this shell.
		HudStyle.apply_button(primary, "armed" if _slot_exists(typed) else "primary")
		primary.disabled = busy or _save_slots == null or SaveSlots.slot_name_error(typed) != ""
		primary.pressed.connect(_on_save_pressed)
		actions.add_child(primary)
		if busy:
			_last_op_note = {}
			_add_pending_after(actions, SAVE_IN_FLIGHT_LINE)
		return actions

	var load_button := Button.new()
	var in_run := mode == PAUSE
	load_button.text = LOAD_BUTTON_LABEL_IN_RUN if in_run else LOAD_BUTTON_LABEL
	HudStyle.apply_button(load_button, "armed" if in_run else "primary")
	load_button.disabled = busy or (_selected_slot == "" and _selected_scenario == "")
	load_button.pressed.connect(_on_load_pressed)
	actions.add_child(load_button)

	if _delete_armed_slot != "" and _delete_armed_slot == _selected_slot:
		var confirm := Button.new()
		confirm.text = DELETE_CONFIRM_FORMAT % _delete_armed_slot
		HudStyle.apply_button(confirm, "armed")
		confirm.disabled = busy
		confirm.pressed.connect(_on_delete_confirmed)
		actions.add_child(confirm)
		var cancel := Button.new()
		cancel.text = DELETE_CANCEL_LABEL
		HudStyle.apply_button(cancel, "ghost")
		cancel.pressed.connect(_on_delete_cancelled)
		actions.add_child(cancel)
	else:
		var del := Button.new()
		del.text = DELETE_BUTTON_LABEL
		HudStyle.apply_button(del, "armed")
		# The autosave slot is the one save a player cannot re-make by hand, so it is not deletable
		# from here for the same reason it is not writable.
		del.disabled = busy or _selected_slot == "" or SaveSlots.is_reserved(_selected_slot)
		del.pressed.connect(_on_delete_pressed)
		actions.add_child(del)
	if busy:
		_last_op_note = {}
		_add_pending_after(actions, LOAD_IN_FLIGHT_LINE if _save_slots.op_in_flight == SaveSlots.KIND_LOAD else DELETE_IN_FLIGHT_LINE)
	return actions


## The in-flight line, added to the pane AFTER the actions row the caller is still building.
func _add_pending_after(actions: HBoxContainer, text: String) -> void:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", NOTE_SIZE)
	label.add_theme_color_override("font_color", HudStyle.SIGNAL)
	actions.add_child(label)


func _slot_exists(name: String) -> bool:
	if _save_slots == null:
		return false
	for row_variant in _save_slots.slots:
		if row_variant is Dictionary and String((row_variant as Dictionary).get("slot", "")) == name:
			return true
	return false


func _build_options_pane() -> void:
	_add_pane_header("Options", "Client settings")
	_speed_sliders.clear()
	_option_toggles.clear()
	# FIRST in the pane, because it governs the legibility of every row under it. Same boundary rule
	# as the fog row: this writes `ClientSettings` and stops. `UiScaler` (an autoload, so it also
	# holds on the landing screen) turns it into the window's `content_scale_factor`, and `MapView`
	# counter-scales itself off the same setting so the map is unaffected.
	_pane_body.add_child(_make_speed_slider_row(
		"Interface scale",
		ClientSettings.ui_scale,
		ClientSettings.UI_SCALE_DEFAULT,
		ClientSettings.UI_SCALE_MIN,
		ClientSettings.UI_SCALE_MAX,
		ClientSettings.UI_SCALE_STEP,
		ClientSettings.set_ui_scale,
		_format_percent_readout))
	# Second, beside the scale, because the two answer the same question — how the client LOOKS — and
	# because this row's caption has to be read in the same glance as the row above it. Like every
	# other row here it writes `ClientSettings` and stops; unlike them, what it writes is not what is on
	# screen until its own "Apply now" installs the palette and rebuilds the scene against it.
	_pane_body.add_child(_make_theme_row())
	# Frame rate sits with the other display-ish rows. Writes `ClientSettings` and stops; the settings
	# autoload's governor applies it to `Engine.max_fps`.
	_pane_body.add_child(_make_max_fps_row())
	# Fog of war is a SERVER setting, but this row writes only `ClientSettings` — MenuShell has no
	# handle to Main/Inspector/CommandClient and must not grow one. `Main` listens on
	# `ClientSettings.changed` and is the single place that sends `set_fog`, which is also why the
	# row can sit in the LANDING menu with no server up: the preference just persists.
	_pane_body.add_child(_make_toggle_row(
		"Fog of war",
		ClientSettings.fog_of_war_enabled,
		ClientSettings.FOG_OF_WAR_DEFAULT,
		ClientSettings.set_fog_of_war_enabled))
	_fog_toggle = _option_toggles.back()
	_refresh_fog_toggle()
	_pane_body.add_child(_make_speed_slider_row(
		"Map pan speed",
		ClientSettings.pan_speed_multiplier,
		ClientSettings.PAN_SPEED_DEFAULT,
		ClientSettings.PAN_SPEED_MIN,
		ClientSettings.PAN_SPEED_MAX,
		ClientSettings.SPEED_STEP,
		ClientSettings.set_pan_speed_multiplier))
	_pane_body.add_child(_make_speed_slider_row(
		"Zoom speed",
		ClientSettings.zoom_speed_multiplier,
		ClientSettings.ZOOM_SPEED_DEFAULT,
		ClientSettings.ZOOM_SPEED_MIN,
		ClientSettings.ZOOM_SPEED_MAX,
		ClientSettings.SPEED_STEP,
		ClientSettings.set_zoom_speed_multiplier))
	_pane_body.add_child(_make_swipe_row())
	# Writes `ClientSettings` and stops; `MusicPlayer` applies it at once, so on the landing screen the
	# player hears the drag.
	_pane_body.add_child(_make_speed_slider_row(
		"Music volume",
		ClientSettings.music_volume,
		ClientSettings.MUSIC_VOLUME_DEFAULT,
		ClientSettings.MUSIC_VOLUME_MIN,
		ClientSettings.MUSIC_VOLUME_MAX,
		ClientSettings.MUSIC_VOLUME_STEP,
		ClientSettings.set_music_volume,
		_format_percent_readout))
	_pane_body.add_child(_make_speed_slider_row(
		"Environment volume",
		ClientSettings.environment_volume,
		ClientSettings.ENVIRONMENT_VOLUME_DEFAULT,
		ClientSettings.ENVIRONMENT_VOLUME_MIN,
		ClientSettings.ENVIRONMENT_VOLUME_MAX,
		ClientSettings.ENVIRONMENT_VOLUME_STEP,
		ClientSettings.set_environment_volume,
		_format_percent_readout))
	# The spoken narrator (docs/plan_telling_narrator.md). Both rows write `ClientSettings` and stop:
	# `NarratorController` reads the live values, so a toggle or drag takes effect on the next line.
	_pane_body.add_child(_make_toggle_row(
		"Narration",
		ClientSettings.narration_enabled,
		ClientSettings.NARRATION_ENABLED_DEFAULT,
		ClientSettings.set_narration_enabled))
	_pane_body.add_child(_make_speed_slider_row(
		"Narration volume",
		ClientSettings.narration_volume,
		ClientSettings.NARRATION_VOLUME_DEFAULT,
		ClientSettings.NARRATION_VOLUME_MIN,
		ClientSettings.NARRATION_VOLUME_MAX,
		ClientSettings.NARRATION_VOLUME_STEP,
		ClientSettings.set_narration_volume,
		_format_percent_readout))
	var actions := _make_actions_row()
	var restore := Button.new()
	restore.text = "Restore defaults"
	HudStyle.apply_button(restore, "ghost")
	restore.pressed.connect(_on_restore_defaults_pressed)
	actions.add_child(restore)
	_pane_body.add_child(actions)


## One "title / slider + value readout" row for a CONTINUOUS setting. Applies live +
## persists via `on_changed` (a `ClientSettings.set_*` Callable); the slider is kept in
## `_speed_sliders` (with its default in meta) so "Restore defaults" can reset it.
##
## `step` is a parameter rather than a hard-wired `ClientSettings.SPEED_STEP` because this is the
## pane's general slider-row builder now — the interface scale is not a speed and carries its own
## granularity — and it keeps the name only because `_speed_sliders`' reset contract is named for it.
##
## `format_readout` is likewise a parameter because the unit is per-row: the speeds are multipliers,
## the interface scale is a percentage. It defaults to the speed unit and is stored in meta, so the
## initial text, the live drag and "Restore defaults" all render through the SAME formatter.
func _make_speed_slider_row(title: String, value: float, default_value: float, min_v: float, max_v: float, step: float, on_changed: Callable, format_readout: Callable = _format_speed_readout) -> Control:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", SPEED_ROW_SEPARATION)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var title_label := Label.new()
	title_label.text = title
	title_label.add_theme_font_size_override("font_size", SPEED_ROW_TITLE_SIZE)
	title_label.add_theme_color_override("font_color", HudStyle.INK)
	col.add_child(title_label)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", SPEED_ROW_SEPARATION)
	col.add_child(row)

	var slider := HSlider.new()
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.min_value = min_v
	slider.max_value = max_v
	slider.step = step
	slider.value = value
	HudStyle.apply_slider(slider)
	slider.set_meta(SPEED_DEFAULT_META, default_value)
	row.add_child(slider)

	var readout := Label.new()
	readout.text = format_readout.call(value)
	readout.add_theme_font_size_override("font_size", SPEED_ROW_TITLE_SIZE)
	readout.add_theme_color_override("font_color", HudStyle.SIGNAL)
	row.add_child(readout)
	slider.set_meta(SPEED_READOUT_META, readout)
	slider.set_meta(SPEED_FORMATTER_META, format_readout)

	slider.value_changed.connect(func(v: float) -> void:
		on_changed.call(v)
		readout.text = format_readout.call(v))

	_speed_sliders.append(slider)
	return col


## The Theme row: a picker over the palette roster, the always-visible caption stating whether the
## pick is on screen yet, and — only while it is not — the button that puts it there. Picking PERSISTS
## and nothing more: every Control already built read the palette installed at boot
## (`ClientSettings._ready` → `HudPalette.apply`) and nothing restyles one afterwards, which is why
## applying means rebuilding the scene rather than repainting it.
func _make_theme_row() -> Control:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", SPEED_ROW_SEPARATION)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", SPEED_ROW_SEPARATION)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(row)

	var title_label := Label.new()
	title_label.text = "Theme"
	title_label.add_theme_font_size_override("font_size", SPEED_ROW_TITLE_SIZE)
	title_label.add_theme_color_override("font_color", HudStyle.INK)
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(title_label)

	_theme_picker = OptionButton.new()
	_theme_picker.focus_mode = Control.FOCUS_NONE
	_theme_picker.fit_to_longest_item = false
	HudStyle.apply_option_button(_theme_picker)
	# The roster and its display order both come from `HudPalette.ids()` — the picker keeps no list of
	# its own. A second, hand-maintained order here would accept a fifth theme everywhere else in the
	# system (validated, installed, reported by `applied_id`) while never listing it, and the picker
	# would then sit on some other theme's row while that palette was on screen.
	var roster := HudPalette.ids()
	for index in roster.size():
		var id := String(roster[index])
		_theme_picker.add_item(HudPalette.display_name(id), index)
		_theme_picker.set_item_metadata(index, id)
	_theme_picker.select(_theme_item_index(ClientSettings.theme))
	_theme_picker.item_selected.connect(_on_theme_selected)
	row.add_child(_theme_picker)

	# The act on the caption's statement. Hidden while the pick and what is on screen agree — there is
	# nothing to apply then, and a permanently-present rebuild button in an options pane is an
	# invitation to lose a run by accident. `_refresh_theme_row` owns that visibility.
	_theme_apply = Button.new()
	_theme_apply.focus_mode = Control.FOCUS_NONE
	_theme_apply.pressed.connect(func(): emit_signal("apply_theme_requested"))
	row.add_child(_theme_apply)

	_theme_caption = Label.new()
	_theme_caption.add_theme_font_size_override("font_size", HINT_SIZE)
	_theme_caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_theme_caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(_theme_caption)
	_refresh_theme_row(ClientSettings.theme)
	return col


## One "Frame rate" row over `ClientSettings.MAX_FPS_CHOICES`.
func _make_max_fps_row() -> Control:
	_max_fps_picker = OptionButton.new()
	for index in ClientSettings.MAX_FPS_CHOICES.size():
		var fps: int = ClientSettings.MAX_FPS_CHOICES[index]
		_max_fps_picker.add_item(MAX_FPS_UNLIMITED_LABEL if fps == 0 else MAX_FPS_LABEL_FORMAT % fps, index)
		_max_fps_picker.set_item_metadata(index, fps)
	_max_fps_picker.select(ClientSettings.MAX_FPS_CHOICES.find(ClientSettings.max_fps))
	_max_fps_picker.item_selected.connect(_on_max_fps_selected)
	return _make_picker_row("Frame rate", _max_fps_picker, MAX_FPS_CAPTION_FORMAT % ClientSettings.UNFOCUSED_MAX_FPS)


## One "Swipe" row: what a trackpad or Magic Mouse swipe does on the map and the order of battle. The item index IS the setting (0 pans, 1 zooms).
func _make_swipe_row() -> Control:
	_swipe_picker = OptionButton.new()
	for label in SWIPE_LABELS:
		_swipe_picker.add_item(label)
	_swipe_picker.select(int(ClientSettings.swipe_zooms))
	_swipe_picker.item_selected.connect(func(index: int) -> void: ClientSettings.set_swipe_zooms(bool(index)))
	var modifier := SWIPE_MODIFIER_MACOS if OS.get_name() == "macOS" else SWIPE_MODIFIER
	return _make_picker_row("Swipe", _swipe_picker, SWIPE_CAPTION_FORMAT % modifier)


## One "title / picker" row with a caption under it, around an OptionButton the caller has filled.
func _make_picker_row(title: String, picker: OptionButton, caption_text: String) -> Control:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", SPEED_ROW_SEPARATION)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", SPEED_ROW_SEPARATION)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(row)

	var title_label := Label.new()
	title_label.text = title
	title_label.add_theme_font_size_override("font_size", SPEED_ROW_TITLE_SIZE)
	title_label.add_theme_color_override("font_color", HudStyle.INK)
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(title_label)

	picker.focus_mode = Control.FOCUS_NONE
	picker.fit_to_longest_item = false
	HudStyle.apply_option_button(picker)
	row.add_child(picker)

	var caption := Label.new()
	caption.text = caption_text
	caption.add_theme_font_size_override("font_size", HINT_SIZE)
	caption.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(caption)
	return col


func _on_max_fps_selected(index: int) -> void:
	ClientSettings.set_max_fps(int(_max_fps_picker.get_item_metadata(index)))


## The picker index showing `id` — the default's index for an id the roster no longer lists, so a
## stale settings file still opens the row on something.
func _theme_item_index(id: String) -> int:
	var roster := HudPalette.ids()
	var index := roster.find(id)
	return index if index >= 0 else roster.find(HudPalette.DEFAULT_THEME)


func _on_theme_selected(index: int) -> void:
	var id := String(_theme_picker.get_item_metadata(index))
	ClientSettings.set_theme(id)
	_refresh_theme_row(id)


## The caption states the ONE thing the row cannot show: whether the pick is what is on screen.
## `applied_id` is the palette THIS session installed, and it is a different question from what is
## saved — so the comparison is against it, never against `ClientSettings.theme` (just picked).
##
## The button's visibility is derived from that SAME comparison, in this one place, so the caption
## can never promise an apply the button is not offering (or the reverse). In pause mode both wear
## the heavier wording: applying there rebuilds the world, and is a run-ending act.
func _refresh_theme_row(selected_id: String) -> void:
	if _theme_caption == null:
		return
	var pending := selected_id != HudPalette.applied_id
	var in_run := mode == PAUSE
	if pending:
		_theme_caption.text = THEME_CAPTION_PENDING_IN_RUN if in_run else THEME_CAPTION_PENDING
		_theme_caption.add_theme_color_override("font_color", HudStyle.WARN)
	else:
		_theme_caption.text = THEME_CAPTION_SETTLED
		_theme_caption.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	if _theme_apply == null:
		return
	_theme_apply.visible = pending
	_theme_apply.text = THEME_APPLY_LABEL_IN_RUN if in_run else THEME_APPLY_LABEL
	HudStyle.apply_button(_theme_apply, "armed" if in_run else "primary")


## The speed rows' readout unit — a bare multiplier, `1.00×`.
func _format_speed_readout(value: float) -> String:
	return SPEED_READOUT_FORMAT % value


## The interface-scale row's readout unit — whole percent, `135%`.
func _format_percent_readout(value: float) -> String:
	return PERCENT_READOUT_FORMAT % roundi(value * PERCENT_PER_UNIT)


## One "title / checkbox" row for a boolean setting — the `_make_speed_slider_row` twin. Applies
## live + persists via `on_changed` (a `ClientSettings.set_*` Callable); the button is kept in
## `_option_toggles` (with its default in meta) so "Restore defaults" can reset it.
func _make_toggle_row(title: String, value: bool, default_value: bool, on_changed: Callable) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", SPEED_ROW_SEPARATION)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var title_label := Label.new()
	title_label.text = title
	title_label.add_theme_font_size_override("font_size", SPEED_ROW_TITLE_SIZE)
	title_label.add_theme_color_override("font_color", HudStyle.INK)
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(title_label)

	var toggle := CheckButton.new()
	toggle.button_pressed = value
	toggle.set_meta(TOGGLE_DEFAULT_META, default_value)
	toggle.toggled.connect(func(pressed: bool) -> void:
		on_changed.call(pressed))
	row.add_child(toggle)

	_option_toggles.append(toggle)
	return row


## While the server will not turn fog off (another seat shares the world) the switch shows REALITY —
## on, disabled, with the reason — without touching the persisted preference. Once allowed again it
## shows the preference. Safe to call with no pane open.
func _refresh_fog_toggle() -> void:
	if _fog_toggle == null or not is_instance_valid(_fog_toggle):
		return
	var locked: bool = not ClientSettings.fog_off_allowed
	_fog_toggle.disabled = locked
	_fog_toggle.tooltip_text = FOG_LOCKED_TOOLTIP if locked else ""
	_fog_toggle.set_pressed_no_signal(true if locked else ClientSettings.fog_of_war_enabled)


func _on_restore_defaults_pressed() -> void:
	ClientSettings.restore_defaults()
	if _max_fps_picker != null:
		_max_fps_picker.select(ClientSettings.MAX_FPS_CHOICES.find(ClientSettings.MAX_FPS_DEFAULT))
	if _swipe_picker != null:
		_swipe_picker.select(int(ClientSettings.SWIPE_ZOOMS_DEFAULT))
	if _theme_picker != null:
		_theme_picker.select(_theme_item_index(HudPalette.DEFAULT_THEME))
		_refresh_theme_row(HudPalette.DEFAULT_THEME)
	for toggle in _option_toggles:
		toggle.set_pressed_no_signal(bool(toggle.get_meta(TOGGLE_DEFAULT_META)))
	_refresh_fog_toggle()
	for slider in _speed_sliders:
		var default_value: float = slider.get_meta(SPEED_DEFAULT_META)
		slider.set_value_no_signal(default_value)
		var readout: Label = slider.get_meta(SPEED_READOUT_META)
		var format_readout: Callable = slider.get_meta(SPEED_FORMATTER_META)
		readout.text = format_readout.call(default_value)


## The Manuals pane: header, then a `ManualsPane` that owns the list, the filter and the reader. It is
## built fresh on every open, so leaving and returning lands on the list.
func _build_manuals_pane() -> void:
	_add_pane_header("Manuals", "Player guide")
	_manuals = ManualsPane.new()
	_pane_body.add_child(_manuals)


## **ESCAPE, INNERMOST FIRST.** Returns true when a nested surface took the key: today that is the
## Manuals reader (back to the document list). The owner (`Main`, for the pause menu) asks this before
## it closes the menu, so Escape from inside a document steps out one level rather than dropping the
## whole menu; with nothing nested open it returns false and Escape resumes exactly as it always did.
func consume_escape() -> bool:
	if _active_pane != PANE_MANUALS or _manuals == null or not is_instance_valid(_manuals):
		return false
	return _manuals.back()


func _build_abandon_pane() -> void:
	_add_pane_header("Abandon Run", "Return to the main menu")
	_add_paragraph("Leaving now returns you to the main menu, where a new run can be started. The current run is not saved.")
	var actions := _make_actions_row()
	var abandon := Button.new()
	abandon.text = "Abandon and return to menu"
	HudStyle.apply_button(abandon, "armed")
	abandon.pressed.connect(func(): emit_signal("abandon_requested"))
	actions.add_child(abandon)
	_pane_body.add_child(actions)


func _build_exit_pane() -> void:
	_add_pane_header("Exit to Desktop", "Close the client")
	_add_paragraph("The simulation server keeps running in the background. Restart the client to reconnect to the same world.")
	var actions := _make_actions_row()
	var quit := Button.new()
	quit.text = "Quit"
	HudStyle.apply_button(quit, "armed")
	quit.pressed.connect(func(): emit_signal("exit_requested"))
	actions.add_child(quit)
	_pane_body.add_child(actions)


## **WHY A SEED FIELD CANNOT BE USED AS TYPED, or `""` when it can.** Static and pure, so the one
## rule is callable from `Main`'s wire boundary and from a harness without standing a shell up —
## the same shape `SaveSlots.slot_name_error` has, and for the same reason: a refusal the player can
## see while typing beats one discovered by a command the server cannot parse.
##
## An EMPTY field is not an error; it is `SEED_UNSEEDED`, "derive from the run clock".
static func seed_error(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.is_empty():
		return ""
	for i in trimmed.length():
		if not _is_seed_digit(trimmed[i]):
			return SEED_NOTE_NOT_DIGITS
	if _exceeds_seed_max(trimmed):
		return SEED_NOTE_TOO_LARGE_FORMAT % SEED_MAX_TEXT
	return ""


## The digits a seed field holding `text` puts on the `new_game` line. Only meaningful for text
## `seed_error` accepts.
static func seed_digits(text: String) -> String:
	var trimmed := text.strip_edges()
	return SEED_UNSEEDED if trimmed.is_empty() else trimmed


## One character of a u64's decimal spelling. A seed has no sign, no separators and no `0x`, so the
## whitelist is the ten digits and nothing else.
static func _is_seed_digit(ch: String) -> bool:
	if ch.length() != 1:
		return false
	var code := ch.unicode_at(0)
	return code >= 48 and code <= 57


## **COMPARED AS TEXT, BECAUSE NO NUMBER HERE CAN HOLD BOTH SIDES.** `SEED_MAX_TEXT` is above a
## GDScript `int`'s ceiling, so `int(digits) > int(SEED_MAX_TEXT)` would compare two saturated values
## and answer `false` for every seed in the top half of the range. Leading zeros are dropped first;
## after that, equal-length digit strings order lexicographically exactly as they order numerically.
static func _exceeds_seed_max(digits: String) -> bool:
	var significant := digits.lstrip("0")
	if significant.length() != SEED_MAX_TEXT.length():
		return significant.length() > SEED_MAX_TEXT.length()
	return significant > SEED_MAX_TEXT


## The seed the New Game field holds, as raw text — the single read point. `""` when the pane is
## gone, for the same reason `_refresh_summary` checks: the field goes with its pane, and a capacity
## answer can drive the summary after that pane has been swapped out.
func _seed_field_text() -> String:
	if _seed_edit == null or not is_instance_valid(_seed_edit):
		return ""
	return _seed_edit.text


func _seed_problem() -> String:
	return seed_error(_seed_field_text())


func _on_seed_changed() -> void:
	_refresh_summary()
	_refresh_seed_note()
	_refresh_begin_enabled()


## The caption under the field: the hint while the seed can be used, the refusal while it cannot.
## The label is RE-WORDED, never rebuilt — this runs on every keystroke, and the field beside it is
## holding the caret.
func _refresh_seed_note() -> void:
	if _seed_note == null or not is_instance_valid(_seed_note):
		return
	var problem := _seed_problem()
	_seed_note.text = SEED_NOTE_HINT if problem.is_empty() else problem
	_seed_note.add_theme_color_override(
		"font_color", HudStyle.INK_FAINT if problem.is_empty() else HudStyle.WARN)


func _on_begin_pressed() -> void:
	# The button is disabled for this, and the caption says why; the guard is here so the one rule
	# holds however the press arrives — the same belt `_on_save_pressed` wears.
	if _seed_problem() != "":
		return
	var dims := MapSizes.option_for(_selected_size)
	emit_signal(
		"new_game_requested",
		_selected_preset,
		int(dims["width"]),
		int(dims["height"]),
		seed_digits(_seed_field_text()),
		DEFAULT_PROFILE_ID,
		_resolved_archetype_counts()
	)


# ---- the rail notice --------------------------------------------------------

## **SAY WHY THE PLAYER IS BACK ON THIS SCREEN, IN ONE SENTENCE.** Shown on the rail above the nav.
## `""` hides it, which is the healthy path: a session that started normally never calls this with
## text.
##
## The owner picks the words because only it knows which refusal it was — `Main` distinguishes a seat
## held by another player from a server that never answered — and for the unreachable case it hands
## back `NOTICE_NO_SERVER`, the same line this shell raises on its own. That shared constant is what
## makes `_notice_line` able to show ONE box: the two paths are the same fact and cannot stack.
##
## Safe before or after `_ready`, and safe to call twice.
func set_notice(text: String) -> void:
	_notice_text = text
	if _built:
		_apply_notice()
		_refresh_capacity_retry()


func _apply_notice() -> void:
	if _notice_panel == null or not is_instance_valid(_notice_panel):
		return
	var line := _notice_line()
	_notice_label.text = line
	_notice_panel.visible = not line.is_empty()


## **ONE BOX, ONE LINE, TWO WAYS TO EARN IT.** The owner's notice wins when there is one, and the
## shell raises `NOTICE_NO_SERVER` for its own unreachable state otherwise — so the player never sees
## the same sentence twice on one screen, which is exactly what two boxes would have given them the
## moment a bounced-back session also failed its capacity ask.
##
## **It hangs off the LATCH, not off the seam's state**, so it appears and disappears with the greyed
## "Begin the trail" and never on a merely pending ask.
func _notice_line() -> String:
	if not _notice_text.is_empty():
		return _notice_text
	return NOTICE_NO_SERVER if _server_unreachable else ""


# ---- New Game: the rival-peoples count --------------------------------------

## **INJECT THE CAPACITY SEAM.** The owner builds it over its command client and hands it in, exactly
## as it does the save channel; this file never builds one and never reaches the socket. Safe before
## or after `_ready`, and safe to call twice.
func set_faction_capacity(seam: FactionCapacity) -> void:
	_faction_capacity = seam
	if _faction_capacity == null:
		return
	if not _faction_capacity.capacity_changed.is_connected(_on_capacity_changed):
		_faction_capacity.capacity_changed.connect(_on_capacity_changed)
	# A seam can be handed in already carrying a verdict (it asked before this shell existed), so the
	# latch is read from it now rather than only on the next answer.
	_note_server_reachability()
	_apply_notice()
	# The setup pane can be up before the owner has finished standing its seams up (a harness
	# or a re-injection), so the first ask is made here as well as from `_activate_item`.
	# The landing opens on NO pane, so in landing mode the first ask goes out whatever pane is open:
	# the rail notice (and its retry clock) must work on the title screen too.
	if _built and (_active_pane == PANE_NEW_GAME or mode == LANDING):
		_request_faction_capacity()


## Ask about the size that is currently picked. The seam drops a repeat of a grid it has already
## answered, so this is safe to call from every event that could have changed the question.
func _request_faction_capacity() -> void:
	if _faction_capacity == null:
		return
	var dims := MapSizes.option_for(_selected_size)
	_faction_capacity.request(int(dims["width"]), int(dims["height"]), DEFAULT_PROFILE_ID)


## **THE ANSWER RE-DERIVES THE ROW IN PLACE — it does not rebuild the pane.** The seed `LineEdit`
## lives in the same pane, and rebuilding a text field under a player mid-word is the caret defect the
## Save pane already paid for; nothing else in the setup pane depends on this answer.
func _on_capacity_changed() -> void:
	# Read FIRST: the caption and the primary action both derive from it.
	_note_server_reachability()
	if _faction_capacity != null and _faction_capacity.state == FactionCapacity.STATE_READY:
		_seed_counts_from_answer()
	_refresh_rivals_row()
	_refresh_summary()
	_refresh_begin_enabled()
	_refresh_capacity_retry()
	_apply_notice()


## **IS ANYTHING LISTENING?** The one writer of `_server_unreachable`, and the reason a transport
## failure now reads differently from every other one:
##
## - a failure the seam calls unreachable (`FactionCapacity.ERROR_TRANSPORT`) SETS it — no server
##   answered, so no world can be built and the run is blocked;
## - a `READY` answer, or a failure carrying a token a SERVER sent, CLEARS it — something is there;
## - `PENDING` leaves it exactly as it was. That is what makes the state stable across the retry
##   clock: the ask in flight over a dead server is this screen's own, and re-rendering it as
##   "asking…" would blink the caption and unlock the button for the length of a round trip. It is
##   equally what keeps the FIRST pending ask harmless — the latch starts false, so a healthy startup
##   never disables anything.
func _note_server_reachability() -> void:
	if _faction_capacity == null:
		_server_unreachable = false
		return
	if _faction_capacity.state == FactionCapacity.STATE_FAILED:
		_server_unreachable = _faction_capacity.server_is_unreachable()
	elif _faction_capacity.state == FactionCapacity.STATE_READY:
		_server_unreachable = false
	if _server_unreachable:
		return
	# IDLE and PENDING are no evidence either way (nothing has been asked, or the ask is in flight),
	# so a handed-in notice survives injection and stays until a server actually answers.
	if _faction_capacity.state in [FactionCapacity.STATE_IDLE, FactionCapacity.STATE_PENDING]:
		return
	# **A SERVER THAT ANSWERED HAS RETRACTED "cannot connect", whoever put it on screen.** The line a
	# failed session left behind (`set_notice`) says the same thing as this shell's own, so it goes
	# with the same evidence — a stale one sitting over a working New Game screen is the defect the
	# retry clock exists to avoid. A refusal carrying a DIFFERENT sentence is a different fact (a seat
	# held by another player, a server running another game) and is left alone.
	if _notice_text == NOTICE_NO_SERVER:
		_notice_text = ""


## **THE TWO STATES THIS SCREEN WITHHOLDS THE RUN FOR, and they are the two that would strand it.**
## With no server there is nothing to send `new_game` to: pressing Begin swapped to `Main.tscn`, which
## sat on a black loading screen forever. A seed the server cannot parse ends the same way — the
## command is refused and no world is ever built — so it is refused here instead, with the field's
## caption saying which. Every other unanswered state still starts a game (a count is simply
## omitted) — see `.claude/rules/client/new-game-setup.md`.
func _refresh_begin_enabled() -> void:
	if _begin_button == null or not is_instance_valid(_begin_button):
		return
	_begin_button.disabled = _server_unreachable or _seed_problem() != ""


## Run the re-ask clock exactly while it can do something: the screen believes nothing is listening.
## In landing mode that holds on any pane (including none — the title screen), and a handed-in
## `NOTICE_NO_SERVER` counts as believing it; in pause mode only the setup pane runs it. Stopped in
## every other state, so a healthy screen is as quiet as it was before this existed.
func _refresh_capacity_retry() -> void:
	if _capacity_retry == null or not is_instance_valid(_capacity_retry):
		return
	var wanted := _retry_wanted()
	if wanted and _capacity_retry.is_stopped():
		_capacity_retry.start()
	elif not wanted and not _capacity_retry.is_stopped():
		_capacity_retry.stop()


func _retry_wanted() -> bool:
	if mode == LANDING:
		return _server_unreachable or _notice_text == NOTICE_NO_SERVER
	return _server_unreachable and _active_pane == PANE_NEW_GAME


## One re-ask per tick. `FactionCapacity.retry` is a no-op unless the seam is FAILED, so a tick that
## lands while the previous ask is still in flight costs nothing and no ask is ever doubled.
func _on_capacity_retry_timeout() -> void:
	if _faction_capacity == null or not _retry_wanted():
		return
	_faction_capacity.retry()


## The rows: one per archetype once an answer names them, and the caption in every state. Built empty
## and filled by `_refresh_rivals_row`, so the answer landing and the first build go down exactly the
## same path.
func _make_rivals_row() -> VBoxContainer:
	_rivals_box = VBoxContainer.new()
	_rivals_box.add_theme_constant_override("separation", SPEED_ROW_SEPARATION)
	_rivals_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rival_rows = {}
	_rival_caption = null
	_rivals_shape = ""
	_rivals_answered_once = false
	_refresh_rivals_row()
	return _rivals_box


## The answer's archetype ids, in catalog order. Empty unless the seam is READY.
func _archetype_ids() -> Array:
	var ids: Array = []
	if _faction_capacity == null or _faction_capacity.state != FactionCapacity.STATE_READY:
		return ids
	for row in _faction_capacity.archetypes:
		ids.append(String((row as Dictionary).get("id", "")))
	return ids


## The current count of every archetype row, in catalog order, for the ceiling formula. A row not
## seeded yet takes the server's opening pick.
func _current_counts() -> Array:
	var out: Array = []
	if _faction_capacity == null:
		return out
	for index in range(_faction_capacity.archetypes.size()):
		var id := String((_faction_capacity.archetypes[index] as Dictionary).get("id", ""))
		out.append(int(_counts.get(id, _faction_capacity.default_at(index))))
	return out


## **SEED THE COUNTS FROM AN ANSWER.** A row the player has moved keeps its pick and every other row
## follows the server's default; then the whole set is re-clamped in catalog order, because a row's
## ceiling depends on the rows before it. Ids the new answer no longer carries are dropped.
func _seed_counts_from_answer() -> void:
	var wanted: Array = []
	var ids := _archetype_ids()
	for index in range(ids.size()):
		var id := String(ids[index])
		if bool(_picked.get(id, false)) and _counts.has(id):
			wanted.append(int(_counts[id]))
		else:
			wanted.append(_faction_capacity.default_at(index))
	var clamped := _faction_capacity.clamp_all(wanted)
	for row in _faction_capacity.archetypes:
		var row_label := String((row as Dictionary).get("display_label", ""))
		if row_label != "":
			_labels[String((row as Dictionary).get("id", ""))] = row_label
	var fresh: Dictionary = {}
	var kept_picks: Dictionary = {}
	for index in range(ids.size()):
		var id := String(ids[index])
		fresh[id] = int(clamped[index])
		if bool(_picked.get(id, false)):
			kept_picks[id] = true
	_counts = fresh
	_picked = kept_picks


## **WHAT THE ROWS LOOK LIKE IN EACH STATE — AND WHAT THEY DO *BETWEEN* THEM.**
##
## Before an answer there is nothing to name, so there is ONE row: the readout alone, reading `None`
## under the generic heading — the count the world is built with, stated without inventing a range
## or a kind. Once the server has answered there is one row per archetype, each a slider that stops at
## that row's ceiling (disabled at 0, never removed, so dragging an earlier row never rebuilds the
## control under the player's hand). Every state has a caption saying which number the world will be
## built with, and none of them stops the player pressing "Begin the trail".
##
## **A RE-ASK IS NOT A STATE CHANGE.** Clicking through the map sizes re-asks on every click, and this
## used to free the row's children and redraw them twice per click — control gone, pending caption in,
## control back — which read as a flash and moved every row below it by the difference in height.
## So:
##
## - while a re-ask is in flight over rows that have already been answered, NOTHING here changes;
##   briefly-stale bounds beat a control that vanishes and returns,
## - an answer that keeps the same archetypes updates the EXISTING nodes — bounds, values, readouts,
##   caption — and frees nothing,
## - only a real shape change (unanswered → answered, or a different archetype set) rebuilds children.
func _refresh_rivals_row() -> void:
	if _rivals_box == null or not is_instance_valid(_rivals_box):
		return
	var state := _faction_capacity.state if _faction_capacity != null else FactionCapacity.STATE_IDLE
	# The re-ask, over rows that already say something true. Leave them entirely alone.
	if _rivals_answered_once and state == FactionCapacity.STATE_PENDING and _rivals_row_is_built():
		return
	var answered := state == FactionCapacity.STATE_READY
	var shape := ",".join(PackedStringArray(_archetype_ids())) if answered else ""
	if shape != _rivals_shape or not _rivals_row_is_built():
		_rebuild_rivals_rows(answered)
		_rivals_shape = shape
	elif answered:
		# Same archetypes, new bounds: the one path a map-size answer takes, and it touches no node's
		# lifetime.
		_sync_rival_widgets()
	_apply_rivals_caption(state, answered)
	if answered:
		_rivals_answered_once = true


## Is the row set standing? The caption is in every shape, so it is the one node that answers this.
func _rivals_row_is_built() -> bool:
	return _rival_caption != null and is_instance_valid(_rival_caption)


## Write the current counts and ceilings onto the standing sliders, without emitting: this is the seam
## or an earlier row moving, not the player moving this control.
func _sync_rival_widgets() -> void:
	if _faction_capacity == null:
		return
	var counts := _current_counts()
	for index in range(_faction_capacity.archetypes.size()):
		var id := String((_faction_capacity.archetypes[index] as Dictionary).get("id", ""))
		if not _rival_rows.has(id):
			continue
		var widgets: Dictionary = _rival_rows[id]
		var slider: HSlider = widgets.get("slider", null)
		var readout: Label = widgets.get("readout", null)
		var ceiling := _faction_capacity.ceiling_at(index, counts)
		var count := clampi(int(counts[index]), 0, ceiling)
		if slider != null and is_instance_valid(slider):
			slider.max_value = ceiling
			slider.editable = ceiling > 0
			slider.set_value_no_signal(count)
		if readout != null and is_instance_valid(readout):
			readout.text = _rival_readout_text(count)


## A heading for one row, built free-standing because the rows live in `_rivals_box`, not the pane.
func _make_rival_heading(text: String) -> Label:
	var l := Label.new()
	l.text = text.to_upper()
	l.add_theme_font_size_override("font_size", EYEBROW_SIZE)
	l.add_theme_color_override("font_color", HudStyle.INK_DIM)
	return l


func _make_rival_readout(count: int) -> Label:
	var readout := Label.new()
	readout.text = _rival_readout_text(count)
	readout.custom_minimum_size.x = RIVALS_READOUT_MIN_WIDTH
	readout.add_theme_font_size_override("font_size", SPEED_ROW_TITLE_SIZE)
	readout.add_theme_color_override("font_color", HudStyle.SIGNAL)
	return readout


## Build the rows' children for a shape. **The only path that frees anything.** Both shapes use rows of
## `RIVALS_CONTROL_ROW_HEIGHT`, so the unanswered row and an answered one stack the same way.
func _rebuild_rivals_rows(answered: bool) -> void:
	for child in _rivals_box.get_children():
		_rivals_box.remove_child(child)
		child.queue_free()
	_rival_rows = {}
	_rival_caption = null

	if answered:
		var counts := _current_counts()
		for index in range(_faction_capacity.archetypes.size()):
			var archetype := _faction_capacity.archetypes[index] as Dictionary
			var id := String(archetype.get("id", ""))
			var label := String(archetype.get("display_label", ""))
			_rivals_box.add_child(_make_rival_heading(label if label != "" else id))

			var ceiling := _faction_capacity.ceiling_at(index, counts)
			var count := clampi(int(counts[index]), 0, ceiling)
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", SPEED_ROW_SEPARATION)
			row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.custom_minimum_size.y = RIVALS_CONTROL_ROW_HEIGHT

			var slider := HSlider.new()
			slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			slider.min_value = 0
			slider.max_value = ceiling
			slider.step = RIVALS_SLIDER_STEP
			slider.value = count
			slider.editable = ceiling > 0
			HudStyle.apply_slider(slider)
			row.add_child(slider)

			var readout := _make_rival_readout(count)
			row.add_child(readout)
			slider.value_changed.connect(_on_rival_slider_changed.bind(id))
			_rivals_box.add_child(row)
			_rival_rows[id] = {"slider": slider, "readout": readout}
	else:
		# **NOTHING TO NAME YET, SO THE ROW SHOWS THE COUNT AND NOT A CONTROL.** The readout sits where a
		# slider's readout sits, reading `None`: with no answer the world is built with no other peoples,
		# and that is a number the row can state without inventing a range or a kind.
		_rivals_box.add_child(_make_rival_heading(RIVALS_FIELD_LABEL))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", SPEED_ROW_SEPARATION)
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.custom_minimum_size.y = RIVALS_CONTROL_ROW_HEIGHT

		var reserved := Control.new()
		reserved.mouse_filter = Control.MOUSE_FILTER_IGNORE
		reserved.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(reserved)
		row.add_child(_make_rival_readout(0))
		_rivals_box.add_child(row)

	_rival_caption = Label.new()
	_rival_caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_rival_caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rival_caption.add_theme_font_size_override("font_size", HINT_SIZE)
	# **THE CAPTION HOLDS ITS LINE EVEN WHEN IT HAS NOTHING TO SAY.** A failed ask leaves the text
	# empty, and an empty Label is zero pixels tall — everything below the rows would rise by a line
	# the moment an ask failed. The reserved height is READ from the font the label will draw in
	# rather than written down, so a theme change cannot make it wrong.
	var caption_font := _rival_caption.get_theme_font("font")
	if caption_font != null:
		_rival_caption.custom_minimum_size.y = caption_font.get_height(HINT_SIZE)
	_rivals_box.add_child(_rival_caption)


## The player moved a row's control. The ONLY place a pick is recorded, which is why the seam's own
## updates go through `set_value_no_signal`. **A row's count is every later row's ceiling**, so the
## whole set is re-clamped in catalog order and the later sliders follow in place.
func _on_rival_slider_changed(value: float, id: String) -> void:
	_counts[id] = int(value)
	_picked[id] = true
	if _faction_capacity != null:
		var clamped := _faction_capacity.clamp_all(_current_counts())
		for index in range(_faction_capacity.archetypes.size()):
			var row_id := String((_faction_capacity.archetypes[index] as Dictionary).get("id", ""))
			_counts[row_id] = int(clamped[index])
	_sync_rival_widgets()
	_refresh_summary()


## The caption's words and tone for a state, written onto the node that is already there.
func _apply_rivals_caption(state: String, answered: bool) -> void:
	if not _rivals_row_is_built():
		return
	if not answered:
		# **A FAILED ASK SAYS NOTHING.** The readout already reads `None`, which is the count this world
		# will be built with; a sentence about the server on top of that is an explanation of the
		# client's plumbing. The latch is read as well as the state so the retry clock cannot flip this
		# line back to "asking…" every `RIVALS_RETRY_SECONDS`.
		if _server_unreachable or state == FactionCapacity.STATE_FAILED:
			_rival_caption.text = ""
			return
		_rival_caption.text = RIVALS_CAPTION_PENDING
		_rival_caption.add_theme_color_override("font_color", HudStyle.INK_FAINT)
		return
	# Alone only when NO row can seat anyone: each ceiling is read against the others being none.
	var seats_anyone := false
	for index in range(_faction_capacity.archetypes.size()):
		if _faction_capacity.ceiling_at(index, []) > 0:
			seats_anyone = true
	_rival_caption.text = RIVALS_CAPTION_SHARED if seats_anyone else RIVALS_CAPTION_ALONE
	_rival_caption.add_theme_color_override("font_color", HudStyle.INK_FAINT)


## The readout's words. `0` is "None" rather than "0": the count the player is most likely to choose
## deserves to read as a word.
func _rival_readout_text(count: int) -> String:
	if count <= 0:
		return RIVALS_READOUT_NONE
	return RIVALS_READOUT_FORMAT % count


## **THE COUNTS THAT GO ON THE WIRE — or the absence of any.** An Array of `{id, count}` in catalog
## order. A pick the current answer does not permit (there is no answer, or it is for a different grid,
## or it failed) is sent as NOTHING: the array is empty, which makes `Main` append no tokens, and the
## server answers that with its unattended roster. Guessing a number here would either refuse a count
## the map could seat or ask for one it could not.
##
## **EVERYTHING ELSE IS SENT AS SHOWN.** A player who never touches a slider still sends the counts the
## rows opened on — the seam's map-scaled defaults — because `_seed_counts_from_answer` seeds `_counts`
## from them and nothing downstream re-derives them. That is the difference between the two peoples
## the screen promised and none at all, so `menu_preview` pins it, per archetype.
func _resolved_archetype_counts() -> Array:
	var out: Array = []
	if _faction_capacity == null:
		return out
	# **A RE-ASK DOES NOT UNMAKE THE PICK.** While a new answer is in flight over rows that are still
	# showing the old one, the counts on screen are the counts that would be sent — anything else makes
	# the summary read "server default" for the few milliseconds after every map-size click, and
	# would quietly discard the player's pick if they pressed Begin inside that window. The server
	# clamps a count the new grid cannot seat; it cannot recover one this screen threw away.
	if _rivals_answered_once and _faction_capacity.state == FactionCapacity.STATE_PENDING:
		for id_variant in _rival_rows.keys():
			out.append({"id": String(id_variant), "count": int(_counts.get(id_variant, 0))})
		return out
	if _faction_capacity.state != FactionCapacity.STATE_READY:
		return out
	var counts := _faction_capacity.clamp_all(_current_counts())
	for index in range(_faction_capacity.archetypes.size()):
		var id := String((_faction_capacity.archetypes[index] as Dictionary).get("id", ""))
		out.append({"id": id, "count": int(counts[index])})
	return out


# ---- selectable cards -------------------------------------------------------
func _make_preset_card(preset: Dictionary) -> PanelContainer:
	var pid := String(preset["id"])
	var card := PanelContainer.new()
	card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	card.add_theme_stylebox_override("panel", _selectable_stylebox(pid == _selected_preset))
	var body := VBoxContainer.new()
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_theme_constant_override("separation", 5)
	card.add_child(body)

	var name_row := HBoxContainer.new()
	name_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(name_row)
	var name_label := Label.new()
	name_label.text = String(preset["name"])
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.add_theme_font_size_override("font_size", CARD_NAME_SIZE)
	name_label.add_theme_color_override("font_color", HudStyle.INK)
	name_row.add_child(name_label)
	var policy := Label.new()
	policy.text = String(preset["seed_policy"])
	policy.add_theme_font_size_override("font_size", HINT_SIZE)
	policy.add_theme_color_override("font_color", HudStyle.WARN)
	name_row.add_child(policy)

	var blurb := Label.new()
	blurb.text = String(preset["blurb"])
	blurb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	blurb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	blurb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	blurb.add_theme_font_size_override("font_size", CARD_BLURB_SIZE)
	blurb.add_theme_color_override("font_color", HudStyle.INK_DIM)
	body.add_child(blurb)

	card.gui_input.connect(_on_preset_input.bind(pid, card))
	card.set_meta("preset_id", pid)
	return card


func _on_preset_input(event: InputEvent, pid: String, _card: Control) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if pid == _selected_preset:
			return
		_selected_preset = pid
		_restyle_selectables()
		_refresh_summary()


func _make_size_row() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	for option in MapSizes.OPTIONS:
		row.add_child(_make_size_card(option))
	return row


func _make_size_card(option: Dictionary) -> PanelContainer:
	var key := String(option["key"])
	var selected := key == _selected_size
	var card := PanelContainer.new()
	card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override("panel", _selectable_stylebox(selected))
	var body := VBoxContainer.new()
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.alignment = BoxContainer.ALIGNMENT_CENTER
	body.add_theme_constant_override("separation", 3)
	card.add_child(body)

	var name_label := Label.new()
	name_label.text = String(option["label"])
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_label.add_theme_font_size_override("font_size", SIZE_NAME_SIZE)
	name_label.add_theme_color_override(
		"font_color", HudStyle.SIGNAL if selected else HudStyle.INK_DIM
	)
	body.add_child(name_label)

	var dim_label := Label.new()
	dim_label.text = "%d × %d" % [int(option["width"]), int(option["height"])]
	dim_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	dim_label.add_theme_font_size_override("font_size", SIZE_DIM_SIZE)
	dim_label.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	body.add_child(dim_label)

	card.gui_input.connect(_on_size_input.bind(key))
	card.set_meta("size_key", key)
	return card


func _on_size_input(event: InputEvent, key: String) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if key == _selected_size:
			return
		_selected_size = key
		_restyle_selectables()
		# **THE CEILING IS ABOUT THE MAP BEING MADE**, so a new size is a new question. The answer
		# re-derives the row and re-clamps the pick.
		_request_faction_capacity()
		_refresh_summary()


## Recolour the selectable preset/size cards in place (they live in the active pane).
func _restyle_selectables() -> void:
	_restyle_selectable_children(_pane_body)


func _restyle_selectable_children(node: Node) -> void:
	for child in node.get_children():
		if child is PanelContainer and child.has_meta("preset_id"):
			(child as PanelContainer).add_theme_stylebox_override(
				"panel", _selectable_stylebox(String(child.get_meta("preset_id")) == _selected_preset)
			)
		elif child is PanelContainer and child.has_meta("size_key"):
			var key := String(child.get_meta("size_key"))
			var selected := key == _selected_size
			(child as PanelContainer).add_theme_stylebox_override("panel", _selectable_stylebox(selected))
			# retint the size-name label
			var body := child.get_child(0)
			if body != null and body.get_child_count() > 0:
				var name_label := body.get_child(0) as Label
				if name_label != null:
					name_label.add_theme_color_override(
						"font_color", HudStyle.SIGNAL if selected else HudStyle.INK_DIM
					)
		if child.get_child_count() > 0:
			_restyle_selectable_children(child)


## One real slot, in the fixture's own who / meta / when shape — the row design outlived the fixtures
## because it was the right shape: the name the player gave it, what run it is, and how old it is.
##
## `row` is a `SaveSlotInfo` as the bridge hands it over. Every header field is on screen: the name and
## the AUTO tag on the left, turn + campaign + world + grid in the meta line, and the age over the
## blob size on the right.
func _make_slot_row(row: Dictionary, is_save: bool) -> PanelContainer:
	var slot_name := String(row.get("slot", ""))
	var reserved := SaveSlots.is_reserved(slot_name)
	var selected := slot_name != "" and slot_name == _selected_slot
	var card := PanelContainer.new()
	var sb := _selectable_stylebox(selected)
	if reserved and not selected:
		sb.border_color = HudStyle.WARN
	card.add_theme_stylebox_override("panel", sb)
	card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	card.gui_input.connect(_on_slot_row_input.bind(slot_name, is_save))
	if selected:
		_selected_row = card

	var hb := HBoxContainer.new()
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(hb)

	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(left)
	var who := Label.new()
	who.text = slot_name
	who.add_theme_font_size_override("font_size", CARD_NAME_SIZE)
	who.add_theme_color_override("font_color", HudStyle.SIGNAL if selected else HudStyle.INK)
	left.add_child(who)
	var meta := Label.new()
	meta.text = _slot_meta_line(row)
	meta.add_theme_font_size_override("font_size", HINT_SIZE)
	meta.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	left.add_child(meta)

	var right := VBoxContainer.new()
	right.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.add_child(right)
	var when := Label.new()
	when.text = SaveSlots.format_when(int(row.get("modified_unix_seconds", 0)))
	if reserved:
		when.text += SLOT_META_SEPARATOR + SLOT_AUTO_TAG
	when.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	when.add_theme_font_size_override("font_size", HINT_SIZE)
	when.add_theme_color_override("font_color", HudStyle.WARN if reserved else HudStyle.INK_FAINT)
	right.add_child(when)
	var size_label := Label.new()
	size_label.text = SaveSlots.format_size(int(row.get("size_bytes", 0)))
	size_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	size_label.add_theme_font_size_override("font_size", HINT_SIZE)
	size_label.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	right.add_child(size_label)
	return card


## `Turn 47 · Trail Sovereigns · Earthlike · 80 × 52`. The preset id is resolved through `PRESETS` so
## the row reads the world's NAME; an id this build does not ship falls back to the id itself rather
## than to nothing, because an unknown preset is exactly when the player wants to see it.
func _slot_meta_line(row: Dictionary) -> String:
	var parts: Array[String] = []
	parts.append(SLOT_TURN_FORMAT % int(row.get("turn", 0)))
	var title := String(row.get("campaign_title", "")).strip_edges()
	parts.append(title if title != "" else SLOT_TITLE_FALLBACK)
	parts.append(_preset_display_name(String(row.get("map_preset_id", ""))))
	parts.append(SLOT_DIMENSIONS_FORMAT % [int(row.get("width", 0)), int(row.get("height", 0))])
	return SLOT_META_SEPARATOR.join(parts)


## The short form of a preset's name — the parenthetical is dropped exactly as the setup summary drops
## it, so "Earthlike (Oceans & Continents)" reads as "Earthlike" in a one-line meta.
func _preset_display_name(preset_id: String) -> String:
	for preset in PRESETS:
		if String(preset["id"]) == preset_id:
			var preset_name := String(preset["name"])
			var paren := preset_name.find(" (")
			return preset_name.substr(0, paren) if paren >= 0 else preset_name
	return preset_id


# ---- saves: injection, seam signals, and the actions ----------------------------------------------

## **INJECT THE SAVE CHANNEL.** The owner (`LandingScreen` / `Main`) builds the seam over its command
## client and hands it in; this file never builds one. Safe to call before or after `_ready`, and safe
## to call twice — the connections are guarded the way the nav's are.
func set_save_slots(seam: SaveSlots) -> void:
	_save_slots = seam
	if _save_slots == null:
		return
	if not _save_slots.slots_changed.is_connected(_on_slots_changed):
		_save_slots.slots_changed.connect(_on_slots_changed)
	if not _save_slots.op_finished.is_connected(_on_save_op_finished):
		_save_slots.op_finished.connect(_on_save_op_finished)
	if _built and _is_saves_pane(_active_pane):
		_open_saves_pane()


## **INJECT THE SCENARIO LISTING**, the way `set_save_slots` injects the saves. Opening the Load pane
## re-asks it; an answer rebuilds the pane.
func set_scenario_listing(seam: ScenarioListing) -> void:
	_scenario_listing = seam
	if _scenario_listing == null:
		return
	if not _scenario_listing.listing_changed.is_connected(_on_scenario_listing_changed):
		_scenario_listing.listing_changed.connect(_on_scenario_listing_changed)
	if _built and _active_pane == PANE_LOAD:
		_scenario_listing.refresh()


func _on_scenario_listing_changed() -> void:
	# A scenario that vanished from the listing cannot stay selected.
	if _selected_scenario != "" and _scenario_listing.entry_for(_selected_scenario).is_empty():
		_selected_scenario = ""
	if _built and _active_pane == PANE_LOAD:
		_show_pane(_active_pane)


func _on_scenario_row_input(event: InputEvent, path: String) -> void:
	if not (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT):
		return
	_selected_scenario = path
	_selected_slot = ""
	_delete_armed_slot = ""
	_refresh_saves_pane()


func _is_saves_pane(pane_id: String) -> bool:
	return pane_id == PANE_LOAD or pane_id == PANE_SAVE


## Opening a saves pane ASKS. Deliberately only from an explicit open (a nav click, or a seam arriving
## while the pane is up) and never from `_show_pane`, which also runs on every rebuild: `refresh`
## emits `slots_changed` synchronously, so a rebuild that re-asked would recurse.
func _open_saves_pane() -> void:
	_delete_armed_slot = ""
	_last_op_note = {}
	_show_pane(_active_pane)
	if _scenario_listing != null and _active_pane == PANE_LOAD:
		_scenario_listing.refresh()
	if _save_slots != null:
		_save_slots.refresh()


## Rebuild the pane in place, without re-asking. Every seam answer lands here.
func _refresh_saves_pane() -> void:
	if _built and _is_saves_pane(_active_pane):
		_show_pane(_active_pane)


func _on_slots_changed() -> void:
	# A slot that has vanished from the list cannot stay selected — the buttons would act on a name
	# that is no longer on disk, and the row highlighting it is gone.
	if _selected_slot != "" and _save_slots != null \
			and _save_slots.list_state == SaveSlots.LIST_READY and not _slot_exists(_selected_slot):
		_selected_slot = ""
		_delete_armed_slot = ""
	_refresh_saves_pane()


## **THE DRIFT IS NOT THIS PANE'S TO SHOW** and is deliberately dropped here: it only ever rides a
## successful LOAD, and a successful load is already tearing this shell down to stand the loaded world
## up. `Main` surfaces it against that world (`ConfigDriftNotice`), where the numbers it warns about
## are the ones on screen.
func _on_save_op_finished(kind: String, slot: String, ok: bool, error: String, _drift: Array) -> void:
	_delete_armed_slot = ""
	if ok:
		match kind:
			SaveSlots.KIND_SAVE:
				_last_op_note = {"text": SAVE_DONE_FORMAT % slot, "ok": true}
				_selected_slot = slot
			SaveSlots.KIND_DELETE:
				_last_op_note = {"text": DELETE_DONE_FORMAT % slot, "ok": true}
				if _selected_slot == slot:
					_selected_slot = ""
			_:
				_last_op_note = {}
	else:
		_last_op_note = {"text": SaveSlots.error_prose(error), "ok": false}
	_refresh_saves_pane()


func _on_slot_row_input(event: InputEvent, slot_name: String, is_save: bool) -> void:
	if not (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT):
		return
	_selected_slot = slot_name
	_selected_scenario = ""
	_delete_armed_slot = ""
	if is_save:
		# Picking a row in the SAVE pane means "overwrite this one", so it fills the name field —
		# which is also what turns the button into the armed "Overwrite" form. The autosave row fills
		# nothing: it is the one name the field may not carry.
		_save_name_text = "" if SaveSlots.is_reserved(slot_name) else slot_name
		# The text did not come from typing, so no caret carries over: a name filled from a row reads
		# as one just finished being typed, with the caret after its last character.
		_save_name_caret = SAVE_NAME_CARET_AT_END
	_refresh_saves_pane()


func _on_save_name_changed(text: String) -> void:
	# **THE CARET COMES FROM THE FIELD THAT REPORTED THE EDIT**, read before the rebuild while that
	# node is still alive (`_show_pane` only `queue_free`s it). `LineEdit` defers `text_changed` until
	# after it has moved its own caret, so the column read here is already the post-edit one — for an
	# insert and for a backspace alike — and it is carried across verbatim.
	#
	# Restoring the END of the text instead, as this did, made only append-at-the-tail editing work:
	# typing `x` between `a` and `b` of `abcd` correctly produced `axbcd` and then put the caret at
	# column 5, so the next character landed at the end.
	if _save_name_edit != null:
		_save_name_caret = _save_name_edit.caret_column
	_save_name_text = text
	_refresh_saves_pane()
	# The pane is rebuilt whole on every keystroke, so the field the player is typing into is a NEW
	# node each time. Focus and caret are restored onto it, or typing would stop after one character.
	if _save_name_edit != null:
		_save_name_edit.grab_focus()
		_save_name_edit.caret_column = _save_name_caret_column()


## The column a rebuilt name field opens at: the one carried across from the field being typed into,
## clamped to the text it is applied to, or the end of that text when nothing carried one.
func _save_name_caret_column() -> int:
	if _save_name_caret == SAVE_NAME_CARET_AT_END:
		return _save_name_text.length()
	return clampi(_save_name_caret, 0, _save_name_text.length())


func _on_saves_retry_pressed() -> void:
	if _save_slots != null:
		_save_slots.refresh()


func _on_save_pressed() -> void:
	if _save_slots == null:
		return
	var typed := _save_name_text.strip_edges()
	if SaveSlots.slot_name_error(typed) != "":
		return
	_last_op_note = {}
	_save_slots.request_save(typed)
	_refresh_saves_pane()
	# Submitting ENDS the typing act — by Enter as much as by the button — so the keyboard goes back
	# to the game rather than staying in a field the player is done with.
	release_text_focus()


## **THE LOAD IS EMITTED, NOT SENT.** Rebuilding the world is a world-handoff act and belongs to the
## owner; this file has said everything it can say about it.
func _on_load_pressed() -> void:
	if _selected_scenario != "" and _scenario_listing != null:
		var entry := _scenario_listing.entry_for(_selected_scenario)
		if not entry.is_empty():
			emit_signal("scenario_load_requested", _selected_scenario, String(entry.get("name", _selected_scenario)))
		return
	if _selected_slot == "":
		return
	emit_signal("load_requested", _selected_slot)


func _on_delete_pressed() -> void:
	if _selected_slot == "" or SaveSlots.is_reserved(_selected_slot):
		return
	_delete_armed_slot = _selected_slot
	_last_op_note = {}
	_refresh_saves_pane()


func _on_delete_confirmed() -> void:
	if _save_slots == null or _delete_armed_slot == "":
		return
	var slot := _delete_armed_slot
	_delete_armed_slot = ""
	_last_op_note = {}
	_save_slots.request_delete(slot)
	_refresh_saves_pane()


func _on_delete_cancelled() -> void:
	_delete_armed_slot = ""
	_refresh_saves_pane()


## **HAND THE KEYBOARD BACK.** Called on every pane change, after a save is submitted, and by the
## owner when the shell is dismissed (`Main._hide_pause_menu`).
##
## The client's two POLLED keyboard reads — `MapView`'s pan/zoom and `Main`'s five toggle hotkeys —
## sample raw device state and never touch the event system, so both are suppressed while a
## `LineEdit`/`TextEdit` holds focus (`TextEntryFocus`, read by `KeyboardArbiter`). Its mirror-image failure is focus
## left STUCK: a field that keeps the keyboard after its surface is gone makes the map permanently
## unresponsive and the panel toggles dead, with nothing on screen to explain why — strictly worse
## than the map panning while you type. So this file, which owns the only text fields in the menu,
## owns the release.
##
## It releases only a text control **inside this shell**: a focused field elsewhere in the tree is
## somebody else's to hand back, and grabbing that decision would be the same overreach as guarding
## on "anything focused".
func release_text_focus() -> void:
	var viewport := get_viewport()
	if viewport == null:
		return
	var focused := viewport.gui_get_focus_owner()
	if not TextEntryFocus.is_text_entry(focused):
		return
	if focused == self or is_ancestor_of(focused):
		focused.release_focus()


# ---- summary ----------------------------------------------------------------
func _refresh_summary() -> void:
	# **THIS IS REACHED WITH THE PANE GONE.** It used to run only from the setup pane's own handlers;
	# a capacity answer now drives it, and that reply can land a frame after the player switched
	# panes and the summary was `queue_free`d. `is_instance_valid` is the check that holds however a
	# freed reference happens to compare (`menu_preview` stages exactly this race).
	if _summary_box == null or not is_instance_valid(_summary_box):
		return
	for child in _summary_box.get_children():
		child.queue_free()
	var preset := _preset_for(_selected_preset)
	var dims := MapSizes.option_for(_selected_size)
	var world_name := String(preset.get("name", "—"))
	var paren := world_name.find(" (")
	if paren >= 0:
		world_name = world_name.substr(0, paren)
	# **THE WHOLE SEED, not a number it was squeezed through.** This row is what a player copies down
	# to replay a world, so it states the digits that go on the wire verbatim.
	var seed_text := "clock"
	if bool(preset.get("pinned", false)):
		seed_text = "pinned"
	elif seed_digits(_seed_field_text()) != SEED_UNSEEDED:
		seed_text = seed_digits(_seed_field_text())
	_add_summary_pair("World", world_name)
	_add_summary_pair("Grid", "%s · %d × %d" % [String(dims["label"]), int(dims["width"]), int(dims["height"])])
	_add_summary_pair("Seed", seed_text)
	_add_rivals_summary_pairs()


## One summary pair per archetype the player was offered. **"none asked for" is its own state**, not a
## stand-in for none: it says the command will carry no counts and the server will pick, which is a
## different world from the one the player chose to be alone in.
func _add_rivals_summary_pairs() -> void:
	var entries := _resolved_archetype_counts()
	if entries.is_empty():
		_add_summary_pair(RIVALS_SUMMARY_KEY_UNSET, RIVALS_SUMMARY_UNSET)
		return
	for entry in entries:
		var id := String((entry as Dictionary)["id"])
		var count := int((entry as Dictionary)["count"])
		_add_summary_pair(_archetype_label(id), RIVALS_SUMMARY_NONE if count == 0 else str(count))


## The server's label for an archetype id. Read from `_labels`, which is written whenever an answer
## lands and KEPT across a re-ask: the seam clears its rows while a new answer is in flight, and the
## summary must not flip from "Rivals" to the bare id for the length of a round trip.
func _archetype_label(id: String) -> String:
	return String(_labels.get(id, id))


func _add_summary_pair(key: String, value: String) -> void:
	var pair := HBoxContainer.new()
	pair.add_theme_constant_override("separation", 8)
	var k := Label.new()
	k.text = key.to_upper()
	k.add_theme_font_size_override("font_size", SUMMARY_KEY_SIZE)
	k.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	pair.add_child(k)
	var v := Label.new()
	v.text = value
	v.add_theme_font_size_override("font_size", SUMMARY_VAL_SIZE)
	v.add_theme_color_override("font_color", HudStyle.SIGNAL)
	pair.add_child(v)
	_summary_box.add_child(pair)


# ---- small builders ---------------------------------------------------------
func _add_pane_header(title: String, eyebrow: String) -> void:
	var header := VBoxContainer.new()
	header.add_theme_constant_override("separation", 3)
	header.add_theme_stylebox_override("panel", HudStyle.header_stylebox())
	var eb := Label.new()
	eb.text = eyebrow.to_upper()
	eb.add_theme_font_size_override("font_size", EYEBROW_SIZE)
	eb.add_theme_color_override("font_color", HudStyle.SIGNAL)
	header.add_child(eb)
	var t := Label.new()
	t.text = title
	t.add_theme_font_size_override("font_size", PANE_TITLE_SIZE)
	t.add_theme_color_override("font_color", HudStyle.INK)
	header.add_child(t)
	_pane_body.add_child(header)
	var rule := HSeparator.new()
	_pane_body.add_child(rule)


func _add_paragraph(text: String) -> void:
	var p := Label.new()
	p.text = text
	p.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.add_theme_font_size_override("font_size", BODY_SIZE)
	p.add_theme_color_override("font_color", HudStyle.INK_DIM)
	_pane_body.add_child(p)


func _add_field_label(text: String) -> void:
	var l := Label.new()
	l.text = text.to_upper()
	l.add_theme_font_size_override("font_size", EYEBROW_SIZE)
	l.add_theme_color_override("font_color", HudStyle.INK_DIM)
	_pane_body.add_child(l)


## Returns the Label so a caller whose note CHANGES can hold it and re-word it in place; every other
## caller ignores it and builds a note that never moves.
func _add_note(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_font_size_override("font_size", NOTE_SIZE)
	l.add_theme_color_override("font_color", HudStyle.INK_FAINT)
	_pane_body.add_child(l)
	return l


## A note the player has to ACT on — a name the whitelist will not take. `WARN`, not `DANGER`: nothing
## has gone wrong yet, the field simply cannot be used as typed.
func _add_warning_note(text: String) -> void:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_font_size_override("font_size", NOTE_SIZE)
	l.add_theme_color_override("font_color", HudStyle.WARN)
	_pane_body.add_child(l)


## The outcome of an ask, in one line: `HEALTHY` for a thing that worked, `DANGER` for a refusal or a
## dead socket. It is the surface every "no saves / no server / that failed" state lands on, so no
## disabled button in the saves panes is ever unexplained.
func _add_status_line(text: String, ok: bool) -> void:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_font_size_override("font_size", BODY_SIZE)
	l.add_theme_color_override("font_color", HudStyle.HEALTHY if ok else HudStyle.DANGER)
	_pane_body.add_child(l)


func _make_actions_row() -> HBoxContainer:
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 10)
	return actions


func _preset_for(pid: String) -> Dictionary:
	for preset in PRESETS:
		if String(preset["id"]) == pid:
			return preset
	return PRESETS[0]


# ---- styleboxes -------------------------------------------------------------
func _card_stylebox() -> StyleBoxFlat:
	var sb := HudStyle.card_stylebox()
	sb.bg_color = Color(HudStyle.PANEL, LANDING_PANE_ALPHA)
	return sb


func _selectable_stylebox(selected: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = HudStyle.SIGNAL_WASH if selected else HudStyle.GROUND_2
	sb.set_corner_radius_all(CTRL_RADIUS)
	sb.set_border_width_all(1)
	sb.border_color = HudStyle.SIGNAL_DEEP if selected else HudStyle.LINE
	_pad_stylebox(sb, CARD_PAD, CARD_PAD)
	return sb


## The rail notice's chrome: a DANGER wash under a DANGER hairline, at the nav row's own padding so the
## block lines up with the rows beneath it.
func _notice_stylebox() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(HudStyle.DANGER, NOTICE_WASH_ALPHA)
	sb.set_corner_radius_all(CTRL_RADIUS)
	sb.set_border_width_all(1)
	sb.border_color = HudStyle.DANGER
	_pad_stylebox(sb, NAV_PAD_X, NAV_PAD_Y)
	return sb


func _summary_stylebox() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.35)
	sb.set_corner_radius_all(CTRL_RADIUS)
	_pad_stylebox(sb, CARD_PAD, NAV_PAD_Y)
	return sb


func _pad_stylebox(sb: StyleBox, pad_x: int, pad_y: int) -> void:
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y


## **THE TEXT-FIELD CHROME MOVED TO `HudStyle` when the shipment sheet grew the client's second
## family of them** (issue #620) — a `GROUND_2` well, a `LINE` rim going `SIGNAL` on focus, the BUTTON
## family's padding — so the two surfaces cannot drift into two looks for one control.
##
## **THE SHARED HELPER CARRIES ONE THING THE INLINE TREATMENT LACKED, DELIBERATELY**: a
## `font_placeholder_color` of `INK_FAINT`. The inline version set the two styleboxes, `font_color`
## and `caret_color` and left the placeholder at Godot's stock grey, which is the odd one out on a
## field themed everywhere else — so this shell's one placeholder, `_save_name_edit`'s
## `SAVE_NAME_PLACEHOLDER`, renders FAINT now. That is the single intended pixel difference on the
## menu's fields; a preview frame differing anywhere ELSE on them is a defect, not this move.
func _style_line_edit(le: LineEdit) -> void:
	HudStyle.apply_line_edit(le)
