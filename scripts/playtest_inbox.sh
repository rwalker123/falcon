#!/usr/bin/env bash
# The Claude-session side of the in-game playtest chat (#1102).
#
# A debug build of the client keeps each conversation as a THREAD folder:
#   <worktree>/.claude/playtest_reports/<YYYYMMDD-HHMMSS>/
# holding numbered messages from both sides: NNN-ray.md (with NNN-marked.png,
# NNN-clean.png and NNN-facts.json when it came from an F1 capture) and
# NNN-claude.md. A message exists once its .md exists: both sides write
# NNN-<who>.md.tmp first and rename it, so *.tmp is ignored here.
# A thread is WAITING when its newest message is Ray's. Replying clears it.
# A SIDE thread (an empty `side` file in its folder, written by the game's "Side issue" button) is
# handled by a background helper, not the watching session: `dispatch` marks its newest message as
# handed over, so the watcher does not wake for it again until Ray writes once more.
#
# Only the session that runs `wait` hears about threads: `wait` records its session id in
# playtest_reports/.watcher-session, and `announce` stays silent in every other session.
#
# Usage (from anywhere inside the worktree):
#   scripts/playtest_inbox.sh wait               Block until a thread is waiting, print
#                                                "main <dir>" or "side <dir>", exit 0. Run it
#                                                in the background; its exit is what wakes the
#                                                session. Claims the inbox for this session.
#   scripts/playtest_inbox.sh list               Every waiting thread ("main|side <dir>"),
#                                                oldest first.
#   scripts/playtest_inbox.sh dispatch <dir>     Mark a side thread's newest message as handed
#                                                to its helper.
#   scripts/playtest_inbox.sh show <dir>         The thread's messages in order (text only;
#                                                image paths are listed, not shown).
#   scripts/playtest_inbox.sh reply <dir> <file> [<steps.json>]
#                                                Post <file> (Markdown; "-" for stdin) as
#                                                the next Claude message in the thread. With
#                                                <steps.json>, attach a step script the game
#                                                offers to run (Ray presses Run steps).
#   scripts/playtest_inbox.sh announce           For the SessionStart and UserPromptSubmit hooks
#                                                (hook JSON on stdin): one line naming the
#                                                waiting threads, only to the session that ran
#                                                `wait`; nothing for any other session.
set -euo pipefail

POLL_SECONDS=2
SEQ_WIDTH=3

root="$(git -C "${CLAUDE_PROJECT_DIR:-$PWD}" rev-parse --show-toplevel 2>/dev/null || true)"
if [[ -z "$root" ]]; then
  # `announce` runs from the UserPromptSubmit hook, where exit 2 BLOCKS the prompt: an optional notice
  # must never stop Ray typing, so it stays silent and succeeds.
  [[ "${1:-}" == "announce" ]] && exit 0
  echo "playtest_inbox: not inside a git checkout" >&2
  exit 2
fi
inbox="$root/.claude/playtest_reports"
owner_file="$inbox/.watcher-session"
SIDE_MARKER="side"
DISPATCHED_FILE=".dispatched"

# The newest committed message file of a thread, or nothing for an empty thread.
newest_message() {
  local thread="$1"
  # Fixed-width sequence numbers sort correctly as text.
  find "$thread" -maxdepth 1 -type f -name '[0-9]*-*.md' -print 2>/dev/null \
    | sed 's#.*/##' | sort | tail -n 1
}

waiting() {
  [[ -d "$inbox" ]] || return 0
  local thread newest
  # Timestamped folder names sort chronologically, so the glob order is oldest first.
  for thread in "$inbox"/*/; do
    thread="${thread%/}"
    [[ -d "$thread" ]] || continue
    newest="$(newest_message "$thread")"
    [[ "$newest" == *-ray.md ]] || continue
    if [[ -e "$thread/$SIDE_MARKER" ]]; then
      # A side thread waits only until its newest message is handed to the helper.
      local seq=$((10#${newest%%-*})) handed=0
      [[ -s "$thread/$DISPATCHED_FILE" ]] && handed=$((10#$(tr -dc '0-9' < "$thread/$DISPATCHED_FILE")))
      (( seq > handed )) && echo "side $thread"
    else
      echo "main $thread"
    fi
  done
  return 0
}

# 1 + the highest NNN of ANY file in the thread -- attachments and *.tmp included, the same rule as the
# client's PlaytestThread.next_seq. Counting only committed .md files would reuse the number of a
# capture the game is still writing (its PNGs land before its .md), and two messages would share it.
next_seq() {
  local highest
  highest="$(find "$1" -maxdepth 1 -type f -name '[0-9][0-9][0-9]-*' -print 2>/dev/null \
    | sed 's#.*/##' | sort | tail -n 1)"
  local last=0
  [[ -n "$highest" ]] && last=$((10#${highest%%-*}))
  printf "%0${SEQ_WIDTH}d" $((last + 1))
}

case "${1:-}" in
  wait)
    if [[ -n "${CLAUDE_CODE_SESSION_ID:-}" ]]; then
      mkdir -p "$inbox"
      printf '%s\n' "$CLAUDE_CODE_SESSION_ID" > "$owner_file"
    fi
    while true; do
      first="$(waiting | head -n 1)"
      if [[ -n "$first" ]]; then
        echo "$first"
        exit 0
      fi
      sleep "$POLL_SECONDS"
    done
    ;;
  list)
    waiting
    ;;
  show)
    thread="${2:?usage: playtest_inbox.sh show <thread dir>}"
    for msg in $(find "$thread" -maxdepth 1 -type f -name '[0-9]*-*.md' | sort); do
      seq="$(basename "$msg")"; seq="${seq%%-*}"
      echo "=== $(basename "$msg" .md)"
      cat "$msg"; echo
      for extra in "$thread/$seq"-marked.png "$thread/$seq"-clean.png "$thread/$seq"-facts.json \
        "$thread/$seq"-claude-steps.json "$thread/$seq"-run.json "$thread/$seq"-run-end.png \
        "$thread/$seq"-ui.json "$thread/$seq"-ui-[0-9]*.json; do
        if [[ -e "$extra" ]]; then echo "[attached: $extra]"; fi
      done
    done
    ;;
  dispatch)
    thread="${2:?usage: playtest_inbox.sh dispatch <thread dir>}"
    [[ -e "$thread/$SIDE_MARKER" ]] || { echo "playtest_inbox: not a side thread: $thread" >&2; exit 2; }
    newest="$(newest_message "$thread")"
    [[ -n "$newest" ]] || { echo "playtest_inbox: empty thread: $thread" >&2; exit 2; }
    printf '%s\n' "${newest%%-*}" > "$thread/$DISPATCHED_FILE"
    ;;
  reply)
    thread="${2:?usage: playtest_inbox.sh reply <thread dir> <file|->}"
    src="${3:?usage: playtest_inbox.sh reply <thread dir> <file|->}"
    [[ -d "$thread" ]] || { echo "playtest_inbox: no such thread: $thread" >&2; exit 2; }
    steps="${4:-}"
    seq="$(next_seq "$thread")"
    out="$thread/$seq-claude.md"
    if [[ -n "$steps" ]]; then
      python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert isinstance(d.get("steps"), list) and d["steps"], "steps.json needs a non-empty \"steps\" list"' "$steps"
      cp "$steps" "$thread/$seq-claude-steps.json.tmp"
      mv "$thread/$seq-claude-steps.json.tmp" "$thread/$seq-claude-steps.json"
    fi
    if [[ "$src" == "-" ]]; then cat > "$out.tmp"; else cp "$src" "$out.tmp"; fi
    mv "$out.tmp" "$out"
    echo "$out"
    ;;
  announce)
    # Only the session that ran `wait` owns these threads. Any other session -- a new one, another
    # task in the same checkout -- hears nothing, so it never offers to answer someone else's chat.
    session="$(python3 -c 'import json,sys; print(json.load(sys.stdin).get("session_id",""))' 2>/dev/null || true)"
    [[ -n "$session" && -s "$owner_file" ]] || exit 0
    [[ "$session" == "$(cat "$owner_file")" ]] || exit 0
    count="$(waiting | wc -l | tr -d ' ')"
    if [[ "$count" -gt 0 ]]; then
      echo "Playtest inbox: $count in-game thread(s) you are watching are waiting in $inbox. Handle them as the /playtest skill describes, and make sure its watcher is running."
    fi
    ;;
  *)
    sed -n '2,37p' "$0" >&2
    exit 2
    ;;
esac
