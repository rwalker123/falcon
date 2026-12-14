# Army view — UX prototype (#981, with #985)

The approved prototype for the order-of-battle redesign in `docs/plan_battles.md` → "The panel".
Each file is one artboard of the "Army view redesign (#981)" canvas
(https://claude.ai/artifact/HwjM7MKzoyhLwwPb3bqR7v — private to its owner).

**They are the canvas's source, not standalone pages.** Each `.dc.html` loads `./support.js`, the
canvas's own runtime, which is not in this folder. Read them for layout, wording and the behaviour in
each file's `<script>`; view them live on the canvas. Every number in them is a placeholder, and the
size names (Squad, Hundred, Thousand, Host) and level marks stand in for a faction's naming ladder.

The look is the default Ember theme, copied from fresh `ui_preview` frames of the Army tab as it stood
before the redesign.

| File | Artboard | What to try |
|---|---|---|
| `Main.dc.html` | 1 · Army tab (faction page) — read-only: soldiers / marching / learned figures, one row per army, one amber line per army with a problem, and the button that opens the full view | Pick **Nation at war (big)**: five armies, five rows, and the problems rolled up per army |
| `FullView.dc.html` | 2 · Order of battle, full screen (B) — top bar with the problem stepper and March on… / Recall…; the whole tree, folding, pan and zoom; the "+ New …" slot under the selected unit; the detail column with the ⋯ menu and two tabs | **Tribe · knows the Ten**: select the guard and read the greyed slot. **Nation at war (big)**: step through the short Squads, unfold, Fit |
