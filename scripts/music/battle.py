#!/usr/bin/env python3
"""Compose and render battle (clients/godot_thin_client/assets/music/battle.mp3).

Drums and a droning pipe, then the title theme's tune in the lowest voices at half speed, so it marches.
Short cello strokes drive it, the drums fall away to a held breath, and it returns with the bone flute on
top. It ends on one struck note, neither won nor lost. Listen to the result before committing it.

Run from anywhere:  python3 scripts/music/battle.py [OUT.mp3]   (needs numpy, ffmpeg and curl)
"""
import sys

from ensemble import (ASSETS, BASS_DRUM, DEEP_DRUM, HIGH_TOM, LOW_TOM, LOW_TOM_SOFT, Ensemble, hits, write_mp3)

LOUDNESS_LUFS = -19  # louder than a run's other pieces, still under the title theme
BEAT = .47
BEATS_PER_BAR = 4
ROOM_SEND = {"flute": .4, "low": .3, "cello": .3, "stab": .25, "pipe": .25, "drum": .22}

# Within a bar: (beat, drum, level). Three, three, two: it never quite settles.
PATTERN = [(0, "deep", .95), (0, "low", .7), (1, "soft", .3), (1.5, "low", .62), (2.5, "soft", .32), (3, "low", .66),
           (3.5, "soft", .36)]
PATTERN_FULL = PATTERN + [(.5, "high", .24), (2, "high", .34), (3.75, "high", .26)]
TURN = [(0, "deep", .95), (0, "low", .7), (1, "low", .5), (1.5, "low", .55), (2, "low", .6), (2.5, "low", .66),
        (3, "low", .74), (3.5, "low", .82)]  # the bar before a new section
STROKES = [(0, 1.), (.5, .5), (1, .55), (1.5, .85), (2, .5), (2.5, .55), (3, .85), (3.5, .55)]

# (note, beats, loudness): the call and the answer at half speed, eight bars each; None is a breath
CALL = [("D3", 2, .86), ("F3", 2, .88), ("G3", 2, .92), ("A3", 2, .95), ("D4", 6, 1.), ("C4", 2, .92),
        ("A3", 7, .9), (None, 9, 0)]
ANSWER = [("A3", 2, .9), ("C4", 2, .94), ("A3", 2, .9), ("G3", 2, .88), ("F3", 5, .86), (None, 1, 0), ("G3", 2, .88),
          ("D3", 7, .86), (None, 9, 0)]
CELLO_BELOW = {"D3": "D2", "F3": "F2", "G3": "G2", "A3": "A2", "C4": "C3", "D4": "D3"}
FLUTE_UP = {"D3": "D4", "F3": "F4", "G3": "G4", "A3": "A4", "C4": "C5", "D4": "D5"}
CALL_BARS = "D D Bb Bb D D C C"
ANSWER_BARS = "F F Bb C D D D D"
ROOT = {"D": "D2", "Bb": "A#2", "C": "C2", "F": "F2"}
FIFTH = {"D": "A2", "Bb": "F3", "C": "G2", "F": "C3"}

# Sections, in bars
DRUMS, FIRST, SECOND, BREATH, FULL, FULL_ANSWER, CLOSE = 0, 4, 12, 20, 24, 32, 40
END_BAR = 47
BREATH_FLUTE = [("A4", 7, .7), (None, 1, 0), ("G4", 2, .66), ("A4", 5, .72)]
PIPE_BREATHS = (0, 5, 10, 15, 20, 25, 30, 35)  # bars


def drums(e, kit, bar, bars, pattern, level=1., turn=True):
    for i in range(bars):
        for n, (beat, drum, loudness) in enumerate(TURN if turn and i == bars - 1 else pattern):
            e.strike("drum", kit[drum][(i + n) % 2], (bar + i) * BEATS_PER_BAR + beat, loudness * level,
                     .2 if drum == "high" else 0)


def strokes(e, bar, names, level):
    for i, name in enumerate(names.split()):
        for beat, loudness in STROKES:
            at = (bar + i) * BEATS_PER_BAR + beat
            e.stab(ROOT[name], at, level * loudness, -.1)
            if beat in (0, 1.5, 3):
                e.stab(FIFTH[name], at, level * loudness * .6, .15)


def low_voices(e, bar, tune, level, cello):
    """The tune on the bass recorder, with the cellos an octave below it."""
    at = bar * BEATS_PER_BAR
    e.play_flute(tune, at, level, voice="low")
    for name, beats, loudness in tune:
        if name:
            e.bow(CELLO_BELOW[name], at, beats, cello * loudness, attack=.12, release=.3)
        at += beats


def arrange(e):
    kit = {"deep": hits(DEEP_DRUM), "low": hits(LOW_TOM), "soft": hits(LOW_TOM_SOFT), "high": hits(HIGH_TOM)}
    for bar in PIPE_BREATHS:
        e.blow_pipe("D2", bar * BEATS_PER_BAR, 10.5, .38)
    drums(e, kit, DRUMS, 4, PATTERN, 1.2)
    drums(e, kit, FIRST, 8, PATTERN, 1.35)
    low_voices(e, FIRST, CALL, .68, .4)
    drums(e, kit, SECOND, 8, PATTERN, 1.45, turn=False)
    strokes(e, SECOND, ANSWER_BARS, .4)
    low_voices(e, SECOND, ANSWER, .72, .42)
    # A held breath: only a heartbeat and a high, still note.
    pair = hits(BASS_DRUM)
    for i in range(6):
        e.beat_heart(BREATH * BEATS_PER_BAR + 2 * i, pair[:2], .5)
    e.play_flute(BREATH_FLUTE, BREATH * BEATS_PER_BAR, .5)
    drums(e, kit, FULL - 1, 1, PATTERN, 1.3)
    # Everything.
    drums(e, kit, FULL, 8, PATTERN_FULL, 1.65)
    strokes(e, FULL, CALL_BARS, .5)
    low_voices(e, FULL, CALL, .78, .48)
    e.play_flute([(FLUTE_UP.get(n), b, v) for n, b, v in CALL], FULL * BEATS_PER_BAR, .5)
    drums(e, kit, FULL_ANSWER, 8, PATTERN_FULL, 1.65)
    strokes(e, FULL_ANSWER, ANSWER_BARS, .5)
    low_voices(e, FULL_ANSWER, ANSWER, .78, .48)
    e.play_flute([(FLUTE_UP.get(n), b, v) for n, b, v in ANSWER], FULL_ANSWER * BEATS_PER_BAR, .5)
    # One struck note, left to ring.
    end = CLOSE * BEATS_PER_BAR
    e.strike("drum", kit["deep"][0], end, 1.8)
    e.strike("drum", kit["low"][0], end, 1.3)
    e.stab("D2", end, .6)
    for name, level in (("D2", .3), ("A2", .2)):
        e.bow(name, end, 10, level, attack=.1, release=5)
    e.blow_pipe("D2", end, 9, .28, attack=.2, release=5)


if __name__ == "__main__":
    ensemble = Ensemble(beat=BEAT, canvas_seconds=100, room_seconds=2.6, room_send=ROOM_SEND, seed=61)
    arrange(ensemble)
    write_mp3(ensemble.mix_down(END_BAR * BEATS_PER_BAR), sys.argv[1] if len(sys.argv) > 1 else ASSETS / "battle.mp3",
              LOUDNESS_LUFS)
