#!/usr/bin/env bash
# Keeps the AI player (sim_ai) in step with what a player can do and see.
#
# A new game system reaches a player through two doors: a new command verb, or new data on the
# snapshot. The rival AI is a player process on the same wire, so it can use the system only if
# someone teaches it to — and nothing breaks when nobody does (auto-craft shipped in #779 and no
# rival used it until #999). This check turns "remember the AI" into a decision every such PR
# makes out loud:
#
#   A PR that ADDS a command verb (a `verb: "…"` entry in sim_runtime/src/command_text.rs) or
#   ADDS a table, struct, enum or field to sim_schema/schemas/*.fbs must carry one line in its
#   PR body that starts `AI:` and says what the AI does with it, e.g.
#       AI: uses it — Craft turns bench_auto on per band
#       AI: no change — a host-only verb
#       AI: #1234 (follow-up)
#   The text is for the reviewer; the check only needs the line. What to weigh is in
#   .claude/rules/core_sim/ai-driver.md -> "When the game gains a system".
#
# Usage:  scripts/check_ai_coverage.sh <base-ref> <pr-body-file>
#   CI:   scripts/check_ai_coverage.sh origin/main "$RUNNER_TEMP/pr_body.md"
set -euo pipefail

base="${1:?usage: check_ai_coverage.sh <base-ref> <pr-body-file>}"
body_file="${2:?usage: check_ai_coverage.sh <base-ref> <pr-body-file>}"
body="$(cat "$body_file" 2>/dev/null || true)"

# Added lines only (`+`, not the `+++` header), comments dropped.
added() { git diff "$base"...HEAD -- "$@" | grep -E '^\+[^+]' | sed 's/^+//' | grep -vE '^[[:space:]]*//' || true; }

new_verbs="$(added sim_runtime/src/command_text.rs | grep -oE '^[[:space:]]*verb:[[:space:]]*"[a-z_]+"' | grep -oE '"[a-z_]+"' || true)"
new_schema="$(added 'sim_schema/schemas/*.fbs' \
  | grep -E '^[[:space:]]*((table|struct|enum|union)[[:space:]]+[A-Za-z_]|[a-zA-Z_][A-Za-z0-9_]*[[:space:]]*:[[:space:]]*\[?[A-Za-z])' || true)"

if [[ -z "$new_verbs" && -z "$new_schema" ]]; then
  echo "ai-coverage: no new command verb or snapshot data — nothing to declare."
  exit 0
fi

if grep -qE '^[[:space:]>*-]*AI:[[:space:]]*[^[:space:]]' <<<"$body"; then
  echo "ai-coverage: new verbs or snapshot data, and the PR body says what the AI does with them."
  exit 0
fi

echo "::error::This PR adds a command verb or snapshot data, and the PR body does not say what the AI does with it."
echo "Add one line to the PR body (see .claude/rules/core_sim/ai-driver.md -> 'When the game gains a system'):"
echo
echo "    AI: uses it — <how> | AI: no change — <why> | AI: #<follow-up issue>"
echo
if [[ -n "$new_verbs" ]]; then
  echo "New verbs:"; printf '%s\n' "$new_verbs" | sed 's/^/  /'
fi
if [[ -n "$new_schema" ]]; then
  echo "New snapshot data (first 20 lines):"; printf '%s\n' "$new_schema" | head -20 | sed 's/^[[:space:]]*/  /'
fi
exit 1
