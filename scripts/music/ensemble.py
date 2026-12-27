"""The players shared by every piece: recordings of real instruments, how each is played, and the mix.

The recordings are two public-domain (CC0 1.0) libraries by Versilian Studios, pinned to a commit: a
tenor recorder (standing in for a bone flute), a bass recorder, an ocarina, a folk harp, a cello section, a
didgeridoo, bass drums, toms, a frame drum, a shaker and a rubbed wine glass. They are downloaded into target/music_samples as needed.

The same piece and recordings always make the same file: the small variations of a human player come
from a seeded generator, so the ORDER in which a piece calls these methods is part of the piece.
Needs numpy, ffmpeg and curl.
"""
import re
import subprocess
import tempfile
import urllib.parse
import wave
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
CACHE = ROOT / "target/music_samples"
ASSETS = ROOT / "clients/godot_thin_client/assets/music"

VCSL = "sgossner/VCSL/7f9e4b50cf48d03092cbcb8091c77bc67cd81409"
VSCO = "sgossner/VSCO-2-CE/52ceb8232052f43e60090dbdccc6eff7d0252ac2"
FLUTES = "Aerophones/Edge-blown Aerophones"
RECORDER = FLUTES + "/Baroque Tenor Recorder"
DRUMS = "Membranophones/Struck Membranophones"
# bank: (library, path with {} for the note, the notes to fetch, in the libraries' own spelling)
PITCHED = {
    # The E3 takes are left out of both recorder banks: they overblow, so an overtone is louder than the note.
    "flute": (VCSL, RECORDER + "/SusVib/TenRecorder_SusVib_{}_rr1_Main.wav", "C3 D3 F#3 G3 A3 B3 C4 D4"),
    "flute_long": (VCSL, RECORDER + "/Sustain/TenRecorder_Sus_{}_rr1_Main.wav", "C3 D3 F#3 G#3 A#3 C4 D4"),
    "low": (VCSL, FLUTES + "/Baroque Bass Recorder/SusVib/BassRecorder_SusVib_{}_rr1_Main.wav",
            "F2 G2 A2 B2 C3 D3 E3 F3 G3 A3"),
    "low_long": (VCSL, FLUTES + "/Baroque Bass Recorder/Sustain/BassRecorder_Sus_{}_rr1_Main.wav",
                 "G#2 A#2 C3 D3 E3 F#3 G#3 A#3"),
    "far": (VCSL, FLUTES + "/Ocarina, Typical/Sustains/SusVib/StdOcarina_SusVib_{}.wav", "A3 C4 C#4 D#4 E4 F#4"),
    "harp": (VCSL, "Chordophones/Composite Chordophones/Folk Harp/EWHarp_Normal_{}_v2_RR1.wav",
             "C2 D2 E2 F#2 G#2 A#2 C3 D3 E3 F#3 G#3 A#3 C4 D4 E4"),
    "cello": (VSCO, "Strings/Cello Section/susvib/susvib_{}_v1_1.wav", "C1 E1 G1 D2 F2 A2 C3 E3 G3"),
    "stab": (VSCO, "Strings/Cello Section/spic/spic_{}_v2_RR1.wav", "C1 E1 G1 B1 D2 F2 A2 C3 E3 G3"),
}
GLASS = (VCSL, "Idiophones/Friction Idiophones/Wine Glasses/Sustains/Slow/glass4_D5_Slow_2_Main.wav")
DRONE_PIPE = (VCSL, "Aerophones/Lip Aerophones/Didgeridoo/Didgeridoo1_Sus2_Main.wav")
BASS_DRUM = [(VCSL, f"{DRUMS}/Bass Drum 2/bassdrum_hit_{hit}.wav") for hit in ("mp1", "mp2", "pp1", "pp2")]
FRAME_DRUM_OPEN = [(VCSL, f"{DRUMS}/Frame Drum/HDrumL_Hit_v2_rr{i}_Sum.wav") for i in (1, 2)]
FRAME_DRUM_MUTED = [(VCSL, f"{DRUMS}/Frame Drum/HDrumL_HitMuted_v2_rr{i}_Sum.wav") for i in (1, 2)]
DEEP_DRUM = [(VCSL, f"{DRUMS}/Bass Drum 1/BDrumNew_hit_v5_rr{i}_Sum.wav") for i in (1, 2)]
LOW_TOM = [(VCSL, f"{DRUMS}/Legacy Toms/tenor_lower/tenor_{hit}.wav") for hit in ("f_rr1", "f_rr2")]
LOW_TOM_SOFT = [(VCSL, f"{DRUMS}/Legacy Toms/tenor_lower/tenor_{hit}.wav") for hit in ("mf_rr1", "mf_rr2")]
HIGH_TOM = [(VCSL, f"{DRUMS}/Legacy Toms/tenor_higher/tenorH_{hit}.wav") for hit in ("mf_rr1", "mf_rr2")]
SHAKER = [(VCSL, f"Idiophones/Struck Idiophones/Shaker, Large/LShaker_{shake}_Mid.wav")
          for shake in ("Shake1D_rr2", "Shake1U_rr1")]  # down, up
FILE_OCTAVE_SHIFT = 12  # both libraries name their notes an octave below concert pitch

RATE = 44100
SAMPLE_RATE_IN = 88200  # samples are read at twice the output rate, so re-pitching them stays clean
PEAK = 0.85
MP3_BITRATE = "256k"
FADE_SECONDS = 4

SEMITONES = {name: i for i, name in enumerate("C C# D D# E F F# G G# A A# B".split())}
NOTE_GLASS = 86  # D6
NOTE_DRONE_PIPE = 37  # C#2
FLUTE_LONG_SECONDS = 4.6  # past this, a note needs the longer recordings
BASS_DRUM_RETUNE = -2.3  # semitones, down to D
HEARTBEAT = [(0, .62), (.42, .34)]  # lub, dub: beats after the first, level
# What each part keeps, in Hz, before the mix. A part not listed is left as recorded.
STEM_BAND = {"flute": (150, 5200), "low": (90, 3500), "far": (250, 3000), "pipe": (50, 380),
             "stab": (60, 3800), "cello": (45, 4200), "drum": (35, 1500),
             "shaker": (500, 6000)}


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


def hits(recordings):
    return [by_peak(recording(*r)) for r in recordings]


def at_positions(x, positions):
    frames = np.arange(len(x))
    return np.stack([np.interp(positions, frames, x[:, c], right=0) for c in (0, 1)], 1)


def band(x, low, high):
    spectrum = np.fft.rfft(x, axis=0)
    f = np.fft.rfftfreq(len(x), 1 / RATE)[:, None]
    shaped = spectrum / np.sqrt(1 + (f / high) ** 4) / np.sqrt(1 + (low / np.maximum(f, .1)) ** 4)
    return np.fft.irfft(shaped, len(x), axis=0)


def darken(y, fundamental):
    """Remove the fifth harmonic: on a low D it is an F sharp, which rubs against the tune's F."""
    spectrum = np.fft.rfft(y, axis=0)
    f = np.fft.rfftfreq(len(y), 1 / RATE)[:, None]
    return np.fft.irfft(spectrum / np.sqrt(1 + (f / (3.6 * fundamental)) ** 10), len(y), axis=0)


class Ensemble:
    """One performance. `at` is in beats from the start of the piece; `room_send` names the parts used
    and how much of each goes to the echo."""

    def __init__(self, beat, canvas_seconds, room_seconds, room_send, seed):
        self.beat = beat
        self.length = int(canvas_seconds * RATE)
        self.room_seconds = room_seconds
        self.room_send = room_send
        self.rng = np.random.default_rng(seed)
        self.stems = {name: np.zeros((self.length, 2)) for name in room_send}
        self.banks = {"glass": {NOTE_GLASS: by_sustain(recording(*GLASS))}} if "glass" in room_send else {}
        if "pipe" in room_send:
            self.banks["pipe"] = {NOTE_DRONE_PIPE: by_sustain(recording(*DRONE_PIPE))}
        for name, (library, path, notes) in PITCHED.items():
            if name.removesuffix("_long") in room_send:
                level = by_peak if name in ("harp", "stab") else by_sustain
                self.banks[name] = {midi(n) + FILE_OCTAVE_SHIFT: level(recording(library, path.format(n)))
                                    for n in notes.split()}

    def note(self, bank, pitch, seconds, skip=0., attack=.01, release=.1, scoop=0.):
        """The nearest recording re-pitched to `pitch`; `scoop` starts it that many semitones flat."""
        nearest = min(self.banks[bank], key=lambda p: (abs(p - pitch), p))
        n = int(seconds * RATE)
        t = np.arange(n) / RATE
        speed = 2 ** ((pitch - nearest - scoop * np.exp(-t / .05)) / 12) * SAMPLE_RATE_IN / RATE
        y = at_positions(self.banks[bank][nearest], skip * SAMPLE_RATE_IN + np.cumsum(speed) - speed[0])
        envelope = np.ones(n)
        rise, fall = min(int(attack * RATE), n // 2), min(int(release * RATE), n // 2)
        envelope[:rise] = np.sin(np.linspace(0, np.pi / 2, rise))
        envelope[n - fall:] *= np.cos(np.linspace(0, np.pi / 2, fall))
        return y * envelope[:, None]

    def put(self, stem, y, seconds, level, pan=0.):
        start = int(seconds * RATE)
        stop = min(self.length, start + len(y))
        self.stems[stem][start:stop] += level * y[:stop - start] * np.array([1 - max(pan, 0), 1 + min(pan, 0)])

    def play_flute(self, tune, at, level=1., voice="flute", pan=0.):
        """Play (note, beats, loudness) rows; None is a breath. Returns the beat the tune ends on. Notes in
        one breath are slurred: each skips its recording's tongued attack and crossfades in. The `low` voice is the
        bass recorder, an octave down."""
        fresh = True
        for i, (name, beats, loudness) in enumerate(tune):
            if name:
                last = i + 1 == len(tune) or tune[i + 1][0] is None
                seconds = beats * self.beat + (.35 if last else .07)
                y = self.note(voice + "_long" if seconds > FLUTE_LONG_SECONDS else voice, midi(name), seconds,
                              0 if fresh else .16, .03 if fresh else .07, .7 if last else .08, .5 if fresh else .18)
                if beats >= 2:  # long notes swell and recede
                    t = np.arange(len(y)) / len(y)
                    y *= (1 - .22 * (1 - np.sin(np.pi * np.clip(t * 1.1, 0, 1))))[:, None]
                self.put(voice, y, at * self.beat + self.rng.uniform(-.012, .012) * (not fresh), level * loudness, pan)
            fresh = name is None
            at += beats
        return at

    def play_far(self, tune, at, level=.62):
        """The answering voice: an ocarina across the valley, off to one side."""
        fresh = True
        for i, (name, beats, loudness) in enumerate(tune):
            if name:
                last = i + 1 == len(tune) or tune[i + 1][0] is None
                y = self.note("far", midi(name), beats * self.beat + (.5 if last else .08), 0 if fresh else .2,
                              .06 if fresh else .08, .8 if last else .09, .3 if fresh else .12)
                self.put("far", y, at * self.beat, level * loudness, .35)
            fresh = name is None
            at += beats

    def bow(self, name, at, beats, level, attack=1.2, release=1.6, pan=0.):
        """A held cello note, crossfading from one recording to the next for as long as it lasts."""
        end, t, first = at * self.beat + beats * self.beat, at * self.beat, True
        pitch = midi(name)
        while t < end:
            seconds = min(6.6, end - t + release)
            final = t + seconds >= end
            y = self.note("cello", pitch, seconds, .25, attack if first else 1.5, release if final else 1.5)
            self.put("cello", darken(y, 440 * 2 ** ((pitch - 69) / 12)), t, level, pan)
            if final:
                return
            t += seconds - 1.5
            first = False

    def pluck(self, names, at, level, step=.5, spread=.35):
        for i, name in enumerate(names.split()):
            late = max(0, self.rng.normal(.008, .012))
            self.put("harp", self.note("harp", midi(name), 4.5, 0, .001, 1.2), (at + i * step) * self.beat + late,
                     level * self.rng.uniform(.88, 1.05) * (1 - .06 * i), (-1) ** i * spread * .6)

    def stab(self, name, at, level, pan=0.):
        """One short, hard stroke of the cellos."""
        y = self.note("stab", midi(name), .9, 0, .001, .3)
        self.put("stab", y, at * self.beat + max(0, self.rng.normal(.008, .008)),
                 level * self.rng.uniform(.88, 1.08), pan)

    def blow_pipe(self, name, at, seconds, level, attack=1.5, release=2.5):
        """A held drone on the didgeridoo; one breath lasts about 11 seconds."""
        self.put("pipe", self.note("pipe", midi(name), seconds, .1, attack, release), at * self.beat, level)

    def beat_heart(self, at, pair, loudness=1.):
        for (after, level), hit in zip(HEARTBEAT, pair):
            n = int(2.6 * RATE)
            y = at_positions(hit, np.arange(n) * 2 ** (BASS_DRUM_RETUNE / 12) * SAMPLE_RATE_IN / RATE)
            y[-RATE // 2:] *= np.linspace(1, 0, RATE // 2)[:, None]
            self.put("drum", y, (at + after) * self.beat, level * loudness)

    def strike(self, stem, hit, at, level, pan=0.):
        n = int(min(2., len(hit) / SAMPLE_RATE_IN) * RATE)
        y = at_positions(hit, np.arange(n) * SAMPLE_RATE_IN / RATE)
        tail = len(y[-n // 4:])
        y[-tail:] *= np.linspace(1, 0, tail)[:, None]
        self.put(stem, y, at * self.beat + max(0, self.rng.normal(.01, .012)), level * self.rng.uniform(.85, 1.1), pan)

    def ring_glass(self, at, seconds, level):
        """Very high. Keep it under a flute note: alone, it is piercing."""
        self.put("glass", self.note("glass", NOTE_GLASS, seconds, .1, 1.5, 3), at * self.beat, level, .25)

    def _room(self):
        """A dark open-air echo: long and low, with a shorter bright part on top."""
        n = int(self.room_seconds * RATE)
        t = np.arange(n) / RATE
        noise = self.rng.standard_normal((n, 2))
        echo = band(noise, 180, 1800) * np.exp(-t * 6.9 / 3)[:, None]
        echo = echo + .6 * band(noise, 1800, 5500) * np.exp(-t * 6.9 / 1.3)[:, None]
        echo = echo * np.clip((t - .022) / .03, 0, 1)[:, None]
        return echo / np.sqrt((echo ** 2).sum(0))

    def mix_down(self, end):
        """Every part and its echo, faded out by beat `end`."""
        echo = self._room()
        parts = {name: band(y, *STEM_BAND[name]) if name in STEM_BAND else y for name, y in self.stems.items()}
        size = self.length + len(echo)
        echo_spectrum = np.fft.rfft(echo, size, axis=0)
        mix = sum(y + np.fft.irfft(np.fft.rfft(y, size, axis=0) * echo_spectrum, size, axis=0)[:self.length]
                  * self.room_send[name] for name, y in parts.items())
        mix = mix[:int(end * self.beat * RATE)]
        mix[-FADE_SECONDS * RATE:] *= np.cos(np.linspace(0, np.pi / 2, FADE_SECONDS * RATE))[:, None]
        return mix / np.abs(mix).max() * PEAK


def write_mp3(mix, out, loudness_lufs):
    with tempfile.TemporaryDirectory() as scratch:
        wav = Path(scratch) / "mix.wav"
        with wave.open(str(wav), "wb") as w:
            w.setnchannels(2)
            w.setsampwidth(2)
            w.setframerate(RATE)
            w.writeframes((mix * 32767).astype("<i2").tobytes())
        report = subprocess.run(["ffmpeg", "-hide_banner", "-nostats", "-i", wav, "-af", "ebur128", "-f", "null", "-"],
                                capture_output=True, text=True, check=True).stderr
        measured = float(re.findall(r"I:\s+(-?[\d.]+) LUFS", report)[-1])
        gain = round(loudness_lufs - measured, 1)
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", wav, "-af",
                        f"volume={gain}dB,alimiter=limit=0.89:level=0", "-b:a", MP3_BITRATE, out], check=True)
    print(f"wrote {out}")
