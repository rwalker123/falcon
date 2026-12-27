#!/usr/bin/env python3
"""Compose and render the title theme (clients/godot_thin_client/assets/music/title_theme.mp3).

The tune is CALL + ANSWER below: five rising notes to a held high D (the ember becoming a star), then
a walk home. It is played by recordings of real instruments from two public-domain (CC0 1.0) libraries
by Versilian Studios, pinned to a commit: a tenor recorder standing in for a bone flute, a folk harp, a
cello section, a bass drum and a rubbed wine glass.

The first run downloads about 70 MB of recordings into target/music_samples. The same script and
recordings always make the same file. Listen to the result before committing it.

Run from anywhere:  python3 scripts/music/title_theme.py [OUT.mp3]   (needs numpy, ffmpeg and curl)
"""
import re
import subprocess
import sys
import tempfile
import urllib.parse
import wave
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
CACHE = ROOT / "target/music_samples"
OUT = ROOT / "clients/godot_thin_client/assets/music/title_theme.mp3"

VCSL = "sgossner/VCSL/7f9e4b50cf48d03092cbcb8091c77bc67cd81409"
VSCO = "sgossner/VSCO-2-CE/52ceb8232052f43e60090dbdccc6eff7d0252ac2"
RECORDER = "Aerophones/Edge-blown Aerophones/Baroque Tenor Recorder"
# bank: (library, path with {} for the note, the notes to fetch, in the libraries' own spelling)
PITCHED = {
    # The E3 takes are left out of both recorder banks: they overblow, so an overtone is louder than the note.
    "flute": (VCSL, RECORDER + "/SusVib/TenRecorder_SusVib_{}_rr1_Main.wav", "C3 D3 F#3 G3 A3 B3 C4 D4"),
    "flute_long": (VCSL, RECORDER + "/Sustain/TenRecorder_Sus_{}_rr1_Main.wav", "C3 D3 F#3 G#3 A#3 C4 D4"),
    "harp": (VCSL, "Chordophones/Composite Chordophones/Folk Harp/EWHarp_Normal_{}_v2_RR1.wav",
             "C2 D2 E2 F#2 G#2 A#2 C3 D3 E3 F#3 G#3 A#3 C4 D4 E4"),
    "cello": (VSCO, "Strings/Cello Section/susvib/susvib_{}_v1_1.wav", "C1 E1 G1 D2 F2 A2 C3 E3 G3"),
}
GLASS = (VCSL, "Idiophones/Friction Idiophones/Wine Glasses/Sustains/Slow/glass4_D5_Slow_2_Main.wav")
DRUMS = [(VCSL, f"Membranophones/Struck Membranophones/Bass Drum 2/bassdrum_hit_{hit}.wav")
         for hit in ("mp1", "mp2", "pp1", "pp2")]
FILE_OCTAVE_SHIFT = 12  # both libraries name their notes an octave below concert pitch

RATE = 44100
SAMPLE_RATE_IN = 88200  # samples are read at twice the output rate, so re-pitching them stays clean
BEAT = 0.96  # seconds
CANVAS_SECONDS = 92
SEED = 11  # the small timing and loudness variations of a human player
LOUDNESS_LUFS = -18
PEAK = 0.85
MP3_BITRATE = "256k"

SEMITONES = {name: i for i, name in enumerate("C C# D D# E F F# G G# A A# B".split())}
NOTE_GLASS = 86  # D6
FLUTE_LONG_SECONDS = 4.6  # past this, a note needs the longer recordings
DRUM_RETUNE = -2.3  # semitones, down to D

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
HEARTBEAT = [(0, .62), (.42, .34)]  # lub, dub: beats after the first, level
DRONE_END = [("D2", .34), ("A2", .24), ("D3", .26), ("A3", .14)]

ROOM_SECONDS = 3.2
ROOM_SEND = {"flute": .42, "harp": .35, "cello": .3, "drum": .3, "glass": .8}
TAIL_BEATS = 17
FADE_SECONDS = 4

rng = np.random.default_rng(SEED)
stems = {name: np.zeros((int(CANVAS_SECONDS * RATE), 2)) for name in ROOM_SEND}


def midi(note):
    return SEMITONES[note[:-1]] + 12 * (int(note[-1]) + 1)


def recording(library, path):
    """One recording as stereo samples, trimmed to its onset; downloaded the first time."""
    file = CACHE / re.sub(r"[^A-Za-z0-9_.]", "s", Path(path).name)
    if not file.exists():
        CACHE.mkdir(parents=True, exist_ok=True)
        part = file.with_suffix(".part")
        url = f"https://raw.githubusercontent.com/{library}/{urllib.parse.quote(path)}"
        subprocess.run(["curl", "-sSf", "--retry", "3", "-o", part, url], check=True)
        part.rename(file)
    raw = subprocess.run(["ffmpeg", "-loglevel", "error", "-i", file, "-ac", "2", "-ar", str(SAMPLE_RATE_IN),
                          "-f", "f32le", "-"], capture_output=True, check=True).stdout
    x = np.frombuffer(raw, dtype=np.float32).reshape(-1, 2).astype(float)
    level = np.abs(x).max(1)
    return x[max(0, np.argmax(level > level.max() * .04) - 200):]


def by_peak(x):
    return x / np.abs(x).max()


def by_sustain(x):
    return x / (np.sqrt((x[SAMPLE_RATE_IN // 2:SAMPLE_RATE_IN * 2] ** 2).mean()) * 4)


def load_banks():
    loaded = {}
    for name, (library, path, notes) in PITCHED.items():
        level = by_peak if name == "harp" else by_sustain
        loaded[name] = {midi(n) + FILE_OCTAVE_SHIFT: level(recording(library, path.format(n))) for n in notes.split()}
    loaded["glass"] = {NOTE_GLASS: by_sustain(recording(*GLASS))}
    return loaded


def at_positions(x, positions):
    frames = np.arange(len(x))
    return np.stack([np.interp(positions, frames, x[:, c], right=0) for c in (0, 1)], 1)


def note(bank, pitch, seconds, skip=0., attack=.01, release=.1, scoop=0.):
    """The nearest recording re-pitched to `pitch`; `scoop` starts it that many semitones flat."""
    nearest = min(banks[bank], key=lambda p: (abs(p - pitch), p))
    n = int(seconds * RATE)
    t = np.arange(n) / RATE
    speed = 2 ** ((pitch - nearest - scoop * np.exp(-t / .05)) / 12) * SAMPLE_RATE_IN / RATE
    y = at_positions(banks[bank][nearest], skip * SAMPLE_RATE_IN + np.cumsum(speed) - speed[0])
    envelope = np.ones(n)
    rise, fall = min(int(attack * RATE), n // 2), min(int(release * RATE), n // 2)
    envelope[:rise] = np.sin(np.linspace(0, np.pi / 2, rise))
    envelope[n - fall:] *= np.cos(np.linspace(0, np.pi / 2, fall))
    return y * envelope[:, None]


def put(stem, y, seconds, level, pan=0.):
    start = int(seconds * RATE)
    stop = min(len(stems[stem]), start + len(y))
    stems[stem][start:stop] += level * y[:stop - start] * np.array([1 - max(pan, 0), 1 + min(pan, 0)])


def play_flute(tune, at, level=1.):
    """Notes in one breath are slurred: each skips its recording's tongued attack and crossfades in."""
    fresh = True
    for i, (name, beats, loudness) in enumerate(tune):
        if name:
            last = i + 1 == len(tune) or tune[i + 1][0] is None
            seconds = beats * BEAT + (.35 if last else .07)
            y = note("flute_long" if seconds > FLUTE_LONG_SECONDS else "flute", midi(name), seconds,
                     0 if fresh else .16, .03 if fresh else .07, .7 if last else .08, .5 if fresh else .18)
            if beats >= 2:  # long notes swell and recede
                t = np.arange(len(y)) / len(y)
                y *= (1 - .22 * (1 - np.sin(np.pi * np.clip(t * 1.1, 0, 1))))[:, None]
            put("flute", y, at * BEAT + rng.uniform(-.012, .012) * (not fresh), level * loudness)
        fresh = name is None
        at += beats
    return at


def bow(name, at, beats, level, attack=1.2, release=1.6, pan=0.):
    """A held cello note, crossfading from one recording to the next for as long as it lasts."""
    end, t, first = at * BEAT + beats * BEAT, at * BEAT, True
    pitch = midi(name)
    while t < end:
        seconds = min(6.6, end - t + release)
        final = t + seconds >= end
        y = note("cello", pitch, seconds, .25, attack if first else 1.5, release if final else 1.5)
        put("cello", darken(y, 440 * 2 ** ((pitch - 69) / 12)), t, level, pan)
        if final:
            return
        t += seconds - 1.5
        first = False


def darken(y, fundamental):
    """Remove the fifth harmonic: on the low D it is an F sharp, which rubs against the tune's F."""
    spectrum = np.fft.rfft(y, axis=0)
    f = np.fft.rfftfreq(len(y), 1 / RATE)[:, None]
    return np.fft.irfft(spectrum / np.sqrt(1 + (f / (3.6 * fundamental)) ** 10), len(y), axis=0)


def pluck(names, at, level, step=.5, spread=.35):
    for i, name in enumerate(names.split()):
        late = max(0, rng.normal(.008, .012))
        put("harp", note("harp", midi(name), 4.5, 0, .001, 1.2), (at + i * step) * BEAT + late,
            level * rng.uniform(.88, 1.05) * (1 - .06 * i), (-1) ** i * spread * .6)


def beat_heart(at, hits):
    for (after, level), hit in zip(HEARTBEAT, hits):
        n = int(2.6 * RATE)
        y = at_positions(hit, np.arange(n) * 2 ** (DRUM_RETUNE / 12) * SAMPLE_RATE_IN / RATE)
        y[-RATE // 2:] *= np.linspace(1, 0, RATE // 2)[:, None]
        put("drum", y, (at + after) * BEAT, level)


def ring_glass(at, seconds, level):
    put("glass", note("glass", NOTE_GLASS, seconds, .1, 1.5, 3), at * BEAT, level, .25)


def band(x, low, high):
    spectrum = np.fft.rfft(x, axis=0)
    f = np.fft.rfftfreq(len(x), 1 / RATE)[:, None]
    shaped = spectrum / np.sqrt(1 + (f / high) ** 4) / np.sqrt(1 + (low / np.maximum(f, .1)) ** 4)
    return np.fft.irfft(shaped, len(x), axis=0)


def room():
    """A dark open-air echo: long and low, with a shorter bright part on top."""
    n = int(ROOM_SECONDS * RATE)
    t = np.arange(n) / RATE
    noise = rng.standard_normal((n, 2))
    echo = band(noise, 180, 1800) * np.exp(-t * 6.9 / 3)[:, None]
    echo = echo + .6 * band(noise, 1800, 5500) * np.exp(-t * 6.9 / 1.3)[:, None]
    echo = echo * np.clip((t - .022) / .03, 0, 1)[:, None]
    return echo / np.sqrt((echo ** 2).sum(0))


def arrange():
    """Write every part into `stems`; returns the beat the ending starts on."""
    verse_1 = play_flute(CALL, 1.5) + .5  # the flute alone
    for name, level, pan in DRONE:
        bow(name, verse_1 - 5, 30, level * .72, attack=4, pan=pan)
    verse_2 = play_flute(CALL + ANSWER, verse_1) + .5  # the tune over a drone and a sparse harp
    for at, names in HARP_1:
        pluck(names, verse_1 + at, .5)
    ending = play_flute(CALL + ANSWER, verse_2, 1.05) + .5  # again, with chords, a heartbeat and the star
    for at, beats, chord in CHORDS_2:
        for name, (level, pan) in zip(chord.split(), CHORD_LEVELS):
            bow(name, verse_2 + at, beats, level * .95, attack=.5, release=1., pan=pan)
    for at, names in HARP_2:
        pluck(names, verse_2 + at, .52)
    hits = [by_peak(recording(*drum)) for drum in DRUMS]
    for i, at in enumerate(HEARTBEATS_2):
        beat_heart(verse_2 + at, (hits[2 * i % 4], hits[(2 * i + 1) % 4]))
    ring_glass(verse_2 + 4.6, 5.5, .16)
    play_flute(ENDING, ending)  # climbs, and stays
    for name, level in DRONE_END:
        bow(name, ending - .5, 13, level * .95, attack=1.5, release=4)
    pluck("D3 A3 D4", ending + 5.2, .42, .55)
    pluck("A4 D5", ending + 8.7, .3, .8)
    pluck("D3 A3", ending + 12.6, .36, .6)  # lands low once the flute has gone
    return ending


def mix_down(ending):
    echo = room()
    for name, low, high in (("flute", 150, 5200), ("cello", 45, 4200), ("drum", 35, 1500)):
        stems[name] = band(stems[name], low, high)
    length = int(CANVAS_SECONDS * RATE)
    size = length + len(echo)
    echo_spectrum = np.fft.rfft(echo, size, axis=0)
    mix = sum(y + np.fft.irfft(np.fft.rfft(y, size, axis=0) * echo_spectrum, size, axis=0)[:length] * ROOM_SEND[name]
              for name, y in stems.items())
    mix = mix[:int((ending + TAIL_BEATS) * BEAT * RATE)]
    mix[-FADE_SECONDS * RATE:] *= np.cos(np.linspace(0, np.pi / 2, FADE_SECONDS * RATE))[:, None]
    return mix / np.abs(mix).max() * PEAK


def write_mp3(mix, out):
    with tempfile.TemporaryDirectory() as scratch:
        wav = Path(scratch) / "mix.wav"
        with wave.open(str(wav), "wb") as w:
            w.setnchannels(2)
            w.setsampwidth(2)
            w.setframerate(RATE)
            w.writeframes((mix * 32767).astype("<i2").tobytes())
        report = subprocess.run(["ffmpeg", "-hide_banner", "-nostats", "-i", wav, "-af", "ebur128", "-f", "null", "-"],
                                capture_output=True, text=True, check=True).stderr
        loudness = float(re.findall(r"I:\s+(-?[\d.]+) LUFS", report)[-1])
        gain = round(LOUDNESS_LUFS - loudness, 1)
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", wav, "-af",
                        f"volume={gain}dB,alimiter=limit=0.89:level=0", "-b:a", MP3_BITRATE, out], check=True)


if __name__ == "__main__":
    target = Path(sys.argv[1]) if len(sys.argv) > 1 else OUT
    banks = load_banks()
    write_mp3(mix_down(arrange()), target)
    print(f"wrote {target}")
