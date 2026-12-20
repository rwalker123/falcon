---
name: playtest
description: Start a playtest of this worktree's build and answer Ray from inside the game — launch the stack (optionally from a scenario, `/playtest war_city`), watch the in-game playtest chat (F1), reply to his questions and reports, and run step scripts he can watch. Use when Ray says /playtest, "let's playtest", "run the <x> scenario", "run it with the watcher", or "watch for my reports". `/playtest watch` attaches to a game he already started.
---

# /playtest — the game and the in-game chat, from this worktree

In a debug client, F1 lets Ray circle things on a frozen frame and send a note. That message lands
in a thread folder in this worktree, and a side panel in the game shows the thread, including your
replies. The folder format and how the client works are in `.claude/rules/client/playtest-report.md`.
This skill is how a session takes part.

## Start

1. Confirm you are in the worktree Ray means to test (`git rev-parse --show-toplevel`). The game
   writes to the worktree it was launched from, so the game and this session must share it.
2. **Pick the world.** Most playtests start from a scenario, so the argument is usually one:
   - `/playtest` alone: a normal new game.
   - `/playtest <scenario>`: resolve it to a file in this worktree, in this order: a path as given;
     `core_sim/scenarios/<name>.json`; `core_sim/scenarios/<name>_playtest.json`; then the one file
     in `core_sim/scenarios/` whose name contains `<name>` ("war" alone matches four files, so it is
     ambiguous). If nothing matches, or more than one file does, list the candidates
     (`ls core_sim/scenarios/*.json`) and ask which one. Never guess between them.
   - `/playtest watch`: the game is already running, so skip the launch and go to step 4.
   - Any other flags Ray gives (`--debug`, `--no-record`, …) pass straight through to `run_stack.sh`.
3. **Launch the game**: run `scripts/run_stack.sh [--scenario <file>] [flags]` with Bash
   `run_in_background`. It picks this worktree's own ports. A scenario that the server refuses
   stops the stack with a non-zero status and prints every refusal: report those to Ray and stop.
   A later exit means the game was closed: tell Ray in one line and stop the watcher.
4. **Start the watcher**: `scripts/playtest_inbox.sh wait`, also with `run_in_background`. Its exit
   is what wakes you. Running it claims the inbox for this session: from then on the inbox hook
   speaks only to you.
5. Tell Ray in one line: which world is starting (the scenario's file name, or a new game), and that
   F1 reaches you.

## Threads you do not own

A thread belongs to the session whose watcher it is. If you did not start `wait` in this session,
the threads in `.claude/playtest_reports/` are not yours: do not read, answer or mention them, and
never ask Ray whether to. The inbox hook is silent in every session but the watcher's.

The one exception is a **side-thread helper**: an agent the watching session started with the brief
in "Side threads" owns the one thread its brief names, and answers it. It never runs `wait` itself.

## When the watcher wakes you

The watcher prints `main <dir>` or `side <dir>`. A **side** thread goes to its helper; see "Side
threads" below, and do not read it yourself. For a **main** thread:

1. `scripts/playtest_inbox.sh show <dir>`, and Read every `NNN-marked.png` you haven't seen yet.
   `NNN-facts.json` says what each stroke points at: a UI control's path and text, or hexes with
   their tile description. Use it before guessing from pixels. Open `NNN-clean.png` only when the
   red marks hide something.
2. **Reply before doing long work.** Ray is watching the panel, and an unanswered thread wakes the
   watcher again at once. Write the reply to a scratch file and post it:
   `scripts/playtest_inbox.sh reply <dir> <file>`. For "fix it", the reply says what you are about
   to do. Then do it, and post again when it's done.
3. **Start the watcher again**, every time, before you go idle.

Replies show in a narrow panel. Keep them short and plain: a few lines, numbered steps where there
are steps. The player-copy and plain-English rules apply.

## Side threads

Ray starts a side thread with the panel's **Side issue** button when he reports something unrelated
to the work on this branch. Its folder holds an empty `side` file. The point is to keep its
investigation out of your context, so you never read it, its pictures, or the helper's digging.

When the watcher prints `side <dir>`:

1. `scripts/playtest_inbox.sh dispatch <dir>` **first**. It marks the thread's newest message as
   handed over, so it must run before the helper reads the thread: a message Ray sends after it
   wakes the watcher again, instead of being marked handed over unread.
2. If a helper already owns that thread, send it the news with SendMessage ("Ray wrote again in
   <dir>"). Otherwise start one: the Agent tool, `general-purpose`, `run_in_background: true`, with
   the brief below. Keep a note of which helper owns which thread.
3. Start the watcher again.

When a helper reports back, pass its one line to Ray in the terminal only if it needs him (a
decision, an issue filed). If it changed files, commit them when you next commit, by name, in their
own commit. If it stopped because its fix touches a file you are changing, the fix is yours: do it,
or tell Ray in its thread why not.

**The helper's brief** (fill in the folder):

> You handle one side thread of Ray's in-game playtest chat: `<dir>`, in the worktree
> `<worktree root>`. Read `.claude/skills/playtest/SKILL.md` ("When the watcher wakes you", "What a
> message authorizes", "Showing Ray how") and follow it for this thread only. You are the
> side-thread helper "Threads you do not own" names: this thread is yours. Never run `wait` (skip
> "Start the watcher again"), never launch or stop the game, never touch another thread. Run `scripts/playtest_inbox.sh
> show <dir>` and Read the new `NNN-marked.png` files. Reply in the thread before long work.
> If Ray says "fix it": first run `git status --short`. Those files are the main session's work in
> progress, apart from any you changed yourself for this thread. If your fix needs to change one
> of theirs, do not edit; reply in the thread that the main session will pick it up, and stop. Otherwise make the fix and verify it, but never stage or
> commit. If Ray says "file it", use `/task-add`. When you are done with a message, finish with one
> line for the main session: what you found or did, and the files you changed, if any. Ray may
> write again; you will get his next message by SendMessage.

## What a message authorizes

The same as Ray typing it in the terminal. A question gets an answer. A bug report is a finding to
investigate and report, not a fix. "Fix it" and "file it" are his instruction: fix on this
worktree's branch, or file with `/task-add`. A message that starts "Ran steps" or "Ran all" is the
game's automatic run outcome. It is information, and it authorizes nothing.

## Showing Ray how: step scripts

When he asks how to test something, or to be shown, attach steps to the reply:
`scripts/playtest_inbox.sh reply <dir> <file> <steps.json>`. Nothing runs until he presses
**Run steps**. The game then performs each step as real input, with a ghost cursor, so he watches it
happen.

```json
{"steps": [
  {"do": "click", "control": "BandCityPanel > WorkTab", "label": "Open the Work tab"},
  {"do": "click_hex", "hex": [40, 26], "label": "Select the camp"},
  {"do": "key", "key": "B", "label": "Open the order of battle"},
  {"do": "wait_turn", "label": "Wait for the turn"}
]}
```

The verbs are `click`, `click_hex`, `double_click_hex`, `key`, `type`, `center_hex`, `wait`,
`wait_turn` and `describe_ui`. A `control` is an absolute node path, or an `A > B > C` chain, the
same forms a stroke address prints. **When you are not sure of a path, run a one-step
`describe_ui` script first.** It writes `NNN-ui.json`, the visible control tree; a second
`describe_ui` in the same script writes `NNN-ui-2.json`, a third `NNN-ui-3.json`, and so on. Every step needs a
`label` naming what it does.

A run ends with an automatic message in the thread, plus `NNN-run.json` (the status of each step)
and `NNN-run-end.png`. A step that reports `not_found` stopped the run there. Fix the path and
offer the steps again.

## Stop

When Ray says he's done, or the game exits: stop the watcher and the stack by their task ids,
never by matching process names. Report anything left open: fixes made, issues filed, findings not
acted on.
