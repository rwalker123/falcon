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

## The muster (`battle/muster.rs`, pure)

`muster(&MusterInput) -> Muster` splits the army by the defence share, then draws weapons:

- **The army arms before the militia.** Within the army the two stances draw in the slider's ratio when a weapon is
  scarce (a pass gives every stance pointing at one weapon its share of the stock in proportion to its remaining demand).
- **A stance takes the best weapon on hand for it** - highest declared `defense` on defence, highest `attack` on attack -
  among the weapons its wielder may hold (`Weapon::warrior` / `::militia`, priced by `EquipmentConfig::wield_profile`,
  per tier before per item); ties break by item then tier, so the answer never depends on list order. A warrior with
  no weapon fights bare-handed at the `person` row's stats; a worker with none does not muster (`militia_short`).
- **The militia is always on defence**, `workers_in_camp x` the call (`None` 0, `Half` = `battle.militia_half_share`,
  `All` 1), capped by what its weapons can arm. The caller leaves out workers and weapons held by a posted party.
- `pack_group` builds the attacking pack at its species' full `combat` profile.

## The round engine (`battle/round.rs`, pure)

`fight_round` / `fight_turn` (`battle.rounds_per_turn` rounds, stopping at an outcome) mutate a `Battle` and report
per-group losses, hidden losses, strikes by weapon (the wear seam) and the outcome.

- One `resolve_fight` per defending group against the attackers' share of blows for it: headcount, with a group on
  Regroup counted at `battle.regroup_blow_share` (and giving back only that share of its damage). Only a defender's
  Regroup is honoured; an attacking group's order is read for Retreat alone.
- While the defence holds and hidden people are in camp, `battle.stray_share` of the attackers' blows go at them (one
  more `resolve_fight`) and the fighters get the rest. A routed defence is not fought again: the outcome is `CampTaken`
  before any blow, and reaching the hidden is the success action's job.
- Damage goes through each group's `DamageLedger` (whole bodies down, the rest carried), and the bodies come off the
  blocks in proportion to the damage each took; the killed/wounded split is the resolver's.
- A group breaks as one when its loss share reaches its stances' break points weighted by standing; a side routs when
  no group on it still fights; both routing in one round is `Spared`; an Army `Retreat` order is `CampTaken`.
- A group that broke this round takes a pursuit round (`battle.pursuit_blow_share`, no blows back) from each opposing
  group set to Pursue that `movement::outpaces` it. Not on a `Spared` round.
- Seeds: the caller's `(map_seed, tick, battle id)` seed is mixed with the round and the call, so every draw is its own
  stream and the same battle resolves identically on a rollback replay.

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
