---
paths:
  - "clients/godot_thin_client/src/scripts/ui/workbench/**"
  - "clients/godot_thin_client/src/config/tuning_manifest.json"
  - "clients/godot_thin_client/tools/workbench_preview.gd"
  - "clients/godot_thin_client/tools/workbench_shell_budget.gd"
  - "clients/godot_thin_client/tools/workbench_scenario_chapter.gd"
  - "clients/godot_thin_client/tools/scenario_live_probe.gd"
  - "clients/godot_thin_client/tools/fixtures/scenario_*.json"
  - "clients/godot_thin_client/src/scripts/WorkbenchScenarioHost.gd"
---

# The Workbench — the designer surface

The dev/designer surface that replaces the legacy Inspector, opened with `` ` ``. It reserves a
screen edge through the shared reservation registry (reserver id `&"workbench"`), draws in
`HudStyle`'s existing dark console language, and is built page by page — the Inspector keeps working
on `I` until its tabs have somewhere to go (`.claude/rules/client/inspector-panels.md` carries the
standing decision to retire it). Design spec: `docs/plan_config_tuning_panel.md`.

**Opening either dev surface closes the other**, and that is enforced rather than assumed. Both
reserve `SIDE_LEFT` at the same priority, so a pair left open reserves the sum (the band panel's `PANEL_WIDTH` 440 + 560) while only
the higher CanvasLayer draws — a strip of empty background beside the map, and an Inspector that is
invisible yet still holding its reservation. It goes away with the Inspector.

## Key scripts

| Script | Purpose |
|--------|---------|
| `ui/workbench/WorkbenchShell.gd` | Coordinator ONLY: rail, content host, pinned footer region, page routing, edge reservation, snapshot fan-out with a hidden-surface gate. It never names or `preload`s a page |
| `ui/workbench/WorkbenchPages.gd` | The page registry — rows of `{id, title, subtitle, section, glyph, script}`. An empty `script` is a declared-but-unbuilt page and renders the placeholder |
| `ui/workbench/WorkbenchPage.gd` | The page contract: `build`, `build_actions`, `apply_update`, `reset` (world-scoped — see below), and the service hooks |
| `ui/workbench/WorkbenchWidgets.gd` | All-`static`, stateless shared drawing — surface/rail chrome, `build_group` (the sunk well: heading, hairline, the caller's own body threaded in), the banner, the parameter row, the number field, the modified dot, and **the generic config tree** (`build_config_object` / `build_config_entries` / `build_config_row`) both equipment config pages draw with |
| `ui/workbench/WorkbenchVocab.gd` | ALL-`const` labels, glyphs, geometry, font sizes. Zero funcs, zero vars |
| `ui/workbench/pages/ConfigTuningPage.gd` | Page one — the manifest-driven config tuning surface |
| `ui/workbench/pages/EquipmentPage.gd` | Page two — every top-level block of the sim's effective `EquipmentConfig` EXCEPT the kit roster and the job defaults. It names no field |
| `ui/workbench/pages/KitsPage.gd` | Page three — the other two: the kit roster and the job defaults, drawn with the same generic tree |
| `ui/workbench/pages/ScenarioPage.gd` | Page four — edit a scenario JSON file, Save it through the server's `write_scenario`, Load it with `load_scenario`. State is the file (path, parsed document, the canonical saved text); `reset()` is a no-op |
| `ui/workbench/pages/scenario/ScenarioForm.gd` | The schema-walked form: draws a document from the scenario JSON Schema, blind (no scenario key named), edits it in place, holds the collapse state across rebuilds, attaches refusals to nodes |
| `ui/workbench/pages/scenario/ScenarioSchema.gd` | All-`static` reading of the schema's SHAPES — map, variant oneOf, const oneOf, tile pick — plus the skeleton a `+ add` inserts and the integer normalisation of a parsed document |
| `ui/workbench/pages/scenario/ScenarioBigInt.gd` | All-`static` lossless carrying of integers past 2^53 (a `u64` seed): scanned out of the text before parsing into marker strings, written back as bare digits, edited as a validated digits-only field |
| `ui/workbench/pages/scenario/ScenarioRefusals.gd` | All-`static` parse of the server's `"<path>: <reason>"` lines and the path-prefix test |
| `WorkbenchScenarioHost.gd` | `Main`'s end of the `scenario_request` and `pick_tile` services: the request table over the query drain and the one-shot map-pick latch |
| `tools/workbench_scenario_chapter.gd` | The Scenario page's chapter of `workbench_preview` (fixtures in `tools/fixtures/scenario_schema.json` — the server's own `scenario_schema()` output — and `scenario_doc.json`, a checked-in scenario) |
| `tools/scenario_live_probe.gd` / `.tscn` | The one scenario harness that needs a live server: the four verbs and the in-game world swap (see "Load swaps the world under a running client") |
| `src/config/tuning_manifest.json` | What is tunable: per config kind a `kind`/`label`/`env_var` and rows of `{pointer, label, type, min, max, step, default, unit?, hint}`, plus optional `tables` (see "Tables in the manifest") |
| `tools/workbench_preview.gd` / `.tscn` | PNG preview harness for the surface (see `harness-menu-workbench.md`) |
| `tools/workbench_shell_budget.gd` / `.tscn` | The decomposition guard — see "The shell cannot grow" |

## The shell cannot grow, and that is enforced

`Hud.gd` reached ~9,850 lines and `Inspector.gd` ~6,500, both one reasonable-looking method at a
time, and both needed a decomposition arc to undo. The Workbench is shaped so the same accretion has
nowhere to land:

**Adding a page is one registry row plus one file under `pages/`.** There is no shell edit in that
list. `WorkbenchShell` reads `script` out of a `WorkbenchPages.PAGES` row and instantiates it, so it
never names a page, never imports one, and has no reason to gain a line when the surface gains a
page. Everything else follows from that: a feature belongs to a **page**, shared drawing to
**`WorkbenchWidgets`** (state threaded in as PARAMETERS — a back-reference to the shell or a page
turns a shared layer into a second coordinator), and every label, glyph and number to
**`WorkbenchVocab`**. A page that grows gets its own sub-controllers under `pages/<id>/`; it does not
get more methods.

`tools/workbench_shell_budget.gd` fails on three things: the shell exceeding its line budget, the
shell naming a page, and a registry row whose `script` is missing or does not extend `WorkbenchPage`.
The middle one is the real invariant and the budget is its proxy. **When the budget trips, the answer
is to extract — to a page, a widget or the vocab — never to raise the number.** The third exists
because a typo'd path degrades *silently* to the placeholder: the rail entry still renders, the click
still works, and the page is simply never built.

## A page reaches its collaborators through named services, not the shell

A page never holds a handle back to `WorkbenchShell`. It is *given* a `StringName → Callable`
dictionary and reads entries by name; the shell stores it and hands it on, and does not know which
page uses which service. `Main` supplies five today (names are consts in `WorkbenchVocab`):
`send_command` `(String) -> bool`, `append_log` `(String) -> void`, `new_game` `() -> void`,
`scenario_request` `(kind: String, args: Dictionary, on_reply: Callable) -> bool` and
`pick_tile` `(on_pick: Callable, on_cancel: Callable = Callable()) -> bool`. The last two are the
Scenario page's: `scenario_request` sends one of the four scenario verbs over the query bridge and `Main`
(through `WorkbenchScenarioHost`) calls `on_reply(reply)` when it lands, answering `false` with no
server; `pick_tile` arms a one-shot map pick, answering `false` with no map.

**`append_log` lands on the event dock's System channel** (`R`), as a `HudEventVocab.KIND_SYSTEM`
event labelled `Workbench` — not as a command echo, which `HudEventVocab.IGNORED_KINDS` drops
outright. A page's status line reports a state change the surface made on the designer's behalf; the
command *receipts* `send_command` generates are the echoes, and they take the echo default.

**`send_command` answers `bool` so a page can tell "sent" from "there is no server"** — that
distinction is what lets the tuning page abandon an Apply *before* asking for a new game, instead of
starting a fresh world on overrides that never reached the server. `WorkbenchPage.service(name)`
always returns a `Callable` — an invalid one when the service is absent — so a page has exactly one
thing to check.

That indirection is what keeps the "no shell edit" property true for capabilities as well as pages: a
future page needing something new adds a service name at the `Main` end and reads it at the page end,
with nothing in between to change. **A page must degrade when a service is absent rather than
assume it** — the preview harness runs with no server at all, and a page that crashes without one
cannot be iterated on.

## The pinned footer is a region, not a feature

`WorkbenchPage.build_actions()` returns a `Control` or `null`, and the shell parents it **below the
scroll, outside it** — so a page's actions stay on screen however long its body is. The shell learns
nothing about what it parented. The hairline above the region hides for a page with no actions, so an
empty footer draws no chrome.

It is a separate method rather than a region of `build()` because the two live in different parents:
a page's body is scrolled content, its actions are chrome.

**A page is PARENTED before it is built.** `show_page` adds the page to the host and only then calls
`build()` / `build_actions()`, both once-only across reopens. The order is the contract because it is
what a page author will assume: a page that reaches `get_tree()`, `get_window()`, or an
ancestor-derived size or theme while orphaned gets null and engine defaults **with no error**, which
is a failure that shows up as a mis-laid-out page rather than as a crash.

## `reset()` means "drop what the WORLD gave you"

The shell calls `reset_pages()` from `Main`'s per-world reset, so a page's state does not outlive the
world it described. That is the whole scope of the hook: **snapshot-derived state**, not everything a
page holds.

`EquipmentPage` and `KitsPage` are the ordinary case and show what the hook is for: the parsed config
each holds is the ENDED world's, so both drop it. What it buys is **the gap** — a world boundary is
not a frame, and between `reset_pages()` and the next snapshot a page that kept its state would render
the dead world's tunables as though they were the new one's. The page re-seeds from that next frame
either way; the point is that it says nothing rather than something wrong in between. The config is
re-sent only on a world rebuild, which is what makes "indefinitely" rather than "for a frame" the
alternative.

`ConfigTuningPage.reset()` is therefore a **documented no-op**, and the exception is the load-bearing
part. Its state is the designer's intent and the server's staged file — neither belongs to the world,
and a New Game is precisely what `Apply` just asked for. Wiping the page there would blank the panel
one frame after the restart it requested, which is the "clean rows, staged server" divergence below
reached by a different road.

## Edited is not the same as sent

Each row tracks **two** values: what it reads now, and what the server was last told (`sent`, seeded
to the manifest default). One flag cannot express the states that matter, and collapsing them
produces a surface that contradicts the sim:

- edited but unsent → `Apply` is live
- sent and unchanged → `Apply` is dead, but `Revert all` must stay live, because the server is still
  holding a file
- **a row typed back to its default after being applied** — clean by every row-level test, while the
  override is still staged. With one flag the page reads "no overrides", disables both buttons, and
  `clear_config_overrides` — reachable only through `Revert all` — becomes unreachable while the next
  New Game still boots on the old value.

**The patch includes a row that is off its default OR whose `sent` value was** — the channel has no
"unset", so a returned-to-default row has to be written back **explicitly** or the server's deep
merge keeps the stale value. Rows never touched still stay out, which is what keeps the payload
sparse and the client's carried defaults safe.

`workbench_preview`'s `_assert_staged_survives_un_edit` pins both legs.

## The surface's width is an OFFSET, never a `size`

The shell is anchored `PRESET_LEFT_WIDE` — left and right anchors equal, top and bottom **not** — so
its height comes from the anchors and only its width is the surface's to set. `_emit_reserved_width`
sets `offset_right`, and the damage a `size` write does is **vertical**: `size` is a `Vector2`, so
`size.x = w` also writes the current — minimum-size-clamped — `size.y` back as an explicit bottom
offset, pinning a height the anchors are supposed to stretch. Horizontally the two agree, which is
what makes this easy to miss — `set_size` recomputes `offset_right` to the same number the offset
write sets, so the width looks right while the height quietly stops stretching.

`Control` warns on any `size` write under unequal opposite anchors ("will have their size overridden
after `_ready()`"), which `Main` trips because it hides the surface from its own `_ready`, before the
deferred callback that clears the warning runs. That warning was the only symptom.

`Main` and `workbench_preview` seed the surface through the same offset, so drag-resize, the
show/hide toggle and construction all move one number. `workbench_shell_budget` asserts the shell's
source carries no bare `size` write, because the failure is otherwise invisible: a revert leaves the
rendered width correct and every existing assertion green.

## A hidden Workbench ingests nothing

`update_snapshot` caches the newest frame **by reference** and skips the fan-out while the surface is
hidden, replaying on show — the same contract `Inspector` needed and got retrofitted
(`inspector-panels.md` → "A hidden Inspector does not render"), applied here from the start. Two
clauses carried over deliberately: the cache holds the frame by reference (deep-copying would cost
exactly the work the gate saves), and `_hidden_frame_pending` is discharged **only by an actual
fan-out**, never by a skip — clearing it on a skipped frame is what made the Inspector's first
version open on stale panels.

Anything that ACCUMULATES must stay above the gate. Nothing on the surface does today; the test for
a new one is not "is it cheap" but "is it reconstructible from the next full frame?"

**The fan-out is at the ACTIVE page only, so `show_page` catches the new one up from the cache.**
Without that, a page activated between two frames sits on its empty state until the next one — and
frames arrive on turn resolution and world-mutating commands, with no heartbeat, so "open the surface,
click a page" means *the rest of the turn*. `ConfigTuningPage` consumes no snapshot, so `EquipmentPage`
was the first page able to show the gap, and it showed it as a page reporting that the world had sent
nothing. The replay is the same shape as the visibility one — cached frame, `full_snapshot = true`,
skipped while hidden, and `_hidden_frame_pending` left alone — and it is **coordinator fan-out, not
page knowledge**, so the shell still names no page. `workbench_preview`'s
`_assert_equipment_catches_up_on_page_switch` pins it by feeding a frame while a *different* page is
active and then switching.

**A page's own ingest gate has to admit that replay**, which is what the "or I am holding nothing"
clause in `EquipmentPage.apply_update` is for — see the next section.

## Presence is not a change signal, on this surface either

**Every baseline key rides every merged delta.** The decoder builds a merged frame as a shallow
duplicate of the cached world and overwrites it with the delta's keys, so `snapshot.has(key)` is true
on every frame whether or not anything moved; `changed_sections` is the manifest, and it is **absent
on a full snapshot, meaning everything changed**. `SnapshotSections.gd` carries the general rule and
`Main` already gated the kit roster this way — the equipment page's first cut did not, and re-parsed
the whole config and rebuilt its groups every turn, on a document that changes only when the world
does.

The gate a snapshot-reading page wants is therefore **"the frame carries it AND (the manifest says it
changed OR this page is holding nothing for it)"**. The second clause is not belt-and-braces: a
replayed cached frame (above) reports the section unchanged, so a `changed`-only gate would leave a
freshly-switched-to page permanently empty, and the same clause is what re-seeds a page after
`reset()`. The four cases it has to cover are the first full snapshot, a steady delta, a
replay-or-post-reset, and a world rebuild.

## Tables in the manifest

A kind may carry `tables: [{pointer, rows: [{id, label, defaults}], params}]` for rows of a config that
share one list of parameters. `ConfigTuningPage` draws each table row as its own group, headed by the
row's `label`, after its kind's group. Each entry of `params` becomes a parameter row whose pointer is
`<table pointer>/<row id><param pointer>` and whose default is the row's `defaults[<param pointer>]`.
Dots, Apply, Revert and patches treat it like any other parameter. A new row of such a config is a
manifest row and no GDScript. Every table row carries the same parameter labels, so a harness finds one
by its pointer in the page's `_rows`.

## A row that does not fit swells the whole column, silently

Parameter labels have autowrap **off**, so a long one raises its row's minimum width; the
`ScrollContainer` grows its child to that minimum, and the content column widens past
`SURFACE_WIDTH` and draws over the map. It looks like a slightly wide panel, not a broken row —
which is why it is asserted rather than eyeballed: `workbench_preview` measures the content column
against `SURFACE_WIDTH - RAIL_WIDTH - 2 * CONTENT_PADDING` across every manifest row, and per row
checks for wrap, clipping, and disappearing under the scrollbar.

So **a new manifest row is not done until that assertion has run.** The lever when it trips is the
label text or `CONTROL_WIDTH` — the number fields hold at most six characters, so control width is
usually where the slack is.

> **AND IT HAS TRIPPED, ON A RENAME RATHER THAN A NEW ROW.** `38d78625` widened one label to
> `Forage throughput (bare-handed)` and the harness went red — `content column is 15.0px wider than
> the surface allows (375.0 > 360.0)` — and stayed red on `main`. The qualifier was already in that
> row's own `hint` ("Biomass one BARE-HANDED forager can take per turn"), so the label went back to
> `Forage throughput` and nothing became unreachable.
>
> ⛔ **THE MESSAGE NAMES A ROW AND THE PER-ROW CHECKS ALL PASS, WHICH IS NOT A CONTRADICTION** — and
> it cost four probes to see why. The column check measures the `ScrollContainer`, whose minimum is
> its child's **plus the vertical scrollbar**, and the section `PanelContainer` adds its own chrome
> around the row inside it. Measured at the failure: widest row `343`, section panel `367`, scroll
> `375`, against a nominal `360`. So the budget a label spends against is **not** the nominal — it is
> the nominal less the section chrome and the scrollbar, and a row can be comfortably inside its own
> limit while the column is over. Read the chain, not the row.
>
> **The whole budget is hostage to the single longest label**, since the label column has no width of
> its own — it is whatever the widest one needs. After the revert the widest row has **24px** of
> slack, which is what the next long label spends.

**Every page owes the same measurement, and the column check is the part that transfers.** The
per-row checks above are shaped around a parameter row; `_assert_equipment_fits` is the config pages'
version, measuring the same content column and then walking every label the page draws with autowrap
**off**. It takes the page as a PARAMETER and both pages are asked, because the config's shape is the
sim's to choose: the roster and the gear blocks nest differently and reach different widths, so
measuring one says nothing about the other. The labels are of two kinds, and the lever differs by kind:

- **A block's own name** — `items`, `kits[0]`. The only non-wrapping label the config tree
  draws, and short by construction (a config key, or a key plus an index). Every other line the tree
  draws is a caption, including the VALUE column, which wraps *inside* its fixed
  `WorkbenchWidgets.CONFIG_VALUE_WIDTH` rather than widening it — so an unvetted config's long value
  costs a second line instead of pushing the column over the map.
- **The group headings `build_group` draws.** `WorkbenchWidgets.build_section_label` sets no
  `autowrap_mode`, so a heading is measured like anything else — and a caption is not an option for
  one. **The lever there is the heading text itself**, in `WorkbenchVocab`.

So the count the assertion prints is headings plus block names, not rows: a reader matching it against
what is on screen will find it far smaller than the number of lines.

## A new glyph must be RENDERED before it is trusted

The bundled font does not cover every symbol, and an uncovered one does not fail — it draws as a stub
a couple of pixels tall. That is unreadable precisely where the glyph is all there is: the
**collapsed rail**, where it is the only thing identifying an entry. `≡` (U+2261) and `⌁` (U+2301)
both shipped that way and were caught in `workbench_preview`'s collapsed-rail frame. Check a new one
there the same way.

**Coverage is not the only way to fail that frame, and the second way looks identical.** The Kits
page's first pick was `▤` (U+25A4), a fully covered glyph that draws its horizontal rules cleanly at
30px — and in the collapsed rail, at `FONT_SIZE_GLYPH` in `INK_DIM` under the project's fractional
canvas scale, those rules smear into a solid block indistinguishable from tofu, sitting next to
Equipment's `▣`. So the test is legibility in the SHIPPED frame, not presence in the font: a glyph
carrying hairline strokes is the shape to avoid, and `◧` (U+25E7) — same square family, no fine
detail — is what shipped. A font-level probe (`Font.has_char`) answers `false` for every one of these,
including the ones that demonstrably render, because the rail draws through TextServer's system
fallback; it is not a usable check.

## The two config pages PRINT the config; they do not describe it

Equipment and Kits between them render the sim's whole effective `EquipmentConfig`, which rides the
wire once per world as `SubsistenceSection.equipmentConfigJson` — a `serde_json` string, decoded onto
the frame as `equipment_config_json` — and is parsed by each page with `JSON.parse_string`. **Neither
page names a field.** The tree under every entry is walked blind by
`WorkbenchWidgets.build_config_object`: a scalar is a row keyed by the config's own spelling, an object
is a named block with its children indented, an array of scalars is one comma-joined row, an array of
containers is one block per element keyed `kits[0]`, and an empty object or array says `—`.

**The whole design is one property: a field added to the config appears here with no client edit, and
a renamed one renames itself on screen.** The page this replaced listed the fields by hand, and a
hand-written list fails in the one direction that is invisible — a renamed key simply stops drawing,
leaving a page that looks entirely correct. That is not hypothetical: the gear blocks were being
renamed in a parallel branch while this was written.

**The split between the two pages is the ONLY config knowledge the client holds**, and it is two
consts in `WorkbenchVocab` (`CONFIG_KITS_KEY` / `CONFIG_DEFAULT_KITS_KEY`) with a comment saying so.
Kits draws those two; **Equipment is defined by subtraction** — "every other top-level entry, whatever
it is" — so a fourth gear block lands there by construction. Only a restructuring of the config's TOP
LEVEL reaches any client file.

### The ONE exception: the Kits page promotes an entry's name into its title

`kits[0]` is a coordinate, not a name. So the Kits page composes each roster block's title out of the
entry's own `display_name` and `id` — `Stalking kit (big_game)` — and then hides **only the rows the
title consumed**. The two key names live beside the partition consts in `WorkbenchVocab`
(`CONFIG_KIT_DISPLAY_NAME_KEY` / `CONFIG_KIT_ID_KEY`) and are the only other config knowledge the
client holds.

**It is bounded, and the boundary is the whole point.** Promotion is a re-rendering of two values the
page was already drawing, not a statement about which fields a kit has: every other key in the entry
still goes through the blind walker, so a field added to a kit definition tomorrow arrives with its own
row and no edit here. The moment a third key is added because it "should be shown", that distinction
is gone and the page has a whitelist.

An entry can be edited into any shape, so the page **degrades rather than assuming**, and each case
suppresses only what it used: both keys → `display_name (id)`, both rows gone; `display_name` alone →
the name, `id` untouched; `id` alone → the id; neither → the walker's own `kits[N]` with the whole
entry still in the body. A value that is not a non-empty string is not promotable at all — a config
carrying a number under `id` falls to the next case and **keeps the row**, since suppressing a key the
title could not carry would hide it and say nothing in its place.

**The seam into the shared layer is two parameters, and `WorkbenchWidgets` learns nothing from them.**
`build_config_block(name, object, depth, skip_keys)` is public precisely so a page may have a better
name for a block than the walker can derive; `build_config_object`'s `skip_keys` applies to THAT
object's own keys and is deliberately not passed down the recursion, since a caller suppressing `id` at
the top has said nothing about an `id` three levels in. The page decides both; the widget only honours
them.

Two consequences worth stating because they are easy to undo:

- **The keys are never prettified.** `starting_durability` is drawn exactly like that, because the
  reader's next move is to search `equipment.json` for the string they just read. A title-cased
  rendering would break that and read as an improvement.
- **There is deliberately no rule skipping `_`-prefixed keys.** The wire carries the serialized
  STRUCT, so `equipment.json`'s `_comment` blocks never reach the client; a guard against something
  that cannot arrive is dead code, and this repo has no shipped saves to need one.

`workbench_preview` pins the property rather than the pictures. The fixture carries a field inside a
real gear block (`wear_per_turn_carried`), a whole top-level block (`windbreak_kit`) and — **because
the Kits page is the one that got an exception** — a field inside a roster entry (`morale_bonus`), all
three named by **no shipped GDScript**, and `_assert_the_pages_print_a_config_no_script_names` asserts
each renders with its own value, plus a scan of the four shipped scripts confirming none of the strings
appears in any of them. The kit one is not decoration: the other two both live on the Equipment page,
so before it existed a `KitsPage` simplified down to a fixed jobs+uses body would have passed every
assertion in the file. It is the only thing standing between this design and a hardcoded field list
creeping back, and it was sabotage-verified against exactly that (an allow-list in the renderer fails
it alone, naming the key it could not find, with the other nine assertions green).
`_assert_the_kits_page_titles_each_entry_by_its_own_name` covers the promotion itself over all four
title cases, asserting that the promoted rows leave the body and that nothing else does — and the
fixture carries an ANONYMOUS roster entry for no reason but to keep the `kits[N]` fallback reachable,
an unreachable branch reading exactly like a covered one.
`_assert_the_pages_partition_the_config` covers the other half — that the roster is on Kits and NOT on
Equipment, and a gear block on Equipment and NOT on Kits — which no frame can carry, since each page
renders a plausible tree of config keys and the claim is about the *other* page.

The live kit state a band resolves to is **not** here. It belongs to the Band panel, which already has
it, and drawing a roster's fresh tiers a centimetre from a band's worn ones in identical units was a
standing invitation to read one against the other.

## The tuning manifest is curated, and its patches are sparse

The manifest is a **hand-picked list of levers, not a generic JSON tree editor**, for two reasons.
The command channel is one-way — `CommandBridge.send_line` answers transport success, not a server
reply — so the client cannot ask what the current values are and must carry its own copy. And a
designer looking for `regrowth_rate` should not have to scroll 33 flora species to reach it.

**A parameter the designer did not touch never appears in the payload.** That is what makes the
carried copy safe: the server's real values always win, so manifest drift can only ever stale a
*displayed hint*, never the running simulation. The drift is still caught — one manifest, two
readers: a `core_sim` test resolves every pointer against the shipped config and asserts the declared
`default` **equals** the shipped value, so a retuned config or a renamed key fails CI instead of
quietly rendering a wrong hint.

The restart-scoped contract is stated **on the surface** (the standing banner), not only in a doc:
someone who edits a value and watches the running world not change must not have to read this file to
find out why.

The manifest's `fauna` kind (`FAUNA_CONFIG_PATH`, server `ConfigOverrideKind::Fauna`) carries the two
`drives` levers of the roaming skills: `/hunt/drive_engage_gain` (0.5, 0-2) and
`/hunt/drive_full_head_count` (100, 10-600). The kind list is the manifest alone; no GDScript keeps its own.

The manifest's `diplomacy` kind (`DIPLOMACY_CONFIG_PATH`, server `ConfigOverrideKind::Diplomacy`, proto
`CONFIG_OVERRIDE_KIND_DIPLOMACY = 18`) carries the seven `/word/*` levers of a people's word
(`diplomacy.md` → "A people's word"); the goodwill keys are not in it.

## A number field gives up keyboard focus itself, because the map cannot take it

The map is not a focus-taking `Control`, so a click on it never moves GUI focus: a `SpinBox`'s
`LineEdit` that was left focused swallows every later key, game hotkeys included. The Apply and Revert
buttons are `FOCUS_NONE`, so they do not take focus either. `WorkbenchPage` (the base class, not the
shell) owns the release: its `_input` — not `_unhandled_input`, since the map consumes clicks —
releases the focused number field on a mouse press outside that field's rect and on Enter or
Escape. A click is never marked handled, so it still acts in the game; an Escape that released a
field IS marked handled, so leaving a field does not also open the pause menu.
`release_field_focus()` calls `SpinBox.apply()` first, so the typed text is committed before focus is
dropped; `ConfigTuningPage._on_apply_pressed` and `_on_revert_pressed` call it before acting.
`workbench_preview._assert_number_field_gives_up_focus` pins each path (sabotage-verified).

## The Scenario page — a form generated from the schema, a file as its only state

Spec: `docs/plan_scenarios.md` §2.11; the server's verbs and schema contract are
`.claude/rules/core_sim/scenarios.md`.

**State is the FILE and nothing else**: the open `path`, the parsed document (`JSON.parse_string`
keeps key order), and `_saved_canon` — what the server last read or accepted, in the form the page
would write it back. The server-provided schema and file list ride beside them but belong to the
server, not the world. The page consumes no snapshot and **`reset()` is a documented no-op** for the
reason `ConfigTuningPage`'s is: the file is the designer's, `Load` rebuilds the world FROM it, and
wiping it on the epoch change `Load` itself causes would blank the page a frame after the world it
describes appeared.

**The dirty check compares canonical forms, not raw text.** `JSON.parse_string` reads every number as a
float and `JSON.stringify` writes `5.0` for one, which the server's `u32` fields refuse (measured: a
probe that stringified a parsed file was refused with `invalid type: floating point 8.0, expected u16`).
`ScenarioSchema.normalize` makes every `integer`-typed node an `int` on load, and the saved text is
`JSON.stringify(doc, "  ", false, true)` plus one trailing newline — `sort_keys` OFF, so the file's own
key order survives. A freshly read file is therefore clean (a chapter assertion pins it).

**An integer past 2^53 must not pass through a double.** `JSON.parse_string` would turn a full-range `u64` seed
(`14083920937384765431`, the shape of a random-seeded export) into `9223372036854775807`, so open -> Save would change
the world. `ScenarioBigInt.protect` scans the TEXT before parsing (skipping strings) and replaces each integer literal
whose magnitude exceeds 2^53-1 with a marker string carrying its digits; the document holds that string and
`restore` turns `"<marker>digits"` back into bare digits on serialization, so the literal survives byte-exact. The
form draws a marker as a digits-only text field validated on each keystroke against the node's `minimum`/`maximum` and
`u64`/`i64` (an invalid entry is tinted and not written); ordinary integers never touch any of this.

**The form is walked blind** (`ScenarioForm` + `ScenarioSchema`). Nothing names a scenario key; each
schema node is drawn by its SHAPE, keyed by the file's own spelling. Properties draw required keys first
(in `required`'s order — the loader struct's field order; the schema's `properties` are alphabetical),
then optional ones. A key present in the document but absent from the schema is drawn read-only with a
`not in schema` caption and a remove, so the form never hides part of the file.

| Schema shape | Control |
|---|---|
| object | collapsible block; top-level blocks start open, deeper ones closed |
| required key | always drawn, no remove |
| optional key present / absent | its control plus `×` that removes the key / a `+ key` button inserting the skeleton |
| string / integer / number / boolean | LineEdit / number field honouring `minimum`/`maximum` / CheckBox |
| `oneOf` of `const` | OptionButton (a value the schema does not list is kept and shown) |
| `oneOf` of single-key objects | array `+ add` is an OptionButton of the variant keys; each item block is titled `key[i]  variant` |
| map (`additionalProperties` schema) | key/value rows, `×` per row, a key field and `+ add` |
| nullable holding `null` | `unset` and a `set` button |
| `x-pick: tile` (`[x,y]`) | two compact integer fields and a `pick` button |
| `x-pick-tile` (a key pair) | a `pick` button on the block header writing both keys |
| `x-pick: band` / `herd` | OptionButton of the ids the document declares, a null entry when nullable, and an undeclared current value kept as `value (not declared)` |

**The skeleton** of a schema is required keys only: `""`, the minimum (or 0), `false`, `[]` (a tile is
`[0, 0]`, from `minItems`), objects recursed, the first variant of a `oneOf`, the first `const`.

**The one piece of file-shape knowledge is where the declared ids live** (`WorkbenchVocab.DECLARED_BAND_ID_PATH`
/ `DECLARED_HERD_ID_PATH`), because the schema says "a band id" and not where bands are declared. A rename
of a declared id rebuilds the form when the field loses focus, not per keystroke (which would take the caret).

**Picks.** The pick is delivered **in addition to** the click's normal selection (`Main` connects `hex_selected`
and `WorkbenchScenarioHost.offer_hex` consumes it; the tile card opens beside the form). A second press of
`pick`, or Escape (`Main._unhandled_input` asks `cancel_pick` before any other Escape claimant), cancels, and
the page's status line reads `Click a hex on the map…` only while armed. **An armed pick also ends when the page leaves the
screen** — the page listens to its own `visibility_changed` (the Workbench hiding) and `tree_exiting` (a page switch
detaches it) and cancels through the service's second-arm-cancels rule, so no shell hook is involved.

**Collapse state survives a rebuild** (`_open`, keyed by path) and is cleared when a different file is opened.

**Refusals attach to a node.** A line splits on the first `": "`; the head is a path only if it is made of keys
and `[n]` tokens, so a `line L, column C` message and `<file>: …` go to the banner. An attached refusal
goes to the **deepest drawn node whose path is a prefix of the refusal's**, and every ancestor block is
expanded so it is visible. They stay until the next Save/Load reply, through edits and rebuilds.

**Load is live only when the page is clean and the file has been saved** — Load swaps the world for the file
on DISK, so the file on screen must be it. A new file (`New`, built from the schema's skeleton) is unsaved until
Save. Switching file or `New` while dirty takes a second press (the discard prompt), no modal. **`New`, the file list and the
discard prompt are disabled while a read, Save or Load is pending**, so a late reply cannot land on another document.

**Text fields release focus like number fields** (`WorkbenchPage.focused_text_field`), so a typed-in field
never swallows the hotkeys.

### Load swaps the world under a running client

`scenario_live_probe` drives the real `Main` against a live server: `load_scenario` bumps the world epoch
and publishes a fresh full frame, `Main._apply_snapshot` sees the new epoch on a FULL frame and runs
`_reset_per_world_state` (including `workbench.reset_pages()`), the loaded band appears where the file put
it, and the client takes a turn on the new world. No client change was needed; the probe pins it.

### Verification

`workbench_preview`'s Scenario chapter (`tools/workbench_scenario_chapter.gd`): a key and a whole section
invented in the fixture schema and named by no shipped script render with their values (sabotage-verified —
an allow-list in the walker fails it alone); the content column fits; refusals attach to the right node,
expand their ancestors and send unmatched lines to the banner (sabotage-verified with shortest-prefix
attachment); add / remove / optional-key / pick edits produce the expected document; the page degrades with
no services.

**Exports open as fixture targets.** `list_scenarios` also lists exported files (outside `core_sim/scenarios/`,
after the fixtures); the dropdown labels them `export · name.json` and keeps the real path as item metadata. Opening
one reads it, but the page's path becomes `core_sim/scenarios/<same basename>` (`WorkbenchVocab.SCENARIO_DIR_PREFIX`,
matching the server's fixture dir) and the document is dirty, since nothing is saved there — so Load stays
disabled until Save, and the footer says where it was opened from and where it saves. **An export whose basename already
exists as a fixture is never written over it**: the name field (prefilled with the basename) retargets the path as
the designer types, and Save stays off — with `<path> already exists` in the footer — until the target is free and a
valid file name.
