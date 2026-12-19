---
paths:
  - "core_sim/src/logistics.rs"
  - "core_sim/src/logistics_pass.rs"
  - "core_sim/src/logistics_commands.rs"
  - "core_sim/src/logistics_config.rs"
  - "core_sim/src/data/logistics_config.json"
  - "sim_ai/src/specialists/supply.rs"
---

# Logistics L1 (#1075) — holders, asks and gives; pooling retired

Design: `docs/plan_logistics.md`. Goods move between bands only by **delivery** — a leader band asks,
a giver gives — never by per-capita pooling. `balance_supply_networks` (`supply.rs`) now only forms
links and membership and opens the books; the exclusive system `logistics_pass::advance_logistics`
moves goods.

## The figures (`logistics.rs`, pure)

- `forecast = stock + net x look_ahead_turns`; `short = ceil(use x safety - forecast)` on the raw
  (possibly negative) forecast. A kit is short `ceil(hands - forecast)`.
- Urgency: Hungry (food runout <= `starving_turns`, or stock under a turn's use), Slipping, Routine.
- Status, first match wins: Hungry, Short, BelowGoal, Spare, Unused, Falling, KeptUp.
- `giveable`: a leader keeps its goal (a kit `max(goal, hands)`) plus `max(0, -net x look)`; to a Hungry
  asker a leader keeps only `use x safety`. A leaderless giver keeps `(kit ? hands : use x safety) + burn`.
- Asks are ordered Hungry first, then people going without, then urgency, runout, camp position, band id (a band number never decides who is served: two camps swapping numbers serve alike).
- `band_goods` (`logistics_pass.rs`) is the one function the pass AND the snapshot's `storeRows` read:
  food use is the forward demand (`snapshot::population::band_food_rates`), fodder use is
  `max(need, drain)`, material use is `material_draw`, kit use is wear / starting durability. A kit's
  hands come from `kit_hands` (the take rows' settled kit lines, as auto-craft reads them).

## The pass

Order inside `advance_logistics`: queued moves, chiefs' asks (closest chief giver first), answer-for-me
fills from leaderless bands, open asks with snoozes, route counting and the books, then deliveries.
It runs after the fauna/graze systems (exclusive-system ambiguity edges) and before `advance_roads`.
Deliveries go only between same-faction bands in reach, carried by the sender's porters
(`carry::band_carry_capacity`); each books `TransferCause::Delivered` (wire code 12) on both bands with
the counterparty named. Equipment moves book no ledger crossing. `Pooled` stays in the enum for the wire
and old saves; nothing writes it.

## Goals, commands, save

Goals live in `LaborAllocation.goals` (units) or a `BandOrder.target` (turns, food/fodder); leader bands
only. Verbs: `supply_move`, `supply_fill`, `supply_not_now`, `supply_answer_for_me`, `band_goal`
(`logistics_commands.rs`). Answer-for-me defaults on for AI factions, off for the human. `SimState.logistics`
carries it, the snoozes, queued moves and the open asks (`SAVE_FORMAT_VERSION` 115).

## Wire

`PopulationCohortState.storeRows` / `openAsks` (own bands only) and `FactionPolicyState.answerForMe`.
`poolingSteadyNet` is retired (`deprecated` in the schema); the food runway has no pooling term.

## AI

`sim_ai` `Supply` duty: each own leaderless band with a short good gets one `supply_fill` per turn, most
urgent first. Chiefs' asks need no code (answer-for-me is on for AI factions).

## Config files

| File | Keys |
|---|---|
| `src/data/logistics_config.json` | `look_ahead_turns`, `starving_turns`, `safety_turns` (food, fodder, material), `default_goal_turns_material`, `kit_wear_per_turn`, `bench_lead_turns`, `not_now_turns`. Workbench kind `logistics`, env `LOGISTICS_CONFIG_PATH`. |

`supply_network_config.json`'s `throughput_per_turn`, `friction` and `min_transfer_fraction` fed the
retired pooling and are removed; the file now holds the link reaches and the books. The rung field
`friction_multiplier` (`intensification.rs`) is still parsed but nothing multiplies a friction by it.

## What the AI reads now that pooling is gone

`sim_ai::SeatView::runway_of` gives a band that is linked to other own bands the runway of its whole
linked group (food held over the group's shortfall per turn), because pooling used to level those
bands and the seat's move, split and craft plans were tuned to a runway that did not swing with where
the food sat. The land specialist's "runway falling" test and the remembered runways read it; the
sim's own `turnsOfFood` is unchanged. The `Supply` duty fills short leaderless bands (see the duty's
module doc). A per-turn levelling duty (move surplus to linked bands as pooling did) was tried and
never fired on the bench seeds: AI bands are rarely linked.
