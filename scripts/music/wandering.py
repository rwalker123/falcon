#!/usr/bin/env python3
"""Compose and render early wandering (clients/godot_thin_client/assets/music/wandering.mp3).

The title theme's tune in pieces: the flute starts it and a far voice answers; the band walks (harp, frame
drum, shaker); new land opens and the walking stops; they go on. It ends on the A, one note short of the
title's high D: they have not arrived. Listen to the result before committing it.

Run from anywhere:  python3 scripts/music/wandering.py [OUT.mp3]   (needs numpy, ffmpeg and curl)
"""
import sys

from ensemble import ASSETS, FRAME_DRUM_MUTED, FRAME_DRUM_OPEN, SHAKER, Ensemble, hits, write_mp3

LOUDNESS_LUFS = -20  # under the title theme: it plays behind the player's turns
END_BEAT = 167
ROOM_SEND = {"flute": .45, "far": 1.1, "harp": .4, "cello": .35, "drum": .35, "shaker": .3}

BEATS_PER_BAR = 4
HARP_BAR = {"Dm": "D3 A3 D4 A3", "F": "F3 C4 F4 C4", "C": "C3 G3 C4 G3", "Bb": "A#2 F3 A#3 F3"}
CHORD_LEVELS = [(1, 0), (.75, .2), (.65, -.25), (.5, .3)]
SHAKER_FROM_BAR = 4

# at beat, then (note, beats, loudness); None is a breath
OPEN_FLUTE = [(5, [("D4", 1.5, .7), ("F4", 1, .75), ("G4", 4.5, .8)]),
              (23, [("D4", 1, .72), ("F4", 1, .78), ("G4", 1, .82), ("A4", 4.5, .88)])]
OPEN_FAR = [(15, [("A4", 1, .8), ("C5", 1, .9), ("A4", 3.5, .85)]),
            (31, [("D5", 1, .9), ("C5", .75, .85), ("A4", 3.5, .8)])]
WALK_BARS = "Dm Dm Dm Dm F F C C Dm Dm Bb Bb F C Dm Dm"
WALK_CHORDS = [(46, 8, "D2 A2 D3 F3"), (54, 8, "F2 C3 F3 A3"), (62, 8, "C2 G2 C3 G3"), (70, 8, "D2 A2 D3 F3"),
               (78, 8, "A#2 F2 D3 F3"), (86, 4, "F2 C3 F3 A3"), (90, 4, "C2 G2 C3 G3"), (94, 9, "D2 A2 D3 F3")]
WALK_FLUTE_1 = [("D4", 1, .75), ("F4", 1, .8), ("G4", 1, .85), ("A4", 3, .9), (None, 2, 0),
                ("A4", 1, .82), ("C5", 1.5, .9), ("A4", .5, .8), ("G4", 1, .8), ("F4", 2.5, .78), (None, 1.5, 0),
                ("G4", 1, .8), ("A4", .5, .8), ("G4", 3.5, .78)]
WALK_FAR = [("D5", 1, .9), ("C5", 1, .9), ("A4", 4, .85)]
WALK_FLUTE_2 = [("F4", 1, .8), ("G4", 1, .84), ("A4", 1, .88), ("D5", 3.5, 1.), (None, 1.5, 0),
                ("C5", 1, .88), ("A4", 3, .84), ("G4", 2.5, .78), (None, 1.5, 0),
                ("A4", 1, .8), ("G4", .5, .75), ("F4", 1, .75), ("D4", 4, .72)]
VISTA_FAR = [("D5", 2, .95), ("F5", 1, 1.), ("D5", 3.5, .95), (None, .5, 0), ("C5", 1.5, .9), ("A4", 4, .85)]
ON_BARS = "Dm Dm F C Dm Dm"
ON_FLUTE = [("D4", 1, .7), ("F4", 1, .74), ("G4", 1, .78), ("A4", 3, .82), (None, 2, 0),
            ("C5", 1, .8), ("A4", 1, .76), ("G4", 3.5, .74)]
END_FLUTE = [("D4", 1.2, .62), ("F4", 1.2, .66), ("G4", 1.4, .7), ("A4", 6, .74)]


def chord(e, names, at, beats, level, attack=1.5, release=2.):
    for name, (share, pan) in zip(names.split(), CHORD_LEVELS):
        e.bow(name, at, beats, level * share, attack=attack, release=release, pan=pan)


def walk(e, start, bars, harp, drum, shaker=0.):
    """Footsteps. Without a shaker it is the thinner walk: half the harp notes and one step a bar."""
    steps, soft_steps, shakes = hits(FRAME_DRUM_OPEN), hits(FRAME_DRUM_MUTED), hits(SHAKER)
    for i, name in enumerate(bars.split()):
        at = start + BEATS_PER_BAR * i
        for beat, note in enumerate(HARP_BAR[name].split()):
            if shaker or beat % 2 == 0:
                e.pluck(note, at + beat, harp * (1 if beat == 0 else .75))
        e.strike("drum", steps[i % 2], at, drum)
        if shaker:
            e.strike("drum", soft_steps[i % 2], at + 2, drum * .6)
            if i >= SHAKER_FROM_BAR:
                e.strike("shaker", shakes[0], at + 1, shaker, -.3)
                e.strike("shaker", shakes[1], at + 3, shaker * .8, -.3)


def arrange(e):
    # Open land: a drone, and the start of the tune, answered from far away.
    chord(e, "D2 A2 D3", 0, 34, .27, attack=6, release=4)
    for (flute_at, flute), (far_at, far) in zip(OPEN_FLUTE, OPEN_FAR):
        e.play_flute(flute, flute_at)
        e.play_far(far, far_at)
    # The walk.
    walk(e, 38, WALK_BARS, harp=.42, drum=.72, shaker=.34)
    for at, beats, names in WALK_CHORDS:
        chord(e, names, at, beats, .25, attack=1, release=1.4)
    e.play_flute(WALK_FLUTE_1, 46)
    e.play_far(WALK_FAR, 71)
    e.play_flute(WALK_FLUTE_2, 78)
    # They stop and look: new land opens.
    chord(e, "A#2 F3 D4 F4", 104, 7, .28, attack=2.5)
    chord(e, "F2 C3 A3 C4", 111, 6, .28, attack=1.5)
    chord(e, "D2 A2 D3 A3", 117, 12, .27, attack=1.5, release=4)
    e.pluck("A#2 F3 A#3 D4", 104, .4, .6)
    e.pluck("F3 C4 F4", 111, .36, .6)
    e.pluck("D3 A3 D4", 117, .36, .6)
    e.play_far(VISTA_FAR, 105)
    # On again, thinning out.
    walk(e, 128, ON_BARS, harp=.36, drum=.55)
    chord(e, "F2 C3 F3", 136, 4, .22, attack=1)
    chord(e, "C2 G2 C3", 140, 4, .22, attack=1)
    e.play_flute(ON_FLUTE, 130)
    # The question left open.
    chord(e, "D2 A2 D3", 144, 18, .25, attack=3, release=6)
    e.play_flute(END_FLUTE, 149)
    e.pluck("D3 A3", 153.5, .32, 1.)


if __name__ == "__main__":
    ensemble = Ensemble(beat=.92, canvas_seconds=175, room_seconds=4., room_send=ROOM_SEND, seed=23)
    arrange(ensemble)
    write_mp3(ensemble.mix_down(END_BEAT), sys.argv[1] if len(sys.argv) > 1 else ASSETS / "wandering.mp3", LOUDNESS_LUFS)
