# A city grows out of a tribe — build spec (#865)

Design decisions: the #865 comment of 2026-12-08. Arc: #858. Design home for the four levels:
`docs/plan_labor_at_scale.md` → "Leaders: four levels of orders" (its "3. City orders" section is
rewritten to match this file in the same PR). Prototype: `docs/prototypes/labor_at_scale/City.dc.html`
(it says *quarter* and *ruled by*; the game says **ward** and **Mayor**).

Out of scope, each its own issue: trades (#866), great works (#867), rations and who eats in a
shortfall (#868), provinces (#947), contact wearing trails (#948).

---

## 1. What a city is, in this slice

- **A layer on top**, as the tribe is on its bands. Every band keeps its larder, bench, leader and
  rows; the tribe keeps its works, levy and scouting range. The city adds: who its wards are, its
  Mayor, shared stores, wards that stay put, and its titles on screen.
- **The city and its tribe are the same bands.** There is no band half in, half out.
- **The seat** is the band the city is led from: its largest chiefed ward (a lone band: itself). The
  seat's leader is the **Mayor** (Hierarchical) or the **city assembly** (Egalitarian), the same person
  promoted, as the tribe promoted a chief, and is the city's tribe's leader too.
- **A ward** is a band of the city's people, on the city's gathering place, in touch with the city, and
  **linked to it** through other wards by the food-sharing link test: inside the free reach (5 in a
  tribe), or along a trail or road (6 / 10 / 16). Linked is re-read each turn; a road that decays drops
  a ward out (`WardLeft`), and it leaves the city's tribe with it.
- **A city needs a leader.** A lone band with no chief never forms one (as no tribe forms without one).

### The tribe splits when the city forms

- **The bands that join the city keep the tribe**: its `TribeId`, name, works and levy.
  `resolve_matches` is told the city's side keeps the id, whatever the member counts.
- **The bands left out are cut off.** While a city stands, a pair across its edge (one ward, one not)
  is **not close for grouping** — its points bank is untouched, so nothing is lost. Two or more left-out
  bands that are close and chiefed form their own tribe under today's rules, named after their largest
  band; a single one is a lone band. Feed: today's `TribeBandLeft` lines and a `TribeFormed` line.
- **Leaders follow the split** by today's rule: each side's leader is its largest chiefed band's chief.
- **When the city falls,** pairs across its old edge count again, and the existing rule for two tribes
  on one gathering place merges them once their banks are full.

### Joining after the city forms

- **The bands there at forming join at once.** A band that is following a migratory herd (holds a
  `move_with_herd` hunt row) is not one of them.
- **Any later band** of the city's people that is linked and stays put starts a clock:
  - after `city_join_offer_turns` (opening **5**) the player is offered "Greyfen can join Reedwater:
    Join now · joins in 5 turns unless it moves" (turn orb; command `city_join <faction> <band>`);
  - after `city_join_auto_turns` more (opening **5**) it joins.
  - Moving, losing the link, or taking up a migratory herd resets the clock. **A band following a
    migratory herd never joins.** The only way to say no is to move.
- A band split off a ward is a newcomer and goes through the clock.
- AI factions take the automatic join; they do not accept offers.
- Wire: `cityJoinTurns:uint` (turns on the clock, 0 = none), `cityJoinOffer:bool`,
  `cityJoinTarget:ulong` (the city's id).

## 2. Forming, and the city row

- **The city row counts the would-be wards** (Ray: "whoever would become part of the city when it forms
  is counted"). `advance_settlements` resolves a tribe's stage over all members as today; when that
  lands on a row at or above `city`, it re-checks the city row over **each linked group** of the tribe's
  members (herd-following bands excluded), and falls to the highest row below `city` if none passes.
  Village and town are unchanged.
- **A city forms** the first turn a linked group meets the city row (the largest such group, if more
  than one) and no city stands on that tribe.
  `advance_cities` (new, Population stage, `.after(advance_settlements).before(advance_tribe_levy)`)
  creates it. The existing `SettlementStageReached` line ("The Reedwater tribe becomes a city") is the
  announcement; it is **not** re-fired while the city stands, so a stage that dips and recovers inside
  the grace says nothing.
- **Name:** the tribe's name without its " tribe" suffix (a lone band: its own name). Fixed at
  forming, as the tribe's is.

## 3. Decay

- **The city holds while its wards meet the city row.** Each turn they do not, a counter rises; a turn
  they do resets it. At `city_decay_grace_turns` the **city layer comes off**: the tribe (if the bands
  are still close) and its bands remain exactly as they are. Feed line: "Reedwater is no longer a city".
- **Its buildings stay** and decay under their own upkeep, as any unkept improvement does.
- **Lever:** `leadership_config.json` → `city_decay_grace_turns`, opening **20**, validated `>= 1`,
  Workbench row. A playtest dial.

## 4. Stores

The store's `owner` stays a band; ownership does not move. What the city changes is **who may use it**.

- **A ward uses every city store**: any store owned by a ward of its city that lies within `reach_tiles`
  of its owner ward. A band outside a city uses its own stores as today. When the city falls the rule
  stops applying — nothing to undo.
- **One seam:** `owned_stores_in_reach` gains the city's ward set; every reach function already goes
  through it (`stores_in_reach_of`, `reachable_stores`, `reachable_food`, the draw and the deposit).
  Order: the ward's own stores nearest first, then the other wards' by distance from the ward.
- **Deposit:** a ward's new storable arrivals go into city stores in that order, up to room.
- **Draw:** a ward's meal draws from city stores in that order. When the stores cannot feed every
  ward, wards draw in `BandId` order. Rations (#868) replace this: the city decides how much each ward
  gets from the granary, and may withhold food from a ward at its own risk — a ward left short by it
  turns against the city.
- **Readings are a head-count share.** Wherever a ward *reads* city stores as its food — the chief's
  food order, the runway, the fertility reserve, the chief proposals — it counts
  `city_store_food × ward_people / city_people`, not the whole granary (Ray, 2026-12-08). Without this
  every ward's chief counts the same granary as its own and every food order undershoots.
- **Tether, stage and capture** read stores as today (contents count once, at their tile).

## 5. Wards stay put

- `move_band` is refused for a ward: "Greyfen is a ward of Reedwater — a city does not move."
- A follow-the-herd row (`LaborTarget::Hunt { move_with_herd: true }`) is refused at `assign_labor`
  for a ward, and a ward holding one when the city forms has it switched to a plain hunt row.
  `follow_hunted_herds` skips wards.
- `sim_ai` issues `move_band`; a refusal is already a normal outcome for it. Parties (scouts, hunts,
  trade) walk out and back as today.

## 6. Titles

All leaders stay in place; only the title changes with the level. The sim sends kinds, the client
words (the existing pattern).

| Seat | Band alone | In a tribe | In a city |
|---|---|---|---|
| Band's leader | Chief / Elders' council | same | **Alderman** / **Ward council** |
| Tribe leader → city head | — | Paramount chief / Council of chiefs | **Mayor** / **City assembly** |

The seat ward's alderman is the Mayor; the screen shows **Mayor** there. Feed lines built in the sim
(`LeaderEmerged` and the like) use the city title for a ward's leader.

## 7. Sim state, schedule, save

- `city.rs` (new): `CityId(u64)`, `CityLeaderKind { Mayor, CityAssembly }` (`promoted_from` the tribe
  or band kind), `City { id, faction, name, seat: BandId, tribe: Option<TribeId>, wards: BTreeSet<BandId>,
  mayor: CityLeader, since_turn, failing_turns: u32 }`, `CityRegistry` (checkpoint state, `city_of(band)`,
  `wards_of(id)`), `advance_cities`.
- **The link test becomes a helper.** The inline pair test in `balance_supply_networks` (`supply.rs`
  ~:802) moves into one `pub fn` both callers use — the pooling pass and the ward set. No behaviour
  change to pooling.
- **The seat moves with the tribe's leader** (re-promoted when the leader's band leaves). A seat whose
  tribe dissolves keeps the city on its own band; its linked set is then itself plus nothing, and the
  city row decides from there.
- **Events:** `CityFell`, `WardJoined` ("Greyfen becomes a ward of Reedwater"), `WardLeft` ("Greyfen is
  cut off from Reedwater"), filed against the band, as the tribe's are.
- **Save:** `SimState::cities`, `SAVE_FORMAT_VERSION` bump (87 → 88 at time of writing; take the next
  free number at merge).

## 8. Wire (appended to `PopulationCohortState`, the tribe precedent: each own band carries a copy)

| Field | Meaning |
|---|---|
| `cityId:ulong` | 0 = not a ward |
| `cityName:string` | "Reedwater" |
| `cityWardBands:[ulong]` / `cityWardNames:[string]` | parallel, sim order |
| `cityMayorName:string`, `cityMayorKind:ubyte` | 0 none, 1 mayor, 2 city assembly |
| `cityStage:SettlementStageView` | the city's stage over its wards |
| `cityFailingTurns:uint`, `cityGraceTurns:uint` | the decay clock and its limit (0 = holding) |
| `cityShortOf:ubyte` | bitmask of the city-row criteria the wards miss: people, granary, food, belief |

Constants beside `TRIBE_LEADER_*` in `sim_schema/src/state/population.rs`; codec + exhaustive decoder,
`fixture.rs` seeding, `cargo xtask decode-guard`, native decode in `native/src/dict/population.rs`.

## 9. Client

- **Switcher** (`TribeRoster.subjects`): a tribe with a city is one `kind: "city"` entry named
  "Reedwater". Its drill-down walks the wards. A band cut off at the split is in its own tribe or alone,
  and shows as such.
- **Join offer:** a turn-orb item "Greyfen can join Reedwater" with **Join now** and the line "joins in
  N turns unless it moves"; the band's Band tab shows the same countdown.
- **City page** = today's tribe page in city mode (`render_tribe`): header title "Reedwater", sub line
  "City · 3 wards · Mayor Tamsin", the tribe's works and levy as today, and a **Wards** list (name link
  drills in). While failing: one amber line, "Failing: short of a granary · 14 turns left", naming
  what it is short of.
- **Drilled in:** title "Greyfen ward", breadcrumb "‹ Reedwater › Greyfen ward"; the Band tab's leader
  block reads "Alderman Orrin" (the seat: "Mayor Tamsin").
- **`Band:` picker** (`TribePicker`): "Reedwater city", wards indented as "Greyfen ward".
- **Words** in `hud_tribe_vocab.gd` / `HudFormat.gd` (new `CITY_*`, `WARD_*`, `MAYOR_*`, `ALDERMAN_*`).
- **Harness:** a `city_panel` ui_preview chapter beside `tribe_panel.gd`, on a fixture captured from
  `settlement_city_playtest.json` after the city forms.

## 10. Tests

- **Forms:** `settlement_city_playtest.json` forms a city about turn 4 with all ten bands as wards, the
  tribe leader as Mayor, and one "becomes a city" line.
- **Counts only the linked:** a tribe whose total meets 1000 but whose linked set does not reads
  *town*, forms no city; a trail to the far band forms it.
- **The tribe splits:** forming leaves a far, unlinked pair of chiefed members as a new tribe and the
  city side with the old `TribeId` and name; a lone far member becomes a lone band. The city falling
  lets them merge again.
- **Joining:** a linked band that stays put is offered at 5 turns and joins at 10; `city_join` joins at
  once; moving resets the clock; a band following a migratory herd never joins; a ward whose road
  decays leaves with `WardLeft`.
- **Stores:** a ward with no store of its own eats from another ward's granary; deposits land in a
  city store; a ward's food order reads its head-count share.
- **Decay:** empty the granary below the row → the city stands for the grace, then falls; the tribe and
  all its bands remain; a recovery inside the grace resets the clock silently.
- **Stays put:** `move_band` and a follow-herd row are refused for a ward; a lone band (not a ward) is
  unaffected.
- **Save round-trip** with a city and a failing clock.

## 11. Docs touched in the PR

`docs/plan_labor_at_scale.md` (city section, title table), the manual's leader passage,
`.claude/rules/core_sim/leadership.md` (the city layer), `campaign.md` (city row over the linked set;
city store use), `connections.md`/`supply` note on the extracted link helper,
`.claude/rules/client/tribe-panel.md` and `band-city-panel.md`, and a routing row if a new rule file
is created (both hub and `scripts/hub_blurb_*.md`, verbatim).

## 12. Specialization

Each ward's spare workers go toward a focus the city sets on the City page's ward row (default: none).
All four ship in this PR; each feeds one existing seam, and every rate is a Workbench lever.
Wire: `wardFocus:ubyte` (0 none, 1 food, 2 crafts, 3 learning, 4 belief); command
`city_focus <faction> <band> <focus>`.

- **Food:** the ward's keep-on-hand target rises by `specialization_food_extra_turns` (opening **10**),
  so its chief crews more sources; the surplus reaches the city's stores by the deposit rule.
- **Crafts:** auto-craft keeps the ward's bench queued up to its crafter cap instead of one order at a
  time, from the ward's spare hands only.
- **Learning — teaching:** each lesson the city's people earned practice on this turn gains
  `teaching_share_per_teacher` × teachers more of that practice (through
  `LadderKnowledge::ledger_credit`, the one credit seam). It never teaches a lesson nobody practises:
  knowledge still comes from doing.
- **Belief — rites:** belief at the city's gathering place rises by `rites_belief_per_worker` per
  spare worker per turn, each extra worker adding less (`n / (n + rites_half_saturation)` shape, as
  belief's own weight), the steady per-turn credit a kept monument already pays
  (`advance_improvement_belief`'s seam).

Opening values for the teaching and rites rates are set in the implementation by measurement against
the shipped lesson costs and belief rates, and recorded in the rule file — playtest dials.
