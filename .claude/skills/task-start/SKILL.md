---
name: task-start
description: Begin work on a Falcon backlog issue — set it In Progress, create a worktree, and take the work through commit/push/PR with Closes #N (the human merges). Use when the user says they want to start working on a task/issue.
---

# /task-start — start work on an issue

First read `.claude/skills/falcon-tracker-reference.md` for the IDs and gh recipes.

## Input
The issue the user wants to start (number or fuzzy reference — resolve to a number).
Read the issue and its linked `docs/plan_*.md` spec so you understand the work before touching anything.

## Do
1. Set the Project **Status = In Progress** for the item (recipe in the reference).
2. Assign it to the user: `gh issue edit <NUM> --repo rwalker123/falcon --add-assignee @me`.
3. **Create a worktree for the work.** Propose a branch/worktree name in the repo's
   style (e.g. `predators-live-consumer`, `hud-decompose-phase2`, `options-pan-speed`),
   then create it with `EnterWorktree` (branches fresh off `origin/main`). Run every
   build/edit/commit from the worktree root — confirm with `git rev-parse --show-toplevel`
   before builds or commits (see CLAUDE.md → Working from a Git Worktree).
4. **Ask the user to name the session after the issue.** With several sessions in flight,
   a derived name (`falcon-3f`) says nothing about which task it is. `/rename` is a slash
   command the agent cannot invoke, so emit a one-line message with the exact command to
   paste:

   > Name this session: `/rename #<NUM> <short title>`

   Keep the short title to a few words from the issue title, not the whole thing.
5. Draft the PR body you will open the PR with, including `Closes #<NUM>` so the merge
   auto-closes the issue and moves it to Done.
6. **Update the player manual before opening the PR** (`clients/godot_thin_client/manual/`).
   If the work changes anything a player sees or does, edit the chapter that describes it — in
   the manual's plain player voice, describing the game as built. If `#<NUM>` (or a range
   containing it) appears under a chapter's `## Coming later` list or in `13_whats_coming.md`,
   move the feature into the chapter body and drop it from the to-do list. If nothing
   player-visible changed, put `Player manual: no change — <why>` in the PR body. CI
   (`.github/workflows/player-manual.yml` → `scripts/check_player_manual.sh`) fails the PR
   otherwise.

## Git ownership — READ THIS
- **The agent owns commit, push, and opening the PR.** Once the work is implemented and
  self-verified, commit it to the worktree branch, push, and open the PR with `gh` — this
  is the repo default for worktree work, not something to ask about each time
  (CLAUDE.md → Git, Branches & PRs).
- **Open it as a draft** — `gh pr create --draft`. CI does not run on a draft; the
  `review-pr` skill marks the PR ready after its fixes are pushed, which starts CI.
- **The human owns the MERGE.** Never merge the PR — that is the human's call through their
  own review flow.
- Stage only the specific files you changed, by explicit path (never `git add -A`/`.`/`<dir>`).

## Report
Issue set In Progress + assigned; the worktree/branch name created; the session name to set
(step 4); the draft PR body (and the PR URL once opened). A short summary of what the work
entails from the spec is helpful.

## Notes
- Merging PRs is the human's job — commit, push, and open, but never merge.
- If the issue is an arc parent, the user usually starts a specific sub-issue instead — confirm which.
