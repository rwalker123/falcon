---
paths:
  - "clients/godot_thin_client/src/scripts/ui/manuals/**"
  - "clients/godot_thin_client/src/scripts/ui/MenuShell.gd"
  - "clients/godot_thin_client/manual/**"
  - "clients/godot_thin_client/export_presets.cfg"
  - "clients/godot_thin_client/tools/markdown_bbcode_guard.gd"
  - "clients/godot_thin_client/tools/markdown_bbcode_guard.tscn"
---

# The Manuals viewer: documents inside the menu

The **Manuals** entry (landing and pause menus, after Options) opens a pane that lists documents and
reads one at a time. It exists so a player can find out how the game works without leaving it, and so a
developer can read the design document and `docs/` from the same screen.

## Maintenance rule — read this before you change player-visible behaviour

> **A change to player-visible behaviour updates the matching chapter in
> `clients/godot_thin_client/manual/` in the same PR.** The manual describes the game *as it plays in
> this build*; a chapter that still describes the old behaviour is a bug, exactly as a stale tooltip is.

The chapters are `NN_slug.md` (ordered by filename; title = first `# ` heading). Add a chapter by
adding a file — nothing else needs registering.

**CI enforces it** (`.github/workflows/player-manual.yml` → `scripts/check_player_manual.sh`): a PR
that changes game code must touch `manual/` or carry `Player manual: no change — <why>` in its body,
and a PR that `Closes #N` must not leave `#N` (or a range containing it) under a chapter's
`## Coming later` list or in `13_whats_coming.md` — the feature moves into the chapter body.
Newly designed, unbuilt systems get a `## Coming later` line in the chapter they will belong to.

## Three content tiers, and why they are not one

| Tier | Where it lives | In an export? | Listed when |
|---|---|---|---|
| **Player Manual** | `clients/godot_thin_client/manual/*.md` (`res://manual`) | **yes** | always |
| **Design document** | `<repo>/shadow_scale_strategy_game_concept_technical_plan_v_0.md` | no | the repo is on disk |
| **`docs/`** | `<repo>/docs/*.md`, plus `*.html` that open in the browser | no | the repo is on disk |

The first is *authored for players* and ships. The other two are engineering documents — the design
document is 171 KB and written for the team — and they are **read from disk at runtime**
(`FileAccess`), never copied into the client: a copy is a second source of truth that drifts, and it
would ship internal planning to players. `ManualLibrary.repo_root()` resolves
`globalize_path("res://") + "../../"` and counts the repo as present only if `<root>/docs` exists, so in
a shipped build the **Developer Docs group silently disappears** — no heading, no error.

Order inside the Developer group: the design document, `architecture.md`, the rest of `docs/*.md`
alphabetically, then the `*.html` files. An `.html` entry cannot render in a `RichTextLabel`; it is
marked "opens in browser" and calls `OS.shell_open` on its `file://` URI.

## Why `manual/*` is in `include_filter`

`.md` is not a Godot resource, so an export drops it from the `.pck` unless it is named.
`export_presets.cfg` carries `include_filter="manual/*"` in **both** presets (they were `""`). Without
it the Player Manual is present in every dev run and **missing from every shipped build** — the failure
only shows in an export, which is why this is written down. Listing uses `DirAccess.get_files()` on
`res://manual`, which Godot 4 serves from a `.pck` the same as from disk; `ManualLibrary._sorted_files`
filters by real extension so a remap artifact is never listed. (Not exercised against an actual export
template here — if a pck ever lists empty, the fallback is a `manual/index.json` the library reads
instead of listing.)

## One section at a time

A document is split on `## ` headings (`MarkdownBBCode.split_sections`); text before the first `##`,
minus the `# ` title, is an **Overview** section when non-empty. Only the chosen section is converted
to BBCode and shown. **That is required, not polish**: the design document is 171 KB across ~125
headings, and one `RichTextLabel` holding it would lay out for seconds. A section converts and lays out
in well under a second (`menu_preview` prints the design document's open time).

The reader gives an outline (a dropdown of section titles), Previous/Next (above and below the text —
a long section scrolls the top controls away), and a back-to-list button. `#anchor` links jump through
the `anchors` map, which holds the slug of **every** heading (`###` and deeper map to the `##` section
that contains them). The label is `fit_content` inside the shell's own pane `ScrollContainer`; changing
section scrolls that container to the top. A `## ` inside a fenced block is text, not a heading.

## Markdown → BBCode (`MarkdownBBCode`)

Pure and static. Supported: `#`–`####` headings, bold, italic (`*x*`, `_x_`), inline code, fenced
blocks, nested `-`/`*`/`1.` lists (indent = nesting), quotes, rules, pipe tables, links.

- **Every literal `[` is emitted as `[lb]` before any tag is added** — a bare `[` in prose would
  otherwise open a tag and swallow the rest of the label.
- **`_italic_` needs a word boundary before it** and a closer not followed by a letter, so
  `snake_case_names` survive; **`*` needs a non-space after it**, so `2 * 3` and a `*` in a table cell
  stay literal.
- Code spans and fenced blocks do **no** inline parsing inside.
- A table becomes `[table=N]` with a bold header row; the `|---|` separator row is dropped; columns
  take `expand` weights from their longest cell (clamped) so a prose column wraps instead of overflowing.
- Links: `http(s)://` → `[url]` → `OS.shell_open` on `meta_clicked`; a relative `.md` link resolves
  against the open document's path (`ManualLibrary.resolve_link`, then a *unique* basename) and opens
  that document, else does nothing; `#anchor` jumps; images degrade to their alt text. **An unresolved
  link is inert on purpose** — never hand an arbitrary string to the OS.
- **Unknown constructs degrade to plain text and no input throws** — `tools/markdown_bbcode_guard`
  feeds the converter a few hundred random strings of Markdown punctuation to hold that.

## Escape closes the innermost thing first

`Main.escape_claimant` returns `ESC_RESUME` whenever the pause menu is open. The `ESC_RESUME` branch now
asks `pause_menu.consume_escape()` first: `MenuShell.consume_escape()` returns true when the Manuals
reader was open and has stepped back to the list (the key is consumed, the menu stays). From the list,
or any other pane, it returns false and Escape resumes exactly as before. The landing screen has no
Escape handling, so the reader there is left with its **← Documents** button.

## The menu hint is a label, not a binding

`ITEMS` hints (`N`, `M`, `L`, `S`, `O`, and Manuals' `G`) are drawn on the nav row and read by no code —
nothing in `MenuShell` listens for them. Only gameplay keys are real, and those are rows in
`KeyboardArbiter.REGISTRY` (`keyboard-arbiter.md`). So `G` claims nothing and is not a registry row; if a
nav row ever gains a real shortcut it must become one.

## Verify

- `godot --headless --path clients/godot_thin_client res://tools/markdown_bbcode_guard.tscn` — the
  converter, the section splitter, `ManualLibrary` ordering and link resolution, and the pane's
  navigation (one section only, anchor jump, clamping, `back()`). Exits 1 on failure.
- `scripts/preview.sh res://tools/menu_preview.tscn` → `menu_manuals_list.png`,
  `menu_manuals_reader.png` (a chapter with a table and a list), `menu_manuals_reader_pause.png`,
  `menu_manuals_reader_design.png`; it also asserts Escape steps out of the reader and is not consumed
  on the list.

## Key scripts

| Script | Purpose |
|--------|---------|
| `ui/manuals/MarkdownBBCode.gd` (`class_name MarkdownBBCode`) | All-static Markdown → BBCode converter plus `split_sections` (sections + anchor map), `first_heading`, `slug`. Never throws |
| `ui/manuals/ManualLibrary.gd` (`class_name ManualLibrary`) | All-static document list: `player_docs`, `dev_docs` (empty without the repo), `dev_docs_at(root)` (test seam), `read_text`, `resolve_link`, `link_anchor` |
| `ui/manuals/ManualsPane.gd` (`class_name ManualsPane`) | The pane body: grouped list with a filter field, and the one-section reader (outline, Prev/Next, back, link handling). `back()` is what Escape calls |
| `ui/MenuShell.gd` | The `manuals` row in `ITEMS`, `_build_manuals_pane`, and `consume_escape()` (called by `Main` for the pause menu) |
| `manual/*.md` | The Player Manual chapters — see the maintenance rule above |
| `tools/markdown_bbcode_guard.gd` / `.tscn` | The headless guard above |
