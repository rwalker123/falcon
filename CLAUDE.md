# Agent Collaboration Guide

**Shadow-Scale** — a turn-based strategy game. A headless Bevy/Rust simulation (`core_sim`)
resolves turns and streams FlatBuffers snapshots to a Godot thin client
(`clients/godot_thin_client`); `sim_schema` is the contract between the two halves.

## Document Hierarchy

This repository uses a layered documentation structure:

### Design Documents
- `shadow_scale_strategy_game_concept_technical_plan_v_0.md` — **Design document** (historically called
  "the manual"). Authoritative for vision, intended systems, and narrative — much of it describes the game
  as *designed*, not yet as built. Developer-only: it is not shown to players in shipped builds.
- `clients/godot_thin_client/manual/*.md` — **Player manual**. Short chapters describing the game *as it
  plays today*, shown in-game from the menu's Manuals pane and shipped in every build. Anything in that
  folder is player-visible; nothing else is. See `.claude/rules/client/manuals-viewer.md`.
- `docs/architecture.md` — System-wide implementation overview. Cross-system data flow, extensibility patterns, and configuration reference.

### Subsystem Documentation
- `core_sim/CLAUDE.md` — Simulation engine **hub**: build/config/ports, shared food-module
  vocabulary, turn loop, and a routing table to the per-arc rules below
- `.claude/rules/core_sim/*.md` — the per-arc engineering rationale for `core_sim`
  (worldgen, fauna, husbandry, flora, graze, telling, campaign, …). Each carries `paths:`
  frontmatter and **loads only when you touch the code it describes**. Put new per-arc
  rationale in the rule file that owns the arc — that is what keeps two concurrent
  worktrees off the same file.
- `clients/godot_thin_client/CLAUDE.md` — Godot client **hub**: build/verify commands, the
  `Hud.gd` decomposition invariant, boot/menu scripts, scene structure, theming, hotkeys
- `.claude/rules/client/*.md` — the per-arc rationale for the Godot client (HUD modules,
  labor UI, terrain shader, panels, overlays, test harnesses, …), same `paths:` gating.
  **The per-script index went with them**: each rule carries a `## Key scripts` table for
  the scripts it covers, so a new script's row goes there, not in the hub
- `sim_schema/README.md` — FlatBuffers schema contracts
- `sim_runtime/README.md` — Shared runtime utilities

### Task Tracking — GitHub Issues, not a file in the repo
The backlog lives in **GitHub Issues + the Falcon Backlog project**:
→ https://github.com/users/rwalker123/projects/2

- **Arcs** are `type:arc` parent issues; their phases/slices are sub-issues of that parent.
- Every issue carries exactly one `type:*` and at least one `sys:*` label; the Project
  carries Status / Priority / Subsystem fields.
- **Design specs stay in `docs/plan_*.md`** — issues *link* to them, never copy them.
- Use the skills rather than hand-written `gh` commands — they know the field and option
  ids (`.claude/skills/`, ids in `.claude/skills/falcon-tracker-reference.md`):

  | Skill | Use it to |
  |---|---|
  | `/task-add` | file a new item, labelled and on the board |
  | `/task-start` | take an item In Progress → worktree → PR |
  | `/task-status` | move Status/Priority/Subsystem, toggle `blocked` / `good-next` |
  | `/task-report` | read the board — in progress, blocked, ready to pick up |

> There is **no `TASKS.md`** — it was the backlog until 2026-07-23 and was deleted after the
> open items moved to Issues, because a frozen backlog beside a live one only invites edits to
> the wrong place. `git log -- TASKS.md` has the history.

---

## When Updating Documents
- Add new concepts first to the **design document** if they affect gameplay communication.
- When a change alters **player-visible behaviour**, update the matching chapter in the **player manual**
  (`clients/godot_thin_client/manual/`) in the same PR — it describes the game as built, so it goes stale
  silently otherwise. **CI enforces this** (`scripts/check_player_manual.sh`): a PR that changes game code
  must touch `manual/` or say `Player manual: no change — <why>` in its body, and a PR that closes an
  issue still listed under a chapter's `## Coming later` (or in `13_whats_coming.md`) must move that
  feature into the chapter body.
- `site/index.html` (the public landing page, deployed on merge by `.github/workflows/site.yml`)
  **repeats game facts**: the settlement stage thresholds, how some knowledge is learned, and how
  other peoples behave. When one of those changes, update the page in the same PR. No check catches it.
  Its **pictures are copies too**. After changing how the map or knowledge screen looks, run
  `scripts/site/refresh_shots.sh`; after changing the title painting, app icon, portraits, settlement
  icons or Fraunces font, run `scripts/site/refresh_art.py`. Look at the result, then commit it.
- When a PR **adds a command verb or snapshot data**, say what the rival AI does with it: one
  `AI: uses it — <how>` / `AI: no change — <why>` / `AI: #<issue>` line in the PR body. **CI
  enforces this** (`scripts/check_ai_coverage.sh`); what to weigh is in
  `.claude/rules/core_sim/ai-coverage.md`.
- A newly **designed but unbuilt** system a player would notice gets a to-do line under `## Coming later`
  in the chapter it will belong to — `**Name.** What it will be. *Not built.* (#issue)` — so the manual
  always shows what is coming. Bigger systems with no chapter yet go in `13_whats_coming.md`.
- Add implementation details to the **rule file that owns the arc** (`.claude/rules/core_sim/*.md`,
  `.claude/rules/client/*.md`) — **not** to the subsystem `CLAUDE.md`, which is a hub. See "The hub
  files are not where rationale goes" below; it is the single easiest mistake to make in this repo.
- Keep `docs/architecture.md` focused on cross-system concerns and overview.
- Extract concrete tasks into **GitHub Issues** via `/task-add` — never into a file.
- Cross-link between documents when gameplay description references technical constraints and vice versa.

### The hub files are not where rationale goes

`core_sim/CLAUDE.md` and `clients/godot_thin_client/CLAUDE.md` are **hubs**: a short landing page
per subsystem holding what is true of *all* work in it — build commands, the global/boot config
list, the shared vocabulary, and a routing table to the rules. Every subsystem `CLAUDE.md` is loaded
into context **on every session in this repo**; a rule file loads only when you touch the code it
describes. So prose added to a hub is paid for by every session forever, whether or not it is
relevant — which is why the hubs were split in the first place.

**The test for a new paragraph** — ask *"is this true of all work in this subsystem?"*
- Yes (a build command, an environment override, a cross-cutting invariant, a new rule's routing
  row) → the hub.
- No (why one arc's system works, a config file's key table, a per-script row, an as-built note, a
  bug's mechanism and its guard) → the rule file that owns the arc, in its `## Config files` or
  `## Key scripts` table where one exists.

If the rule file's `paths:` frontmatter already covers the code you changed, the hub copy is pure
duplication: anyone who can break the invariant loads the rule anyway. Adding a new arc means
adding a **row to the routing table**, not a section to the hub. If the rationale genuinely has no
owning rule file, create one with `paths:` frontmatter rather than parking it in the hub.

> #### ⛔ A ROUTING ROW GOES IN **TWO** FILES, VERBATIM — the source AND the hub
>
> A hub's banner and its routing blurb live in `scripts/hub_blurb_core_sim.md` /
> `hub_blurb_client.md` and are also present, character-for-character, inside `core_sim/CLAUDE.md`
> and `clients/godot_thin_client/CLAUDE.md`. **Adding an arc means writing the identical row into
> the source file and the hub.**
>
> **Both, not either.** `scripts/split_claude_md.sh --check` compares the two **verbatim** and is a
> pre-commit hook, so a row added to only one of them blocks the commit. And the regeneration that
> would propagate a source-only edit is deliberately unavailable: the full script refuses to run
> without `SPLIT_CLAUDE_MD_ACK_REVERT=1`, because a re-run reverts every post-split edit to the hub
> bodies and the rule files. There is no supported "edit the source and regenerate" path.
>
> The HTML comment above each generated region says "edit the source file", which is where the
> region *came from* — it is not the whole instruction, and reading it as one produces a commit the
> hook rejects. Verify with `scripts/split_claude_md.sh --check` before committing.

### Cross-linking Convention
- Define authoritative specs in the **rule file** that owns the arc (or the hub, for genuinely
  subsystem-wide facts) — exactly one home per fact
- Add "See Also" cross-references in dependent documentation
- Avoid duplicating implementation details across files — a pointer from the hub to a rule is
  still duplication if the rule's `paths:` already load it for the reader who needs it

---

## Git, Branches & PRs — READ BEFORE ANY GIT COMMAND

This repo is worked by **multiple concurrent sessions**, so the unit of isolation is the
worktree: each piece of work gets its own checkout, its own branch, and its own PR. The
human owns the merge. Violating the rules below has cost real work.

- **The worktree flow is the default.** New work starts by creating a fresh worktree
  branched off `origin/main` (`EnterWorktree`, or `/task-start` for a tracked issue). That
  branch is yours: **commit, push, and open the PR without asking** — implementing the work
  authorizes the git that carries it. See "Working from a Git Worktree" below for the
  isolation rules that make this safe.
- **Landing work anywhere else needs an explicit, current "yes".** Committing onto a branch
  you didn't create — the checked-out branch of a shared session, an existing PR, `main`,
  or stacking on someone else's branch — is a topology decision, not an implementation
  detail. "Do the work", "go implement", "fix this" do **not** authorize it, and announcing
  a plan ("I'll branch off X and stack it…") is **not** approval. Stop and ask.
- **Never `git add` broad paths** — no `git add -A`, `git add .`, or `git add <dir>`.
  Another session (or the human) often has unrelated uncommitted edits in the same working
  tree; a broad add silently sweeps their work into your commit and onto the wrong branch.
  **Stage only the specific files you changed, by explicit path.** If unsure what's yours,
  run `git status` and ask.
- **The human merges PRs** through their own review flow — you never merge, close, or
  reopen a PR.
- Before every commit, `git status` and confirm each staged path is one you intended, and
  `git rev-parse --show-toplevel` to confirm you are committing from the worktree you meant.

## PR Expectations for Agents
- **Open every PR as a draft** (`gh pr create --draft`). CI skips drafts entirely, so the
  commits a PR collects while it is worked cost nothing. The `review-pr` skill marks the PR
  ready once its fixes are pushed, and that starts the one full CI run (build, tests,
  ai-bench); a later push to the ready PR cancels the run before it.
- **While working, run only the tests that cover the code you changed**, with `cargo nextest run`
  (how to choose them: `.claude/agents/server-dev.md` → Verify). The full workspace tests and the
  doc-link check run once per PR, at the start of the `review-pr` skill.
- Mention in summaries which document(s) were touched and why
- Update the player manual or declare `Player manual: no change — <why>` in the PR body (CI checks it)
- A PR adding a command verb or snapshot data carries an `AI: …` line in its body (CI checks it)
- Verify narrative additions remain consistent with implementation notes
- When modifying subsystem code, check whether the **rule file that owns the arc** needs
  updating — see "The hub files are not where rationale goes"

### Every summary opens with an executive summary of ACTION ITEMS ONLY

Lead with a short list of the things that still need a decision or a hand — nothing else. Then the
detail, under its own heading, for whoever wants it.

**Belongs in the executive summary:** a question only the human can answer; a defect found and left
unfixed; work deliberately left out of scope; a result that came in materially under what the task
promised. Each one labelled with what is being asked — *decide*, *review*, *nothing needed*.

**Does NOT belong there:** what was fixed, corrections to a premise, measurements, design rationale,
what was verified, things merely "flagged". Those are the report, not the ask. A reader must never
have to work out whether a bullet is a completed thing, a broken thing, or a thought.

The failure this exists to prevent is a summary where done work, open risks and incidental findings
are interleaved at the same level, so the one item needing action is indistinguishable from the
nine that do not. **If nothing needs action, say exactly that in one line** — an empty list is a
useful answer, and padding it to look substantial defeats the purpose.

---

## Working from a Git Worktree

Multiple checkouts of this repo (git worktrees) can be developed in parallel, but
they must stay independent. Worktrees created by the Claude Code harness live under
`.claude/worktrees/<name>/` — *inside* the main checkout — which makes two mistakes
easy:

- **Run every tool from the worktree root you intend to change.** A session's Bash
  calls and its `server-dev`/`client-dev` subagents all operate in that session's
  *primary working directory*. If a session meant for a worktree is rooted at the
  main checkout, `cargo fmt`/`clippy`/`build`/`test` and every edit silently hit
  **main** instead — this is the "commands are global / only affect main" symptom.
  Confirm with `git rev-parse --show-toplevel` before builds, edits, or commits.
- **Ports are isolated per checkout.** Launch the stack with `scripts/run_stack.sh`,
  which auto-assigns each checkout its own block of four TCP ports via
  `SIM_PORT_BASE` (see `core_sim/CLAUDE.md` → Environment Overrides). Never run two
  servers on the default 41000–41003 block at once.
- **Builds are already isolated** — each worktree has its own `target/`, so cargo
  artifacts don't collide (at the cost of disk).
- `.claude/worktrees/` is gitignored so searches, `git status`, and `git add` from
  the main checkout don't descend into nested worktrees.

---

## Delegating Implementation to Coder Agents

Writing code churns through file reads, builds, and test output, which fills the
orchestrator's context fast. **`server-dev`** (Rust: `core_sim`, `sim_runtime`,
`sim_schema`, `xtask`) and **`client-dev`** (Godot/GDScript + the native extension)
absorb that churn — they run the read → edit → build → test loop in their own context
and return a terse report. Their definitions in `.claude/agents/` state what each owns
and how it self-verifies; what the orchestrator has to get right is:

- **Design stays here.** The orchestrator produces a *complete, decided* spec —
  approach, files, contracts, edge cases, config levers. A task still needing design
  judgment isn't ready to delegate.
- **Split cross-cutting work deliberately** — `server-dev` does the schema/sim half,
  `client-dev` consumes it; each flags the other's remaining work in its report.
- **Continue the *same* agent (via SendMessage)** for follow-ups so its context
  persists, rather than cold-starting a fresh one and re-explaining.
- **Agents don't branch or commit** — they leave the tree changed and report; git
  stays with the orchestrator.
