"""The environment sounds: the land, the animals and the people, cut from recordings of the real thing.

    python3 scripts/sound/environment.py [name ...]     # every sound, or only those named

Two kinds come out. A BED loops without a seam and says where you are, or what people are doing there. A CALL is a few separate takes of one
animal, so the game never has to play the same one twice running. Every recording may be sold
inside a game; `manual/14_credits.md` thanks those who ask for it. They are downloaded into target/sound_samples
the first time, except the ones in `recordings/`. Needs numpy, ffmpeg and curl.
"""
import subprocess
import sys
import tempfile
import wave
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
CACHE = ROOT / "target/sound_samples"
ASSETS = ROOT / "clients/godot_thin_client/assets/sound"
KEPT = ROOT / "scripts/sound/recordings"  # those a person had to download, so they are checked in
RATE = 44100

BIGSOUNDBANK = "https://bigsoundbank.com/UPLOAD/bwf-en/{}.wav"  # Joseph Sardin, CC0
PARKS = "https://www.nps.gov/nps-audiovideo/legacy/mp3/{}.mp3"  # US National Park Service, public domain
COMMONS = "https://upload.wikimedia.org/wikipedia/commons/{}"
SOURCES = {
    "sea": BIGSOUNDBANK.format("0698"),
    "tall_grass": BIGSOUNDBANK.format("0908"),
    "forest": BIGSOUNDBANK.format("0100"),
    "pond": BIGSOUNDBANK.format("0691"),
    "strong_wind": BIGSOUNDBANK.format("0146"),
    "stream": BIGSOUNDBANK.format("3222"),
    "fire": BIGSOUNDBANK.format("0989"),
    "talk": BIGSOUNDBANK.format("2969"),
    "gathering": BIGSOUNDBANK.format("3515"),
    "hundred": BIGSOUNDBANK.format("2970"),
    "market": BIGSOUNDBANK.format("3381"),
    "street": BIGSOUNDBANK.format("2676"),
    "children": BIGSOUNDBANK.format("2746"),
    "hooves": BIGSOUNDBANK.format("0979"),
    "cloth": BIGSOUNDBANK.format("1104"),
    "wicker": BIGSOUNDBANK.format("0865"),
    "goats": BIGSOUNDBANK.format("1377"),
    "horse": BIGSOUNDBANK.format("0859"),
    "cow_a": BIGSOUNDBANK.format("2385"),
    "cow_b": BIGSOUNDBANK.format("2383"),
    "sheep_a": BIGSOUNDBANK.format("2343"),
    "sheep_b": BIGSOUNDBANK.format("2345"),
    "sheep_c": BIGSOUNDBANK.format("2348"),
    "wolf": PARKS.format("nri/avElement/nri-WolfDENA"),
    "elk": PARKS.format("imr/avElement/yell-ElkBugle2"),
    "axe": KEPT / "axe.flac",  # trp, Freesound 573812, CC0: 49 of its 60 seconds
    "boar": KEPT / "boar.flac",  # felix.blume, Freesound 612995, CC0: four bursts of its 246 seconds
    "bone": KEPT / "bone.flac",  # qubodup, Freesound 743230, CC0: all half a second
    "carving": KEPT / "carving.flac",  # Benboncan, Freesound 59961, CC Attribution 4.0: 47 of its 153 seconds
    # craigsmith, Freesound pack 24827, CC0: studio effects of the 1930s and 40s, without the spoken label each opens with
    "ox_cart": KEPT / "ox_cart.flac",  # 437078
    "carriage": KEPT / "carriage.flac",  # 437076
    "wagon": KEPT / "wagon.flac",  # 437091
    "seal": KEPT / "seal.flac",  # polymorpheva, Freesound 91560, CC0: its first 19 seconds, before a siren
    "grouse": KEPT / "grouse.flac",  # inchadney, Freesound 157162, CC Attribution 4.0: four calls of its 264 seconds
    "skin": KEPT / "skin.flac",  # hubertmichel, Freesound 40540, CC Attribution 3.0: a hand on a drum skin, all 2 seconds
    "stone": KEPT / "stone.flac",  # qubodup, Freesound 184383, CC0: all 10 seconds
    "stag": KEPT / "stag.flac",  # naturenotesuk, Freesound 757773, CC Attribution 4.0: four bouts of its 148 seconds
    "elephant": COMMONS.format("4/40/Elephant_voice_-_trumpeting.ogg"),  # Info-farmer, CC0
    "hens_a": BIGSOUNDBANK.format("0978"),
    "hens_b": BIGSOUNDBANK.format("0975"),
    "hens_c": BIGSOUNDBANK.format("0977"),
    "rooster": BIGSOUNDBANK.format("0104"),
}

STONE_BLOWS = (.4, 1.25, 2.1, 2.9, 3.7, 4.5, 5.35, 6.15, 6.9, 7.65, 8.45, 9.15, 9.95, 10.65)  # the last is the end
GOAT_BLEATS = ((1.5, 2.2), (6.1, 6.95), (10.7, 11.7))

BED_LUFS = -24.0
CALL_LUFS = -20.0
PEAK = 0.8
SEAM_SECONDS = 4.0
MP3_BITRATE = "160k"


def recording(name):
    """One recording as stereo samples; downloaded the first time."""
    url = SOURCES[name]
    kept = isinstance(url, Path)
    file = url if kept else CACHE / (name + Path(url).suffix)
    if not kept and not file.exists():
        CACHE.mkdir(parents=True, exist_ok=True)
        part = file.with_suffix(".part")
        subprocess.run(["curl", "-sSf", "--retry", "3", "-A", "sound-build/1.0", "-o", part, url], check=True)
        part.rename(file)
    raw = subprocess.run(["ffmpeg", "-loglevel", "error", "-i", file, "-ac", "2", "-ar", str(RATE), "-f", "f32le", "-"],
                         capture_output=True, check=True).stdout
    return np.frombuffer(raw, dtype=np.float32).reshape(-1, 2).astype(float)


def cut(name, start, end):
    return recording(name)[int(start * RATE):int(end * RATE)]


def band(x, low, high):
    """Keep `low`..`high` Hz, with gentle edges."""
    f = np.fft.rfftfreq(len(x), 1 / RATE) + 1e-9
    gain = 1 / np.sqrt(1 + (low / f) ** 4) / np.sqrt(1 + (f / high) ** 4)
    return np.fft.irfft(np.fft.rfft(x, axis=0) * gain[:, None], len(x), axis=0)


def slower(x, factor):
    """Played slower: lower and longer, the voice of a bigger animal."""
    at = np.arange(0, len(x) - 1, factor)
    return np.stack([np.interp(at, np.arange(len(x)), x[:, c]) for c in (0, 1)], axis=1)


def fade(x, seconds_in=.03, seconds_out=.15):
    x = x.copy()
    a, b = int(seconds_in * RATE), int(seconds_out * RATE)
    x[:a] *= np.linspace(0, 1, a)[:, None]
    x[-b:] *= np.linspace(1, 0, b)[:, None]
    return x


def in_the_open(x, wet=.16, seconds=1.6):
    """A faint, dull tail, as over open ground. It also hides where a recording was cut."""
    n = int(seconds * RATE)
    tail = np.random.default_rng(7).normal(size=(n, 2)) * np.exp(-6 * np.arange(n) / n)[:, None]
    tail = band(tail, 200, 1800)
    size = len(x) + n
    echo = np.fft.irfft(np.fft.rfft(x, size, axis=0) * np.fft.rfft(tail, size, axis=0), size, axis=0)
    dry = np.vstack([x, np.zeros((n, 2))])
    return dry + echo * wet * np.sqrt(np.mean(x ** 2) / np.mean(echo ** 2))


def loop(x, seam=SEAM_SECONDS):
    """The end crossfades into the start, so the last sample leads into the first."""
    n = int(seam * RATE)
    t = np.linspace(0, np.pi / 2, n)[:, None]
    return np.vstack([x[-n:] * np.cos(t) + x[:n] * np.sin(t), x[n:-n]])


def even(x, target_seconds=3.0, amount=.6):
    """Draw loud and quiet stretches together, so a gust or a near voice does not jump out."""
    n = int(target_seconds * RATE)
    power = np.convolve(np.mean(x ** 2, axis=1), np.hanning(n) / np.hanning(n).sum(), "same") + 1e-12
    return x * ((np.mean(power) / power) ** (amount / 2))[:, None]


def strokes(name, count, seconds, low, high, speed=1.0, lead=.03):
    """The `count` clearest strokes of a tool in a recording, each cut to `seconds`."""
    x = band(recording(name), low, high)
    n = RATE // 100
    power = np.mean(x[:len(x) // n * n].reshape(-1, n * 2) ** 2, axis=1)
    found = []
    while len(found) < count and power.max() > 0:
        at = int(power.argmax())
        found.append(at)
        power[max(0, at - int(seconds * 100)):at + int(seconds * 100)] = 0
    cuts = [x[max(0, int(at * n - lead * RATE)):int(at * n + seconds * RATE)] for at in found]
    return [slower(fade(c / np.abs(c).max(), .01, seconds * .4), speed) for c in cuts]


def at_work(tools, every, seed, seconds=48, spell=(5, 11), rest=(1.5, 3.5), uneven=.14):
    """Someone using a tool: strokes a little early or late, harder or softer, with a pause now and then."""
    rng = np.random.default_rng(seed)
    out = np.zeros((int(seconds * RATE), 2))
    side = rng.uniform(-.35, .35)
    now, left = rng.uniform(0, every), rng.integers(*spell)
    while now < seconds:
        x = slower(tools[rng.integers(len(tools))], rng.uniform(.95, 1.05)) * rng.uniform(.6, 1)
        x = x * np.array([1 - side, 1 + side])
        at = (int(now * RATE) + np.arange(len(x))) % len(out)
        out[at] += x
        now += every * rng.normal(1, uneven)
        left -= 1
        if left <= 0:
            now, left = now + rng.uniform(*rest), rng.integers(*spell)
    return out


def write_wav(x, path):
    with wave.open(str(path), "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes((np.clip(x, -1, 1) * 32767).astype("<i2").tobytes())


def loudness(x):
    # ffmpeg needs a few seconds to measure, so a short call is repeated.
    x = np.vstack([x] * int(np.ceil(4 * RATE / len(x))))
    x = x * .5 / np.abs(x).max()
    with tempfile.TemporaryDirectory() as d:
        write_wav(x, Path(d) / "a.wav")
        log = subprocess.run(["ffmpeg", "-nostats", "-i", Path(d) / "a.wav", "-af", "ebur128", "-f", "null", "-"],
                             capture_output=True, text=True, check=True).stderr
    return float(log.rsplit("I:", 1)[1].split()[0])


def level(x, lufs):
    x = x * .5 / np.abs(x).max()
    x = x * 10 ** ((lufs - loudness(x)) / 20)
    over = np.abs(x) > PEAK / 2  # round off the few peaks a fire or a hoof throws up
    x[over] = np.sign(x[over]) * (PEAK / 2 + PEAK / 2 * np.tanh((np.abs(x[over]) - PEAK / 2) / (PEAK / 2)))
    return x


# ---- beds ----

def sea():
    return band(cut("sea", 10, 74), 45, 7000)


def grass():
    return even(band(cut("tall_grass", 10, 80), 120, 6000))


def forest():
    return even(band(cut("forest", 1, 53), 350, 9000), 2.0, .9)


def marsh():
    return even(band(cut("pond", 60, 124), 200, 7000))


def bare():
    """Desert, ice and high rock: wind with nothing to rustle."""
    return even(band(cut("strong_wind", 8, 76), 90, 900), amount=.4)


def river():
    return band(cut("stream", 20, 64), 80, 7000)


SETTLED_SECONDS = 60


def voices(layers, high):
    """Talk too soft and too layered to follow a word of. Each layer: recording, where it starts, how loud."""
    talk = sum(even(band(cut(name, at, at + SETTLED_SECONDS), 140, high), 2.0) / recording(name).std() * gain
               for name, at, gain in layers)
    return talk / talk.std()


def around(name, start, end, low, high):
    """One thing going on among them, over and over; as loud as the voices until it is turned down."""
    x = band(cut(name, start, end), low, high)
    x = np.tanh(x / (6 * x.std())) * 6
    n = SETTLED_SECONDS * RATE
    once = loop(x, 2.0)
    return np.vstack([once] * int(np.ceil(n / len(once))))[:n]


# Each size has a sound of its own in front. A bigger crowd alone is too subtle to tell them apart.

def nearby(work, high):
    """Someone at work a little way off: dull, with the air between."""
    n = SETTLED_SECONDS * RATE
    x = band(np.vstack([work] * int(np.ceil(n / len(work))))[:n], 150, high)
    x = in_the_open(x, .5)[:n]
    return x / x.std()


def hammering(high):
    return nearby(around("carving", 0, 47, 150, high), high)


def fireside():
    """A small band: a fire, and someone chipping flint and working a hide beside it. No talk: a crowd is a crowd
    however quiet, and the ear follows a few clear voices."""
    return 1.5 * around("fire", 2, 64, 250, 9000) + .3 * nearby(knapping(), 3500) + .28 * nearby(tanning(), 2500)


def village():
    """A hundred and more: children playing and someone at work, among people talking."""
    return (.7 * voices([("gathering", 2, 1.), ("gathering", 45, .8), ("talk", 40, .8)], 1500)
            + .24 * around("children", 3, 68, 350, 1600) + .28 * hammering(1800)
            + .4 * around("fire", 2, 64, 250, 7000))


def town():
    """Hundreds: a market, with an ox cart creaking through it."""
    return (.9 * voices([("hundred", 10, 1.), ("market", 60, 1.), ("gathering", 30, .7), ("hundred", 120, .8)], 1800)
            + 1.0 * around("ox_cart", .2, 43, 90, 4000) + .18 * hammering(1500)
            + .12 * around("children", 3, 68, 350, 1600))


def city():
    """A thousand and more: a packed street, with hooves and iron wheels on stone."""
    return (voices([("street", 18, 1.), ("market", 150, .8), ("hundred", 60, .8), ("market", 230, .7)], 2200)
            + .75 * around("carriage", .2, 33.5, 120, 5000) + .9 * around("wagon", 0, 33, 120, 5000)
            + .7 * around("hooves", 14, 52, 200, 5000))


# ---- work: also beds, each already a loop ----

def cutting_wood():
    """An axe in a wood, just as it was recorded: chops cut out and re-timed sound like tennis."""
    return loop(band(cut("axe", 0, 49), 45, 9000), 1.0)


def blows(low, high, speed, lead=.12):
    """Each blow on the rock with all that crumbles after it, up to the next blow."""
    x = band(recording("stone"), low, high)
    return [slower(fade(x[int((a - lead) * RATE):int((b - lead) * RATE)], .04, .12), speed)
            for a, b in zip(STONE_BLOWS, STONE_BLOWS[1:])]


def breaking_stone():
    """A pick on rock. The recording is 10 seconds long, so its blows come in a new order, a little deeper."""
    return at_work(blows(60, 8000, .88), 1.15, 4, spell=(5, 10), rest=(1.2, 2.6), uneven=.1)


def knapping():
    """Flint chipped: the lighter blows, quicker and with no weight in them."""
    return at_work([fade(b[:int(.45 * RATE)]) for b in blows(500, 9000, 1.3)[:7]], .75, 7,
                   spell=(3, 8), rest=(1.0, 2.6), uneven=.25)


def tanning():
    """A hide rubbed and scraped: a hand on a drum skin, above the note the drum hums."""
    x = band(band(recording("skin"), 480, 6000), 480, 6000)
    rubs = [slower(fade(x[int(a * RATE):int(b * RATE)], .06, .16), f)
            for a, b in ((.03, .5), (.53, 1.0), (1.03, 1.52), (1.54, 2.05)) for f in (.68, .78, .9)]
    return (at_work(rubs, .78, 9, spell=(5, 12), rest=(1.2, 2.8), uneven=.12)
            + .45 * at_work(rubs, 1.05, 10, spell=(3, 7), rest=(2.0, 4.0)))


def bone_working():
    """Bone carved: one half-second stroke, whole and in its separate scratches, at many speeds."""
    x = band(recording("bone"), 180, 7000)
    whole = [slower(fade(x, .005, .06), f) for f in (.72, .8, .88, .96)]
    scratches = [slower(fade(x[int(a * RATE):int(b * RATE)], .005, .03), f)
                 for a, b in ((.005, .15), (.15, .235), (.238, .37), (.37, .55)) for f in (.7, .8, .92)]
    return (at_work(whole, 1.25, 11, spell=(4, 9), rest=(1.2, 2.6), uneven=.18)
            + .8 * at_work(scratches, .62, 15, spell=(2, 6), rest=(1.0, 3.0), uneven=.3))


def woodworking():
    """A mallet on a chisel, just as it was recorded."""
    return loop(band(recording("carving"), 70, 9000), .5)


def weaving():
    """Withies creaking as they are bent, and pulled through."""
    creak = even(band(cut("wicker", .5, 40.5), 300, 6500), 2.0)
    pull = at_work(strokes("cloth", 8, .5, 500, 5000, .9, .12), 2.4, 14, seconds=40)
    return loop(creak / np.abs(creak).max() + .35 * pull)


# ---- calls: each returns its takes ----

def wolf():
    return [fade(band(cut("wolf", .2, 8.2), 150, 4000), .05, 1.0)]


def mammoth():
    x = cut("elephant", .18, 1.42)
    return [slower(fade(band(x, 90, 5000), .05, .35), f) for f in (.62, .7)]


def elk():
    return [fade(band(cut("elk", a, b), 200, 7000), .05, .2) for a, b in ((1.8, 5.0), (12.7, 16.3))]


def deer():
    return [fade(band(cut("stag", a, b), 90, 6000), .08, .3) for a, b in ((.2, 2.55), (3.2, 8.0), (8.3, 12.25), (12.4, 16.9))]


def boar():
    return [fade(band(cut("boar", a, b), 120, 6000), .05, .25)
            for a, b in ((.2, 5.6), (5.95, 8.3), (8.6, 12.0), (12.25, 15.8))]


def seal():
    # Above 220 Hz: under the barking is the rumble of the wharf.
    return [fade(band(cut("seal", a, b), 220, 5000), .3, .5) for a, b in ((1.1, 5.4), (11.2, 13.9), (14.4, 16.7))]


def horse():
    return [fade(band(cut("horse", a, b), 200, 7000)) for a, b in ((.05, 1.9), (3.4, 5.2), (6.45, 8.35))]


def aurochs():
    return [slower(fade(band(cut(n, a, b), 70, 5000), .08, .12), .78) for n, a, b in (("cow_a", .7, 3.25), ("cow_b", .4, 2.75))]


def sheep():
    return [fade(band(recording(n), 200, 7000), .02, .1) for n in ("sheep_a", "sheep_b", "sheep_c")]


def goat():
    return [fade(band(cut("goats", a, b), 200, 7000), .03, .1) for a, b in GOAT_BLEATS]


def grouse():
    # Above 450 Hz: all below is wind.
    return [fade(band(band(cut("grouse", a, b), 450, 5500), 450, 5500), .05, .15)
            for a, b in ((.15, 2.45), (2.7, 5.35), (5.75, 8.1), (8.35, 11.2))]


def steppe_runner():
    """No such animal: a dry-country antelope with the hoarse bleat of a saiga. Sheep, a little slowed."""
    return [slower(x, f) for x, f in zip(sheep(), (.8, .74, .77))]


def marsh_grazer():
    """No such animal: a big wading antelope. Goats, slowed further."""
    return [slower(x, f) for x, f in zip(goat(), (.62, .66, .6))]


HEN_CALLS = (("hens_a", 17.2, 19.4), ("hens_b", 10.4, 14.6), ("hens_c", 23.7, 25.4))


def fowl():
    """Three hens and one rooster."""
    crow = fade(band(cut("rooster", 1.3, 4.6), 200, 7000), .05, .4)
    return [fade(band(cut(n, a, b), 200, 7000), .05, .3) for n, a, b in HEN_CALLS] + [crow]


BEDS = [sea, grass, forest, marsh, bare, river, fireside, village, town, city]
WORK = [cutting_wood, breaking_stone, knapping, tanning, bone_working, woodworking, weaving]
CALLS = [wolf, mammoth, elk, deer, boar, seal, horse, aurochs, sheep, goat, fowl, grouse,
         steppe_runner, marsh_grazer]


def save(x, name):
    ASSETS.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as d:
        write_wav(x, Path(d) / "a.wav")
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", Path(d) / "a.wav", "-b:a", MP3_BITRATE,
                        "-map_metadata", "-1", ASSETS / f"{name}.mp3"], check=True)
    print(f"{name}: {len(x) / RATE:.1f}s, {loudness_of_file(ASSETS / f'{name}.mp3')}")


def loudness_of_file(path):
    log = subprocess.run(["ffmpeg", "-nostats", "-i", path, "-af", "ebur128=peak=sample", "-f", "null", "-"],
                         capture_output=True, text=True, check=True).stderr.rsplit("Summary", 1)[1].split()
    return f"{log[log.index('I:') + 1]} LUFS, peak {log[log.index('Peak:') + 1]} dB"


def main(wanted):
    for make in BEDS:
        if not wanted or make.__name__ in wanted:
            save(level(loop(make()), BED_LUFS), make.__name__)
    for make in WORK:
        if not wanted or make.__name__ in wanted:
            save(level(make(), BED_LUFS), make.__name__)
    for make in CALLS:
        if not wanted or make.__name__ in wanted:
            for i, take in enumerate(make(), 1):
                save(level(in_the_open(take), CALL_LUFS), f"{make.__name__}_{i}")


if __name__ == "__main__":
    main(sys.argv[1:])
