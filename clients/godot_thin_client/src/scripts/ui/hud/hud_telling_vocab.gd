class_name HudTellingVocab
extends RefCounted

## The written Telling's vocabulary (`.claude/rules/client/telling-panel.md`) — consts only, zero vars.
##
## The inks are literal colours, not `HudStyle` ones: they are paint on painted art, which no HUD theme
## changes.

# ---- media -------------------------------------------------------------------
const MEDIUM_ORAL := "oral"
const MEDIUM_PAINTED := "painted"
const MEDIUM_WRITTEN := "written"

const KEY_SURFACE := "surface"
const KEY_SMALL := "small"
const KEY_FONT := "font"
const KEY_INK := "ink"
## Font size at `FRAME_SIZE`; a line that does not fit steps down from it.
const KEY_MAX_SIZE := "max_size"
const KEY_LINE_HEIGHT := "line_height"
## The writing box, as fractions of the frame.
const KEY_BOX := "box"
## How much of the ink the surface's grain takes away, 0..1.
const KEY_GRAIN := "grain"
## The leaf arrows walk every telling kept, not only the current one.
const KEY_READS_ALL := "reads_all"
## The surface closes between its rollers before it shrinks.
const KEY_ROLLS_SHUT := "rolls_shut"

## One surface and hand per medium. `mediumId` is free-form on the wire, so this is a table with an
## `oral` fallback, never a match.
const MEDIA := {
	MEDIUM_ORAL: {
		KEY_SURFACE: preload("res://assets/telling/hide.webp"),
		KEY_SMALL: preload("res://assets/telling/hide_small.webp"),
		KEY_FONT: preload("res://assets/fonts/telling/RockSalt-Regular.ttf"),
		KEY_INK: Color("#231a14"),
		KEY_MAX_SIZE: 30,
		KEY_LINE_HEIGHT: 1.72,
		KEY_BOX: Rect2(0.145, 0.15, 0.71, 0.565),
		KEY_GRAIN: 0.42,
		KEY_READS_ALL: false,
		KEY_ROLLS_SHUT: false,
	},
	MEDIUM_PAINTED: {
		KEY_SURFACE: preload("res://assets/telling/wall.webp"),
		KEY_SMALL: preload("res://assets/telling/wall_small.webp"),
		KEY_FONT: preload("res://assets/fonts/telling/CaveatBrush-Regular.ttf"),
		KEY_INK: Color("#86290f"),
		KEY_MAX_SIZE: 45,
		KEY_LINE_HEIGHT: 1.16,
		KEY_BOX: Rect2(0.165, 0.16, 0.675, 0.55),
		KEY_GRAIN: 0.26,
		KEY_READS_ALL: false,
		KEY_ROLLS_SHUT: false,
	},
	MEDIUM_WRITTEN: {
		KEY_SURFACE: preload("res://assets/telling/scroll.webp"),
		KEY_SMALL: preload("res://assets/telling/scroll_small.webp"),
		KEY_FONT: preload("res://assets/fonts/telling/HomemadeApple-Regular.ttf"),
		KEY_INK: Color("#2c190d"),
		KEY_MAX_SIZE: 30,
		KEY_LINE_HEIGHT: 1.72,
		KEY_BOX: Rect2(0.145, 0.19, 0.71, 0.525),
		KEY_GRAIN: 0.0,
		KEY_READS_ALL: true,
		KEY_ROLLS_SHUT: true,
	},
}
## Behind every hand, for a name with a character it lacks.
const FALLBACK_FONT := preload("res://assets/fonts/fraunces/Fraunces.ttf")

# ---- size and place ----------------------------------------------------------
## The layout unit: every box, rect and font size here is stated at this size, and scaled.
const FRAME_SIZE := Vector2(972.0, 648.0)
## The largest the surface is drawn, as a share of `FRAME_SIZE`.
const FULL_SCALE := 0.75
## The most of the free room the surface takes.
const ROOM_WIDTH_SHARE := 0.42
const ROOM_HEIGHT_SHARE := 0.62
## The small roll's side at `FRAME_SIZE`, and the least it is drawn at.
const ROLL_SIZE := 120.0
const ROLL_MIN_SIZE := 64.0
## From the room's top and right edges.
const MARGIN := 21.0

# ---- the leaf arrows (fractions of the frame) --------------------------------
## The arrows have a row of their own under every medium's writing box: no line may reach them
## (`ui_preview`'s `telling` chapter lays every line out against these).
const ARROW_PREV_GLYPH := "‹"
const ARROW_NEXT_GLYPH := "›"
const ARROW_PREV_RECT := Rect2(0.142, 0.736, 0.074, 0.102)
const ARROW_NEXT_RECT := Rect2(0.784, 0.736, 0.074, 0.102)
## Glyph size at `FRAME_SIZE`.
const ARROW_FONT_SIZE := 51
const ARROW_HOVER_ALPHA := 0.65

const ROLL_TOOLTIP := "Open the last telling"

# ---- pacing ------------------------------------------------------------------
## The silent pace, and how many characters a mark counts as.
const CHARS_PER_SECOND := 14.0
const COMMA_WEIGHT := 5.0
const STOP_WEIGHT := 9.0
const COMMA_MARKS := ",;"
const STOP_MARKS := ".:—–"
## The longest the writing holds for a voice that is not ready before it goes on alone.
const VOICE_WAIT_SECONDS := 2.5
## The pause after the surface opens (from shut / already open) before the first stroke.
const OPENING_PAUSE_SECONDS := 0.95
const REOPENED_PAUSE_SECONDS := 0.25
## A finished leaf stays this long, then smudges out over `FADE_SECONDS`.
const LEAF_HOLD_SECONDS := 1.1
const FADE_SECONDS := 0.7
## The finished telling stays this long before it rolls up; the pointer over it restarts the count.
const REST_SECONDS := 3.5
const REST_TICK_SECONDS := 0.25

# ---- opening and rolling up (seconds into each timeline) ---------------------
const SHUT_SCALE := 0.13
const SHUT_ANGLE_DEGREES := -24.0
const ROLL_SHUT_SCALE := 0.7
## Where the scroll's sheet starts and ends, as fractions of the frame's height: the rollers are above
## and below.
const SHEET_TOP := 69.0 / 432.0
const SHEET_BOTTOM := 364.0 / 432.0
## Each entry is `[delay, duration]`.
const OPEN_GROW := [0.0, 0.5]
const OPEN_APPEAR := [0.0, 0.2]
const OPEN_SHEET := [0.3, 0.6]
const OPEN_INK := [0.55, 0.3]
const OPEN_ROLL_GONE := [0.0, 0.15]
const SHUT_INK := [0.0, 0.12]
## A surface that rolls shut closes its sheet first, then shrinks.
const SHUT_SHEET := [0.0, 0.5]
const SHUT_SHRINK_ROLLED := [0.5, 0.45]
const SHUT_GONE_ROLLED := [0.8, 0.2]
const SHUT_SHRINK := [0.15, 0.5]
const SHUT_GONE := [0.45, 0.2]
const ROLL_GROW_SECONDS := 0.3

# ---- the ink -----------------------------------------------------------------
## The smallest size a line may step down to.
const MIN_FONT_SIZE := 8
const SPACE_SCALE := 1.1
## The baseline of the first line, as a share of the line height below the block's top.
const BASELINE_SHARE := 0.72
const LAYOUT_SEED := 7
## Jitter, each a share of the font size except the two in radians / slope.
const JITTER_X := 0.05
const JITTER_Y := 0.09
const JITTER_ANGLE := 0.025
const JITTER_SLOPE := 0.012
## One brush dab: its step along a character, its swing and its ellipse, as shares of the font size.
const DAB_STEP := 0.06
const DAB_RISE := 0.26
const DAB_SWING := 0.36
const DAB_RADIUS_X := 0.15
const DAB_RADIUS_Y := 0.26
const DAB_TILT := 0.35
## The box a finished character clears: left/top offsets from its baseline origin, extra width, height.
const CHAR_PAD_LEFT := 0.08
const CHAR_ASCENT := 0.86
const CHAR_PAD_WIDTH := 0.1
const CHAR_HEIGHT := 1.26

# ---- the shadow under the surface --------------------------------------------
const SHADOW_COLOR := Color(0.0, 0.0, 0.0, 0.65)
## Drop, in px at `FRAME_SIZE`.
const SHADOW_DROP := 15.0
## The shadow is the surface shrunk to this width and stretched back, which blurs it.
const SHADOW_WIDTH_PX := 72
## Clear texels kept round the shrunk copy so its edge fades out.
const SHADOW_PAD_PX := 4


static func row(medium_id: String) -> Dictionary:
	return MEDIA.get(medium_id, MEDIA[MEDIUM_ORAL])
