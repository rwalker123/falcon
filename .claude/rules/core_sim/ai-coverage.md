---
paths:
  - "sim_runtime/src/command_text.rs"
  - "sim_runtime/src/commands.rs"
  - "sim_schema/schemas/*.fbs"
  - "scripts/check_ai_coverage.sh"
---

# When the game gains a system: what the AI does with it

The rival AI (`sim_ai`, `ai-driver.md`) is a player process on the same wire as the Godot client.
It can use a system only through a command verb and the snapshot data it reads, and only once a
rule or the LLM's briefing is taught to. Nothing fails when nobody teaches it. Auto-craft shipped
in #779 and no rival used it until #999.

**CI asks for the decision** (`scripts/check_ai_coverage.sh`, `.github/workflows/ai-coverage.yml`).
A PR that adds a `verb:` entry to `sim_runtime/src/command_text.rs`, or a table, struct, enum or
field to `sim_schema/schemas/*.fbs`, carries one line in its body starting `AI:`:

- `AI: uses it — <how>`
- `AI: no change — <why>`
- `AI: #<issue>` (the follow-up)

## What to weigh

1. **Is there an engine default the AI can switch on?** Auto-craft is the model. The engine
   already ranks what a band needs, so the AI's `Craft` specialist only turns `bench_auto` on and
   unsticks it. Prefer this over a rule that restates the engine's choice.
2. **Otherwise, which specialist owns it?**
   - `Food`: food, labour, builds on food sites.
   - `Land`: where bands stand, splits.
   - `War`: units, battles.
   - `Dealings`: answers to other peoples.
   - `Craft`: the bench.
   - `Leaders`: which leader takes a tribe's post.
   - `Supply`: food and goods between the people's own bands.
   - `Stores`: how a chief's stone and wood rank against food and builds.
   - `WarnOff`: demanding another people off a source, scattering and taking it, peace.

   A new kind of decision is a new specialist proposing, and the arbiter disposing
   (`ai-driver.md` → `Dealings`). It is never a branch in the composite.
3. **Is it a judgement call?** Whether, when or against whom, where the people's purpose
   (`docs/plan_ai_opponents.md` §4) should change the answer. If so, the rules make the default
   choice per profile, and the choice goes in the LLM's reply schema and digest
   (`orchestrator/llm.rs`), as `after_win` and `engage` did.
4. **Is it measurable on the bench?** The Standard bench never meets another people. A system
   between peoples needs a `--scenario` run (`ai-driver.md` → The bench).

## Player verbs the AI does not send (audit, PR #999)

The verbs below change the game for a player and are never sent by `sim_ai`. Host, dev and
retired verbs are left out: `turn`, `rollback`, `new_game`, scenarios, config, crisis and
espionage tooling, `scout`, `follow_herd` and `forage`.

| Area | Verbs |
|---|---|
| Diplomacy | `propose_treaty`, `send_envoy`, `end_treaty`, `offer_stay`, `propose_trade`, `send_trade_expedition`, `set_hospitality`, `set_accept_own_gifts` |
| Tribe and city | `tribe_work`, `tribe_levy`, `tribe_scout`, `tribe_proposal`, `city_focus`, `city_join` |
| Battle | `warrior_settings`, `battle_order`, `unit_orders`, `unit_new`, `unit_disband`, `unit_move` |
| Herds and land | `extend_pen`, `set_herd_output`, `abandon`, `abandon_working`, `unqueue`, `upkeep_mode` |
| Parties | `send_expedition`, `recall_expedition`, `station_expedition` |
| Bench by hand | `bench_enqueue`, `bench_enqueue_kit`, `bench_priority`, `bench_order_count`, `bench_remove`, `bench_raise` (auto-craft covers the bench) |
| Narrative | `answer_fork` |

The warn-off verbs are used (`ai-driver.md` → `WarnOff`, `Dealings`): `demand_leave`, `propose_peace`
and `unit_march` / `war_party` at a source and `unit_source take` are sent by `WarnOff`; the answers
`answer_dealing accept | refuse | counter_stay` are `Dealings`'. `offer_stay` is not sent: the AI pays
to stay only as the counter to a demand. `unit_source raze` is not sent either.

Of the `build` rungs, the AI declares the plant climbs `cultivate` and `sow` itself, and storage
for a band with no chief (`ai-driver.md` → `Food`). It declares no pen or corral, road or
extraction working. It approves a chief's proposed build when the build pays food, so those rungs
are reached only through a chief's proposal.

It never sets `assign_labor`'s `leave_kill` ("Leave the kill", `work-party.md`).
