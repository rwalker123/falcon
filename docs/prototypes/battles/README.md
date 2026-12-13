# Battles — UX prototypes

The interactive prototypes for `docs/plan_battles.md` (#850), kept here so they outlive the design
session. Each file is one artboard of the "Battles prototypes (#850)" canvas
(https://claude.ai/artifact/5AYosyC3PChEwsFBLF1KdC — private to its owner).

**They are the canvas's source, not standalone pages.** Each `.dc.html` loads `./support.js`, the
canvas's own runtime, which is not in this folder — opened directly in a browser they will not run.
Read them for layout, wording and the fight logic in each file's `<script>`; view them live on the
canvas. Every number in them is a placeholder chosen to make the screen react, not a tuned value.

The band panel is copied from a fresh `band_panel_preview` frame in the default Ember theme. The
Warrior card drops its kit picker — the Defence ↔ Attack slider decides which weapon each fighter
takes — and its additions are the only intended differences.

| File | Artboard | What to try |
|---|---|---|
| `Main.dc.html` | 1 · Warrior card — the army's Defence ↔ Attack split, *Militia when attacked*, and a **TOE** (table of equipment) link for each, opening a panel beside the band panel | Drag the slider: the Army TOE moves spears to the defence rows. Set Clubs to 2 and Militia to All: the card line turns amber and the Militia TOE says who hides. |
| `Battle.dc.html` | 2 · Battle at the camp — the brawl: the zoomed battle view, the battle panel (the formation: one line per group holding a position, with a strength bar and its break tick, a broken badge (✕), a Pursue icon toggle (») and one order — each icon with a hover tooltip; stances and weapons behind the TOE link), the round log in the **event dock** on its Battles filter, and **Flank** round the north-west hex while the militia pins the attacker | **Preset: raiders, try a flank** — end the turn on Hold, then start again with the Army on Flank. With Militia None, nothing pins them and Flank is greyed. **Preset: wolves** — spears against beasts, and a pack that sniffs round the camp, leaves, and outruns pursuers. |
| `Facing.dc.html` | 3 · Facing — a rules explorer for "Facing: where a flank is": no fighting, only geometry. Place groups on a hex map, turn them, and read off front, flanks and rear, open and covered sides, who strikes whom, encirclement, and where **Flank** would go | Presets: **A line of three** (only the ends have open flanks), **Front and rear**, **Encircled**, **Camp and wolves** (then *Move it there*). |
| `Field.dc.html` | 4 · A big battle — "The field: who is in a battle": three raider groups, your groups spread up to ten hexes away, the hexes the enemy reaches shaded, and the battle panel's three lists (*In the battle*, *On the way*, *Could join*). Each group marches at its own pace and strikes at its own reach. Geometry only, no fighting | Set Ashfell and Duskmere to **March** and end turns: each joins on a raider's flank, and Raiders 3 arrives on your rear. Add the road and Duskmere comes a turn sooner. Turn on **Later era**: the guns and the air wing can strike from where they stand, so they offer **Support** instead of March. |

**The fight logic in `Battle.dc.html` mirrors `combat::resolve_fight`'s shape** — the hard gate
`max(0, attack − defense)`, blows spread over a side by headcount, units down from damage against
durability, the killed share — with the person (attack 1, defence 1, durability 20) and the grey wolf
(attack 3, defence 3, durability 20) at their shipped values. The weapons' battle values, the
militia's lower values, the break points, the stray share and the flank cuts are prototype levers; a
spear's attack against beasts is the hunting spear's shipped 20 (12 for the militia). A round is
*exchanges per round* exchanges; a turn runs *rounds per turn* rounds.

`canvas.json` is the canvas layout (board positions and titles).
