#!/usr/bin/env bash
# Starts the Desktop Playtest Release workflow (.github/workflows/release.yml), waits for it,
# and reports the result. The build itself runs on GitHub, not on this machine: this script only
# starts the run and follows it, so it needs nothing but `gh` (logged in) and `git`.
#
# release.yml runs on demand only (docs/desktop_builds.md → "CI releases"). Every run DELETES
# AND RECREATES the single `latest` pre-release, so building a branch replaces the main build for
# everyone who downloads it. The workflow allows one run at a time: starting a second cancels
# the first.
#
# Usage:  scripts/release_build.sh [--ref <branch>]
#   --ref <branch>   the branch to build (default: main). It must be pushed: the runner builds
#                    what is on GitHub, so a local branch with unpushed commits is refused.
#
# Exit status: 0 when the build passed and the release is up; 1 when it failed or was
# cancelled; 2 on a usage or setup problem before anything was started.
set -euo pipefail

workflow="release.yml"
ref="main"
# A build takes 20-35 minutes; checking more often than this only spends API calls.
poll_seconds=30
# Lines of the failed step's log to show when a build fails.
failed_log_lines=60

usage() { sed -n '/^# Usage:/,/^# cancelled/p' "$0" | sed 's/^# \{0,1\}//'; }

while [[ $# -gt 0 ]]; do
    case "$1" in
        --ref)
            if [[ $# -lt 2 || -z "$2" ]]; then
                echo "--ref needs a branch name" >&2; usage >&2; exit 2
            fi
            ref="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
    esac
done

cd "$(git rev-parse --show-toplevel)"

if ! gh auth status >/dev/null 2>&1; then
    echo "gh is not logged in. Run: gh auth login" >&2
    exit 2
fi

# The runner builds the branch as it is on GitHub. Refuse a branch that is not there, or whose
# local copy has commits GitHub does not, so nobody waits half an hour for a build of old code.
# ls-remote exits 2 for "no such branch"; any other failure is network or auth, reported as-is.
ls_status=0
git ls-remote --exit-code --heads origin "refs/heads/$ref" >/dev/null || ls_status=$?
if [[ "$ls_status" -eq 2 ]]; then
    echo "Branch '$ref' is not on GitHub. Push it first: git push -u origin $ref" >&2
    exit 2
elif [[ "$ls_status" -ne 0 ]]; then
    echo "Could not reach GitHub to check branch '$ref' (git ls-remote exit $ls_status)." >&2
    exit 2
fi
# The leading '+' lets a force-pushed branch replace a stale origin/<ref>.
if ! git fetch --quiet origin "+refs/heads/$ref:refs/remotes/origin/$ref"; then
    echo "Could not fetch branch '$ref' from GitHub." >&2
    exit 2
fi
if git rev-parse --verify --quiet "refs/heads/$ref" >/dev/null; then
    unpushed="$(git rev-list --count "origin/$ref..refs/heads/$ref")"
    if [[ "$unpushed" -gt 0 ]]; then
        echo "Branch '$ref' has $unpushed local commit(s) not on GitHub; the build would not include them." >&2
        echo "Push first: git push origin $ref" >&2
        exit 2
    fi
fi
sha="$(git rev-parse --short "origin/$ref")"

# Starting a run cancels any run already going (the workflow's concurrency group).
busy="$(gh run list --workflow "$workflow" --limit 20 --json status \
    -q '[.[] | select(.status != "completed")] | length')"
if [[ "$busy" -gt 0 ]]; then
    echo "Warning: a release build is already running; starting this one cancels it."
fi

echo "Starting the release build of '$ref' ($sha)..."
started_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
if ! out="$(gh workflow run "$workflow" --ref "$ref" 2>&1)"; then
    echo "Could not start the build. gh said:" >&2
    echo "$out" >&2
    exit 2
fi
run_id="$(grep -oE 'actions/runs/[0-9]+' <<<"$out" | head -n1 | cut -d/ -f3 || true)"

# gh prints the new run's URL "if available"; when it does not, take the newest manual run of
# this branch created after we asked for one.
if [[ -z "$run_id" ]]; then
    for _ in 1 2 3 4 5 6; do
        sleep 5
        run_id="$(gh run list --workflow "$workflow" --branch "$ref" --event workflow_dispatch \
            --limit 5 --json databaseId,createdAt \
            -q "[.[] | select(.createdAt >= \"$started_at\")] | first | .databaseId // empty")"
        [[ -n "$run_id" ]] && break
    done
fi
if [[ -z "$run_id" ]]; then
    echo "Started the build, but could not find its run. gh said:" >&2
    echo "$out" >&2
    echo "See: gh run list --workflow $workflow" >&2
    exit 1
fi

run_url="$(gh run view "$run_id" --json url -q .url)"
build_number="$(gh run view "$run_id" --json number -q .number)"
echo "Build b$build_number: $run_url"
echo "Waiting for it to finish (usually 20-35 minutes)..."

begin=$SECONDS
# gh run watch can return early on a network or API error while the run is still going, so
# keep watching until GitHub itself says the run is completed.
while true; do
    gh run watch "$run_id" --compact --interval "$poll_seconds" || true
    status="$(gh run view "$run_id" --json status -q .status 2>/dev/null || true)"
    [[ "$status" == "completed" ]] && break
    echo "Lost track of the run (status: ${status:-unknown}); still waiting..."
    sleep "$poll_seconds"
done
minutes=$(( (SECONDS - begin) / 60 ))
conclusion="$(gh run view "$run_id" --json conclusion -q .conclusion)"

case "$conclusion" in
    success)
        release_name="$(gh release view latest --json name -q .name)"
        if [[ "$release_name" != *"(b$build_number)"* ]]; then
            echo "Build b$build_number passed, but the 'latest' release is '$release_name'." >&2
            echo "Another build may have replaced it. Run: $run_url" >&2
            exit 1
        fi
        echo
        echo "PASSED — build b$build_number of '$ref' ($sha) in ${minutes} min."
        echo "Release: $(gh release view latest --json url -q .url)"
        gh release view latest --json assets -q '.assets[] | "  \(.name)"'
        ;;
    cancelled)
        echo
        echo "CANCELLED — build b$build_number was stopped after ${minutes} min (a newer build replaces a running one)." >&2
        echo "Run: $run_url" >&2
        exit 1
        ;;
    *)
        echo
        echo "FAILED ($conclusion) — build b$build_number of '$ref' after ${minutes} min." >&2
        echo "Run: $run_url" >&2
        echo "--- last $failed_log_lines lines of the failed step ---" >&2
        gh run view "$run_id" --log-failed 2>&1 | tail -n "$failed_log_lines" >&2 || true
        exit 1
        ;;
esac
