## The job and order-sheet helpers' shared constants.
##
## Lifted out of `tools/ui_preview.gd` — pure, harness-free helpers, so that adding a state
## to one arc does not touch the same file as adding a state to another. See
## `.claude/rules/client/test-harnesses.md`.

## "no count dialed in" for `_job_herd` — a real dial can be 0 (an unstaffed compose), so the
## sentinel has to sit outside the valid range rather than reuse 0.
const COMPOSE_COUNT_UNSET := -1

## A pixel of slack, so a row that lands exactly on the card's inner edge is not a failure. Anything
## that actually clips overruns by whole glyphs, never by a rounding remainder.
const COMPOSE_FIT_SLACK := 1.0
