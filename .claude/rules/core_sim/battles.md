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
  resource rides the checkpoint and the save as it stands (`SimState::battles`, `SAVE_FORMAT_VERSION` 89).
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

## The front, tiredness, skill and surprise (`battle/front.rs`, `skill.rs`, `surprise.rs`)

- **A `Contingent` is a list of cohorts** `(standing, tiredness)`; `standing()` sums them. Cohorts of one block merge
  when their tiredness differs by less than `COHORT_MERGE_GAP`. Losses come off the engaged cohorts.
- **The places at the front** are `close_combat_max x size_factor(enemy body)` per enemy body standing
  (`combat::close_combat_cap`, the one statement of the ring `blows_reaching` also reads), filled from the side's whole
  pool of cohorts. `front::place` ranks every cohort by one function: **strike hard** scores expected damage per round
  (`expected_damage_per_blow` with skill, tiredness, order and surprise applied through `front::effective`);
  **wear them down** multiplies that by the rounds the fighter lasts at the front (durability over the enemy's expected
  incoming damage per front body). Ties break by `(group, block, cohort)`. Each candidate is scored under its own group's
  `FrontOrder`, so an army and a militia on different orders share one pool.
- **Those not placed wait**: their cohorts are left out of the clash `Force`, so they deal nothing and are not struck
  (zeroing `engaged` alone would not stop a contingent counting as an attacker). The hidden-people stray share is unchanged.
- **Tiredness**: engaged portions gain `tiredness_per_round x species tire_rate` (`SpeciesDef.tire_rate`, `CreatureDef.tire_rate`:
  person 1.0, wolf 2.0); waiting portions recover `recovery_waiting`; a group on Regroup is falling back, so its engaged portions recover `recovery_regroup` instead of tiring while
  its waiting portions still recover `recovery_waiting`; `rest_overnight` takes `recovery_overnight` off when a battle is carried into a later turn. A cohort fights at
  `m = max(tiredness_floor, 1 - tiredness)`, applied to landing and defence (`fatigue_multiplier`).
- **Skill** is `BandSkill { army, militia, army_headcount }` on `LaborAllocation` (saved, outside its `PartialEq`). It
  multiplies attack and defence by `(1 + skill)` (so it scales blow damage as well as the chance to land). The army trains in
  peace toward `skill_trained` at `train_rate_per_turn` on turns no pack reaches the camp; each round adds
  `battle_gain x (1 - skill / skill_max)` to an engaged Army or Militia group, never past `skill_max`; recruits dilute the army
  by headcount-weighted mean (`settle_headcount`); the militia's skill is band-level and only battle raises it.
  `SkillTier::of` gives raw/trained/seasoned/veteran from the three tier cuts.
- **Front order** (`FrontOrder::StrikeHard` default / `WearThemDown`) is `LaborAllocation::front_order` (inside its `PartialEq`),
  copied onto the army group at the muster and changeable mid-battle per group by `battle_order`.
- **Surprise**: `battle::is_surprised(&WorldView, camp faction, attacker tiles)` is true when none of the attacker's tiles was
  `VisibilityState::Active` in the camp faction's map at the end of the previous turn (`Herd.previous_pos`, stamped at the top
  of `advance_herds`; a world with no ledger or faction map counts as surprised). `Battle.surprise { defence, attack }` is set
  when a battle opens. In round 1 only (`SURPRISE_ROUND`) a surprised side engages at most `surprise_ready_share` of its pool,
  lands at `surprise_landing`, and a surprised camp's militia is absent until round 2.

## The live system (`battle/system.rs`)

- `resolve_battles` replaces `advance_predator_raids` at its slot (Population stage, after
  `announce_bench_material_short`, before `advance_population_migration`). Per band in `BandId` order: reset
  `last_raid_forfeit` and `militia_in_battle`; carry on the camp's unsettled battle, else open one against the first
  herd (registry order) that is a carnivore with `aggression > 0` and a `body_mass`, holding at least one body, within
  `predators.raid_radius`. The opening muster uses the Warrior card's settings, `camp_weapons` and the army/militia
  split of `battle/muster.rs`; the pack is `herd.biomass / body_mass` bodies at the species' `combat`, with
  `pack_pursuit(species.battle_success)` as its pursuit. A carried battle whose herd has left the registry ends
  `CampHeld`.
- The seed is `map_seed ^ tick ^ hash(battle id)`; the engine mixes in round and call.
- After `fight_turn`: pack deaths come off the herd's biomass, weapons wear per struck blow, people killed (army,
  militia and hidden) come off the cohort through `apply_combat_casualties` and credit belief where the band stands,
  and on the battle's first turn a casualty-causing fight forfeits `raid_yield_forfeit_fraction` of the turn's income
  (`combat.md` -> Phase 3). The ledger identity is unchanged.
- `muster_carried_battles` runs before `advance_labor_allocation`: for a battle begun on an earlier turn it stamps the
  militia's standing head count on `LaborAllocation::militia_in_battle` (never saved, outside the equality), and the
  labor pass staffs from the pool less those hands, so the battle outranks the work. `resolve_battles` clears it.
- `camp_weapons` is the weapon list every reader shares: each item some wielder may hold, per tier, less the units a
  posted party's row kit carries (`ceil(party hands / workers_per_unit)` per item). The snapshot's `warriorAttack` is
  the best warrior `attack` on that list, the `person` attack when it is empty.
- The Warrior row has no kit. `EquipmentConfig::army_weapon` (`equipment.json`, `clubs`) names the one item its
  `kitToe` line asks the shelf for (`craft_suggestions::army_weapon_line`: one unit per `workers_per_unit`
  warriors against the live units held), which is what keeps auto-craft making clubs; what a fighter may wield stays
  every weapon's `wield` block.
- **A pack that ends a battle leaves.** After `end_battle`, `fauna::drive_pack_off` walks the herd away from the camp
  with the watched ring's own step (`step_out_of_watch`, `fauna.md` -> "A band's watched ring pushes a wild carnivore
  off"), clearing its dwell, until it stands beyond `predators.raid_radius`. This covers a won battle
  (`SniffAndLeave`), a routed pack and a spared camp, so a pack in range does not open a fresh battle every turn. A pack
  with no step that increases its distance (cornered) stays where it is.
- Feed kinds and their detail: `combat.md` -> Predator raids.

## The wire (`snapshot/battles.rs`, `sim_schema/src/{state,codec}/battles.rs`)

- `BattlesSection { battles: [BattleState] }` rides `WorldSnapshot.battles` / `WorldDelta.battles` (`None` = unchanged,
  else the whole list). **Viewer-scoped**: only battles at the viewer's own bands' camps, in id order. A settled
  battle is pruned at the start of the next `resolve_battles`, so it is on the wire for exactly one frame, `outcome`
  non-empty (`camp_held` / `camp_taken` / `spared`; empty while fought).
- `BattleState { id, camp, attacker, species, startedTurn, roundsFought, outcome, groups, surprisedDefence, surprisedAttack }`; `BattleGroupState { kind
  (army/militia/pack), startCount, standing, killed, wounded, broken, order (hold/regroup/retreat), pursue,
  contingents, breakPoint, frontOrder, tiredness, skill, skillTier }` (`tiredness` is the standing-weighted mean; `breakPoint` is the loss share of `startCount` at which the group breaks, read from
  `battle::round::break_point`, the function the engine breaks on); each contingent `{ weapon, tier, stance, standing, attack, defense, tiredness }` (empty `weapon` = bare hands).
- `PopulationCohortState` gains `armyDefenceShare`, `militiaCall` (none/half/all), `pursueBroken`, `armyToe` /
  `militiaToe` (`BattleToeRow { stance, item, count, attack, defense }`), `armedCount`, `armedShort`, `militiaShort`, `frontOrder`, `armySkill` / `armySkillTier`, `militiaSkill` / `militiaSkillTier`. They are read off
  `camp_preview`, the same `camp_muster` a battle opens with, so the card cannot drift from what would be fielded.
  `armedCount` is armed army plus armed militia; `armedShort` is bare warriors plus workers the call asked for that no
  weapon could arm; `militiaShort` is the second part alone. Own resident bands only (not on the redaction allow-list).
- `SubsistenceSection.defaultWarriorKitId` is gone: the Warrior row has no kit.

## The Warrior card's settings

Fields on `LaborAllocation` (plus `front_order`, below), the intent ones included in its `PartialEq` (they are intent, not telemetry; the band's `skill` is state and is not):
`army_defence_share: Option<f32>` (absent = the lever `battle.opening_defence_share`, read through
`army_defence_share_or`, because the component's `Default` would otherwise give `0`), `militia_call: MilitiaCall`,
`pursue: Pursuit`.

## The commands (`battle/orders.rs`, proto 106 and 107)

Two verbs, both addressed to a band, gated by `commanding_faction` like every faction-bearing order, refused
on the `battle_round` feed channel, and replayable (they mutate the world):

- `warrior_settings <faction> <band> [defence=<0..1>] [militia=none|half|all] [pursue=on|off] [front=strike_hard|wear_down]`
  (`WarriorSettingsCommand`, every setting optional on the wire, at least one required). It writes the three
  fields of the Warrior card on the band's `LaborAllocation`; a field left out stands as it was. The card is
  standing intent for the **next** battle: a battle under way keeps the groups it opened with. A share outside
  `0..=1` or a call that is not `none`/`half`/`all` refuses the whole command and changes nothing.
- `battle_order <faction> <band> army|militia hold|regroup|retreat [pursue=on|off] [front=strike_hard|wear_down]` (`BattleOrderCommand`).
  It sets `order` (and, when named, `pursuit`) on that group of the unsettled battle at the camp; the next
  round reads it. Refused when no battle is under way at the camp, the group is not in the battle or has
  broken, the group is the pack (never orderable), or the order is a militia `retreat` (the militia has no
  camp to give up). An army `retreat` is legal and ends the battle `CampTaken`.
- The grammar is `sim_runtime::command_text` (`parse_command_line` and `render_command_line` round-trip it;
  the words are the wire's); `xtask` `command_guard` treats both as band-addressed. `sim_ai` sends neither, so
  `Cost::claimed` claims nothing for them.
- The two bodies are `apply_warrior_settings` and `apply_battle_order`; the server's handlers only report the
  refusal or write the feed line.

## Species fields

`SpeciesDef.speed` (hexes a turn; `0` = never gives chase) is required positive for a **carnivore** with
`aggression > 0` - a herbivore's `aggression` is how it fights a hunter, not a raid on a camp. `SpeciesDef.battle_success`
(`BattleSuccess`) is what the pack does once it wins at a camp; the wolf ships `sniff_and_leave`.

## Config files

| File | Purpose |
|------|---------|
| `src/data/combat_config.json` → `battle` | `rounds_per_turn` 3, `regroup_blow_share` 0.25, `stray_share` 0.1, `break_point_defence` 0.35, `break_point_attack` 0.2, `pursuit_blow_share` 0.5, `militia_half_share` 0.5, `opening_defence_share` 0.8, `people_on_foot_speed` 3.0. `tiredness_per_round` 0.15, `tiredness_floor` 0.4, `recovery_waiting` 0.1, `recovery_regroup` 0.05, `recovery_overnight` 0.8, `skill_max` 0.5, `skill_trained` 0.15, `train_rate_per_turn` 0.01, `battle_gain` 0.02, `skill_tier_trained` 0.10 / `skill_tier_seasoned` 0.25 / `skill_tier_veteran` 0.40, `surprise_ready_share` 0.5, `surprise_landing` 0.6. All opening values to playtest; the block is required. |
