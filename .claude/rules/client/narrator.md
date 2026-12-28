---
paths:
  - "clients/godot_thin_client/src/scripts/ui/hud/NarratorController.gd"
  - "clients/godot_thin_client/src/scripts/ui/hud/hud_narrator_vocab.gd"
  - "clients/godot_thin_client/native/src/narrator/**"
  - "clients/godot_thin_client/native/tests/fixtures/phoneme_fixture.json"
  - "scripts/fetch_narrator_model.sh"
  - "scripts/package_narrator_model.sh"
  - "narrator_lexicon/**"
  - "tools/narrator_lexicon_gen/**"
  - "clients/godot_thin_client/src/scripts/ui/LandingScreen.gd"
---

# The spoken narrator

The Telling's lines are read aloud by Kokoro-82M, a local neural voice, and **the voice follows the
narrator's medium** (oral → painted → written). Design and its decisions: `docs/plan_telling_narrator.md`.
The page/card seams it listens to are `telling-panel.md`.

## Key scripts

| Script | Purpose |
|--------|---------|
| `native/src/narrator/engine.rs` | `NarratorEngine` (`#[godot_api]`): `configure(model, voices) -> bool` (paths only), `warm_up()` (load the model on the worker now, non-blocking), `is_ready()`, `is_failed()` / `load_error()` (the worker's one load attempt failed — final), `request(text, voice, speed) -> id` (`-1` unconfigured), `poll() -> [{id, pcm16, sample_rate} \| {id, error}]` (`unpronounceable: true` too when the lexicon lacks the line), `cancel_all()` |
| `native/src/narrator/mod.rs` | The ONE worker thread, the request queue, the generation counter `cancel_all` bumps, the 64-entry cache keyed (voice, speed bits, text); the parity, unknown-text, synth and cache tests |
| `native/src/narrator/kokoro.rs` · `tokenizer.rs` · `vocab.json` | The ORT session, text to phonemes through the lexicon and the vocabulary filter, the npz voices (style row = token count − 1), the 510-phoneme chunker, trim and inter-batch pauses, PCM16 out |
| `ui/hud/NarratorController.gd` | `RefCounted` controller held by `HudLayer` as `_narrator`: the process-wide engine (static), its own `AudioStreamPlayer`, the page's line queue, the medium and the owning SOURCE. `speak(lines, source)` / `stop_source(source)` / `stop()` / `activate()` / `process(delta)`, and the static `warm_up(tree)` the landing screen calls |
| `ui/hud/hud_narrator_vocab.gd` | `HudNarratorVocab`: the medium → `{voice, speed}` table with its `oral` fallback, the `SOURCE_*` ids, `LINE_PAUSE_SECONDS`, the model directory and file names, the log strings |
| `narrator_lexicon/` | The shared text pipeline (punctuation-free chunks, marks put back, as phonemizer does it), `Lexicon`, and the table `data/lexicon.tsv` |
| `tools/narrator_lexicon_gen` | Developer tool that writes `lexicon.tsv` from the installed espeak-ng (`-- --check` writes nothing and fails on a difference; `-- --if-needed` writes only when coverage is off); its tests include the coverage check, which needs no espeak-ng |
| `scripts/fetch_narrator_model.sh` | Downloads the int8 model (default) or fp32 (`--fp32`; preferred over int8 when both are present) plus `voices-v1.0.bin` into `~/.cache/falcon/narrator_model` (or `$NARRATOR_MODEL_DIR`), one copy for every checkout; idempotent |
| `scripts/package_narrator_model.sh` | Puts the int8 model, only the voices in `HudNarratorVocab.VOICES` and the licence texts into a release package; `build_macos.sh` / `build_windows.sh` call it |

## Pronunciations come from a checked-in lexicon

Kokoro needs IPA phonemes. `narrator_lexicon/data/lexicon.tsv` holds them, generated ahead of time
and embedded in the native extension. **espeak-ng, which generates them, is GPL-3 and is a developer
tool only: nothing in the game loads, links or bundles it.**

- **Keyed by phrase, not word.** Neighbouring words change stress and vowels, and the
  punctuation-free phrase is phonemizer's own unit, so the table is bit-exact.
- **Text outside the lexicon is shown but not spoken.** A pronunciation is never guessed: the
  request answers with an error, the line is skipped and the client logs it once per process.
- **Any change to beat text, species, site or leader names or terrain adjectives needs the lexicon
  regenerated**, and the result committed with it. `scripts/run_stack.sh` does it on every run that
  starts a server, before it builds the client (`cargo run -p narrator_lexicon_gen -- --if-needed`);
  without the flag the tool rewrites the file unconditionally. `--if-needed` writes only when a
  phrase is missing or left over, so an ordinary launch rebuilds nothing. A failure there is a
  warning, never a stopped launch.
- **`--if-needed` never changes an existing row**: it adds the missing phrases and drops the leftover
  ones. Under another espeak version it warns, adds the new phrases from that version and keeps the
  version in the file's header, which describes the bulk of the table. Only a run with no flag moves
  the whole table to a new version. A file that does not parse, or names no version, is
  regenerated whole.
- **Leader names run to the eighth pass over the name pool** (`SPOKEN_LEADER_NAME_PASSES`). The index
  behind a leader's numeral is the world-wide `BandId`, which every people's bands and parties draw
  from, so the bound is on ids (512), not on leaders. A name past it is shown and not spoken.
- **Headcounts run 1..=500** (`MAX_SPOKEN_BAND_COUNT`), each in its own rows: British pronunciation
  joins some numbers to their neighbours, so a number cannot be spliced into a phrase.

**Phonemes must match the Python reference bit for bit.** Kokoro was trained on phonemizer's output,
so a "close enough" phonemizer changes how the voice sounds. `phoneme_fixture.json` holds 16 real
tellings × {en-us, en-gb} with kokoro-onnx's phonemes and tokens. The native parity test asserts an
exact match through the lexicon, and `narrator_lexicon_gen`'s tests assert the same of the lexicon
and of espeak-ng itself (that last one skips, saying why, where espeak-ng is missing). The fixture
was generated against espeak-ng 1.52.0; a different espeak version can legitimately move a phoneme,
so a parity failure after an espeak upgrade means **regenerate the fixture from kokoro-onnx**, not
loosen the test. Voice language follows the voice id's first letter: `a*` → `en-us`,
`b*` → `en-gb`.

## Where the model is looked for

`NARRATOR_MODEL_DIR` if set. Else an exported build looks ONLY at the copy packaged with it
(`Contents/Resources/narrator_model` in the macOS app, `narrator_model/` beside the executable
elsewhere), so a broken package cannot look fine on a developer's machine; a source run uses the
shared `$HOME/.cache/falcon/narrator_model`. **Packaged voices must be stored uncompressed**: the
npz reader is built without deflate.

## One voice per MEDIUM

The voice table is keyed by `mediumId` and falls back to the `oral` row for an unknown id — the
`HudTellingVocab.MEDIA` rule, because `mediumId` is free-form on the wire. A medium change
affects the NEXT request; a line already playing finishes in the voice it started in. The table is a
lever judged by ear, not a fact the code depends on.

## What is spoken, and when

**The narrator reads what the player is looking at, at the moment it comes into view.** That is the
whole rule, and every trigger is an instance of it:

- **The written Telling** emits `page_shown([line])` as each leaf starts being written, and when `‹ ›` turns a
  leaf. Never on a backfill, a reopen of the small roll, a medium change or a reset, and not for the opening telling
  it picks up from the opening card, whose request is already queued. Rolling up by a click stops it; rolling up by
  itself does not.
- **The opening card** speaks its turn-0 lines when it shows, and **the hand-off to the outfitting
  card does NOT stop them** — they keep playing while the player picks kits. Only a newer `speak`
  or a world reset cuts them off. (Stopping on hand-off silenced the opening entirely in playtest:
  the player had clicked through before the first line was ready.)
- **The fork card** speaks its narration in the active register on open, and again on a register
  toggle. Never the choices. Its echo line arrives as a `narrative_fork` feed entry and is the panel's.
- **Never the gloss** — the sampled numbers are proof for the reader, not prose.

**The newest request wins, and a source stops only its own narration.** Any `speak` cancels the
engine queue and stops playback before starting its own lines. A source's stop (`stop_source`) is a
no-op unless that source still owns playback, so a fork card closing cannot cut off a Telling leaf
the panel started after it. Lines of one page are requested together — one worker, so they finish
in order — and played with `LINE_PAUSE_SECONDS` between them; a failed line is skipped, never fatal.

## Where the voice is

The model gives no word timings, so the worker finds them in the audio (`native/src/narrator/anchors.rs`): quiet
runs of the finished PCM, matched in order to the line's punctuation marks (never the last), give
`(character index, seconds)` anchors, cached with the PCM and delivered as `anchors` on each result. Indexes count
Unicode scalars, as GDScript does.

`NarratorController.line_progress(text)` is read-only: `off` (will not read it), `waiting`, `speaking` with the
character position (anchors at the playback position, corrected for the audio mix and output latency), or `done`.

## Inert under every harness — by scene, not by flag

The ui_preview and other harnesses drive the LIVE Telling paths, so a `page_shown` fires under
them. The engine is therefore configured only on a **non-headless display whose current scene is
in `HudNarratorVocab.NARRATION_SCENE_PATHS`** — `Main.tscn` and `LandingScreen.tscn`. Every harness
runs under its own scene or headless, and none instances `LandingScreen`, so none configures the
engine, let alone loads 88 MB of model. "Not one of those scenes yet" is not a verdict — the scene
may simply not be current yet — so it is re-asked; a missing model or native class IS a
verdict, logged once and never retried. So is a model that is present but **fails to load** on the
worker (a corrupt `.onnx`, a broken voices file): the engine reports `is_failed()`, the
controller warns once and drops the engine, rather than warning on every line of every page.

## One engine per PROCESS, warmed up in the menu

Loading the model takes ~2.4 s warm and several seconds on a cold OS page cache; a line after that
~0.5 s. The opening card's lines are the first narration a player hears, and in playtest a load
paid at game start made them ~5 s late.

- **The engine and the permanent verdict are process-wide `static var`s on `NarratorController`.**
  A `Main.tscn` reload, Abandon → New Game and an in-session world change all reuse the loaded
  model. Only the `AudioStreamPlayer` is per HUD.
- **The last controller to `speak` owns the engine's results** (a static instance id, not a
  reference, so it keeps no freed HUD alive). Only the owner polls or cancels, so an old HUD's
  controller cannot drain a newer one's lines.
- **`LandingScreen._ready` warms it** (`NarratorController.warm_up(tree)`, deferred), so the load
  runs while the player is in the menu and is done before a world generates. `HudLayer._ready`'s
  `activate()` is the backstop for a direct `Main.tscn` launch.
- The worker's warm flag is separate from the request queue, so `cancel_all` / `stop()` cannot drop it.
