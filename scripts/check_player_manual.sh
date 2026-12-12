#!/usr/bin/env bash
# Keeps the player manual (clients/godot_thin_client/manual/) in step with the game.
#
# The manual describes the game AS BUILT, so it goes stale silently: nothing breaks when a
# chapter stops being true. This check turns "remember to update the manual" into a decision
# every PR has to make out loud. Two rules:
#
#   1. DRIFT — a PR that changes game code (sim, schema, client scripts, shipped config) must
#      either touch a file under manual/, or carry this line in its PR body:
#          Player manual: no change — <why>
#      The reason is for the reviewer; the check only needs the line.
#
#   2. COMING LATER — the manual lists unbuilt systems under "## Coming later" with their issue
#      numbers, e.g. "(#629, #631)" or "(#831–#836)". A PR that closes one of those issues
#      (Closes/Fixes/Resolves #N in its body) must take the issue out of the to-do list —
#      i.e. move the feature into the chapter body — or the check fails naming the line.
#
# Usage:  scripts/check_player_manual.sh <base-ref> <pr-body-file>
#   CI:   scripts/check_player_manual.sh origin/main "$RUNNER_TEMP/pr_body.md"
#   Local: git fetch origin main && printf '%s' "$BODY" > /tmp/b && scripts/check_player_manual.sh origin/main /tmp/b
set -euo pipefail

base="${1:?usage: check_player_manual.sh <base-ref> <pr-body-file>}"
body_file="${2:?usage: check_player_manual.sh <base-ref> <pr-body-file>}"
manual_dir="clients/godot_thin_client/manual"
body="$(cat "$body_file" 2>/dev/null || true)"

changed="$(git diff --name-only "$base"...HEAD)"
fail=0

# ---- rule 1: drift ---------------------------------------------------------------------------
# Game code = what a player can see the effect of. Tests, tools, docs and rule files are not.
game_paths='^(core_sim/src/|sim_schema/|sim_runtime/src/|sim_ai/src/|clients/godot_thin_client/src/|clients/godot_thin_client/native/src/)'
game_changes="$(printf '%s\n' "$changed" | grep -E "$game_paths" | grep -vE '(^|/)tests?/' || true)"
manual_changes="$(printf '%s\n' "$changed" | grep -E "^$manual_dir/" || true)"

if [[ -n "$game_changes" && -z "$manual_changes" ]]; then
  if grep -qiE '^[[:space:]>*-]*player manual:[[:space:]]*no change' <<<"$body"; then
    echo "player-manual: game code changed, manual untouched — declared 'Player manual: no change'."
  else
    echo "::error::This PR changes game code but no chapter in $manual_dir/."
    echo "Either update the chapter(s) a player would read about this change, or add this line to"
    echo "the PR body if nothing a player sees has changed:"
    echo
    echo "    Player manual: no change — <one-line reason>"
    echo
    echo "Game files changed:"
    printf '%s\n' "$game_changes" | head -20 | sed 's/^/  /'
    fail=1
  fi
fi

# ---- rule 2: closed issues still listed under "Coming later" --------------------------------
closes="$(grep -oiE '\b(close[sd]?|fix(e[sd])?|resolve[sd]?)[[:space:]]+#[0-9]+' <<<"$body" | grep -oE '[0-9]+' | sort -u || true)"
if [[ -n "$closes" ]]; then
  # Every "(#…)" issue reference inside a "## Coming later" section, ranges expanded, with the
  # file:line it sits on. Lines outside those sections (a chapter body citing an issue) are fine.
  listed="$(awk -v dir="$manual_dir" '
    FNR == 1 { in_later = 0 }
    /^## /   { in_later = ($0 ~ /^## Coming later/) }
    FILENAME ~ /13_whats_coming/ && /^## / { in_later = 1 }   # that whole chapter is to-dos
    in_later {
      line = $0
      while (match(line, /#[0-9]+((–|-)#?[0-9]+)?/)) {
        ref = substr(line, RSTART + 1, RLENGTH - 1); line = substr(line, RSTART + RLENGTH)
        n = split(ref, p, /(–|-)#?/)
        lo = p[1] + 0; hi = (n > 1 ? p[2] + 0 : lo)
        for (i = lo; i <= hi && i - lo < 50; i++) print i "\t" FILENAME ":" FNR
      }
    }' "$manual_dir"/*.md)"
  for n in $closes; do
    hit="$(awk -F'\t' -v n="$n" '$1 == n { print $2 }' <<<"$listed")"
    if [[ -n "$hit" ]]; then
      echo "::error::This PR closes #$n, which the player manual still lists as 'Coming later':"
      printf '%s\n' "$hit" | sed 's/^/  /'
      echo "Describe the feature in the chapter body and remove it (or its #$n) from the to-do list."
      fail=1
    fi
  done
fi

if [[ $fail -eq 0 ]]; then
  echo "player-manual: OK"
fi
exit $fail
