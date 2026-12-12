# Plan: Education — teaching what a people knows

Status: **design, decided in conversation with Ray (2026-12-12).** Benefits per subject are still
open (see "Open"). Builds on `docs/plan_settlement_population.md` (the age brackets),
`docs/plan_civilization_steps.md` (writing, ritual, cohesion) and `docs/plan_civ_wellbeing.md` (the
reserved `education` slots). Absorbs the teaching channel of #620 (elders give wisdom).

## Why this doc exists

Learning a thing and *spreading* it are two different things. Today a people that learns `writing`
has it everywhere at once and forever. Education makes knowing a thing the *start*: the society then
has to teach it to its children, who carry it through their working lives and into old age, where it
becomes the mastery that teaches the next generation faster.

Historically, education began with **scribes and priests**. Both already have a home in the game:
scribes follow granaries and `writing` (`core_sim/src/writing.rs`), priests follow `ritual` and
sacred ground (`core_sim/src/belief.rs`).

## Where knowledge comes from, across the game

| Era | How a people gains a subject | How it spreads |
|---|---|---|
| Early | **Practice** — doing the rung below teaches the next (the manual's "knowledge comes from practice") | Teaching at the fire, slowly |
| Settled | Practice, still | **Schools** speed teaching up |
| Later | **Research / universities** create new subjects without practice, and feed the Great Discovery System's leaps (manual §Great Discovery System) | Schools |

"Practice, never a menu" is the early-game rule, not the whole game. Universities make new
subjects; schools spread existing ones.

## Decided

### A subject is anything the people knows

- **The list of what can be taught is what the people knows**: scribes (from `writing`), priests
  (from `ritual` / sacred ground), and later mathematics, administration, and so on.
- **Knowing a subject is enough to teach it.** No elders and no school are required. Without masters
  it is taught at a slow **base rate**.

### Rolled up, never per person

- **The society holds shares, not people.** Each age bracket (children, working, elders) carries,
  per subject, how much of it was taught that subject. No individual is tracked.
- **The shares within a bracket don't overlap**: per bracket there is an untaught share, a scribe
  share, a priest share, and so on, and they add up to the bracket. A child is taught one subject;
  this is what makes the player's split a real trade-off and keeps the bookkeeping to one number per
  subject per bracket. (Whether the engine stores counts or fractions is an implementation choice.)
- **The shares ride the existing flows.** `maturation_rate` moves the same fraction of each child
  subject-share into working that it moves of all children; `aging_rate` does the same into the
  elders; every death term removes shares in proportion. A band split sends a proportional share
  with the founding party, as it already sends people.
- **The benefit reads the society's share as a whole**: the taught share of the *working* bracket.
  It does not matter which job a taught worker is staffed on — no per-worker skills.

### The player sets a % focus

- **The UI is a % focus split across the subjects the people knows** (the split-bar style, not a
  menu). Untaught children are taught according to it.

### How much is taught

Per turn, for subject X:

```
taught(X) = untaught_children × focus(X) × effectiveness(X)
effectiveness(X) = (base_rate + mastery_gain × masters_per_child(X)) × school_multiplier
```

- **`base_rate`**: knowing X lets it be taught, slowly. Applies with zero masters.
- **Mastery raises it**, keyed to **masters per child** in X, not the raw master count: a large
  society with a handful of masters should not teach as fast as a small one with the same handful.
  A ratio also degrades gracefully at zero elders (#620's constraint).
- **A school** multiplies effectiveness. It does not create masters. Before schools, elders teach at
  the fire at the unmultiplied rate.
- Effectiveness is capped so teaching is spread over childhood, never instant.
- All of `base_rate`, `mastery_gain`, the cap and the school multiplier are config levers.

### Masters — the three tiers

**Children are taught, workers work, elders are the masters.** Workers do not gain mastery; this
keeps the three tiers clean.

When workers age into elders, the mastery of X they bring is:

- **Schooled**: their taught share in X, carried up by `aging_rate`.
- **Experience on top**: how much the *society* practiced X during their working life — read as one
  society-wide "in use" number per subject from the system the subject already touches (books kept
  for scribes, sacred ground held for priests). Not per job. A people that knows writing but keeps
  no books ages no experienced scribes.

So masters grow two ways: by schooling and by use. A people with no school still slowly makes
masters of what it does every day; schooling speeds and steers it.

### The loop

1. **Know** X — discovery opens it at the base rate.
2. **Teach** — focus %, mastery and a school set the rate.
3. **Work** — the working bracket's taught share is what the society's benefit reads.
4. **Age** — schooling plus experience become mastery.
5. **Teach faster** — mastery raises the rate for the next generation.

A generation of neglect is lost slowly; a hard winter that kills the elders hits teaching hard.

## Open

- **What each subject gives.** Working lean, not decided: a subject *raises a ceiling the game
  already has* rather than adding a flat bonus — scribes raise the books room (`management.books_room`,
  the miscount ceiling in `writing.rs`); priests raise the cohesion ceiling sacred ground already lifts
  (`wellbeing_config.json` → `cohesion`). Each subject should land in a system that exists.
- **The "in use" reading per subject** that drives experience — follows from the benefit decision.
- **The school**: what it costs, where it sits (#598 lists a school among the cross-band common
  services), and when it appears (tribe or city).
- **Morale** (#223's reserved `education` slot) and the productivity multiplier's reserved
  `education` input (`docs/plan_population_growth_model.md`) — whether education feeds either, or
  the per-subject benefits replace them.
- **Universities and research** — their own design, later.
- **Lifespan** (#526, #625) decides how long masters last; tune together.

## See also

- #620 — elders give wisdom; its "learning" channel is this doc's masters.
- `docs/plan_settlement_population.md` — the age brackets and their flows.
- `core_sim/src/writing.rs` — the books and their room.
- `.claude/rules/core_sim/belief.md` → "The cohesion morale term".
- Manual §Great Discovery System — the leaps research feeds.
