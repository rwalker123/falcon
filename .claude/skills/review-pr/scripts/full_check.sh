#!/usr/bin/env bash
# The one full local check of a PR: the rustdoc link guard, every workspace test, and the
# doc-tests. The review-pr skill runs it once, at the start of the review.
#
# Coder agents run only the tests covering their own change, and the pre-commit hook runs no tests
# and no doc-link check, so this is the first time the whole workspace is tested for the PR.
#
# Every step runs even when an earlier one fails, so one run reports everything that is wrong.
# Each step's full output goes to a log; stdout carries a result line per step and, for a failed
# step, only the lines that name the failure. Exits 1 if any step failed.
#
# A PR that changes no file Rust can see (docs, most Godot scripts) skips all three steps, by the
# same rule CI uses to skip its Rust jobs: scripts/rust_ci_needed.sh. That script answers "run" when
# it is given no paths, so a diff that cannot be read runs the check rather than skipping it.
#
# Usage: full_check.sh   (from anywhere inside the checkout under review)
set -uo pipefail

cd "$(git rev-parse --show-toplevel)" || exit 1

changed_paths="$(git -c core.quotePath=false diff --name-only --no-renames origin/main...HEAD)"
if [[ "$(scripts/rust_ci_needed.sh <<<"$changed_paths")" == "false" ]]; then
  echo "SKIP full check: this PR changes no file Rust can see"
  exit 0
fi

if ! command -v cargo-nextest >/dev/null; then
  echo "cargo-nextest is not installed; run: brew install cargo-nextest" >&2
  exit 1
fi

LOG_DIR="target/review-pr"
# How many failure lines to print per step. The log holds the rest.
MAX_FAILURE_LINES=40
mkdir -p "$LOG_DIR"

failed=0

# step <name> <pattern naming a failure in the output> <command...>
step() {
  local name="$1" pattern="$2" log="$LOG_DIR/$1.log"
  shift 2
  local start=$SECONDS
  if "$@" >"$log" 2>&1; then
    echo "PASS $name ($((SECONDS - start))s)"
  else
    failed=1
    echo "FAIL $name ($((SECONDS - start))s) — full output: $PWD/$log"
    # A compiler or rustdoc error names its file on the next line (`  --> path:line`), so that line
    # is printed with it. Repeats are dropped, because nextest lists each failing test twice; a
    # repeat is the same message at the same place, since one message can be true of two files.
    awk -v pattern="$pattern" '
      function flush() { if (held != "" && !seen[held]++) print held; held = "" }
      held != "" && /^ +--> / { held = held "\n" $0; flush(); next }
      { flush() }
      $0 ~ pattern { held = $0 }
      END { flush() }
    ' "$log" | head -n "$MAX_FAILURE_LINES"
  fi
}

step doc-links '^error' \
  cargo run --quiet --package xtask -- doc-guard
step tests '^ +(FAIL|SIGABRT|SIGSEGV|TIMEOUT|LEAK-FAIL) |^error|^ +Summary ' \
  cargo nextest run --workspace --locked --profile ci
# nextest does not run doc-tests.
step doc-tests '^test .* FAILED$|^error' \
  cargo test --workspace --locked --doc

exit "$failed"
