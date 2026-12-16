#!/usr/bin/env bash
# Mark a draft PR ready for review — AFTER the runs its last push started have finished.
#
# Why the wait: a push to a draft PR starts every PR workflow, and each one finishes in
# seconds with all jobs skipped. If `gh pr ready` fires before those runs register, the
# real `ready_for_review` runs land on the same commit FIRST and the skipped ones land
# after them. The PR page shows the newest run per check name, so the merge box then reads
# "All checks have passed — N skipped" while the real build is still running, and keeps
# reading it if that build fails. Waiting until the push's runs are all completed makes
# the ready runs the newest, so the merge box shows them.
#
# Usage: mark_ready.sh <pr-number>
set -euo pipefail

PR="${1:?usage: mark_ready.sh <pr-number>}"

# Polling cadence and ceiling. The skipped runs finish in seconds; the ceiling only bounds
# a GitHub delivery stall, after which the PR is marked ready anyway (a hidden real run is
# better than no run).
POLL_SECONDS=5
MAX_POLLS=24
# A run count must hold for this many consecutive polls before it is trusted: the PR
# workflows are created independently, so one can register a few seconds after the others.
STABLE_POLLS=2

if [ "$(gh pr view "$PR" --json isDraft --jq .isDraft)" != "true" ]; then
  echo "PR #$PR is already ready for review; nothing to do."
  exit 0
fi

SHA="$(gh pr view "$PR" --json headRefOid --jq .headRefOid)"

last_total=-1
stable=0
for _ in $(seq 1 "$MAX_POLLS"); do
  runs="$(gh run list --commit "$SHA" --event pull_request --json status)"
  total="$(jq 'length' <<<"$runs")"
  open="$(jq '[.[] | select(.status != "completed")] | length' <<<"$runs")"
  if [ "$total" -gt 0 ] && [ "$open" -eq 0 ] && [ "$total" -eq "$last_total" ]; then
    stable=$((stable + 1))
    [ "$stable" -ge "$STABLE_POLLS" ] && break
  else
    stable=0
  fi
  last_total="$total"
  sleep "$POLL_SECONDS"
done

if [ "$stable" -lt "$STABLE_POLLS" ]; then
  echo "warning: the draft runs for ${SHA:0:7} had not all finished after $((POLL_SECONDS * MAX_POLLS))s; marking ready anyway." >&2
  echo "warning: the merge box may show skipped checks — read the real results on the Actions tab." >&2
fi

gh pr ready "$PR"
