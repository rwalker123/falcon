---
paths:
  - "core_sim/src/warn_off.rs"
  - "core_sim/src/warn_dealings.rs"
  - "core_sim/src/hostility.rs"
  - "core_sim/src/source_holders.rs"
  - "core_sim/src/snapshot/warn_off.rs"
  - "core_sim/tests/warn_off_state.rs"
  - "core_sim/tests/warn_off_dealings.rs"
  - "core_sim/tests/warn_off_wire.rs"
  - "sim_schema/src/state/warn_off.rs"
  - "sim_schema/src/codec/warn_off.rs"
---

# Warn off a source — demands, pay-to-stay, promises, hostility (#844)

Design: `docs/plan_warn_off.md` (the shape, the answers, the AI's part). This file states what the
code does. The dealings these ride on are `diplomacy.md`'s.

## The three books and the one question

`warn_off.rs` holds three `BTreeMap`-backed `SimState` resources (no `Entity`, no config):

| Book | Key | Meaning |
|---|---|---|
| `RefusedDemands` | `(demander, refuser, source)` -> turn | a demand refused or ignored |
| `LeavePromises` | `(promiser, to, source)` -> turn | a people has agreed to leave a source alone |
| `StayContracts` | id -> `StayContract { payer, demander, source, goods, turns, state }` | `AwaitingPayment { party }` or `Running { ends_turn }` |

A `SourceRef` is a tile or a herd id. **`works_source(world, faction, source)` is the one question**:
a staffed row (workers above zero) of a resident band of the people, or ownership (`ForagePatch::owner`,
`Herd::owner`, a tile improvement's faction, the last ignored while the people has promised the tile).

## Hostility

`hostility.rs`: `Hostilities` is keyed by the unordered pair; a `Hostility` holds `since_turn`,
`last_attack_turn`, `started_by` (the attacker) and an optional `WarLeader` (the attacking unit's
leader). `open_hostility(world, attacker, victim, war_leader, cause)` is the one entry point: a camp
attack, a field battle and a scatter all call it. Newly hostile: any treaty ends with the attacker as
breaker, pending dealings between the two are withdrawn, promises and contracts between them drop.
Already hostile: only `last_attack_turn` moves. A camp attack costs the victim's goodwill toward the
attacker `goodwill.attack`. While hostile, offers, trades, treaty proposals, demands and stay offers
between the two are refused; gifts and peace are not (`refusal_while_hostile`).

**Cooling and the leader question (#956).** `advance_warn_off` (an exclusive system, once a turn) ends a
hostility whose war leader is gone (`war_leader_is_gone`) after `hostility.cool_turns` without an attack.
No leader dies yet, so a hostility with a war leader never reads as gone; one with none cools.

## The dealings

`warn_dealings.rs`: a demand, a pay-to-stay offer and an offer of peace are `Dealing`s carrying a
`WarnProposal { terms, carrier }`. They travel as a treaty proposal does: over a standing link the turn
they are made, else with an envoy that waits in the receiver's camp. Silence refuses at `expires_turn`.

- **A demand** is answered by leaving (`apply_leave`), by a pay-to-stay counter, or by a refusal
  (`RefusedDemands::record`). Leaving drops the leaver's rows on the source, clears the chief's roster
  entries (`order_rows`, `handed_rows`), drops stale builds, turns Deny expeditions home, releases
  ownership, removes the people's tribe works on the tile, records the promise and costs the demander
  `goodwill.complied_demand`, then restaffs.
- **A stay offer** accepted sends the payer's party with the goods; the contract runs from the turn they
  arrive (`register_stay_payment`). A party lost, recalled or never arriving voids the contract and the
  payer's word drops as an unpaid trade does (`fail_stay_payment`, `void_lost_payments`). Refusing an
  offer that answers a demand leaves that demand refused.
- **Peace** accepted calls `make_peace`.

## How a promise breaks

`break_promise_if_any(world, faction, source)` is what a player's own order calls. A promise breaks only
after the order succeeds: a refused order keeps it. The orders: `assign_labor` that opens or staffs a
row on the source, a build or deposit verb on it (`command_seam::break_promise_of_build`),
`approve_proposal` (a chief offer on it), `tribe_work` (also via `tribe_proposal approve`), and
`send_denial_raid` at a promised herd. The break costs the breaker's word.

## The one seam that keeps automatic paths off

`source_holders.rs`: `SourceHolders` loads `LeavePromises`; `OtherBands::promised(key)` is true when the
people promised to leave that source, and `blocks_candidate` / `outranks_my_listed_row` answer true
first. So the chief's food listing, the dig sites and a listed row on a promised source retire all go
through it. The chief's and the tribe's build proposals filter promised tiles in `candidates()`.
Rows that exist only because a player created them are never retired by it, and the staffing preview is
not blocked. A band that flips people keeps the promise with the people that made it.

## The wire

Append-only, viewer-scoped (`factions.md`): `WarnOffSection` on the snapshot and delta
(`sim_schema/schemas/snapshot.fbs`). The section is one `Whole` in capture: any list moving restates
every list; an unchanged section is absent on a delta (lists absent versus present-but-empty is how the
decoder tells them apart).

| List | Who sees it |
|---|---|
| `hostilities` | the two peoples of the pair |
| `refusedDemands` | the demander and the refuser |
| `leavePromises` | the promiser and the people promised to |
| `stayContracts` | the payer and the demander |
| `foreignWorkings` | any viewer, for each source it has in sight now (the tile, or the tile a herd stands on; fog off counts as in sight) that ANOTHER people works: source, tile, people, and the band id only when that band's own row is already published to the viewer, else `0`. Never hands, rungs, progress or yields |
| `stayDefaultTurns` | everyone: `diplomacy.stay.default_turns`, echoed so a client never restates it |

`DealingState` gained `source` (kind 0 none, 1 tile, 2 herd), `stayTurns`, `payerFaction`,
`demanderFaction`, `payGoods` and `answersDemand`; its `kind` reads `demand`, `stay_offer` or `peace`.
`snapshot/warn_off.rs` builds the section; foreign workings are one pass over the bands' rows and the
owners, never `works_source` per tile.

## Config levers

| File | Key | Opening | Meaning |
|---|---|---|---|
| `src/data/diplomacy_config.json` | `stay.default_turns` | **20** | the turns a pay-to-stay offer opens at |
| | `hostility.cool_turns` | **20** | turns without an attack before a leaderless hostility cools |
| | `goodwill.complied_demand` | **0.1** | what leaving on demand costs the demander's goodwill |
| | `goodwill.attack` | **0.4** | what each scatter or camp attack costs the attacker with the attacked |

## Tests

`tests/warn_off_state.rs` (the books, `works_source`, hostility, cooling), `tests/warn_off_dealings.rs`
(the answers, contracts, promise breaking, `apply_leave`), `tests/warn_off_wire.rs` (every table on the
ENCODED frame: scoping, a working out of sight absent, a hidden band's id `0`, the delta dropping an
ended row, the `stay.default_turns` echo).

## See also

- `.claude/rules/core_sim/diplomacy.md` — the dealings, goodwill and word these use
- `.claude/rules/core_sim/factions.md` — which sections are viewer-scoped
