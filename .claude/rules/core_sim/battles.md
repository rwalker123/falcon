---
paths:
  - "core_sim/src/battle/**"
  - "core_sim/src/movement.rs"
  - "core_sim/src/army/**"
  - "core_sim/src/army_config.rs"
  - "core_sim/src/snapshot/army.rs"
  - "core_sim/tests/battle*.rs"
  - "core_sim/tests/order_of_battle.rs"
  - "core_sim/src/leader_help.rs"
  - "core_sim/src/command_range_query.rs"
  - "core_sim/src/snapshot/command.rs"
  - "core_sim/tests/military_leaders.rs"
---

# Battles — the brawl at one camp

Design: `docs/plan_battles.md`. A battle **wraps** `combat::resolve_fight` and never reshapes it: it decides who stands
on which side with which weapon, calls the resolver once per round, and carries the result between rounds and turns.
`combat.md` owns the resolver; this file owns what sits around it.

## Rules the code holds

- **No number lives in battle code.** Every tunable is a lever in `combat_config.json` → `battle`
  (`combat_config::BattleConfig`, validated in `from_json_str`, a broken value is a boot panic) or a species field.
- **Movement and reach are asked of functions, never read as numbers.** `battle::is_fighting_group(&BattleGroup)` says
  whether a group still fights; `movement::hexes_this_turn(group: &[Mover], from, toward, grid, tuning)` says how far a group
  gets. **A group goes at its slowest member's stride** (an empty group's is 0); every caller today passes a one-member
  group (`&[Mover::People]` for a party, a species beast for a pack), and a cart or mount joins a group there and
  nowhere else. People on foot walk `labor_config.json` -> `band_move_tiles_per_turn`, the one pace bands and work
  parties already use: `MovementTuning::from_labor(&LaborConfig)` is the one constructor every reader calls (the war
  system, the battle systems through `BattleConfigs::labor`, the sighting sweep, the launch's food sizing). A future
  movement design (terrain, roads, mounts) changes the function body and nothing that calls it.
  `movement::outpaces(chaser, quarry, ..)` compares the two groups' uncapped strides, so a faster pack is never caught even when it stands adjacent.
- **`victor` and `disengaged` are not read inside a battle.** They are `resolve_fight` outputs for the callers that
  fight once; a battle keeps its own per-group ledgers and breaks groups on its own thresholds.
- **State holds no `Entity`.** A battle names its camp by `BandId` and its attacker by herd id, so the `Battles`
  resource rides the checkpoint and the save as it stands (`SimState::battles`).
- **Every draw is seeded from `(map_seed, tick, battle id, round)`**, rollback-stable like the herd movement draws.

## Types (`battle/mod.rs`)

`BattleId` (never 0) - `BattleSite` - `GroupKind` (`Army` / `Militia` / `Pack`) - `Stance` (`Defence` / `Attack`) - `GroupOrder`
(`Hold` / `Regroup` / `Retreat`) - `Pursuit` - `Contingent` - `BattleGroup`
(with a `combat::DamageLedger` per group) - `Battle` - `Battles` (`begin`, `at_camp`).

## The muster (`battle/muster.rs`, pure)

`muster(&MusterInput) -> Muster` splits the army by the defence share, then draws weapons:

- **The army arms before the militia.** Within the army the two stances draw in the slider's ratio when a weapon is
  scarce (every stance pointing at one weapon gets the whole units of the stock by largest remainder of its demand, `share_whole`; the stock is whole and no unit is lost to rounding, a stance left with less than a whole unit gets none).
- **A stance takes the best weapon on hand for it** - highest declared `defense` on defence, highest `attack` on attack -
  among the weapons its wielder may hold (`Weapon::warrior` / `::militia`, priced by `EquipmentConfig::wield_profile`,
  per tier before per item); ties break by item then tier, so the answer never depends on list order. A warrior with
  no weapon fights bare-handed at the `person` row's stats; a worker with none does not muster (`militia_short`).
- **The militia is always on defence**: the band's militia **count** (`LaborAllocation::militia`, a number of
  workers), clamped to `workers_in_camp`, then capped by what its weapons can arm. The caller leaves out workers and
  weapons held by a posted party. A new band opens it at `battle.militia_opening_share` of its working-age workers,
  rounded (`battle::orders::opening_militia`). Worldgen's band spawn (opening bands, scenario bands included) and fission's `split_band_from_parent` (a splinter, and the breeding break-off through `split_band_from_parent_with`) are the only places a band is created and both call that one helper, so no band opens with a militia of 0 by accident; a scenario's `militia` key overrides it (`tests/band_fission.rs::every_band_that_is_founded_opens_with_a_militia`).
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
- **A battle kills and wounds whole soldiers** ("we don't deal with fractions of living things"). Damage goes through
  each group's `DamageLedger`, which hands back only whole bodies and carries the fraction of a body's damage to the
  next round; those whole bodies are shared over the group's cohorts by the damage each took, by largest remainder
  (`apportion_whole`, which floors each cohort's room and hands out surplus only while a whole body is left, so a share is never a fraction and the shares never exceed the whole losses; each share capped at that cohort's `standing`; the surplus goes first to cohorts the blows struck,
  then to the others while they have room, the rest dropped). The killed/wounded split of each round's whole losses is whole too: the resolver's killed share is applied
  with its own carry, `BattleGroup::killed_carry`, so `killed = floor(lost x share + carry)` and the rest are wounded.
  The hidden people the strays strike are the same, carried on `Battle::hidden_killed_carry` / `hidden_wounded_carry`, and
  capped per turn: no more than the whole hidden people in camp (`Battle::hidden_lost_this_turn`, reset each `fight_turn`),
  the trimmed excess dropped and never carried. Each whole hidden loss is also added to the battle's own cumulative
  `Battle::hidden_killed` / `hidden_wounded` (saved, `SAVE_FORMAT_VERSION` 107), the only place the camp's hidden dead
  live once the turn's report is gone; a field battle and a recon skirmish read 0.
  Leftover damage and carries are dropped when the battle ends: no one dies of it. Every group is built whole
  (`muster` floors the army, militia and weapon counts and splits the army's defence share into two whole stances;
  `pack_group` floors the pack's bodies), so `apply_combat_casualties`, the wounds, `group.killed` / `wounded`,
  `report.losses`, the round log and `LastBattle` only ever see whole numbers.
- A group breaks as one when its loss share reaches its stances' break points weighted by standing, raised to
  `battle.break_min_losses` bodies of its start headcount (capped at 1): no group, pack or recon party included,
  breaks before it has lost that many people (killed + wounded). One statement (`round::floored_break_point`)
  carries it, called by `round::break_point` (the engine's check, the battle wire's `breakPoint` and morale) and
  by the peacetime card's `UnitState.breakPoint`. The card floors by the unit's own soldiers, wounded included,
  so it is the unit's break point as if it fought alone; in a camp battle every Squad standing at the camp musters
  into one Army group counted by its fit soldiers, so for a garrison of a few soldiers the battle's floor can be
  lower than the card's (two Squads of 2: the cards read 1.0, the battle's group of 4 breaks at 0.5). A side routs when
  no group on it still fights; both routing in one round is `Spared`; an Army `Retreat` order is `CampTaken`.
- A group that broke this round takes a pursuit round (`battle.pursuit_blow_share`, no blows back) from each opposing
  group set to Pursue that `movement::outpaces` it. Not on a `Spared` round.
- Seeds: the caller's `(map_seed, tick, battle id)` seed is mixed with the round and the call, so every draw is its own
  stream and the same battle resolves identically on a rollback replay.

## The front, tiredness, skill and surprise (`battle/front.rs`, `skill.rs`, `surprise.rs`)

- **A `Contingent` is a list of cohorts** `(standing, tiredness)`; `standing()` sums them. Cohorts of one block merge
  when their tiredness differs by less than `COHORT_MERGE_GAP`. Losses come off the engaged cohorts.
- **The places at the front** are `close_combat_max x size_factor(enemy body)` per enemy body standing
  (`combat::close_combat_cap`, the one statement of the ring `blows_reaching` also reads), floored to whole fighters
  and filled from the side's whole pool of cohorts, each cohort's take floored too, so no cohort is ever split at a fraction. `front::place` ranks every cohort by one function: **strike hard** scores expected damage per round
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
  by headcount-weighted mean (`settle_headcount`, against the soldiers the band raised); the militia's skill is band-level and only battle raises it.
  `SkillTier::of` gives raw/trained/seasoned/veteran from the three tier cuts.
- **Front order** (`FrontOrder::StrikeHard` default / `WearThemDown`) is `LaborAllocation::front_order` (inside its `PartialEq`),
  copied onto the army group at the muster and changeable mid-battle per group by `battle_order`.
- **Surprise**: `battle::is_surprised(&WorldView, camp faction, attacker tiles)` is true when none of the attacker's tiles was
  `VisibilityState::Active` in the camp faction's map at the end of the previous turn (`Herd.previous_pos`, stamped at the top
  of `advance_herds`; a world with no ledger or faction map counts as surprised). `Battle.surprise { defence, attack }` is set
  when a battle opens. In round 1 only (`SURPRISE_ROUND`) a surprised side engages at most `surprise_ready_share` of its pool (floored to whole fighters),
  lands at `surprise_landing`, and a surprised camp's militia is absent until round 2.

## The live system (`battle/system.rs`)

- `resolve_battles` replaces `advance_predator_raids` at its slot (Population stage, after
  `announce_bench_material_short`, before `advance_population_migration`). Per band in `BandId` order: reset
  `militia_in_battle`; carry on the camp's unsettled battle, else open one against the first
  herd (registry order) that is a carnivore with `aggression > 0` and a `body_mass`, holding at least one body, that
  has **set off for this band** (`Herd::raid_target == Some(band)`) and **stands on the camp's
  tile**: a pack attacks by moving onto it, so reach is its movement and nothing else (`predators.raid_radius` is
  retired). A pack that has not set off never opens a battle, even standing on the camp. The opening muster uses the Warrior card's settings, `camp_weapons` and the army/militia
  split of `battle/muster.rs`; the pack is `herd.biomass / body_mass` bodies (a wolf group is one pack: `pack_size` 6, spawned at that size and capped there, `combat.md` -> Predator raids) at the species' `combat`, with
  `pack_pursuit(species.battle_success)` as its pursuit. A carried battle whose herd has left the registry ends
  `CampHeld`.
- The seed is `map_seed ^ tick ^ hash(battle id)`; the engine mixes in round and call.
- After `fight_turn`: pack deaths come off the herd's biomass, weapons wear per struck blow, people killed (army,
  militia and hidden) come off the cohort through `apply_combat_casualties` and credit belief where the band stands,
  and nothing is debited from the larder: a raid costs lives, not food.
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
  off"), clearing its dwell, for `fauna::map_steps_this_turn` steps (its ordinary map move, one today) the same turn, then restarting the dwell: the fight was the pause, and from there the pack keeps its ordinary cadence.
  This covers a won battle (`SniffAndLeave`), a routed pack and a spared camp; the pack is off the camp's tile and
  has no target, so no fresh battle opens until it wins a new roll and walks in again. A pack
  with no step that increases its distance (cornered) stays where it is. **The pack's `raid_target` is cleared
  where `drive_pack_off` is called**, so it rolls again from the next turn (`fauna.md` -> "Emergent raids").
  **A pack that set off and stands on the camp's tile with no battle opened gives the raid up**: after the
  camp loop, `give_up_raids_that_opened_no_battle` clears the `raid_target` of every such pack with no
  unsettled battle at that camp (a camp with no working people opens none, a pack under one body is no
  attacker), reusing what the battle pass decided rather than restating the attacker rules. A pack that
  cannot step toward its camp clears its own target in Logistics (`fauna.md`).
- Feed kinds and their detail: `combat.md` -> Predator raids.

## The wire (`snapshot/battles.rs`, `sim_schema/src/{state,codec}/battles.rs`)

- `BattlesSection { battles: [BattleState] }` rides `WorldSnapshot.battles` / `WorldDelta.battles` (`None` = unchanged,
  else the whole list). **Viewer-scoped**: the battles the viewer's people is in or can see (below), in id order. A settled
  battle is pruned at the start of the next `resolve_battles`, so it is on the wire for exactly one frame, `outcome`
  non-empty (`camp_held` / `camp_taken` / `spared`; empty while fought). **The exception is a taken camp that is still
  occupied**: a settled camp battle is kept, and published exactly as it settled (same rounds and outcome), for as long as
  any unit is `AwaitingVictory` with that camp as its march target (the reading `occupation_states` uses), so the battle
  panel's victory choice stays reachable after a restart or a load mid-wait. Once the occupation resolves (an order, the
  default raid, or the unit leaving) the next pass prunes it. `Battle.carried` is set at the first pass after the settling
  turn (after the learning credit) and marks a kept battle: it is never credited toward `register_battle`, never given a
  witness line again, and never fought (`at_camp` / `of_unit` read unsettled battles only). It is saved (`Battles` is in the
  checkpoint, format 115). Field battles have no camp and are always pruned the next turn.
- **A battle reaches every people in it, and every people that can see it.** The camp's people, the attacking unit's
  people (`Attacker::Unit.faction`) and any people with a `Unit` group in it (read off `group.unit` through the order
  of battle) get it (`participates`). **An onlooker gets it too** (#988): a people with no part in it receives the
  whole `BattleState` (groups, round log, losses) when the battle's site tile is `Active` on its visibility map at
  capture, the camp band's tile for a camp battle and the field hex for a field battle, through the one seam the
  herd list and the sighted set ask (`VisibilityLedger::is_visible`, short-circuited by `fog_enabled`, so fog off
  shows every battle). A map that does not hold the tile `Active` (or no map at all) gets nothing. A recon skirmish is
  never in `Battles` and is out of it. `BattleViewer` (`snapshot/battles.rs`) carries the viewer's faction, own
  bands, `camps` (every camp band's people, name and tile, `CampInfo`), the `visible` test, the order of battle and the
  attacking units' resolved names (`attacker_names`, built over every band's name, so a rival unit's name resolves).
  Pinned by `tests/battle_wire.rs` (a camp battle: lit tile receives, dark tile and other tile do not, participants
  unchanged) and `tests/field_battle.rs` (a field hex).
- **An onlooker's feed line** (`battle/witness.rs`, `CommandEventKind::BattleWitnessed`, `battle_witnessed`): one line per
  registered people that is not a participant (`participates`) and has the battle's site tile in sight
  (`VisibilityLedger::is_in_sight` over `site_tile`, the same two seams the wire's onlooker test uses), filed the
  turn a camp battle with a marching attacker or a field battle settles. No band rides on it. A pack's raid on a camp and a
  recon skirmish give onlookers none. Label `<A> attacked <camp> of the <B>: the camp fell|the camp held|both sides broke`
  or `<A> and <B> fought at (x, y): the <A> prevailed|the <B> held|both sides broke`; detail `battle= outcome= rounds=` plus
  `band= attacker= camp_faction=` or `field=x,y factions=a,b`. Pinned in `tests/war.rs`, `battle_wire.rs`, `field_battle.rs`.
- **Both sides are named.** `BattleState` appends `campFaction` + `hasCampFaction` (the camp band's people; false for
  a field battle, because faction 0 is a real people) and `campName` (the camp band's name, empty for a field battle),
  so an onlooker who does not know the band still has a title; `campX` / `campY` (appended last) are the camp band's
  tile, `0, 0` for a field battle (whose hex is `fieldX` / `fieldY`), so the same onlooker can place it. The attacking side is `attackerFaction` /
  `attackerName` and each Unit group's `unitFaction`.
- `BattleState` also carries `attackerKind` (`"pack"` / `"unit"`), `attackerFaction` (valid when `hasAttackerFaction`,
  because faction 0 is a real people), `attackerUnit` (0 = none) and `attackerName` (the unit's resolved name, or the
  pack's species display); `attacker` and `species` keep their meaning (herd id or `unit-<id>`; species display).
  `BattleGroupState.unitId` is the unit that fights as the group (0 = none).
- `BattleState` appends `attackerAnimal` / `attackerAnimals` (state `attacker_animal` / `attacker_animals`): the pack species'
  `animal_name_or()` / `animal_plural_or()` ("grey wolf" / "grey wolves", lowercase), empty for a unit attacker. Derived from
  `fauna_config.json` at capture, never saved. Feed labels use the plural: a pack's `BattleStarted` reads "Grey wolves attack
  the camp", its `BattleGroupBroke` reads "The grey wolves fled", and a unit battle's pack group reads "The pack fled".
  A pack win (`CampTaken`) is worded from the species' `battle_success`: `sniff_and_leave` reads "The defenders broke; the
  grey wolves took nothing and left".
- **The camp's "heading for camp" warning is per pack.** `packClosing` is true while any sighted pack's `closing_band` is the
  band; `Herd::raid_target` is cleared where the battle ends (`resolve_battles`, Population) before the Visibility sweep
  rebuilds `SightedPacks`, so the frame after a battle (or a given-up raid) no longer counts the pack. A second pack that has set off
  for the camp keeps it lit (`battles_playtest`: `far_pack` has a `raid_target`); `tests/emergent_raids.rs`
  `the_closing_warning_ends_the_turn_the_battle_does` pins the single-pack case on the encoded row.
- `UnitState` also carries `battle` (the battle the unit is in, 0 = none), `morale` (`1 - loss_share / break_point`
  of its group, clamped `0..=1`; `1` out of battle), `fatigue` (its group's mean tiredness; `0`) and `routed` (its
  group broke), read by `unit_battle_readings` off the same `break_point` the engine breaks on.
- `TransferCause::Plunder` is wire cause `11` and `CampRaided` / `CampRazed` / `CampConquered` are the event-kind
  words `camp_raided` / `camp_razed` / `camp_conquered`; neither has a table in `sim_schema` (a cause is a raw `u8`,
  a kind a string), the cause table lives in `snapshot.fbs`'s comment.
- `BattleState { id, camp, attacker, species, startedTurn, roundsFought, outcome, groups, surprisedDefence, surprisedAttack }`; `BattleGroupState { kind
  (army/militia/pack), startCount, standing, killed, wounded, broken, order (hold/regroup/retreat), pursue,
  contingents, breakPoint, frontOrder, tiredness, skill, skillTier }` (`tiredness` is the standing-weighted mean; `breakPoint` is the loss share of `startCount` at which the group breaks, read from
  `battle::round::break_point`, the function the engine breaks on); each contingent `{ weapon, tier, stance, standing, attack, defense, tiredness }` (empty `weapon` = bare hands).
- `PopulationCohortState` carries `packsInSight` / `packClosing` (own bands only; the packs this band's people has
  sighted within `predators.pursuit_radius` of the camp, and whether one has set off for it; `raidRadius` is
  gone), `militia` (the count), `leviedSoldiers` (the band's staffed Warrior row), `levyGovernment`
  (`tribe` / `city` word of the government that levies it, empty for a band in none), `tribeId`, `armyToe` /
  `militiaToe` (`BattleToeRow { stance, item, count, attack, defense }`), `armedCount`, `armedShort`, `militiaShort`,
  `armySkill` / `armySkillTier`, `militiaSkill` / `militiaSkillTier`. They are read off `camp_preview`, the same
  `camp_muster` a battle opens with, so the card cannot drift from what would be fielded. `armedCount` is armed army
  plus armed militia; `armedShort` is bare warriors plus workers the militia count asked for that no weapon could
  arm; `militiaShort` is the second part alone. The army's defence share, pursue switch and front order ride on the
  camp's guard Squad's `UnitState` (`defenceShare`, `pursue`, `frontOrder`), not on the cohort row. Own resident
  bands only (not on the redaction allow-list).
- `SubsistenceSection.defaultWarriorKitId` is gone: the Warrior row has no kit.

## The Warrior card's settings

`LaborAllocation::militia: u32` (inside its `PartialEq`) is the one setting on the labor card: the number of workers
that answer a call to arms. The army's **defence share, pursue switch and front order are the orders of the camp's
guard Squad** (`army::UnitOrders`, below); the card reads and writes them there, and the muster reads that unit's
*effective* orders. A band that is in no tribe has no Squad: it has the militia and the opening levers, and
`warrior_settings` naming a defence, front or pursue is refused for it.

## The commands (`battle/orders.rs`, proto 107 and 108)

Two verbs, both addressed to a band, gated by `commanding_faction` like every faction-bearing order, refused
on the `battle_round` feed channel, and replayable (they mutate the world):

- `warrior_settings <faction> <band> [defence=<0..1>] [militia=<n>] [pursue=on|off] [front=strike_hard|wear_down]`
  (`WarriorSettingsCommand`, every setting optional on the wire, at least one required). It syncs the order of
  battle, then writes `defence`/`front`/`pursue` as the band's camp Squad's **own** orders (a whole set, started from
  the one the unit follows now) and `militia` (a count; the muster clamps it to the workers in camp) on the
  `LaborAllocation`; a field left out stands as it was. The card is standing intent for the **next** battle: a battle
  under way keeps the groups it opened with. A share outside `0..=1` refuses the whole command and changes nothing.
- `battle_order <faction> <band> army|militia hold|regroup|retreat [pursue=on|off] [front=strike_hard|wear_down]` (`BattleOrderCommand`).
  It sets `order` (and, when named, `pursuit`) on that group of the unsettled battle at the camp; the next
  round reads it. Refused when no battle is under way at the camp, the group is not in the battle or has
  broken, the group is the pack (never orderable), or the order is a militia `retreat` (the militia has no
  camp to give up). An army `retreat` is legal and ends the battle `CampTaken`.
- The grammar is `sim_runtime::command_text` (`parse_command_line` and `render_command_line` round-trip it;
  the words are the wire's); `xtask` `command_guard` treats both as band-addressed.
- The two bodies are `apply_warrior_settings` and `apply_battle_order`; the server's handlers only report the
  refusal or write the feed line.
- `assign_labor ... warrior` is refused: soldiers are raised by the tribe or city levy (below), set with `unit_resize`.

## The order of battle (`army/`)

Design: `docs/plan_battles.md` -> "Decided: rival bands" and the governments-raise-soldiers decision (#968). A
faction's army is **one tree of units under the people's box**, held in the `OrderOfBattle` resource
(`SimState::order_of_battle`, checkpoint and save; `sim_state_coverage` lists it). It is state, not config.

- **Types.** `UnitId` (never 0, minted from `OrderOfBattle::next_id`), `UnitKind` (`Root` the people's box, `Guard`, `Unit`
  a bigger-than-Squad unit, `Squad`, `WarParty`), `Unit { id, faction, parent, kind, level, band (home band), station, station_walk, tribe, city,
  sent, name, leader, warriors, orders, requested, march, last_battle }`, `UnitOrders { defence_share, front, pursue }`
  (always a **whole set**), and `OrderOfBattle { next_id, units, ladders, learned, battles_fought }`. `Unit.level` is
  **stored** (a ladder index; a Squad is 0), never derived from the shape. `Unit.warriors` is the **want** of a Squad
  (what its tribe or city is asked to stand for it) or the count a war party was asked for; the soldiers actually
  standing are `OrderOfBattle::squad_actuals` and aggregate up (`soldiers_of`), a war party's being `Unit.sent` while
  it is away.
- **One guard per tribe** (a city's guard is its tribe's). `sync_order_of_battle` (`army/system.rs`, Population stage,
  after `settle_chief_sources`, before `muster_carried_battles`) makes sure every faction has a root, raises a guard
  under the root for each tribe in the registry, removes the guard (and everything under it) of a tribe that
  dissolved, disbands a Squad whose home band left the tribe, and keeps a guard with at least one empty Squad. A
  size-0 guard **is itself a Squad** (`Unit::holds_soldiers`: level 0 and `Squad` or `Guard`) with a home band.
  `sync_order_of_battle_world` is the same pass for a command or a hand-built world; every command body calls it first.
- **Squads hold soldiers; every other unit is a container.** Each Squad has a **home band**; the soldiers a Squad
  stands are dealt from its home band's staffed Warrior row (the **levy row**, below) in unit-id order, each up to its
  want (`squad_actuals`). `home_squads(band)` is the Squads that band pays for (the levy row and `squad_actuals` read
  it); `stationed_squads(band)` is the Squads standing in that band's camp (`Unit::stands_at`), which the camp musters.
- **A station is where a Squad stands; its home is who pays.** `Unit.station: Option<BandId>` is the member band of the
  guard's tribe whose camp the Squad defends (`None` = its home band); `Unit.station_walk: Option<StationWalk { from, to,
  since_turn, arrives_turn }>` is a walk under way. `Unit::stands_at()` is `None` while walking or away, else `station.or(band)`, so
  a walking unit defends no camp. `unit_station` times a walk with `army::station_walk_turns(from, to, grid_width, wrap,
  tiles_per_turn)` (`work_party::walk_turns` of the hex distance at `band_move_tiles_per_turn`, `0` = there at once); the
  sync (`OrderOfBattle::advance_stations`) lands a walk when `arrives_turn <= tick`, and a unit whose station or walk
  target left the tribe (or no longer exists) walks to the tribe's `best_home`.
  A walking unit has a place on the map: `StationPlan::walk_position` is `min(distance, (tick - since_turn) x pace)`
  hexes along `systems::step_toward` (a band's own step) from the `from` camp toward the `to` camp's current tile, and
  `UnitState.x/y` reads it while `station_walk` is set; at arrival it is the station camp's tile. `unit_new` gives a new Squad the station
  of the first soldier-holding sibling, and `grow_guard` moves the guard's station and walk onto the new `1st Squad`.
- **Learning.** `OrderOfBattle.learned[faction]` is the biggest unit size the people has learned (a ladder index) and
  `battles_fought[faction]` the battles it has fought in. `register_battle(faction, config)` (called by
  `resolve_battles` for every faction that fought in a settled battle) counts one and learns the next size every
  `army.battles_per_size` (3), up to the top of the ladder (`ArmyConfig::top_level`). A guard stands at
  `min(learned, cap)` with `cap` = `army.guard_cap_tribe` (2) or `army.guard_cap_city` (3).
- **Growth.** A guard that grows is **given a unit one size up**, never edited in place: `grow_guard` inserts a new
  parent one size up (the old guard becomes it), and a size-0 guard hands its soldiers, want and home band to a new
  `1st Squad` (with its station and walk). A size-0 guard that is away waits to be home before it grows.
- **Levels and words** come off the faction's naming ladder (`army_config.json`, `ladders`; the id is the faction's
  start archetype's `unit_ladder`, stored in `OrderOfBattle.ladders` when the faction's root first appears). Names:
  `<tribe> tribe Guard` / `<city> City Guard` (`army.guard_word`, `army.city_word`), `<ordinal> <word>` for a unit
  (`1st Squad`, `2nd Platoon`), `<band> war party` (`army.war_party_word`), `<word> of <Faction>` for the root. A
  player's name overrides the derived one. `Unit.city` is the government word (`city` when the tribe is a city's).
- **Leaders.** A unit's leader is the person holding its post (`leadership.md` -> "Military leaders"),
  published by `snapshot/command.rs`. The root and a war party have no post, so no leader.
- **Effective orders** (`OrderOfBattle::effective_orders`): the unit's own set, else the nearest ancestor's, else the
  `battle` levers (`UnitOrders::opening`). It returns the set and the unit it came from (`ordersFrom` on the wire).
- **Requested** (`army/requested.rs`): the default is `round(soldiers x defence_share)` of the best weapon for defence
  plus the rest of the best weapon for attack (`best_weapon`, ties broken by item). Only an **override** (item ->
  count) is stored on the unit; `has` is the interim camp share. Rows ride only where requested or held is above 0.
- **The levy row** (`tribe_levy::sync_guard_row`, run for each member by the tribe pass). Every member band of a tribe
  with at least one home Squad carries one `LaborAssignment { target: Warrior, for_tribe: Some(tribe) }` whose want
  (`max_workers`) is the **sum of its home Squads' wants**; with a want of 0 the row is dropped. `LaborTarget::is_staffed`
  includes Warrior, so staffing deals it from the **levy budget** (`ReachTarget::Heads`, every head a bare hand, no
  kit: what a Squad fights with is picked at the muster) and the actual is capped by the tribe's levy ceiling. The
  player cannot assign it (`assign_labor ... warrior` is refused) and `return_to_band` never writes it.
- **The commands** (`army/orders.rs`, proto field 109 `UnitOrderCommand`, one `action`-keyed message,
  `CommandPayload::UnitOrder { faction_id, action: UnitOrderAction }`), all seat-gated through `commanding_faction`,
  replayable, refused on the `battle_round` feed channel, applied by `handle_unit_order`:
  `unit_new <faction> <parent>` (a new empty unit one size below `parent`, inside its guard; refused for the root, a
  war party, a Squad (nothing is below it) and a unit in no guard), `unit_resize <faction> <squad> <soldiers>` (sets a
  Squad's want), `unit_disband <faction> <unit>` (a non-guard unit that is not its parent's only child; a Squad's soldiers go
  back to work and its children are removed), `unit_rename`, `unit_orders`, `unit_request`, `unit_move <faction> <unit>
  <new_parent>` (under a unit one size up in the same guard; never a guard, the root or a war party),
  `unit_station <faction> <unit> <band>` (`UnitOrderAction::Station { unit, band }`, action `"station"`, `band_id = 3`):
  stations every soldier-holding unit under `unit` (a Squad, a size-0 guard or any container) at a member band of the
  guard's tribe. Per Squad: already there is unchanged; picking the band it stood at before a walk cancels the walk; else a
  walk of `station_walk_turns` from that pre-walk band's camp begins. Refused for the root, a war party, a unit in no
  guard, a container with no Squad under it, an away unit or a container holding one ("that unit is away; recall it
  first."), and a band that is not a member of the tribe. A `unit_march` or `unit_attack` sent at a walking Squad replaces the walk
  (the newer order wins, as a retarget replaces a march target): `launch_party` cancels it (`station_walk = None`, the unit keeps the
  station it set out from) and the party sets out from `StationPlan::walk_position` now, the hex the row publishes, which the
  food sizing measures from (`set_out_tile`). A unit is
  resolved among the commanding faction's own units, so another people's id reads as not yours. An away unit is
  refused `unit_resize`, `unit_disband`, `unit_move` and `unit_request`.
  `unit_march`, `unit_recall`, `unit_attack` and `unit_victory` take a Squad or a war party ("War between peoples").
  There is no national army and no call-up.
- **The wire** (`snapshot/army.rs`, `sim_schema/{state,codec}/army.rs`): `ArmySection { units: [UnitState], sighted,
  occupations, learning, stationWalks }` on `WorldSnapshot.army` / `WorldDelta.army` (`None` = unchanged, else the whole list),
  **viewer-scoped** to the viewer's own faction's units in id order. `UnitState { id, parent, kind (root / guard / squad / unit /
  war_party), level, levelWord, name, leader, homeBand, hasHomeBand (Squads and guards that hold soldiers), warriors
  (soldiers actually standing, aggregated), soldiersWant (want, aggregated), tribe, hasTribe, government, ownOrders,
  ordersFrom, defenceShare, frontOrder, pursue, requested, status, targetBand, ... }`. A soldier-holding unit also
  carries `stationBand` (`station.unwrap_or(home)`, valid when `hasStation`), `walkingTo` (`0` = not walking) and
  `walkTurnsLeft`; a container leaves them `0`, and `x`/`y` for a stationed unit is the station band's tile.
  `ArmySection.stationWalks: [StationWalkState { fromBand, toBand, turns }]` lists every ordered pair of distinct member
  bands of each guard the viewer owns, timed by `station_walk_turns`.
  `ArmySection.attackWalks: [AttackWalkState { unit, enemyUnit, turns }]` (native key `attack_walks`, `[{unit,
  enemy_unit, turns}]`) is one row per (the viewer's level-0 unit that holds a fit soldier, `warriors` above `wounded`, and is in no battle away from home) x (sighted
  army `inSight` now, the set `unit_attack` accepts). `turns` is `army::attack_walk_turns` (`station_walk_turns` at
  `band_move_tiles_per_turn`) from the unit's published `x`/`y` (its party's tile away, its walk's position walking,
  its station camp at home) to the army's present tile: an estimate, since the army moves. The client states no
  march speed of its own. `PopulationCohortState.stationedSoldiers` is the
  fighting soldiers standing in that band's camp wherever their home is (own resident bands only), beside
  `leviedSoldiers`, which stays the band's own staffed row. `ArmyLearningState
  { learnedLevel, learnedWord, nextWord, battlesFought, battlesToNext, guardCapTribe, guardCapCity, ladder, battlesPerSize }` is
  the viewer's people's learning, a whole section on the snapshot. The two caps are levels in the viewer's ladder,
  filled from `ArmyConfig::guard_cap` (the function the guard's growth reads, so the screen and the sim cannot
  disagree). `ladder` is every word of the viewer's naming ladder (`ArmyConfig::ladder_words`, the lookup
  `level_word` uses), so the client can word a cap the people has not reached yet.
- `battle::camp_muster` takes the camp Squad's effective orders (`OrderOfBattle::camp_unit`, read over
  `stationed_squads`); a camp with no Squad (a band in no tribe, or a hand-built world with no tree) opens with the levers.
- **A camp's garrison (`battle/garrison.rs`).** What a camp fields is the fighting soldiers of every unit standing there,
  wherever their home is: `deployment` deals each home band's fighting heads to its home Squads in unit-id order (each up
  to its actual) and credits each share to where the Squad stands (a walking Squad counts in no camp); `force_at(camp,
  ..)` returns the camp's `Force { parts, warriors, weapons, origin }`. Weapons come off the soldiers' HOME shelves: a
  camp other than the home takes whole units off the front of the home's sorted weapon list for the heads it receives,
  camps in band order, and the home camp keeps the remainder. The opening muster, the carried rounds
  (`unit_battle.rs` opening and `fight_camp`), `resolve_battles` and the Warrior card's preview (`camp_preview` with
  `CampKit::Garrison`) all read this one path. A band's own soldiers standing elsewhere or walking are not in its
  `Camp.warriors` nor its in-camp workers; the camp's militia and hidden people, and belief credit, stay at the camp.
  `settle_camp` puts the result back: the army's dead and wounded are whole people split over the homes by heads with
  largest remainder (`Force::split_losses`, each capped at its heads) and come off those cohorts' working bracket and
  Warrior row; the army's weapon wear is split by units over the shelves each item was drawn from
  (`Force::strike_wear` -> `Force::wear_shares`), while the militia's strikes wear the camp's own shelf only. **Army skill
  belongs to the home band**: `settle_raised_skill` settles each band's skill against the fighting soldiers of its own
  Warrior row wherever they stand (home, stationed or walking), never against a camp's garrison headcount. A camp's army
  fights at the soldier-weighted mean of its origin homes' skill (`army_skill_mix`). A band's skill is the average of all
  the soldiers it raised, so only the soldiers who fought are taught: each origin band's level moves by the group's change
  x `fought / raised` (`scaled_skill_change`; `fought` = its heads in the fight, `raised` = its fighting Warrior row, none
  raised = no credit), clamped to `[0, skill_max]`, on both the pack path and the marching-unit path
  (`credit_army_skill`). Guests neither dilute the station band nor lose their own skill, and a Squad left at home earns nothing. A march
  from a stationed Squad sets out from the station band's tile and folds home to its home band.

## War between peoples (`army/march.rs`, `war.rs`)

Design: `docs/plan_battles.md` -> "Sending a unit, and what it carries". A Squad or a war party is sent against a band
of another people as a detached party; the unit stays in the order of battle, marked away.

- **An away unit is `Unit.march: Option<UnitMarch { target, target_name, phase, resume }>`** (`target` is a `MarchTarget`: `Band(BandId)`
  for `unit_march`, `Army { faction, unit }` for `unit_attack`, see "Sighting is a decision"; `MarchPhase`: `Assembling { since_turn }`, `Marching`,
  `Arrived`, `Returning`, and the later `AtGates`, `Engaged`, `AwaitingVictory`, `Meeting`; saved; `resume` is the `(Band target, name)` a unit was marching on when `unit_attack` turned it aside at an army or recon party, see "A chase" — `SAVE_FORMAT_VERSION` 108). `Unit::is_away` reads it. An away Squad keeps its want and holds its party's heads in `Unit.sent`
  (the levy row is short those heads, so the Squad's home actual is 0 while it is out). An away unit is refused
  `unit_resize`, `unit_disband`, `unit_move` and `unit_request` ("that unit is away; recall it first.").
- **A war party's published `expedition_phase`** (`published_expedition_phase`, `snapshot/population.rs`): the party is
  parked at `AwaitingOrders` as a movement lock while it assembles, stands at the gates, waits to fight or fights, but the
  client reads `"awaiting"` as "needs a command". The wire says `"awaiting"` only while the unit's march is
  `AwaitingVictory` (the Raid / Raze / Conquer / Withdraw decision) and `"outbound"` in every other march state. The sim's own
  phase and lock are unchanged; a unit missing from the order of battle publishes the party's own phase.
- **`unit_march <faction> <unit> <target_band> [food=<turns>]`** (`apply_unit_march`) is refused when the unit is not
  the faction's, is not a Squad, is away already or stands no soldiers, when the target is not a band the people has
  met (`dealings::check_destination`, the shipment's gate) or is the people's own. Nothing is taken before every
  refusal is passed. `launch_party` then (1) takes the Squad's **fit** soldiers out of the band's cohort and its levy row (`check_launchable` returns `squad_fit_soldiers`: the Squad's soldiers less its dealt share of the band's wounded warriors; its wounded stay home on the Warrior row and in the band's `WoundLedger`, untouched, and heal there on the normal clock; `Unit.sent` is the fit heads and the food and kit sizing use them), (2) takes
  the unit's requested weapons per item through `BandEquipment::issue_item_to`, freshest first, a short stock staying
  short, (3) takes food by `LocalStore::take_food_mix` up to the **one carry**, the wanted turns being the `food=`
  override or `2 x ceil(distance / pace) + war::ASSEMBLING_TURNS + war.food_margin_turns` (the walk there and back, the assembling turn in camp, then the margin; the `pace` is `hexes_this_turn(&[Mover::People], ..)`, the band walking pace), and (4) spawns the party
  (`ExpeditionMission::Attack { target, unit, target_name }`) **on its home camp's tile, `ExpeditionPhase::AwaitingOrders`, with `march.phase = Assembling { since_turn: tick }`**: nothing moves it (`advance_war`, `advance_expeditions` and `advance_band_movement` all leave it), and it eats as an away party does. `find_party(world, unit)` finds a unit's party by that mission.
- **`war_party <faction> <band> <count> <target_band | unit=<enemy_unit>> [food=<turns>]`** (`apply_war_party`,
  `UnitOrderAction::WarParty { band_id, count, target_band, target_unit, food_turns }`) is the militia's way to war:
  a **temporary** `UnitKind::WarParty` is created under the people's box with the band as its home, `count` of the band's
  **militia** go out as workers (refused for 0, for more than the militia, for more than the band's working-age workers
  that are not already soldiers, and on every refusal a march has), armed from the band's spare weapons, and it marches
  exactly as a Squad does. **Exactly one of `target_band` / `target_unit` is non-zero** (both or neither is refused);
  on the wire `target_unit` is `UnitOrderCommand` field 14, the one `unit_attack` uses. A unit target runs the same gate
  as `unit_attack` (`resolve_army_target`: `own_unit`, `not_sighted`, a Recon or an Army `MarchTarget`) and launches
  through `launch_party`, so the party assembles first and then chases and fights in the open (`battle/field.rs`). A band in no tribe, with no Squad,
  can therefore send its militia at an army in the open. A war party's heads are workers, so no levy row changes. When it
  folds home (or is recalled and folds) the unit is **removed** and its survivors return to the band as workers
  (`settle_folded_units`). A band in no tribe has no other way to send an army.
- **`war_party_limit`** (`army/march.rs`; `WarPartyLimit { militia, spare }`, `.max()`) is the one statement of the most a war
  party can take: the lesser of the band's militia and its **workers to spare** (`work_pool` less the Warrior row). The
  count refusals read it and name the binding side ("Band 1 has 6 workers to spare; 10 cannot be sent."), and the
  snapshot publishes `.max()` as `PopulationCohortState.warPartyMax` (own bands only, appended last; native key
  `war_party_max`), beside `militia`. `.spare` is published as
  `PopulationCohortState.spareWorkers` (own bands only, appended last; native key `spare_workers`).
- **A refused `war_party` files a row labelled "War party not sent"** (`WAR_PARTY_REFUSED_LABEL`, `handle_unit_order` in
  `bin/server.rs`), the reason as its detail, on the same `BattleRound` channel. Every other `unit_*` refusal keeps the
  channel's `"<kind> failed"` label (`command_failure_entry`); the label is composed in the sim, not the client.
- **`unit_supply(food, need_per_turn, weapons) -> UnitSupply { food_turns, in_supply, weapons }`** is the one seam every
  reader of "what does this unit hold" asks (the wire today; the muster and the AI later). `in_supply` is `food_turns > 0`.
- **`war::advance_war`** (Population stage, an exclusive system, `.after(advance_band_movement)` with
  `advance_expeditions` after it; `advance_expeditions` skips an `Attack` party until it is `Returning`) runs per party in
  unit order: an `Assembling` unit stands in its camp (it eats, and starves, as any away party does) until the tick has moved
  `ASSEMBLING_TURNS` (1) past its `since_turn`, then becomes `Marching` and takes its first step that same turn, so a unit raised
  on turn N is on its camp's tile, status `assembling`, at the end of N and one stride out at the end of N+1 (the people who can
  see the camp get `army_sighted` on turn N); the party eats `workers x provision_upkeep_per_worker` (`spoilage::eat_least_time_left`); the unit's
  `warriors` follow the party's working head count; a party that is not returning looks up its target among resident
  bands and turns home (`send_home`) if the band is gone or is now of the marching people (no feed line is filed for it); **a party whose cohort has no fit soldier (`fight_pool() == 0`: every soldier wounded) while still marching, assembling, at the gates or arrived (not Returning, not `is_holding()`) is turned home the same way before it steps** (a party with no one at all is `end_empty_parties`'); otherwise it steps toward the
  target's **current** tile by `movement::hexes_this_turn(&[Mover::People], ..)` (the band walking pace) and, within `war.assault_radius`, halts with
  phase `AwaitingOrders` and `march.phase = Arrived` (it stays out, eating); a party that had no food this turn loses
  `ceil(workers x war.starving_desertion_share)` soldiers, who go back into the home band's cohort as workers (the Squad's want is unchanged). A
  returning party is aimed at its home band by `war::aim_returning_parties` (before `advance_band_movement`, after `follow_armies`: every way a unit is turned home, a settled battle, a broken group, a recall, leaves the party `Returning` and it steps home on the very next movement step) and then left to `advance_expeditions`' ordinary `Returning` arm and fold-back; the turn after it folds, a
  unit whose party is gone has `march` cleared and `sent` zeroed (`settle_folded_units`): a Squad's survivors are workers again and the levy restaffs its row on the next turn; a war party is removed. **A party with no one left ends where it stands** (`war::end_empty_parties`, after `resolve_battles`, before `advance_tribe_levy`): an Attack party whose cohort holds no one (its working bracket is 0; a party's head count is whole from the launch and a battle kills whole soldiers, so it reaches 0 exactly; wounded are inside that bracket) is folded through `fold_party_into_band` (gear back on the home shelf, worn as it is) and settled the same turn, so the Squad reads home at once and the levy restaffs it next turn instead of after an empty walk. Any survivor, wounded included, still walks home. Pinned by `tests/war.rs` `a_party_that_loses_every_soldier_ends_where_it_stands_and_the_guard_refills` / `a_party_with_a_survivor_is_still_away`; whole losses by `a_battle_kills_and_wounds_whole_soldiers`.
- **A source is a target too** (#844, `warn-off.md` -> "Soldiers sent at a source"): `MarchTarget::Source { faction, source }`,
  sent with `unit_march ... tile <x> <y> | herd <id>` or `war_party ...` the same way, and `MarchPhase::HoldingSource
  { since_turn }` (wire word `holding`, not `is_holding()`) is where it ends; `unit_source <f> <unit> raze | take
  [band=<id>]` acts on it. A march on a source halts on the tile (no gates). Lever: `war.source_hold_turns` (10).
- **`unit_recall <faction> <unit>`** (`apply_unit_recall`) turns an away unit's party `Returning` and marks the unit
  `Returning` (it is refused for a unit that is not away). `recall_expedition` on the party's own id has the same effect,
  and the unit reads `Returning` from the next turn.
- **The wire** (`UnitState`, appended): `status` (`home` / `assembling` / `marching` / `arrived` / `returning`, and `at_gates` / `engaged` / `awaiting_victory`), `targetBand`, `targetName`
  (empty when the viewer's people did not know the band's name at launch), `foodTurns`, `inSupply` (`false` and `0` at
  home). The native key set is `status`, `target_band`, `target_name`, `food_turns`, `in_supply`.
- **Config:** `combat_config.json` -> `war`: `food_margin_turns` 2.0, `assault_radius` 0, `contact_radius` 1, `starving_desertion_share` 0.25 are
  read by the march; `unit_sight_tiles` 2 and `last_seen_fade_turns` 5 by the sighted set; `victory_order_wait_turns` 2, `captives_per_warrior` 0.5, `raze_burn_share` 0.5 and
  `conquest_grievance` 1.0 are read by the victory order. `readiness_fresh_at` 0.8 and `readiness_worn_at` 0.5 (the
  fresh / worn / battered cuts, `worn_at <= fresh_at`) and `near_breaking_morale` 0.5 word the force card; `intel_units_certainty` 0.5 gates the
  chain of command on a sighting. All four are validated in `[0, 1]`.

### The march fights (`battle/unit_battle.rs`)

`resolve_battles` runs `resolve_unit_battles` first, then its pack pass (which skips any camp whose battle has a
marching attacker). `Battle.attacker` is an `Attacker` (`Pack { herd }` or `Unit { faction, unit }`; `Battles::begin`
still opens a pack battle, `begin_with` takes either), `GroupKind::Unit` is a people's group on the attacking side
(`defends()` false, `is_people()` true) and `BattleGroup.unit` names the unit. `MarchPhase` gains `Engaged` and
`AwaitingVictory { since_turn }` (`is_holding()` is true for both: `advance_war` leaves such a party where it
stands and never re-reports it `Arrived`).

- **Opening.** Per camp in `BandId` order, a camp with no unsettled battle and Arrived units of other peoples
  targeting it: the people of the **lowest `UnitId`** opens, and every Arrived unit of that people targeting the camp
  joins as its own Unit group (`Engaged`); units of other peoples stay `Arrived` and wait. A camp already in any
  unsettled battle (a pack's included) makes every unit wait. A camp with no working people opens nothing. A unit whose party has no fit soldier (`fight_pool() == 0`) does not join (nor does it stand as a relief), and a camp with no joining unit left opens nothing; `advance_war` sends such a unit home. The camp's
  side is mustered exactly as against a pack (the camp Squad's orders, `camp_weapons`).
- **The Unit group** is `muster`'s army split run on the party: bodies are the party's standing warriors, weapons are
  its own `BandEquipment` (`weapons_on_hand`), defence share / front / pursuit are the unit's **effective** orders, skill
  is the home band's `BandSkill.army` (copied in for the turn, written back). Surprise: a party has no turn-before
  tile, so the camp is surprised unless its people had one of the party's tiles `Active` (`is_surprised`); the
  attack is never surprised. People body, people tire rate, `Mover::People` stride.
- **Orders in the round engine** (`round.rs`, pure). A Unit group's `Regroup` is honoured like a defender's (it takes
  and gives only `regroup_blow_share`); a Unit group's `Retreat` breaks just that group before a blow, and the battle
  ends `CampHeld` when no attacking group still fights. A pack's order handling is unchanged. `StrikeTally.index` names
  the striking group.
- **Losses.** A Unit group's killed come off its party cohort's `working` (`apply_combat_casualties`, belief credited
  at the party's tile) and the unit's `warriors` (wounded stay); its strikes wear its party's `BandEquipment`. The camp's
  dead, hidden and wear are the camp's, as against a pack. A group whose unit is no
  longer `Engaged` leaves the field; a battle with no fighting Unit group left ends `CampHeld`.
- **How it ends for a unit.** A unit whose group broke goes home (`Returning`) the turn it breaks. `CampHeld` or
  `Spared`: every unit still engaged goes home. `CampTaken`: each unbroken Unit group's unit becomes
  `AwaitingVictory { since_turn }` and its party stays at the camp (nothing more happens to it yet); the camp's people
  are not touched. Feed lines (`BattleStarted` / `BattleRound` / `BattleGroupBroke` / `BattleEnded`) go to both peoples.
- **`battle_order <faction> <band> unit=<id> hold|regroup|retreat [pursue=] [front=]`**
  (`apply_unit_battle_order`): gated by the unit's owner (the camp's people cannot order it; another people's unit
  reads "not a unit of your army"); `<band>` is the camp the unit fights at, whoever owns it. Refused when no band has
  that id, no unsettled battle is there, the unit has no group in it or its group has broken. `retreat` is legal.

### Armies that meet on the way (`battle/field.rs`)

Design: `docs/plan_battles.md` -> "Armies that meet on the way". `resolve_unit_battles` runs
`resolve_field_battles` before its camps: it opens the battles contact makes, then fights every unsettled battle in the
open.

- **The site.** `Battle.site` is a `BattleSite`: `Camp(BandId)` or `Field { tile }` (`Battle::site.camp()` is the camp for
  the first, `None` for the second). `Battles::begin` / `begin_with` open a camp battle, `begin_at` takes any site;
  `at_camp` finds only a camp's battle, `of_unit` finds the unsettled battle (camp or field) a unit has a group in.
- **Contact.** After the march step, two away units of different peoples whose parties stand within
  `war.contact_radius` hexes (`combat_config.json` -> `war`, opening 1: the same or an adjacent hex, `0` the same hex) open
  a battle when each is `Marching` or `Returning` (a unit that is `Assembling` in its camp, `Arrived` at a camp, fighting at a camp, waiting for its victory
  order or already in a battle is not eligible; a chaser's contact with its army target is the exception, see "Sighting is a decision") and its party has a fit soldier (`fight_pool() > 0`; the wounded do not count, so an all-wounded unit never opens or joins a battle and `unit_group` returns `None` for it). Units are taken in `UnitId` order; the lowest
  pairs with the lowest-id unit of another people in reach. A unit in contact with a fighter of the other people joins its
  own people's side, in a battle opened this turn or one carried over; a unit of a third people has no side and fights
  no one. A unit is in at most one battle at a time.
- **The groups.** Only `GroupKind::Unit` groups: no Army or Militia group, no victory order. The
  people of the lowest-id unit is the attacking side (`Battle.attacker` names it); the other people's groups carry
  `BattleGroup::holds_side`, which `BattleGroup::defends()` (`kind.defends() || holds_side`) reads wherever the round
  engine asks which side a group is on. Every Unit group keeps its own unit's effective orders, home-band skill, party
  casualties and weapon wear exactly as at a camp. `RoundContext.camp` is the field hex and `hidden` is 0.
  `BattleOutcome::CampTaken` reads "the attacking side prevailed", `CampHeld` "the other side held", `Spared` both broke.
- **No passing through.** `war::stop_at_contact` replays the turn's marches in lockstep, one hex at a time, both sides
  at once (`step_toward(start, target, k)`); the first hex at which two units of different peoples are within
  `war.contact_radius` halts both there, a unit stopped short of its target being `Marching` rather
  than `Arrived`, and the battle opens from where they stand. **A swap is judged first**: two units that swap hexes
  in one step stop on the hexes they stood on before it, since at the hexes they swap to (within any radius of 1 or
  more) they are already past each other. Two units that start a turn side by side are caught this way; that happens
  when a recon skirmish kept one of them out of the contact pass the turn they ended adjacent (the war playtest of
  #1048; `tests/field_battle.rs` `two_marching_parties_starting_side_by_side_meet_instead_of_swapping`). A returning party is walked by `advance_band_movement`
  (before `advance_war`), which records each travelling party's start, target and stride in `war::PartyMoves`
  (rewritten every turn, never saved); the replay reads the returning walk from it, so a returning party is
  checked step by step like a marching one.
- **The march halts.** A unit in a field battle is `MarchPhase::Meeting { returning }` (`is_holding()`; the wire status
  word is `engaged`) and its party's `ExpeditionPhase` is `AwaitingOrders`, so neither `advance_war` nor
  `advance_expeditions` moves it; it eats and starves as any march does. `returning` remembers whether it was walking home.
- **Settling.** A group whose unit is recalled (`send_home`) or whose party is gone leaves the field broken, as at a camp.
  A unit whose group breaks, or is ordered `retreat`, goes home (`Returning`) at once. When the battle ends every group
  still unbroken resumes: `Marching` toward its own target (`Outbound`), or `Returning` if it was returning; a broken
  group's unit goes home. The winner's `march.target` is untouched, so it reaches and fights its target camp later.
- **Feed.** Reuses `BattleStarted`, `BattleRound`, `BattleGroupBroke` and `BattleEnded`, one line to each people in the
  battle, with no band: the detail is `battle=<id> field=<x>,<y> units=<ids>` (`index=` / `outcome=` / `rounds=` on the
  others). Its `BattleRound` line is one per people, see "The one count" below.
- **`battle_order <faction> <band> unit=<id> ...`** finds the unit's group in the camp's battle at `<band>` if it has one,
  else in the field battle the unit fights in (`<band>` must still be a band that exists).
- **The wire.** `BattleGroupState` appends `unitName` (the unit's resolved name) and `unitFaction` (its people's id), empty / 0 for an army or
  militia group. `BattleState` appends `siteKind` (`"camp"` / `"field"`), `fieldX`, `fieldY`; `camp` reads `0` for a field
  battle. A field battle's participants are read off its Unit groups' units; an onlooker whose map holds the field hex `Active` also gets it. Saved
  (`SAVE_FORMAT_VERSION` 96: `Battle.site`, `BattleGroup.holds_side`, `MarchPhase::Meeting`).

### Sighting is a decision (`army/sighting.rs`)

Design: `docs/plan_battles.md` -> "Armies that meet on the way". A people learns that another people's army is near
and chooses what to do about it; nothing fights unless an order or a contact says so.

- **The sighted set.** Each Visibility stage (the last system of its chain, `advance_sightings`), per registered people
  P, an enemy away unit (an `ExpeditionMission::Attack` party of another people, in any phase) is **sighted** when its
  tile is `Active` on P's map (the herd seam: `VisibilityLedger::is_visible`, short-circuited by `fog_enabled`), **or**
  within `war.unit_sight_tiles` hexes (`combat_config.json` -> `war`, opening **2**) of any of P's own away units.
  A marching unit's sight is only that radius: `calculate_visibility` still skips `Expedition` parties, so a march
  never lights P's map.
- **`SightedArmies` is saved state**, not derived (`SimState::sighted_armies`, `SAVE_FORMAT_VERSION` 98 (107 with what a sighting tells),
  classified in `sim_state_coverage`): per people, enemy `UnitId` -> `SightedArmy { faction, name, people_name, tile,
  size, first_seen_turn, level, level_word, status, prev_tile, in_sight, last_seen_turn, ...what the people knows
  (below) }`, plus `positions` (every away
  unit's tile at the last sweep, which `prev_tile` reads). Saved because the edge trigger reads last turn's set (a load must not re-announce every
  army), a `unit_attack` is judged against it before any turn runs, and `first_seen_turn` is a fact nothing rebuilds.
- **The event is edge-triggered.** `CommandEventKind::ArmySighted` (`"army_sighted"`, appended) files one line to P the turn
  an enemy unit enters its set, and again after it leaves and re-enters. Label: `<people>: <unit> sighted at (x, y), N
  soldiers; D hexes <compass> of <own unit>`, where the count is `N` only when the published range is a point, else `L–H` (an en dash). Detail tokens: `unit= faction= x= y= size_low= size_high= kind= status=<unit status word> near_unit=<id> | near_band=<id>
  near_name= distance= direction=`. The "near" part names P's nearest own away unit, else its nearest own band.
- **`unit_attack <faction> <unit> <enemy_unit>`** (`UnitOrderAction::Attack`, `UnitOrderCommand` field 109, action
  `"attack"`, `target_unit = 14`; `apply_unit_attack`) is refused with `own_unit` when the enemy is the sender's own, and
  with `not_sighted` unless the enemy is in the sender's set **now**. A Squad at home launches through the same
  `launch_party` as `unit_march` (same kit and food rules, aimed at the army's current tile); a war party or a Squad
  already away (Assembling, Marching, Arrived or Returning) is retargeted in place (an assembling unit takes the new target and keeps assembling); one fighting or awaiting a victory order is
  refused. A unit whose party has no fit soldier is refused too, `"unit_attack: every soldier in that unit is wounded."` (an away unit by its party's `fight_pool()`; a home Squad by its soldiers less its share of the band's wounded warriors, dealt in unit-id order by `OrderOfBattle::deal_wounded`, the deal the snapshot's readings use; `unit_march` and `war_party` launch through the same `check_launchable`). There is no sally: the camp's soldiers are its Squads, which are sent as Squads.
- **A chase.** `MarchTarget::Army` is walked toward the enemy party's **current** tile every turn (the band-target step,
  halt and `send_home`); contact opens the field battle as for any two armies. If the target party is gone the chaser
  turns home — unless it was turned aside from a camp.
  **A chase resumes the march it turned aside from** (`UnitMarch.resume`, `war::resume_march`). `retarget` (an away unit
  turned by `unit_attack`) saves the camp (`Band` target and name) when a unit that is not `Returning` switches from a `Band` to an `Army`/`Recon`
  target; Army/Recon to Army/Recon keeps what was saved; any retarget onto a `Band`, `unit_recall` and `send_home` clear it;
  a unit launched from home at its quarry, or retargeted while `Returning`, has nothing saved. Contact on a resume turn is judged against the camp's halt (the gates), not the chase's. When the quarry is gone (scattered recon party, army home or
  destroyed) `step_party` takes the saved camp back if it is still another people's (the same check as any march target):
  march target and party mission return to the camp, phase `Marching`, and the unit steps toward it that same turn. A camp
  that is gone or now the marching people's own sends the chaser home as before; a chaser whose own group broke always goes
  home. The rule is the same for every people.
  **A chaser fights its target whatever the target's phase** (`chase_contacts`, `battle/field.rs`): in contact with it
  (`war.contact_radius`; a chaser that walked onto the army halts `Arrived` and still counts), it joins the target's
  unsettled battle, or the camp battle at the camp the target waits at. In the open it takes the side opposite the
  target's; at a camp of the chaser's **own** people it joins the **defending** side as its own Unit group
  (`holds_side`, `Engaged`, orderable by its owner through `battle_order ... unit=`), a relief; at any other camp
  it keeps its distance. A target waiting at one of the chaser's own camps with no battle open yet (a chaser not already
  on its way to that camp) is left for the camp pass to open that turn, and the chaser joins the next. Otherwise (halted anywhere, or `AwaitingVictory`) a
  field battle opens with the chaser attacking; the target resumes its march toward its own target when it ends.
  A relieving group that stands at the end of the camp battle resumes the chase, one that broke goes home. The
  refusal to retarget a unit that is itself fighting or awaiting a victory order stands.
  **A chaser of an army at the gates of its own people's camp goes to defend that camp**
  (`OrderOfBattle::camp_besieged_by_target_of`; the army is `AtGates`, or `Arrived` with no battle yet). `advance_war`
  walks it to the camp's tile (halting within `war.assault_radius`, `Arrived`) instead of the army's, and the field
  pass does not count it a roamer, so it opens no battle in the open. When the camp battle opens
  (`battle/unit_battle.rs`), every such unit `Arrived` at the camp joins the opening on the defending side as its own
  Unit group (`holds_side`, `Engaged`), from the first round; one that arrives after joins under way by the contact
  rule above. If the army leaves the gates first (halted for a victory order, sent home, retargeted) the unit chases
  its tile as any chaser. A unit that **stands at** the besieged camp (`Unit::station_or_home`: its station, else its
  home band, the same notion the garrison muster uses) is exempt: it is the camp's garrison, and sent at the army it
  sorties and fights it in the open. A unit homed at the camp but stationed elsewhere is not exempt, and one homed
  elsewhere but stationed at the camp is. A unit walking to defend is away, so it is never in the garrison the camp
  fields (`stands_at` is `None` while away): the camp battle's own side and the units joining it are disjoint. A chase of an army that is not at the gates of the chaser's own camp is unchanged.
- **A chase that loses its army says so** (`CommandEventKind::ArmyGotAway`, `army_got_away`). `war::tell_chases_lost`
  (exclusive, `.after(advance_expeditions)`, before `post_arrived_envoys`) finds each unit chasing an army
  (`MarchTarget::Army`; `Marching`, `Arrived` or `AtGates`, never returning or fighting) whose target has no live party
  and ends the chase through `end_lost_chase` (the one function `step_party` also ends a lost chase through): the unit
  takes its camp back (`resume_march`) or goes home, and ONE line goes to the chaser's people. It runs the turn the enemy
  folds, while the enemy unit is still in the tree (`settle_folded_units` removes it next turn); it changes orders only,
  the walk starts next turn. Detail `status=fell_back|gone unit= enemy_unit= against= fought=0|1 next=home|camp [camp=]
  x= y= enemy_name= unit_name=`; `fell_back` when the enemy unit was still marked returning, else `gone`; `fought` is
  `last_battle.turn >= left_home_turn`; names ride last with spaces as underscores. The label reads `<enemy> of Faction n
  fell back before <chaser>` or `<enemy> of Faction n is gone; <chaser> gives up the chase`; an enemy out of the tree is
  named by the march's `target_name`. An army destroyed later in the stage (after the system ran) is told by the
  `step_party` path next turn, through the same function.
- **Last seen.** An enemy army that is still away but out of sight stays in the set with `in_sight` false at its last
  known tile, size, level and status for `war.last_seen_fade_turns` turns (`combat_config.json` -> `war`, opening **5**;
  kept while `tick - last_seen_turn <= fade`, `0` keeps none), then drops. It is **not a target**: `SightedArmies::get`
  returns only in-sight entries, so `unit_attack` stays `not_sighted`, and the AI's `war` specialist filters `in_sight`.
  The `army_sighted` event fires whenever an army enters sight from not-in-sight (never sighted, or last seen), and
  `first_seen_turn` restarts then. An army that is destroyed or folds home (no longer an away unit) is dropped at once.
  `prev_tile` is where the unit stood at the previous sweep (itself when new), for the client's heading arrow.
- **The wire.** `ArmySection.sighted: [SightedArmyState { unit, faction, unitName, peopleName, x, y, firstSeenTurn,
  level, levelWord, status, prevX, prevY, inSight, lastSeenTurn }]` (the last seven appended; `level`/`levelWord`/`status`
  are the words `UnitState` carries)
  (`WorldSnapshot.sighted_armies` / `WorldDelta.sighted_armies`, whole-section replace, **viewer-scoped** to the viewer's own
  people). `UnitState.targetUnit` is the chased army's id (0 for a band target); `targetBand` is 0 and `targetName` the
  army's name for an army target.
  `UnitState.x` / `y` (appended last) is the hex the unit stands on: its party's tile while away, its band's camp tile
  at home, `0, 0` for the army root (no band); viewer-scoped like the rest of the army section.
- **What a sighting tells** (`docs/plan_battles.md` -> "Decided: what a sighting tells (#971)"). The sim tracks, per
  viewing people and per entry (armies and recon parties), only what that people has learned, and publishes only
  that; the true `size` stays server-side and is on no wire field.
  - *State on `SightedArmy`* (saved, `SAVE_FORMAT_VERSION` 107): `certainty` (0..=1, kept across a last-seen gap while
    the entry survives, `0` again once it drops), `size_low` / `size_high`, `weapons` (item id -> units, from
    `weapons_on_hand` over the party's `BandEquipment`) + `weapons_seen_turn`, `wounded` (the party cohort's
    `WoundLedger`) + `wounded_seen_turn`, `followed_turns`, and for armies only `stance` (effective `defence_share`),
    `front`, `pursue` + `orders_seen_turn` (read off `OrderOfBattle::effective_orders`).
  - *Each in-sight sweep*: `d` = the nearest eye's wrapped hex distance (any camp, away unit or recon party), at least 1;
    `certainty = min(1, certainty + intel_gain_per_turn x intel_gain_falloff^(d-1))`; the range is `w = round(size x
    intel_count_spread x (1 - certainty))` on each side, placed by `sighting::range_draw(map_seed, viewer, unit)` (a
    seeded splitmix of the three, never turn-dependent) via `sighting::count_range`, so `low <= size <= high`, `low` is floored at 1 for any army
    that holds someone (never "0–N"), and `low == high == size` at certainty 1. Weapons refresh when `d <= intel_weapons_tiles`, wounded when `d <=
    intel_wounded_tiles`, otherwise the last read stands. `followed_turns` counts sweeps on which a recon party of the
    viewer's has `scout_pack.follow.unit == enemy` with the army in sight; it is never reset. Stance, front and pursuit
    are read on a followed sweep once `followed_turns` reaches `intel_stance_follow_turns` / `intel_front_follow_turns` /
    `intel_pursuit_follow_turns`, else kept. A last-seen entry is cloned unchanged, so nothing is learned out of sight.
  - *Wire*: `SightedArmyState` drops `size` and appends `sizeLow`, `sizeHigh`, `certainty`, `weapons:
    [SightedWeaponState { item, name, count }]` (`name` from `EquipmentConfig::item_display_name`), `hasWeapons`,
    `weaponsSeenTurn`, `wounded`, `hasWounded`, `woundedSeenTurn`, `followedTurns`, `hasStance`, `defenceShare`,
    `hasFront`, `frontOrder` (the `front_word` words), `hasPursue`, `pursue`, `ordersSeenTurn`. The `has*` bits are the
    seen-turn `Option`s (turn 0 is a real turn). Viewer-scoped as before.
  - *Levers* (`combat_config.json` -> `war`, validated in `from_json_str`; opening values to playtest):
    `intel_gain_per_turn` 0.25 and `intel_gain_falloff` 0.6 (both in `[0, 1]`), `intel_count_spread` 0.5 (finite, `>= 0`),
    `intel_weapons_tiles` 2, `intel_wounded_tiles` 1, `intel_stance_follow_turns` 1, `intel_front_follow_turns` 2,
    `intel_pursuit_follow_turns` 3, `intel_units_certainty` 0.5 (the certainty at which the chain of command is made out;
    `[0, 1]`). The sim_ai War specialist judges an army by the midpoint of `sizeLow` / `sizeHigh`.
  - *Strength, Readiness and the chain (#1003, `SAVE_FORMAT_VERSION` 109)*. `weapons` keeps the tier
    (`SightedWeapon { item, tier, count }`; the wire still sums by item). **Strength** is the sum of soldier worths
    (`battle/strength.rs`, the ONE function every reader calls: a bare person is worth 1.0, a soldier takes the best-worth
    weapon left, a weapon worth less than bare hands is never taken, skill is not applied; the wire rounds to `uint`).
    Whenever `weapons_seen_turn` is set, `strength_low` / `strength_high` are the soldiers at `size_low` / `size_high` armed from
    the weapons seen; a weapons read is the army's whole stock, so the soldiers past it are bare-handed at both ends and the
    range comes from the count alone (`low == high` at certainty 1). A weapon worth less than bare hands is never taken, so
    it cannot lower a soldier's worth. Weapons never seen -> `hasStrength` false. The true size never enters either end. **Readiness**
    (fit-only strength / strength x the fatigue multiplier of the unit's group tiredness, `0` out of battle) is struck from
    the TRUE roster through the same function an own unit uses, learned within `intel_wounded_tiles` and sharing
    `wounded_seen_turn`, then stale like `wounded`: `hasReadiness`, `readiness`, `readinessWord`, `fatigue`. When `certainty`
    reaches `intel_units_certainty` the entry stores `made_out` and the chain of command (`SightedLeader { unit, name,
    level, level_word }`, parent first, up to but not including its people's root; armies only); below the lever nothing is
    published. Wire: `hasStrength`, `strengthLow`, `strengthHigh`, `hasReadiness`, `readiness`, `readinessWord`,
    `fatigue`, `madeOut`, `chain: [SightedLeaderState { unit, name, level, levelWord }]`.
- **Own Strength and Readiness (#1003).** `UnitState.strength` is the soldiers on the roll (wounded included) armed with the
  unit's weapons: an away unit's party `BandEquipment` (`weapons_on_hand`), a home Squad's share of the camp shelf (the same
  per-item `has` the interim `requested` rows deal, Squads in unit-id order, best worth first); a container sums its
  children. `readiness` is fit-only strength over strength x `fatigue_multiplier(mean tiredness, tiredness_floor)` (tiredness
  is the unit's group's in a battle, `0` out), a container the strength-weighted mean of its children, `1` at Strength 0;
  `readinessWord` is fresh / worn / battered at `war.readiness_fresh_at` (0.8) / `war.readiness_worn_at` (0.5);
  `nearBreaking` is in a battle with morale under `war.near_breaking_morale` (0.5). `PopulationCohortState.campStrength`
  (own bands) is the home guard warriors on the roll plus the militia the muster preview would field, armed best-first from
  the camp shelf, warriors first. Native keys: `strength`, `readiness`, `readiness_word`, `near_breaking`, `camp_strength`
  and the sighted keys above in snake_case.
- **Home-guard Strength.** `PopulationCohortState.guardStrength` (own bands, appended; native `guard_strength`) is
  `campStrength` with the militia left at home: the home Squads' warriors on the roll armed best-first from `camp_weapons`
  through `battle::guard_strength_of` (the same `camp_strength` function and inputs).
- **The levers a force's word is read with** ride `ArmyLearningState` (`intelWeaponsTiles`, `intelWoundedTiles`,
  `readinessFreshAt`, `readinessWornAt`, `nearBreakingMorale`, read from `war`; native `intel_weapons_tiles`,
  `intel_wounded_tiles`, `readiness_fresh_at`, `readiness_worn_at`, `near_breaking_morale`), so the client never
  restates a cut.
- **Battle Strength.** `BattleGroupState.strength` (native `strength`) is the group's standing soldiers' worth: each
  contingent's standing at its mustered `attack` / `defense`, on the people's `person` body or, for a pack, the species'
  `combat` profile (`strength::blocks_strength`, worth measured against the bare person like every other); skill is not
  counted. `BattleViewer` carries the `person` row, the tuning and the fauna config it reads.
- Pinned by `tests/sighting.rs` and the `battle::strength` unit tests.

### Muster points (`army/muster.rs`, #987)

Design: `docs/plan_battles.md` -> "Muster points". A muster point is a named hex a people keeps on a list; an
order carries the **hex**, never the point, so renaming or removing a point later changes no order in flight.

- **State.** `OrderOfBattle.muster: BTreeMap<FactionId, MusterBook { last_id, points: [MusterPoint { id, name,
  tile }], default: Option<id> }>` (saved; `SAVE_FORMAT_VERSION` 114). An id is faction-unique and never
  reused (`last_id` only rises). No default means mustering is off.
- **Verbs** (`UnitOrderAction::Muster*`, `UnitOrderCommand` fields 16-19 `has_muster` / `muster_x` / `muster_y` /
  `muster_id`, filed under the people's root unit like any `unit_*` order): `muster_add <f> <x> <y> <name...>`,
  `muster_rename <f> <id> <name...>`, `muster_remove <f> <id>` (removing the default clears it),
  `muster_default <f> <id|none>`. The name is the rest of the line, trimmed. Refused: a blank name, a name past
  `muster_name_max_chars`, an off-map hex, more than `muster_points_max` points, an unknown id, a people with no
  army yet.
- **The token.** `unit_march <f> <unit> <band> [food=<turns>] [muster=<x>,<y>]` and `unit_attack <f> <unit>
  <enemy_unit> [muster=<x>,<y>]` take the tokens in any order; a repeat or unknown token is refused, and
  `unit_attack` takes no `food=`. An off-map hex is refused. `launch_party` sizes the walk's food as camp to hex
  plus hex to target.
- **The group** (`muster::group_of`): units of one faction with the same muster hex **and** the same target, not
  `Returning`. `UnitMarch.muster: Option<UVec2>` is the hex the unit still gathers at; its wire status word is
  `mustering` (`UnitMarch::status_word`, derived: no new `MarchPhase`). A mustering unit stays `Marching`
  (never `Arrived`, which would open camp battles) and steps to the hex, then waits on it.
- **Release** (`war::release_musters`, a pre-pass at the top of `advance_war`): when every member of a group
  stands on the hex, all drop the muster that turn and step off together. The last arrival therefore reaches
  the hex on turn T and the whole group sets off on T+1; a group of one sets off the turn after it arrives.
  Changing a unit's order (`retarget`, recall, `send_home`) takes it out of the group. Mustering applies only
  before the attack: nothing re-musters after set-off.
- **An army out of sight at set-off** (attack only): `UnitMarch.by_report` is set at release, and the unit
  marches toward `SightedArmies::last_reported_tile(viewer, enemy_unit)` (the ONE function that answers "where
  does this people think that army is"; #1051 will make it lag). When the army comes into sight the flag clears
  and the chase is the ordinary one; reaching the reported tile with nothing in sight holds there (`arrived`).
  `unit_attack` itself stays refused at command time for an army not in sight now.
- **The wire** (append-only): `ArmySection.musterPoints: [MusterPointState { id, name, x, y, isDefault }]` (native
  `muster_points`, `[{id,name,x,y,is_default}]`, the viewer's own list), `ArmySection.musterWalks:
  [MusterWalkState { unit, point, turns }]` (native `muster_walks`, `[{unit,point,turns}]`: each of the viewer's
  soldier-holding level-0 units x each point, `station_walk_turns` from the unit's published hex), and `UnitState`
  `hasMuster`, `musterX`, `musterY`, `musterIn` (group members standing on the hex now), `musterOf` (group size);
  native unit keys `has_muster`, `muster_x`, `muster_y`, `muster_in`, `muster_of`.
- Pinned by `tests/sighting.rs` (the group waits and sets off together, an order change leaves the group, an
  out-of-sight army, the four verbs and their refusals, the checkpoint and the wire) and the `army::muster` and
  `sim_runtime::command_text` unit tests.

### Camp under attack (`war.rs`, `army/sighting.rs`, `battle/unit_battle.rs`)

- **The standoff.** A march on a camp halts `war.standoff_radius` (1) hexes from it, phase `MarchPhase::AtGates { since_turn }`
  (`UnitState.status` `at_gates`), and waits `war.standoff_turns` (1; 0 = no standoff) before it turns `Arrived` and the
  battle opens. The phase is set on the step (`halt_at_gates`) but the `army_at_gates` alert is filed after the
  contact halts (`announce_at_gates`, for units still `AtGates` since this tick), so a unit an army stopped short of the
  gates on that step is `Marching` and gets no alert (`an_army_halted_short_of_the_gates_files_no_gates_alert`). Only a march on a band halts at the gates; a chase (`MarchTarget::Army`) and a field meeting do not. An
  `AtGates` unit is still a roamer for field contact (`battle/field.rs`) and may be retargeted. The camp's people and the
  attacker's are told once, `army_at_gates` (Alert; the client adds the kind to its rung table). The home camp is not
  re-read: the standoff is exactly where the sim_ai seat's Squads answer a weaker army (`at_gates` is a sighted
  status like `marching`) and the militia call is read when the battle opens.
  Units of the camp's own people that were sent at the army (`unit_attack`) from another camp wait at the besieged camp
  and stand with it from the opening round (see "A chase").
- **The closing warning.** A sighted army that moved this sweep and got nearer one of the viewer's camps is `army_closing`
  (Alert), not `army_sighted` (Notable); the kind carries the difference because the client rung is per kind. Detail adds
  `toward_band`, `toward_band_name`, `hexes_away`, `turns_to_reach`; `SightedArmyState` gained `towardBand`,
  `towardBandName`, `hexesAway`, `turnsToReach` (0 when not closing). The real target is never published: the camp is the
  nearest of the viewer's own camps the observed motion approaches.
- **Scouts follow an army (a recon party; the player-facing word is "Recon", the code says scouts).**
  `send_expedition <f> <band> <workers> <x> <y> [kit <id>] follow <enemy_unit> ...` (`SendExpedition.follow_unit`, proto
  field 9): the army must be in the people's sight now (else a refusal naming the recon party), the launch line reads
  `<band> recon -> (x, y)`, and `war::follow_armies` (before `advance_band_movement`) re-aims the party each turn at
  `war::watch_tile`: the tile at **its own sight range** (`war.unit_sight_tiles`, never nearer than 2, so never adjacent)
  from where its people last saw the army, **on the follower's own side**. It turns home (`Returning`, `follow` cleared)
  when the army is destroyed or walking home, is out of sight for `war.scout_follow_lose_turns` (2) turns, or the
  provisions no longer cover the walk home plus one turn (`workers x provision_upkeep_per_worker x (turns_home + 1)`).
  `recall_expedition` clears the follow too. State: `ScoutPack.follow` (`ScoutFollow { unit, lost_turns }`).
  A recon follow party is bounded by the war party's workers to spare (`war_party_limit(..).spare`), not by
  `partyable`, so it may take a worker off a job; the next turn's `LaborAllocation::normalize` sheds the over-committed
  row through the shedding order and `announce_shed_crew` files the feed line. Every other expedition keeps `partyable`.
- **Recon parties are seen and chased (`army/sighting.rs`, `battle/recon.rs`).** ONE function, `sighting::seen_from(kind,
  distance, war)`, answers who sees what for every observer (an away unit, a recon party, a camp): an army is seen within
  `war.unit_sight_tiles`; a recon party only within `unit_sight_tiles - war.scout_conceal_tiles` (opening 1). A recon
  party is an entry of `SightedArmies` under the key `recon_key(BandId)` (`1 << 62` + the party's durable id) with
  `SightedArmy.kind = Scouts`, `size` its working hands, `level_word` "recon", name `<band> recon`; it is never "closing".
  Entering sight tells the viewer **`scouts_sighted`** (`CommandEventKind::ScoutsSighted`, Notable, label `... recon
  sighted ..., N people`, detail `unit=<key> ... kind=scouts`). `unit_attack <unit> <key>` takes it: the march target is
  `MarchTarget::Recon { faction, party }`, walked to the party's current tile (a party that has gone home is "gone", so a
  chaser with no camp to resume turns home; one turned aside from a camp marches on to it, see "A chase"). Contact within `war.contact_radius` runs one turn of rounds on a transient two-group `Battle`
  (`battle::recon::resolve_recon_skirmishes`: the unit's own muster against the party's bare hands with
  `break_point = war.scout_break_share`, opening 0.15); both cohorts take deaths and wounds, a broken party turns home with
  its follow cleared, and a broken chaser goes home. Both peoples get a `battle_ended`-kind line (`recon=1`,
  `unit=` the army that caught it); the party's own people's line adds `followed=<unit>`, the army it was sent after.
  `UnitState.targetUnit` publishes the key for a recon chase. In the sim_ai War specialist a sighted recon party is a
  `sighted_armies` row like any other (reach and odds apply, war appetite gates the bid), except that a unit on its way
  to a camp is not sent at one.
- **An army that walked this turn attacks no recon party (#1049).** `advance_war` writes `war::MarchedThisTurn` (the units
  whose step was above 0 hexes, a returning unit's included; derived, never saved) and `resolve_recon_skirmishes` skips
  those chasers. The follower steps first (`follow_armies` aims it, `advance_band_movement` walks it), so an army at the
  same pace walks up to it every turn and never strikes. `halt_at` stops a recon chase at `contact_radius`, not on the
  party's hex: a chaser already beside a party that did not step away stands still, and so attacks. Contact between two
  ARMIES does not read the set; they fight the turn they meet. Tests: `tests/sighting.rs` (`an_army_that_moved_this_turn_...`,
  `a_recon_party_that_stands_still_...`).
- **The round log.** `BattleState.roundLog: [BattleRoundState { round, groups: [BattleRoundGroupState { standing, killed,
  wounded, broken }], hiddenKilled, hiddenWounded, turn }]`, one entry per round fought over the battle's whole life,
  oldest first (`Battle.round_log`, never cleared; `SAVE_FORMAT_VERSION` 115). `round` is `rounds_fought` after the round
  (cumulative across turns) and `turn` is the tick it was fought on (`RoundContext.turn`, the clock `startedTurn` uses),
  so a client derives turn-within-battle and round-within-turn from the two. Groups are only ever appended to a battle
  (reinforcements), so an early entry can hold fewer groups than a later one; groups are in `BattleState.groups` order. Every figure is **cumulative after the round**: the group `killed` / `wounded` are the group's
  whole-battle ledger, and the row's `hiddenKilled` / `hiddenWounded` are `Battle.hidden_killed` / `hidden_wounded` at
  that point. `BattleState.hiddenKilled` / `hiddenWounded` (appended last) carry the battle's total of the camp's hidden
  people (non-combatants a stray reached), whole, which no group's ledger holds; the true camp dead of a battle is the
  army and militia groups' `killed` plus `hiddenKilled`.

- **Occupations.** `ArmySection.occupations: [OccupationState { band, bandName, faction, unit, unitName, peopleName,
  sinceTurn, decideByTurn }]`, one per unit `AwaitingVictory`, `decideByTurn = sinceTurn + war.victory_order_wait_turns`; shown
  to the occupier's people (the unit's faction, who chooses Raid / Raze / Conquer) and the occupied band's people, once each, absent once the order is given.
- **Morale shock.** Through the existing morale mechanism: `PopulationCohort.pending_war_shock` is consumed by
  `simulate_population` into a new `MoraleContributions.war` factor (`MoraleCause::War`, wire code 7, published as
  `moraleWar`). Taking the camp adds `war.camp_taken_morale_shock` (0.3); each warrior lost defending it adds
  `war.warrior_lost_morale_shock` (0.02). No per-event reason string rides the wire; the client words `moraleCause` 7.
- **Unit status fields.** `UnitState` carries `soldiersWant` (the want a Squad is asked for), `fallenLastBattle`,
  `lastBattleTurn` (+ `hasBattle`, since turn 0 is a valid turn), `strengthLastBattle` (the head count the unit's group
  fielded, its `BattleGroup.start_count`, set by `record_last_battle` alone, so a refill or a want change never moves it;
  the client's troop bar is that battle, not today's standing) and `breakPoint`. `UnitState.wounded` counts the
  unit's wounded warriors (see "Wounds").
- **A unit defending the camp it stands in reads the camp's battle** (#1049). Its soldiers fight pooled in the Army group,
  whose `unit` is `None`, so `Battle.defenders: Vec<(UnitId, heads)>` (`Force::units`, `garrison::units_at`; set when the
  battle opens, against a pack or a march; `SAVE_FORMAT_VERSION` 120) is what ties the two. `Battle::defending_units` lists
  the ones still standing at the camp with what each fielded and its share of the group's dead (`split_whole` by heads).
  `unit_battle_readings` gives them the group's battle, morale, tiredness and `routed` (not on a `carried` battle), and
  `record_defenders_battle` stamps `last_battle` when the battle ends. While any unit is in a battle, `fallenLastBattle` /
  `strengthLastBattle` are that battle's figures so far; `lastBattleTurn` / `hasBattle` move only when it settles, which is
  how the client tells *Defending the camp* from *Held the camp* (`HudCampStoryVocab.is_defending`). A defending unit has
  status `home` and may still be sent (`is_sender`, `ArmyTree.can_attack`). Its battle orders stay on the camp's army row.
- **`UnitState.leftHomeTurn`** is the tick the unit's current (or latest) trip away began: `Unit.left_home_turn`, stamped
  once in `army::march::launch_party` when `march` is set (the earliest non-home state, so assembling or mustering at camp
  counts), unchanged while away and kept once home; `0` = never left. A battle was fought on this trip when
  `lastBattleTurn >= leftHomeTurn` (the client gates on status != home). Saved (`SAVE_FORMAT_VERSION` 117).
- Pinned by `tests/war.rs` (standoff, round log, occupation, shock, unit row), `tests/sighting.rs` (closing, follow) and
  `sim_ai` `an_army_standing_at_the_gates_is_answered_by_the_home_guard`.

### Wounds (`wounds.rs`)

People hurt in a battle (a field or camp fight, a recon skirmish) or on a hunt (`hunt_injury_damage_per_animal`) are
**wounded**: out of work and out of the fight for `war.wound_heal_turns` (3) while still eating. When the clock runs out
`war.wound_disability_share` (0.2) of the healed are **unfit to fight**, and `war.wound_invalid_share` (0.25) of those
are **unable to work**; shares accrue fractionally (a whole person crosses only when the running share does).
- **Stored on the cohort** (`PopulationCohort.wounds: WoundLedger`: buckets by turns left, `unfit_to_fight`,
  `unable_to_work`, the two accruals; saved, `SAVE_FORMAT_VERSION` 100). `heal_wounded` runs before the meal and trims the
  Warrior row to the fit.
- **One function per reader**: `work_pool()` (staffing, labor, parties; replaces `available_workers(working)`),
  `fight_pool()` / `fight_pool_scalar()` (musters, unit strength), `fighting_warriors(row)` (the Warrior row less its
  wounded warriors), `warrior_row_cap()`. A wounded warrior keeps his place on the row and does not fight.
- **Fold-back and fission**: a party's ledger is absorbed into the home band's (`WoundLedger::absorb`, clocks kept); a split
  hands the wounded over in proportion; a launched party starts with none, because a Squad's launch takes only its fit soldiers (`tests/sighting.rs` `a_launch_takes_the_fit_soldiers_and_the_wounded_stay_home_and_heal`).
- **A launched Squad's wounded are not dealt to the Squads still home.** `OrderOfBattle::deal_wounded` (the one deal the snapshot and `squad_fit_soldiers` share) first sets aside the wounded of Squads that are away, left home when only their fit soldiers went (`left_at_home`, or the row's heads beyond the home Squads' summed wants once the levy has restated the row), and only the rest of the band's wounded warriors are dealt to the home Squads. Pinned by `tests/sighting.rs` `a_launched_squads_wounded_left_home_are_not_dealt_to_the_squad_still_there`.
- **Wire** (appended): `PopulationCohortState.{wounded, unfitToFight, unableToWork}` and `UnitState.wounded`.
- Pinned by `tests/wounds.rs`, `wounds.rs` unit tests, `hunt_yield_vector::a_hunt_wounds_hunters_who_are_then_out_of_work`.

### The victory orders (`army/victory.rs`)

`unit_victory <faction> <unit> raid|raze|conquer|withdraw` (`apply_unit_victory`) is refused unless the unit is the
sender's and `AwaitingVictory`. `resolve_victory` does the order, then `send_home`s the unit; every other unit of the same
people `AwaitingVictory` at that camp withdraws (the first order applies to the camp). A unit still waiting
`war.victory_order_wait_turns` turns after `since_turn` **Raids by default** (`advance_war`, before the party moves). A camp
gone, or already of the unit's people, sends the unit home.

- **Raid.** Free load = `carry_capacity_of(party working)` less `held_load` of the party's pack and gear (the one carry).
  Taken from the camp in order: kit units (freshest first, `issue_item_to` into the party's `BandEquipment`), food
  (`take_food_mix`), materials per batch. Food and materials are booked on the camp as `TransferCause::Plunder` (11, route,
  `Out`, counterparty the raiding unit's home band); they fold home as `PartyHome`. **Captives are workers only**:
  `min(floor(captives_per_warrior x standing warriors), camp workers)` move from the camp's `working` to the party's
  `working` and fold into the home band's working pool; the unit's `warriors` never rise with them (`step_party` keeps
  `warriors = min(warriors, party workers)`), so they do not join the Warrior row.
- **Raze.** Raid, then `raze_burn_share` of the camp's food, fodder and every material is destroyed (food booked in
  `last_food_left_behind`, the identity's loss term). The camp's own improvements (the set
  `follow_the_band_to_its_new_people` moves: patches and herds only this band works and its people own, never roads) are
  wrecked: a patch's ladder position goes to unstarted and its owner lapses, a herd's owner is cleared. The band stays.
- **Conquer.** The camp's cohort takes the unit's people and `grievance = conquest_grievance`, through
  `follow_the_band_to_its_new_people` (run from a `SystemState`) and `push_band_changed_hands_events`; the band's
  leader changes people with it (`leaders::reconcile_world`) and the order of battle
  re-parents its units on the sync. Grievance decays only while `discontent_fraction <= 0` (`grievance_decay`), so
  conquest unrest fades once the band is content.
- **Withdraw.** Home, nothing taken.
- **Feed.** `camp_raided` / `camp_razed` / `camp_conquered` / `camp_withdrawn` (`CampWithdrawn`, appended last, filed on
  `Withdraw`, which used to file nothing), two rows each (`side=lost|gained`, tokens `band= from= to= captives=`), the
  `band_changed_hands` shape, built by `push_camp_events`. A raid, raze or conquest row also carries what moved, the same
  on both rows, whole numbers rounded down: `food=<n>` (the `take_food_mix` take), `took=<id>:<n>,...` (every kit item
  and material batch carried off, summed per id, kit ids as `equipment.json`, material ids as `materials.json`; left
  out when empty) and, on a raze only, `burned_food=<n>` and `burned=<id>:<n>,...` (the `raze_burn_share` destroyed:
  the fodder under id `fodder`, then each material; left out when empty). A conquest and a withdraw carry no goods
  tokens (`captives=0` on both). `raid()` returns the itemised take and `raze()` what it burned; the label sentence
  stays as it was ("withdraws from" for the new kind) and the client composes its own. The sim's `sim_ai` reads no `camp_*` event (only the
  `command failed` label suffix), so the AI is unchanged.

Pinned by `tests/war.rs` (the refusals, the launch's debits, the box's soldiers unchanged beside an away Squad, a war party out and back, the walk after a moved
camp, desertion on no food, the recall, a checkpoint mid-march, the decoded frame).

### Conquering a people's last band

A conquest flips the camp's band to the conqueror, so the conquered people is left with no band. The world keeps
turning: the turn runs, snapshots for every viewer capture, the order of battle syncs (the bandless people's army
root and units drop out) and nothing panics (`tests/war.rs`, `conquering_a_peoples_last_band_…`).

### The one count (`BattleRound` feed lines)

Every `BattleRound` line is worded from the **receiving people's** side and carries
`killed=<n> wounded=<n> theirs_killed=<n> theirs_wounded=<n>`: that people's dead and wounded this turn (the camp's
include the hidden people lost) and the other side's, whole integers. A camp line also has `band= battle= rounds=` (a
pack's adds `species=`); a march's line at a camp adds the same, and a field line has `battle= field=<x>,<y> rounds=`. A
pack line's `theirs_*` are the pack's bodies; a unit battle's camp line sums every attacking people's groups. The sim
composes the label, and its N is the line's `killed=`. There is **one line per (people, battle)**, summing that people's
Unit groups (no `unit=` token); a camp's `theirs_*` is every attacker, an attacking people's `theirs_*` is the camp's
total, and in a field battle each people's `theirs_*` is the other peoples' sum.

**The band keeps its last camp battle** (#975). `PopulationCohort::last_camp_battle: Option<LastCampBattle>` (saved,
`SAVE_FORMAT_VERSION` 108) is written by `battle::record_last_camp_battle` in `resolve_battles` and in the camp side of
`resolve_unit_battles`, after the turn's casualties: `{ battle, turn, killed, wounded, militia_killed, militia_wounded,
heal_turn }`. `killed` / `wounded` are the same count as above (Army + Militia groups' ledgers plus `hidden_*`),
read off the battle's cumulative ledgers, so one battle id accumulates across rounds and turns and a new id replaces the
record; `turn` is the tick of the latest round (the feed's turn); `heal_turn` is that tick plus `wound_clock` from the latest
turn that wounded anyone. Field battles never write it. It rides `PopulationCohortState` for own resident bands
(`hasLastBattle`, `lastBattleId`, `lastBattleTurn`, `lastBattleKilled`, `lastBattleWounded`, `lastBattleMilitiaKilled`,
`lastBattleMilitiaWounded`, `lastBattleHealTurn`, appended last) so the figure outlives the settled battle's one frame.
`militiaCanAnswer` (appended last) is `Muster::militia_called` off the same `camp_preview` the Warrior card reads - the
card's militia clamped to the workers in camp (wounded, unfit, warriors and posted-party workers out) - recomputed every
frame. Pinned by `tests/battle_camp.rs` and `tests/battle_wire.rs`.

## Leaders in the fight

`BattleGroup.lead` is `Lead { both, attacking, defending, hold }`, all 0 with no leader
(`leadership.md` -> "Leader statistics"):

| Share | Applied in |
|---|---|
| `both` | attack and defence x `(1 + both)`, beside skill (`front::effective`) |
| `attacking` | added to the attack factor of a group that does not defend (`front::effective`) |
| `defending` | added to the defence factor of a group that defends (`front::effective`) |
| `hold` | the break share x `(1 + hold)`, before the floor and the cap at 1 (`round::break_share`); a group with its own `break_point` keeps it |

It is set each turn where skill is copied in, from where everyone stands then
(`leader_help::Leads`). A camp's pooled army takes the soldier-weighted mean of each share over its
units; militia and packs take nothing. A shaken unit loses its own leader's part of all four and has
`shaken_penalty` off `both`. The unit card's break point takes the same `hold`
(`CommandView::hold_of`; a unit made of others reads the soldier-weighted mean of its Squads).

## Headquarters (`army/headquarters.rs`)

Every unit above Squad size has one: `Unit.headquarters` (home band = its first Squad's, the hex, a
goal `Camp` / `Hex` / `With`, the people wanted). It opens in its home camp.

- **Its people** (`command_config.json` -> `headquarters_people`) are asked of the home band's levy
  row on top of its Squads' wants and are dealt before them, so a short levy costs the Squads
  soldiers and never the headquarters its people. `OrderOfBattle::squad_actuals` takes the WHOLE
  row and leaves them out itself (so `garrison::Homes::row` is whole too); any other reader of the
  row as soldiers takes `OrderOfBattle::soldier_row`, never both. They never fight, are never called to the militia, and are not in
  camp while the headquarters is elsewhere (`battle::system::HqHeads`).
- **It walks by itself** at the end of `advance_war`, people on foot, by the band's step; `Camp` and
  `With` follow. Water is not entered. `unit_headquarters <faction> <unit>
  at=<x>,<y>|band=<id>|with=<unit>` sets the goal, refused during a battle on its hex.
- **Command range** (`leader_help::command_range`): the level's range (3, 5, 7, 10, 15, 23, 34) plus
  the whole hexes its leader's statistics give (`range_hexes`), times the medium.
  Distance is **word distance**: a hex costs 1, a step between two kept built roads
  `road_hex_cost`, another people's road discounted as `road_reach_for` decides. Help is whole
  within the range, falls evenly to 0 at `range_fade_multiple` times it, and is 0 with no people.
- **Units it handles**: its **load** is the units directly under it with a soldier standing (the
  whole branch counted, home or away); its **limit** is `headquarters_units` plus the whole `units`
  of its leader's statistics. Past the limit, everything that leader sends down (help, `attacking`,
  `defending`, `hold`, to every unit below) is x `(limit + over_units_share x (load - limit)) /
  load` (`leadership::over_load_factor`, which a leader's reach also uses). The range, the
  experience gained and a Squad's own leader are untouched.
- **Overrun** (`overrun_headquarters`, in the aftermath step): an enemy away unit with a fit soldier
  within `war.contact_radius`, unless it stands in a camp of its people or on the hex of one of
  their soldier units; then only when that camp is taken or a unit breaks there. The nearest
  enemy unit is credited, then the lowest unit id. The leader dies
  (`headquarters_leader_death`), its people die as combat casualties on the home band, it re-forms
  at home for the levy to refill, and both peoples get `headquarters_overrun`. It is an attack, so
  the two peoples are hostile (`warn-off.md` -> "Hostility").
- **Sighted** outside a camp of its people like a recon party (`SightKind::Headquarters`, key
  `HQ_KEY_BASE`, count = its people), and a legal `unit_attack` target.
- **Sent at.** The chaser halts within `war.contact_radius` of its hex. An away soldier unit of its
  people on that hex is the chaser's army (`battle/field.rs`), so they fight in the open; with no
  guard it is overrun. Once it stands in a camp of its people the chase is over as for an army that
  went home: the chaser resumes the march it turned aside from, else goes home.
- **Read**: the viewer's own `UnitState` rows (`snapshot/command.rs`) and the seat-gated
  `command_range` query, both off `leader_help::CommandView`, which the battle reads too.
  The query also answers `turns_away`, the walk to the asked hex, and an enemy within `exposed_tiles`.
  A headquarters' own `helpers` rows are the leaders above it with the reach at its hex, `percent` 0:
  help goes to soldier units, so a headquarters states only where it stands
  (`CommandView::leaders_over`).
  `UnitState` carries `hqEnemyNear` with its distance for any enemy that near, and `hqExposed` only
  when nothing guards the headquarters.
  `UnitState.hqUnits` / `hqUnitsLimit` are the load and limit (0 with no headquarters), and the
  query's `units_limit` is the limit under the asked leader (0 for a soldier unit).
  For a soldier unit the query answers `help_percent`: what it would fight at with the asked leader in
  its own post (`CommandView::help_under`).

## Species fields

`SpeciesDef.speed` (hexes a turn; `0` = never gives chase) is required positive for a **carnivore** with
`aggression > 0` - a herbivore's `aggression` is how it fights a hunter, not a raid on a camp. `SpeciesDef.battle_success`
(`BattleSuccess`) is what the pack does once it wins at a camp; the wolf ships `sniff_and_leave`.

## Config files

| File | Purpose |
|------|---------|
| `src/data/combat_config.json` → `battle` | `rounds_per_turn` 3, `regroup_blow_share` 0.25, `stray_share` 0.1, `break_point_defence` 0.35, `break_point_attack` 0.2, `break_min_losses` 2, `pursuit_blow_share` 0.5, `militia_opening_share` 0.3, `opening_defence_share` 0.8, `tiredness_per_round` 0.15, `tiredness_floor` 0.4, `recovery_waiting` 0.1, `recovery_regroup` 0.05, `recovery_overnight` 0.8, `skill_max` 0.5, `skill_trained` 0.15, `train_rate_per_turn` 0.01, `battle_gain` 0.02, `skill_tier_trained` 0.10 / `skill_tier_seasoned` 0.25 / `skill_tier_veteran` 0.40, `surprise_ready_share` 0.5, `surprise_landing` 0.6. People on foot walk `labor_config.json` -> `band_move_tiles_per_turn` (1), the one pace bands and work parties walk (`movement::MovementTuning::from_labor`); the battle block has no speed of its own. All opening values to playtest; the block is required. |
| `src/data/army_config.json` | `ladders` (`decimal`: Ten, Hundred, Thousand, Ten-thousand, Host, Great Host, Grand Host, Army; `reed`: Hearth, Spear, Banner, Host, Great Host, Horde, Great Horde, Army; `modern`: the US Army chain, Squad, Platoon, Company, Battalion, Brigade, Division, Corps, Army) - the level words a faction's units take, one ladder per start archetype (`start_profiles.json` -> `unit_ladder`: `major` `decimal`, `minor` `reed`); a level past the end reads the last word. `guard_word` ("Guard"), `city_word` ("City") and `war_party_word` ("war party") (the words a guard, a city guard and a war party are named with), `battles_per_size` 3 (battles a people fights to learn the next unit size), `guard_cap_tribe` 2 and `guard_cap_city` 3 (the biggest unit size, a ladder index, a tribe's and a city's guard grows to), `muster_points_max` 12 (muster points a people may keep) and `muster_name_max_chars` 32 (the longest muster point name; both validated >= 1). Strict loader (`ARMY_CONFIG_PATH`); a blank id or word, a repeated word in a ladder, an empty file or an archetype naming an unknown ladder is a boot panic. Content, not tuning |
