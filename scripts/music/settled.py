#!/usr/bin/env python3
"""Compose and render settled life (clients/godot_thin_client/assets/music/settled.mp3).

The title theme's tune with other chords under it: the same five notes sit in F major, so the longing tune
turns warm, and for the first time it comes to rest (on F). The far voice of the wandering piece now sits
beside the flute. A steady harp and hand drum carry it; it thins out to an evening and ends at rest. Listen
to the result before committing it.

Run from anywhere:  python3 scripts/music/settled.py [OUT.mp3]   (needs numpy, ffmpeg and curl)
"""
import sys

from ensemble import ASSETS, FRAME_DRUM_MUTED, FRAME_DRUM_OPEN, SHAKER, Ensemble, hits, write_mp3

LOUDNESS_LUFS = -21  # steadier than the wandering piece, so a little lower to sit behind the player's turns
END_BEAT = 204
# The second voice ("far") has much less echo than in the wandering piece: it has come home.
ROOM_SEND = {"flute": .36, "far": .45, "harp": .32, "cello": .3, "drum": .25, "shaker": .22}
BEATS_PER_BAR = 4

# (beat, note) of each chord's harp figure; the cellos' chord; the cello line that moves between chords
HARP_BAR = {"F": [(0, "F3"), (1, "C4"), (2, "F4"), (2.5, "A4"), (3, "C4")],
            "Bb": [(0, "A#2"), (1, "F3"), (2, "A#3"), (2.5, "D4"), (3, "F3")],
            "C": [(0, "C3"), (1, "G3"), (2, "C4"), (2.5, "E4"), (3, "G3")],
            "Dm": [(0, "D3"), (1, "A3"), (2, "D4"), (2.5, "F4"), (3, "A3")]}
CELLO_CHORD = {"F": "F2 C3", "Bb": "A#2 F3", "C": "C2 G2", "Dm": "D2 A2"}
CELLO_LINE = {"F": "A3", "Bb": "A#3", "C": "G3", "Dm": "A3"}

TUNE_BARS = "F Bb F C F Bb C F"
# (note, beats, loudness); None is a breath
TUNE = [("D4", 1, .74), ("F4", 1, .8), ("G4", 1, .84), ("A4", 1, .88),
        ("D5", 3, .95), ("C5", 1, .86), ("A4", 3, .84), (None, 5, 0),
        ("A4", 1, .82), ("C5", 1, .88), ("A4", 1, .84), ("G4", 1, .8),
        ("F4", 3, .8), ("A4", 1, .8), ("G4", 3, .82), (None, 1, 0),
        ("F4", 3.5, .8), (None, .5, 0)]
TUNE_REPLY = [("C5", 1, .85), ("A4", 1, .8), ("C5", 2.5, .85)]  # over the tune's rest, from its fourth bar
MIDDLE_BARS = "Dm Bb F C Dm Bb F C"
MIDDLE_SECOND = [("A4", 2, .82), ("C5", 1, .86), ("D5", 1, .9), ("D5", 3, .92), ("C5", 1, .85),
                 ("C5", 1, .85), ("A4", 2.5, .84), (None, .5, 0), ("C5", 2.5, .82)]
MIDDLE_FLUTE = [("D4", 1, .76), ("F4", 1, .8), ("A4", 2, .86), ("F4", 1, .8), ("A4", 1, .84), ("D5", 2, .94),
                ("C5", 2, .86), ("A4", 2, .82), ("G4", 3, .8)]
EVENING_BARS = "F Bb F C"
EVENING_SECOND = [("A4", 2, .72), ("C5", 2, .76), ("D5", 3, .8), (None, 1, 0), ("C5", 1, .74), ("A4", 2.5, .72)]
LAST_BARS = "F Bb F C F Bb C"

INTRO, FIRST, SECOND, MIDDLE, TOGETHER, EVENING, LAST, REST = 0, 16, 48, 80, 112, 144, 160, 188


def section(e, start, bars, harp=.40, cello=.22, line=0., drum=0., shaker=0.):
    """The ground everything stands on: harp, cellos and, where given, drum and shaker."""
    steps, soft_steps, shakes = hits(FRAME_DRUM_OPEN), hits(FRAME_DRUM_MUTED), hits(SHAKER)
    for i, name in enumerate(bars.split()):
        at = start + BEATS_PER_BAR * i
        for beat, note in HARP_BAR[name]:
            e.pluck(note, at + beat, harp * (1 if beat == 0 else .72))
        for note, pan in zip(CELLO_CHORD[name].split(), (0, .2)):
            e.bow(note, at, BEATS_PER_BAR, cello, attack=.7, release=1.1, pan=pan)
        if line:
            e.bow(CELLO_LINE[name], at, BEATS_PER_BAR, line, attack=.8, release=1., pan=-.25)
        if drum:
            e.strike("drum", steps[i % 2], at, drum)
            e.strike("drum", soft_steps[0], at + 2, drum * .6)
            e.strike("drum", soft_steps[1], at + 3.5, drum * .35)
        if shaker:
            e.strike("shaker", shakes[0], at + 1, shaker, -.3)
            e.strike("shaker", shakes[1], at + 3, shaker * .85, -.3)


def arrange(e):
    section(e, INTRO, "F Bb F C", cello=.16)
    # The tune, at home.
    section(e, FIRST, TUNE_BARS)
    e.play_flute(TUNE, FIRST)
    e.play_far(TUNE_REPLY, FIRST + 12, .4)
    # Again, with the drum and a cello line under it.
    section(e, SECOND, TUNE_BARS, line=.17, drum=.5, shaker=.3)
    e.play_flute(TUNE, SECOND)
    e.play_far(TUNE_REPLY, SECOND + 12, .44)
    # The second voice leads, the flute answers.
    section(e, MIDDLE, MIDDLE_BARS, line=.17, drum=.56, shaker=.34)
    e.play_far(MIDDLE_SECOND, MIDDLE, .5)
    e.play_flute(MIDDLE_FLUTE, MIDDLE + 16)
    # All together.
    section(e, TOGETHER, TUNE_BARS, cello=.25, line=.2, drum=.6, shaker=.36)
    e.play_flute(TUNE, TOGETHER, 1.05)
    e.play_far(TUNE_REPLY, TOGETHER + 12, .48)
    e.play_far([("C5", 4, .7), ("A4", 3, .7)], TOGETHER + 24, .34)
    # Evening: the drum stops.
    section(e, EVENING, EVENING_BARS, harp=.34, cello=.2)
    e.play_far(EVENING_SECOND, EVENING, .42)
    # The tune once more, quietly, and it comes to rest.
    section(e, LAST, LAST_BARS, harp=.34, cello=.2, line=.12)
    e.play_flute(TUNE, LAST, .88)
    for note, pan in (("F2", 0), ("C3", .2), ("A3", -.25)):
        e.bow(note, REST, 9, .2, attack=.8, release=4, pan=pan)
    e.pluck("F3 C4 F4 A4", REST, .34, .75)
    e.pluck("F3 C4", REST + 6, .26, 1.)


if __name__ == "__main__":
    ensemble = Ensemble(beat=.80, canvas_seconds=170, room_seconds=3.2, room_send=ROOM_SEND, seed=31)
    arrange(ensemble)
    write_mp3(ensemble.mix_down(END_BEAT), sys.argv[1] if len(sys.argv) > 1 else ASSETS / "settled.mp3", LOUDNESS_LUFS)
