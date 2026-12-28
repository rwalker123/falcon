# The Telling — a spoken narrator

The Telling's lines are read aloud by a local neural voice, and **the voice follows the narrator's
medium**: oral → painted → written each speak in their own voice. The design question this answers
is *"does hearing the telling make it better?"* — so the evaluation build uses the best voice that
can actually ship, not a placeholder.

See also: `docs/plan_the_telling.md` (the beat engine), `docs/plan_the_telling_book_ux.md` (the
book and its mediums), `.claude/rules/client/telling-panel.md`.

## Decisions

| Question | Decision | Why |
|---|---|---|
| Engine | **Kokoro-82M** (Apache-2.0) run through ONNX Runtime | The highest-quality voice that runs offline on the player's machine. Cloud TTS (ElevenLabs etc.) sounds better still but needs a network, an API key and per-line cost — not shippable for a game |
| Where it runs | **The client's native extension**, never the server | Narration is presentation. The server is headless and also feeds AI seats with no speakers |
| Why not pre-recorded audio | Not possible | Every telling is rendered at runtime with live nouns ("Past the ridge, Verdant Basin") — the line does not exist until the beat fires |
| Voice per telling | **One voice per medium**, not random per line | One narrator is the conceit. Random voices read as four strangers; tying the voice to the medium makes the narrator *maturing* audible, which is the medium arc's whole payoff |
| When painted/written speak | **When the page comes into view** | The book never turns its own page in painted/written (the "visible page never moves on its own" rule); speaking a line the player cannot see breaks it. Oral pins to newest, so its arrival IS its showing |
| Phonemizer | **None at runtime: a checked-in pronunciation lexicon** | Kokoro needs IPA phonemes, and espeak-ng, which supplies them, is GPL-3. Everything the Telling can say comes from authored templates and finite noun lists, so espeak-ng runs as a developer tool and the game ships its output |
| Lexicon unit | **The phrase between two punctuation marks**, not the word | English pronunciation depends on the neighbouring words: a word-by-word dictionary moved the stress or vowels of nearly every phrase tried. The phrase is also the unit phonemizer hands espeak-ng, so the stored phonemes match the reference exactly |
| Text outside the lexicon | **Shown, not spoken** | A modded or edited line has no pronunciation until the lexicon is regenerated. A guessed one would be a mispronounced one |
| Where the model ships | **Inside each package**, about 90 MB | The int8 model and only the voices in the table below. A first-launch download would need a wait, a network and a failure path |

## The opening voice table

A lever, judged by ear in playtest — not a gate on the build.

| Medium | Voice | Speed |
|---|---|---|
| `oral` | `bm_george` (older British male) | 0.85 |
| `painted` | `am_michael` (American male) | 0.90 |
| `written` | `af_heart` (American female) | 0.95 |

Unknown medium ids fall back to `oral`, the same table-with-fallback rule as `MEDIUM_STYLES`.

## What is spoken

- **The Telling panel** — the beats of the page that just became visible: on an oral beat's
  arrival, on a leaf, on `reveal_newest` (turn advance). Never on the backfill of a full snapshot,
  a world reset, a medium-change re-render, or while the panel is collapsed.
- **The opening card** — its turn-0 lines, when it shows.
- **The fork card** — the narration in the active register (re-spoken on a register toggle), not
  the choice buttons. A fork's echo line arrives as a `narrative_fork` feed entry and is spoken by
  the panel rule above.
- **Never** the gloss (the sampled numbers).

The newest request wins: a page turn or a card opening stops the current line and starts the new
one. Lines of one page play in order with a short pause between them.

## Model files

Not in git. `scripts/fetch_narrator_model.sh` downloads the model and voices into one directory
every checkout on the machine shares (`~/.cache/falcon/narrator_model`, or `NARRATOR_MODEL_DIR`).
The default is the **int8** model (88 MB, ~2× faster than fp32 on CPU); `--fp32` fetches the
310 MB model, which a dev build prefers whenever it is present. Measured on the evaluation set (16
tellings, ~2 minutes of audio per voice, Apple Silicon CPU): fp32 ~15 s, int8 ~8 s per voice — a
single telling is ready well under a second after it is requested either way.

A release package carries the int8 model, the voices of the table above and the licence texts
(`scripts/package_narrator_model.sh`). It ships no espeak-ng.

## The lexicon

`cargo run -p narrator_lexicon_gen` regenerates it, on a machine with espeak-ng 1.52.0. It is needed
after any change to what the Telling can say: a beat's text, a species, site or leader name, a
terrain adjective. `scripts/run_stack.sh` runs it when one is missing, so editing a line and starting
the game is enough; the regenerated file is committed with the edit. That automatic run adds and
drops phrases and never changes an existing one. A test that needs no espeak-ng fails when a phrase
has no pronunciation. The mechanism and its rules are `.claude/rules/client/narrator.md`.
