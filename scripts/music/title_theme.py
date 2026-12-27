#!/usr/bin/env python3
"""Compose and render the title theme (clients/godot_thin_client/assets/music/title_theme.mp3).

The tune is CALL + ANSWER: five rising notes to a held high D (the ember becoming a star), then a walk
home. The flute plays it alone, then over a drone and harp, then with chords and a heartbeat; the ending
climbs once more and stays. Listen to the result before committing it.

Run from anywhere:  python3 scripts/music/title_theme.py [OUT.mp3]   (needs numpy, ffmpeg and curl)
"""
import sys

from ensemble import ASSETS, BASS_DRUM, Ensemble, hits, write_mp3

LOUDNESS_LUFS = -18
TAIL_BEATS = 17
ROOM_SEND = {"flute": .42, "harp": .35, "cello": .3, "drum": .3, "glass": .8}

# (note, beats, loudness); None is a breath
CALL = [("D4", 1, .72), ("F4", 1, .78), ("G4", 1, .85), ("A4", 1.5, .92), ("D5", 3, 1.), ("C5", .5, .85),
        ("A4", 3, .8), (None, 1.5, 0)]
ANSWER = [("A4", 1, .8), ("C5", 1, .88), ("A4", 1, .82), ("G4", 1.5, .8), ("F4", 1.5, .76), ("G4", .5, .7),
          ("D4", 4, .7), (None, 2, 0)]
ENDING = [("D4", 1.1, .62), ("F4", 1.1, .68), ("G4", 1.2, .74), ("A4", 1.8, .8), ("D5", 7, .85)]
# Beats are counted from the start of each verse.
DRONE = [("D2", .42, 0), ("A2", .30, .2), ("D3", .34, -.2), ("A3", .16, 0)]  # note, level, pan
HARP_1 = [(0, "D3 A3 D4"), (4.5, "D3 A3"), (8, "D3 F3 A3"), (12.5, "D3 A3 D4"), (17, "D3 G3"), (19.5, "D3 A3"),
          (21.5, "D4 A3 D3")]
CHORDS_2 = [(0, 4.5, "D2 A2 D3 F3"), (4.5, 3.5, "A#2 F2 D3 F3"), (8, 4.5, "F2 C3 F3 A3"), (12.5, 3, "F2 C3 F3 A3"),
            (15.5, 1.5, "C2 G2 E3 G3"), (17, 2, "A#2 F2 D3 F3"), (19, 6, "D2 A2 D3 F3")]
CHORD_LEVELS = [(.40, 0), (.30, .2), (.27, -.25), (.22, .3)]
HARP_2 = [(0, "D3 A3 D4 F4"), (2.5, "D4 A3"), (4.5, "A#2 F3 A#3 D4"), (6.5, "F4 D4"), (8, "F3 C4 F4 A4"),
          (10.5, "F4 C4"), (12.5, "F3 A3 C4 F4"), (15.5, "C3 G3 C4"), (17, "A#2 F3 A#3"), (19, "D3 A3 D4 F4"),
          (21.5, "A4 F4 D4 A3")]
HEARTBEATS_2 = (0, 4.5, 8, 12.5, 17, 19, 23)
DRONE_END = [("D2", .34), ("A2", .24), ("D3", .26), ("A3", .14)]


def arrange(e):
    """Play the piece; returns the beat it ends on."""
    verse_1 = e.play_flute(CALL, 1.5) + .5  # the flute alone
    for name, level, pan in DRONE:
        e.bow(name, verse_1 - 5, 30, level * .72, attack=4, pan=pan)
    verse_2 = e.play_flute(CALL + ANSWER, verse_1) + .5  # the tune over a drone and a sparse harp
    for at, names in HARP_1:
        e.pluck(names, verse_1 + at, .5)
    ending = e.play_flute(CALL + ANSWER, verse_2, 1.05) + .5  # again, with chords, a heartbeat and the star
    for at, beats, chord in CHORDS_2:
        for name, (level, pan) in zip(chord.split(), CHORD_LEVELS):
            e.bow(name, verse_2 + at, beats, level * .95, attack=.5, release=1., pan=pan)
    for at, names in HARP_2:
        e.pluck(names, verse_2 + at, .52)
    drum = hits(BASS_DRUM)
    for i, at in enumerate(HEARTBEATS_2):
        e.beat_heart(verse_2 + at, (drum[2 * i % 4], drum[(2 * i + 1) % 4]))
    e.ring_glass(verse_2 + 4.6, 5.5, .16)
    e.play_flute(ENDING, ending)  # climbs, and stays
    for name, level in DRONE_END:
        e.bow(name, ending - .5, 13, level * .95, attack=1.5, release=4)
    e.pluck("D3 A3 D4", ending + 5.2, .42, .55)
    e.pluck("A4 D5", ending + 8.7, .3, .8)
    e.pluck("D3 A3", ending + 12.6, .36, .6)  # lands low once the flute has gone
    return ending + TAIL_BEATS


if __name__ == "__main__":
    ensemble = Ensemble(beat=.96, canvas_seconds=92, room_seconds=3.2, room_send=ROOM_SEND, seed=11)
    write_mp3(ensemble.mix_down(arrange(ensemble)), sys.argv[1] if len(sys.argv) > 1 else ASSETS / "title_theme.mp3",
              LOUDNESS_LUFS)
