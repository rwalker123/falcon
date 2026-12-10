---
paths:
  - "core_sim/src/battle/**"
  - "core_sim/src/movement.rs"
  - "core_sim/tests/battle*.rs"
---

# Battles — the brawl at one camp

Design: `docs/plan_battles.md`. A battle **wraps** `combat::resolve_fight` and never reshapes it: it decides who stands
on which side with which weapon, calls the resolver once per round, and carries the result between rounds and turns.
`combat.md` owns the resolver; this file owns what sits around it.

## Rules the code holds

- **No number lives in battle code.** Every tunable is a lever in `combat_config.json` → `battle`
  (`combat_config::BattleConfig`, validated in `from_json_str`, a broken value is a boot panic) or a species field.
- **Movement and reach are asked of functions, never read as numbers.** `battle::is_fighting_group(&BattleGroup)` says
  whether a group still fights; `movement::hexes_this_turn(mover, from, toward, grid, tuning)` says how far a mover
  gets. A future movement design (terrain, roads, mounts) changes the function body and nothing that calls it.
  `movement::outpaces` compares uncapped strides, so a faster pack is never caught even when it stands adjacent.
- **`victor` and `disengaged` are not read inside a battle.** They are `resolve_fight` outputs for the callers that
  fight once; a battle keeps its own per-group ledgers and breaks groups on its own thresholds.
- **State holds no `Entity`.** A battle names its camp by `BandId` and its attacker by herd id, so the `Battles`
  resource rides the checkpoint and the save as it stands (`SimState::battles`, `SAVE_FORMAT_VERSION` 88).
- **Every draw is seeded from `(map_seed, tick, battle id, round)`**, rollback-stable like the herd movement draws.

## Types (`battle/mod.rs`)

`BattleId` (never 0) - `GroupKind` (`Army` / `Militia` / `Pack`) - `Stance` (`Defence` / `Attack`) - `GroupOrder`
(`Hold` / `Regroup` / `Retreat`) - `MilitiaCall` (`None` / `Half` / `All`) - `Pursuit` - `Contingent` - `BattleGroup`
(with a `combat::DamageLedger` per group) - `Battle` - `Battles` (`begin`, `at_camp`).

## The Warrior card's settings

Three fields on `LaborAllocation`, all included in its `PartialEq` (they are intent, not telemetry):
`army_defence_share: Option<f32>` (absent = the lever `battle.opening_defence_share`, read through
`army_defence_share_or`, because the component's `Default` would otherwise give `0`), `militia_call: MilitiaCall`,
`pursue: Pursuit`.

## Species fields

`SpeciesDef.speed` (hexes a turn; `0` = never gives chase) is required positive for a **carnivore** with
`aggression > 0` - a herbivore's `aggression` is how it fights a hunter, not a raid on a camp. `SpeciesDef.battle_success`
(`BattleSuccess`) is what the pack does once it wins at a camp; the wolf ships `sniff_and_leave`.

## Config files

| File | Purpose |
|------|---------|
| `src/data/combat_config.json` → `battle` | `rounds_per_turn` 3, `regroup_blow_share` 0.25, `stray_share` 0.1, `break_point_defence` 0.35, `break_point_attack` 0.2, `pursuit_blow_share` 0.5, `militia_half_share` 0.5, `opening_defence_share` 0.8, `people_on_foot_speed` 3.0. All opening values to playtest; the block is required. |
