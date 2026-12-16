# Guard stations — UX prototype (#983)

The approved prototype for stationing a guard's units at any member band of its government. Each file is
one artboard of the "Guard stations (#983)" canvas
(https://claude.ai/artifact/SSGyyUzn96Ka61xT2z9bJw — private to its owner).

**They are the canvas's source, not standalone pages.** Each `.dc.html` loads `./support.js`, the canvas's
own runtime, which is not in this folder. Read them for layout, wording and the behaviour in each file's
`<script>`. Every number in them is a placeholder, and the size names (Squad, Hundred, Thousand) stand in
for a faction's naming ladder.

**Stationing lives in the order of battle.** A unit is stationed from the full view (the army view, #981):
select it, press **Station…**, pick the band. The tribe page only shows where the guard stands. A list of
units does not scale to a big guard; the list of a government's bands does, and the order of battle
already folds the units.

| File | Artboard | What to try |
|---|---|---|
| `Main.dc.html` | 1 · Tribe page — the Guard box says where the guard stands (amber while a unit walks) and opens the order of battle; each Defence box gives the soldiers stationed there, or the unit on its way | **3 units, one walking to Duskmere**, then **End turn** until it arrives |
| `Station.dc.html` | 2 · Order of battle — each box says where its unit stands; the selected unit's **Stationed at** row and its **Station…** command, which lists the government's bands (soldiers and militia there now, the walk in turns; the band it already stands at greyed) and warns when a band is left with only its militia | Select **4th Squad**, **Station…**, pick Ashby. **City guard · 100 units**: select a Hundred and station all ten at once |

A walking unit defends no camp on the way; picking the band it came from again cancels the walk.
