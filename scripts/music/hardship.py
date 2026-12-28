#!/usr/bin/env python3
"""Compose and render hardship (clients/godot_thin_client/assets/music/hardship.mp3).

The title theme's tune with almost nothing left of it. A low flute starts it and cannot reach its high note;
the bone flute calls, and the voice that answered in the other pieces does not. A slow heartbeat, a few harp
notes, one cello line. It ends on a bare fifth: neither lost nor saved. Listen to the result before
committing it.

Run from anywhere:  python3 scripts/music/hardship.py [OUT.mp3]   (needs numpy, ffmpeg and curl)
"""
import sys

from ensemble import ASSETS, BASS_DRUM, Ensemble, hits, write_mp3

LOUDNESS_LUFS = -23  # the quietest of the pieces a run plays: it is mostly silence
END_BEAT = 119
ROOM_SEND = {"flute": .6, "low": .42, "harp": .5, "cello": .4, "drum": .35}

# at beat, then (note, beats, loudness); None is a breath
LOW_1 = (8, [("D3", 1.5, .8), ("F3", 1.5, .84), ("G3", 5, .86)])
LOW_2 = (24, [("D3", 1, .8), ("F3", 1, .84), ("G3", 1.5, .88), ("A3", 4, .94), (None, 1, 0),
              ("G3", 1, .84), ("F3", 1.5, .82), ("D3", 4.5, .8)])
FLUTE_CALL = (47, [("D4", 1, .62), ("F4", 1, .66), ("G4", 1, .7), ("A4", 4.5, .74)])
FLUTE_CALL_AGAIN = (61, [("C5", 1, .68), ("A4", 1, .66), ("G4", 4, .62)])
LOW_3 = (74, [("A3", 2, .9), ("C4", 1, .92), ("A3", 1, .88), ("G3", 1.5, .86), ("F3", 3, .84), (None, 1, 0),
              ("G3", .75, .8), ("F3", .75, .8), ("D3", 5, .78)])
LAST = (96, [("D4", 1.3, .54), ("F4", 1.3, .58), ("G4", 1.6, .6), ("A4", 6, .62)])

# (at, beats, notes): the cellos, thinnest where the call goes unanswered
CELLOS = [(0, 22, "D2 A2"), (22, 11, "D2 A2 F3"), (33, 8, "A#2 F3"), (41, 13, "D2 A2"), (60, 7, "F2 C3"),
          (72, 6, "D2 A2 F3"), (78, 4, "A#2 F3"), (82, 10, "D2 A2"), (94, 20, "D2 A2")]
CELLO_LEVELS = [(.26, 0), (.18, .2), (.12, -.25)]
HARP = [(18, "D3 A3"), (38, "A#2 F3"), (55, "D3"), (57, "A3"), (68, "F3 C4"), (90, "D3 A3 D4"), (107, "D3 A3")]
HEARTBEATS = (2, 12, 20, 28, 36, 44, 72, 80, 88, 104)


def arrange(e):
    pair = hits(BASS_DRUM)
    for at, beats, names in CELLOS:
        for name, (level, pan) in zip(names.split(), CELLO_LEVELS):
            e.bow(name, at, beats, level, attack=2.6, release=2.8, pan=pan)
    for at, tune in (LOW_1, LOW_2, LOW_3):
        e.play_flute(tune, at, .78, voice="low", pan=-.15)
    for at, tune in (FLUTE_CALL, FLUTE_CALL_AGAIN, LAST):
        e.play_flute(tune, at, .72)
    for at, names in HARP:
        e.pluck(names, at, .34, .9)
    for i, at in enumerate(HEARTBEATS):
        e.beat_heart(at, pair[2:] if i % 2 else pair[:2])


if __name__ == "__main__":
    ensemble = Ensemble(beat=1.12, canvas_seconds=145, room_seconds=4.5, room_send=ROOM_SEND, seed=43)
    arrange(ensemble)
    write_mp3(ensemble.mix_down(END_BEAT), sys.argv[1] if len(sys.argv) > 1 else ASSETS / "hardship.mp3", LOUDNESS_LUFS)
