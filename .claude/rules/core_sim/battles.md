---
paths:
  - "core_sim/src/battle/**"
  - "core_sim/src/movement.rs"
  - "core_sim/src/army/**"
  - "core_sim/src/army_config.rs"
  - "core_sim/src/snapshot/army.rs"
  - "core_sim/tests/battle*.rs"
  - "core_sim/tests/order_of_battle.rs"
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
  resource rides the checkpoint and the save as it stands (`SimState::battles`).
- **Every draw is seeded from `(map_seed, tick, battle id, round)`**, rollback-stable like the herd movement draws.

## Types (`battle/mod.rs`)

`BattleId` (never 0) - `BattleSite` - `GroupKind` (`Army` / `Militia` / `Pack`) - `Stance` (`Defence` / `Attack`) - `GroupOrder`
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
- **A battle reaches every people in it.** The camp's people, the attacking unit's people (`Attacker::Unit.faction`) and any
  people with a `Unit` group in it (read off `group.unit` through the order of battle) get it; a third people never
  does. `BattleViewer` (`snapshot/battles.rs`) carries the viewer's faction, own bands, the order of battle and the
  attacking units' resolved names (`attacker_names`, built over every band's name, so a rival unit's name resolves).
- `BattleState` also carries `attackerKind` (`"pack"` / `"unit"`), `attackerFaction` (valid when `hasAttackerFaction`,
  because faction 0 is a real people), `attackerUnit` (0 = none) and `attackerName` (the unit's resolved name, or the
  pack's species display); `attacker` and `species` keep their meaning (herd id or `unit-<id>`; species display).
  `BattleGroupState.unitId` is the unit that fights as the group (0 = none).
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
- `PopulationCohortState` gains `armyDefenceShare`, `militiaCall` (none/half/all), `pursueBroken`, `armyToe` /
  `militiaToe` (`BattleToeRow { stance, item, count, attack, defense }`), `armedCount`, `armedShort`, `militiaShort`, `frontOrder`, `armySkill` / `armySkillTier`, `militiaSkill` / `militiaSkillTier`. They are read off
  `camp_preview`, the same `camp_muster` a battle opens with, so the card cannot drift from what would be fielded.
  `armedCount` is armed army plus armed militia; `armedShort` is bare warriors plus workers the call asked for that no
  weapon could arm; `militiaShort` is the second part alone. Own resident bands only (not on the redaction allow-list).
- `SubsistenceSection.defaultWarriorKitId` is gone: the Warrior row has no kit.

## The Warrior card's settings

`LaborAllocation::militia_call: MilitiaCall` (inside its `PartialEq`) is the one setting still on the labor card.
The army's **defence share, pursue switch and front order are the band's Home unit's orders** (`army::UnitOrders`,
below); the card reads and writes them there, and the muster reads the Home unit's *effective* orders.

## The commands (`battle/orders.rs`, proto 107 and 108)

Two verbs, both addressed to a band, gated by `commanding_faction` like every faction-bearing order, refused
on the `battle_round` feed channel, and replayable (they mutate the world):

- `warrior_settings <faction> <band> [defence=<0..1>] [militia=none|half|all] [pursue=on|off] [front=strike_hard|wear_down]`
  (`WarriorSettingsCommand`, every setting optional on the wire, at least one required). It syncs the order of
  battle, then writes `defence`/`front`/`pursue` as the band's Home unit's **own** orders (a whole set, started from
  the one the unit follows now) and `militia` on the `LaborAllocation`; a field left out stands as it was. The card is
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

## The order of battle (`army/`)

Design: `docs/plan_battles.md` -> "Decided: rival bands". A faction's army is a tree of **units** held in the
`OrderOfBattle` resource (`SimState::order_of_battle`, checkpoint and save; `sim_state_coverage` lists it). It is
state, not config: nothing rebuilds a drafted unit.

- **Types.** `UnitId` (never 0, minted from `OrderOfBattle::next_id`), `UnitKind` (`Army` root, `Band`, `Home`,
  `Drafted`), `Unit { id, faction, parent, kind, band, name, leader, warriors, orders, requested }`, `UnitOrders
  { defence_share, front, pursue }` (always a **whole set**), and `OrderOfBattle { next_id, units: BTreeMap, ladders }`.
  `Unit.warriors` is stored only for a Drafted unit; every other count is derived (`warriors_of`): the Home unit holds
  its band's Warrior row less what the band's Drafted units hold, a Band unit or the root sums its children, and a
  Drafted unit is its own men plus its sub-units'.
- **The tree follows the bands.** `sync_order_of_battle` (`army/system.rs`, Population stage, after
  `settle_chief_sources` and before `muster_carried_battles`) makes sure every faction has a root, every resident band a
  Band unit under it and a Home unit under that, re-parents a band's whole subtree when the band changes people, drops a
  vanished band's units, and shrinks Drafted units newest-first when the Warrior row falls below what they hold (a unit
  that reaches 0 is removed and its children move up). `sync_order_of_battle_world` is the same pass for a command or a
  hand-built world; every command body calls it first, and it inserts an empty tree into a world that has none.
- **Levels and words are derived.** A leaf is level 0, a parent one more than its deepest child (`level_of`); the word
  is `ladder[min(level, len-1)]` off the faction's naming ladder (`army_config.json`). The ladder id is the faction's
  start archetype's (`start_profiles.json` -> `unit_ladder`; `StartProfiles::validate_against_army` is a boot check) and
  is stored in `OrderOfBattle.ladders` when the faction's root first appears, because the archetype assignment is
  transient and not saved; a people that breaks away inherits its parent's (`grow_faction_roster` ->
  `inherit_ladder`). Derived names: `<Band> <word>` for a Band unit, `<word> of <Faction>` for the root, `<ordinal>
  <word>` for a Drafted unit, the config's `home_unit_name` for Home. A player's name overrides all but Home's.
- **Leaders.** No unit starts with a leader (`Unit.leader` is empty). A band's chief (`BandLeadership.leader`) leads the
  band's `Band` unit, kept in step on every sync (a chief arriving later, a band changing hands); the root, the Home
  unit and every Drafted unit are leaderless. `BandFacts.chief` carries the name into the pure sync. The wire's
  `UnitState.leader` is empty for no leader.
- **Effective orders** (`OrderOfBattle::effective_orders`): the unit's own set, else the nearest ancestor's, else the
  `battle` levers (`UnitOrders::opening`). It returns the set and the unit it came from (`ordersFrom` on the wire).
- **Requested** (`army/requested.rs`): the default is `round(warriors x defence_share)` of the best weapon for defence
  plus the rest of the best weapon for attack (`best_weapon`, ties broken by item). Only an **override** (item ->
  count) is stored on the unit; `has` is the interim camp share (the band's weapon stock allocated Drafted units
  before Home, then totals aggregated up the tree). Rows ride only where requested or held is above 0.
- **The commands** (`army/orders.rs`, proto field 109 `UnitOrderCommand`, one `action`-keyed message like
  `TribeOrderCommand`, `CommandPayload::UnitOrder { faction_id, action: UnitOrderAction }`), all seat-gated through
  `commanding_faction`, replayable, refused on the `battle_round` feed channel, applied by `handle_unit_order`:
  `unit_draft <faction> <band> <warriors> [name=<text>]`, `unit_resize <faction> <unit> <warriors>`, `unit_disband
  <faction> <unit>`, `unit_rename <faction> <unit> [<name>]`, `unit_orders <faction> <unit> (follow | [defence=<0..1>]
  [front=...] [pursue=on|off])`, `unit_request <faction> <unit> <item> (<count>|default)`, `unit_move <faction> <unit>
  <new_leader>`. A unit is resolved among the commanding faction's own units, so another people's id reads as not yours.
  Draft/resize/disband/move work only on Drafted units; draft past the home guard's headcount is refused; a move never
  makes a loop, never crosses bands and never lands under a Home unit; `follow` is refused on the root; a request needs
  a Home or Drafted unit and an item warriors may wield. A Drafted unit is sent with `unit_march` and turned home with `unit_recall` ("War between peoples" below); the war order a winning unit takes is `unit_victory` ("The victory orders" below).
- **The wire** (`snapshot/army.rs`, `sim_schema/{state,codec}/army.rs`): `ArmySection { units: [UnitState] }` on
  `WorldSnapshot.army` / `WorldDelta.army` (`None` = unchanged, else the whole list), **viewer-scoped** to the viewer's
  own faction's units in id order. `UnitState { id, parent, kind, level, levelWord, name, leader, band, hasBand,
  warriors, ownOrders, ordersFrom, defenceShare, frontOrder, pursue, requested: [UnitItemState { item, requested,
  isDefault, has }], status, targetBand, targetName, foodTurns, inSupply }`. The Warrior card's `armyDefenceShare`, `pursueBroken` and `frontOrder` on the cohort row keep
  publishing, now read off the Home unit's effective orders (`PopulationStateInputs::home_orders`).
- `battle::camp_muster` takes the Home unit's effective orders (`OrderOfBattle::home_orders`); a hand-built world
  with no tree opens with the levers.

## War between peoples (`army/march.rs`, `war.rs`)

Design: `docs/plan_battles.md` -> "Sending a unit, and what it carries". A Drafted unit is sent against a band of another
people as a detached party; the unit stays in the order of battle, marked away.

- **An away unit is `Unit.march: Option<UnitMarch { target, target_name, phase }>`** (`target` is a `MarchTarget`: `Band(BandId)`
  for `unit_march`, `Army { faction, unit }` for `unit_attack`, see "Sighting is a decision"; `MarchPhase`: `Marching`, `Arrived`,
  `Returning`; saved, `SAVE_FORMAT_VERSION` 95). `Unit::is_away` reads it. `drafted_total`, `drafted_home_of`,
  `warriors_of` (a band's Home count), `requested_rows` and sync's shrink-to-fit read the units at home only, so an
  away unit's warriors are neither the Home unit's nor trimmed when the Warrior row falls below them. An away unit is
  refused `unit_resize`, `unit_disband`, `unit_move` and `unit_request` ("that unit is away; recall it first.").
- **`unit_march <faction> <unit> <target_band> [food=<turns>]`** (`apply_unit_march`, the server's `handle_unit_order`)
  is refused when the unit is not the faction's, is not Drafted, is away already, holds sub-units or no warriors, when
  the target is not a band the people has met (`dealings::check_destination`, the shipment's gate) or is the people's own.
  Nothing is taken before every refusal is passed. It then (1) takes the warriors out of the band's cohort and Warrior
  row, (2) takes the unit's requested weapons (the stance default merged with the unit's overrides, `default_requested`)
  per item through `BandEquipment::issue_item_to`, freshest first, a short stock staying short, (3) takes food by
  `LocalStore::take_food_mix` up to the **one carry** (`carry::carry_capacity` for the warriors, less the weapons' load at
  `item_carry_weight`): the wanted turns are the `food=` override or `2 x ceil(distance / pace) + war.food_margin_turns`,
  at `provision_upkeep_per_worker`, and (4) spawns the party (`ExpeditionMission::Attack { target, unit, target_name }`,
  wire labels `"attack"` / `"marching"`, the item-less `none` kit, the home band's `BandName`, its own `BandId`).
  `find_party(world, unit)` finds a unit's party by that mission.
- **`unit_supply(food, need_per_turn, weapons) -> UnitSupply { food_turns, in_supply, weapons }`** is the one seam every
  reader of "what does this unit hold" asks (the wire today; the muster and the AI later). `in_supply` is `food_turns > 0`.
- **`war::advance_war`** (Population stage, an exclusive system, `.after(advance_band_movement)` with
  `advance_expeditions` after it; `advance_expeditions` skips an `Attack` party until it is `Returning`) runs per party in
  unit order: the party eats `workers x provision_upkeep_per_worker` (`spoilage::eat_least_time_left`); the unit's
  `warriors` follow the party's working head count; a party that is not returning looks up its target among resident
  bands and turns home (`send_home`) if the band is gone or is now of the marching people; otherwise it steps toward the
  target's **current** tile by `movement::hexes_this_turn(Mover::People, ..)` and, within `war.assault_radius`, halts with
  phase `AwaitingOrders` and `march.phase = Arrived` (it stays out, eating); a party that had no food this turn loses
  `ceil(workers x war.starving_desertion_share)` warriors, who go back into the home band's cohort and Warrior row. A
  returning party is left to `advance_expeditions`' ordinary `Returning` arm and fold-back; the turn after it folds, a
  unit whose party is gone gets its survivors back on the Warrior row, `march` cleared, and is removed if it holds nobody.
- **`unit_recall <faction> <unit>`** (`apply_unit_recall`) turns an away unit's party `Returning` and marks the unit
  `Returning` (it is refused for a unit that is not away). `recall_expedition` on the party's own id has the same effect,
  and the unit reads `Returning` from the next turn.
- **The wire** (`UnitState`, appended): `status` (`home` / `marching` / `arrived` / `returning`), `targetBand`, `targetName`
  (empty when the viewer's people did not know the band's name at launch), `foodTurns`, `inSupply` (`false` and `0` at
  home). The native key set is `status`, `target_band`, `target_name`, `food_turns`, `in_supply`.
- **Config:** `combat_config.json` -> `war`: `food_margin_turns` 2.0, `assault_radius` 0, `contact_radius` 1, `starving_desertion_share` 0.25 are
  read by the march; `unit_sight_tiles` 2 and `last_seen_fade_turns` 5 by the sighted set; `victory_order_wait_turns` 2, `captives_per_warrior` 0.5, `raze_burn_share` 0.5 and
  `conquest_grievance` 1.0 are read by the victory order.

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
  unsettled battle (a pack's included) makes every unit wait. A camp with no working people opens nothing. The camp's
  side is mustered exactly as against a pack (Home unit's orders, `camp_weapons`).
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
  dead, hidden and wear are the camp's, as against a pack (a casualty-causing first turn forfeits `raid_yield_forfeit_fraction` of the camp's income exactly as against a pack; the pack pass leaves a unit-fought camp's `last_raid_forfeit` alone). A group whose unit is no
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
  a battle when each is `Marching` or `Returning` (a unit that is `Arrived` at a camp, fighting at a camp, waiting for its victory
  order or already in a battle is not eligible; a chaser's contact with its army target is the exception, see "Sighting is a decision") and its party has a warrior. Units are taken in `UnitId` order; the lowest
  pairs with the lowest-id unit of another people in reach. A unit in contact with a fighter of the other people joins its
  own people's side, in a battle opened this turn or one carried over; a unit of a third people has no side and fights
  no one. A unit is in at most one battle at a time.
- **The groups.** Only `GroupKind::Unit` groups: no Army or Militia group, no camp income forfeit, no victory order. The
  people of the lowest-id unit is the attacking side (`Battle.attacker` names it); the other people's groups carry
  `BattleGroup::holds_side`, which `BattleGroup::defends()` (`kind.defends() || holds_side`) reads wherever the round
  engine asks which side a group is on. Every Unit group keeps its own unit's effective orders, home-band skill, party
  casualties and weapon wear exactly as at a camp. `RoundContext.camp` is the field hex and `hidden` is 0.
  `BattleOutcome::CampTaken` reads "the attacking side prevailed", `CampHeld` "the other side held", `Spared` both broke.
- **No passing through.** `war::stop_at_contact` replays the turn's marches in lockstep, one hex at a time, both sides
  at once (`step_toward(start, target, k)`); the first hex at which two units of different peoples are within
  `war.contact_radius` (or swap places) halts both there, a unit stopped short of its target being `Marching` rather
  than `Arrived`, and the battle opens from where they stand. A returning party is walked by `advance_band_movement`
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
  battle, with no band: the detail is `battle=<id> field=<x>,<y> units=<ids>` (`killed=` / `index=` / `outcome=` /
  `rounds=` on the others).
- **`battle_order <faction> <band> unit=<id> ...`** finds the unit's group in the camp's battle at `<band>` if it has one,
  else in the field battle the unit fights in (`<band>` must still be a band that exists).
- **The wire.** `BattleGroupState` appends `unitName` (the unit's resolved name) and `unitFaction` (its people's id), empty / 0 for an army or
  militia group. `BattleState` appends `siteKind` (`"camp"` / `"field"`), `fieldX`, `fieldY`; `camp` reads `0` for a field
  battle. A field battle's peoples are read off its Unit groups' units, so it reaches both and no third. Saved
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
- **`SightedArmies` is saved state**, not derived (`SimState::sighted_armies`, `SAVE_FORMAT_VERSION` 98,
  classified in `sim_state_coverage`): per people, enemy `UnitId` -> `SightedArmy { faction, name, people_name, tile,
  size, first_seen_turn, level, level_word, status, prev_tile, in_sight, last_seen_turn }`, plus `positions` (every away
  unit's tile at the last sweep, which `prev_tile` reads). Saved because the edge trigger reads last turn's set (a load must not re-announce every
  army), a `unit_attack` is judged against it before any turn runs, and `first_seen_turn` is a fact nothing rebuilds.
- **The event is edge-triggered.** `CommandEventKind::ArmySighted` (`"army_sighted"`, appended) files one line to P the turn
  an enemy unit enters its set, and again after it leaves and re-enters. Label: `<people>: <unit> sighted at (x, y), N
  warriors; D hexes <compass> of <own unit>`. Detail tokens: `unit= faction= x= y= size= near_unit=<id> | near_band=<id>
  near_name= distance= direction=`. The "near" part names P's nearest own away unit, else its nearest own band.
- **`unit_attack <faction> <unit> <enemy_unit>`** (`UnitOrderAction::Attack`, `UnitOrderCommand` field 109, action
  `"attack"`, `target_unit = 14`; `apply_unit_attack`) is refused with `own_unit` when the enemy is the sender's own, and
  with `not_sighted` unless the enemy is in the sender's set **now**. A Drafted unit at home launches through the same
  `launch_party` as `unit_march` (same kit and food rules, aimed at the army's current tile); one already away (Marching,
  Arrived or Returning) is retargeted in place; one fighting or awaiting a victory order is refused. **A Home unit**
  cannot carry a march (its warriors are derived from the Warrior row), so its whole strength is drafted into a new
  Drafted `Unit.sally` unit named `<band> sally` and that is sent; when its party folds home the warriors return to the
  Warrior row and the unit is removed (`war.rs`), so the home guard is whole again.
- **A chase.** `MarchTarget::Army` is walked toward the enemy party's **current** tile every turn (the band-target step,
  halt and `send_home`); contact opens the field battle as for any two armies. If the target party is gone the chaser
  turns home.
  **A chaser fights its target whatever the target's phase** (`chase_contacts`, `battle/field.rs`): in contact with it
  (`war.contact_radius`; a chaser that walked onto the army halts `Arrived` and still counts), it joins the target's
  unsettled battle, or the camp battle at the camp the target waits at. In the open it takes the side opposite the
  target's; at a camp of the chaser's **own** people it joins the **defending** side as its own Unit group
  (`holds_side`, `Engaged`, orderable by its owner through `battle_order ... unit=`), a relief; at any other camp
  it keeps its distance. A target waiting at one of the chaser's own camps with no battle open yet is left for the
  camp pass to open that turn, and the chaser joins the next. Otherwise (halted anywhere, or `AwaitingVictory`) a
  field battle opens with the chaser attacking; the target resumes its march toward its own target when it ends.
  A relieving group that stands at the end of the camp battle resumes the chase, one that broke goes home. The
  refusal to retarget a unit that is itself fighting or awaiting a victory order stands.
- **Last seen.** An enemy army that is still away but out of sight stays in the set with `in_sight` false at its last
  known tile, size, level and status for `war.last_seen_fade_turns` turns (`combat_config.json` -> `war`, opening **5**;
  kept while `tick - last_seen_turn <= fade`, `0` keeps none), then drops. It is **not a target**: `SightedArmies::get`
  returns only in-sight entries, so `unit_attack` stays `not_sighted`, and the AI's `war` specialist filters `in_sight`.
  The `army_sighted` event fires whenever an army enters sight from not-in-sight (never sighted, or last seen), and
  `first_seen_turn` restarts then. An army that is destroyed or folds home (no longer an away unit) is dropped at once.
  `prev_tile` is where the unit stood at the previous sweep (itself when new), for the client's heading arrow.
- **The wire.** `ArmySection.sighted: [SightedArmyState { unit, faction, unitName, peopleName, x, y, size, firstSeenTurn,
  level, levelWord, status, prevX, prevY, inSight, lastSeenTurn }]` (the last seven appended; `level`/`levelWord`/`status`
  are the words `UnitState` carries)
  (`WorldSnapshot.sighted_armies` / `WorldDelta.sighted_armies`, whole-section replace, **viewer-scoped** to the viewer's own
  people). `UnitState.targetUnit` is the chased army's id (0 for a band target); `targetBand` is 0 and `targetName` the
  army's name for an army target.
  `UnitState.x` / `y` (appended last) is the hex the unit stands on: its party's tile while away, its band's camp tile
  at home, `0, 0` for the army root (no band); viewer-scoped like the rest of the army section.
- Pinned by `tests/sighting.rs`.

### Camp under attack (`war.rs`, `army/sighting.rs`, `battle/unit_battle.rs`)

- **The standoff.** A march on a camp halts `war.standoff_radius` (1) hexes from it, phase `MarchPhase::AtGates { since_turn }`
  (`UnitState.status` `at_gates`), and waits `war.standoff_turns` (1; 0 = no standoff) before it turns `Arrived` and the
  battle opens. Only a march on a band halts at the gates; a chase (`MarchTarget::Army`) and a field meeting do not. An
  `AtGates` unit is still a roamer for field contact (`battle/field.rs`) and may be retargeted. The camp's people and the
  attacker's are told once, `army_at_gates` (Alert; the client adds the kind to its rung table). The home camp is not
  re-read: the standoff is exactly where the sim_ai home guard sallies against a weaker army (`at_gates` is a sighted
  status like `marching`) and the militia call is read when the battle opens.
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
- **Recon parties are seen and chased (`army/sighting.rs`, `battle/recon.rs`).** ONE function, `sighting::seen_from(kind,
  distance, war)`, answers who sees what for every observer (an away unit, a recon party, a camp): an army is seen within
  `war.unit_sight_tiles`; a recon party only within `unit_sight_tiles - war.scout_conceal_tiles` (opening 1). A recon
  party is an entry of `SightedArmies` under the key `recon_key(BandId)` (`1 << 62` + the party's durable id) with
  `SightedArmy.kind = Scouts`, `size` its working hands, `level_word` "recon", name `<band> recon`; it is never "closing".
  Entering sight tells the viewer **`scouts_sighted`** (`CommandEventKind::ScoutsSighted`, Notable, label `... recon
  sighted ..., N people`, detail `unit=<key> ... kind=scouts`). `unit_attack <unit> <key>` takes it: the march target is
  `MarchTarget::Recon { faction, party }`, walked to the party's current tile (a party that has gone home is "gone", so the
  chaser turns home). Contact within `war.contact_radius` runs one turn of rounds on a transient two-group `Battle`
  (`battle::recon::resolve_recon_skirmishes`: the unit's own muster against the party's bare hands with
  `break_point = war.scout_break_share`, opening 0.15); both cohorts take deaths and wounds, a broken party turns home with
  its follow cleared, and a broken chaser goes home. Both peoples get a `battle_ended`-kind line (`recon=1`).
  `UnitState.targetUnit` publishes the key for a recon chase. The sim_ai War specialist needs no new rule: a sighted
  recon party is a `sighted_armies` row like any other (reach and odds apply, war appetite gates the bid).
- **The round log.** `BattleState.roundLog: [BattleRoundState { round, groups: [BattleRoundGroupState { standing, killed,
  wounded, broken }] }]`, one entry per round fought, groups in `BattleState.groups` order (`Battle.round_log`).
- **Occupations.** `ArmySection.occupations: [OccupationState { band, bandName, faction, unit, unitName, peopleName,
  sinceTurn, decideByTurn }]`, one per unit `AwaitingVictory`, `decideByTurn = sinceTurn + war.victory_order_wait_turns`; shown
  to the occupier's and the occupied people, absent once the order is given.
- **Morale shock.** Through the existing morale mechanism: `PopulationCohort.pending_war_shock` is consumed by
  `simulate_population` into a new `MoraleContributions.war` factor (`MoraleCause::War`, wire code 7, published as
  `moraleWar`). Taking the camp adds `war.camp_taken_morale_shock` (0.3); each warrior lost defending it adds
  `war.warrior_lost_morale_shock` (0.02). No per-event reason string rides the wire; the client words `moraleCause` 7.
- **Unit status fields.** `UnitState` appended `fullStrength` (the strength drafted or resized to), `fallenLastBattle`,
  `lastBattleTurn` (+ `hasBattle`, since turn 0 is a valid turn) and `breakPoint`. `UnitState.wounded` counts the
  unit's wounded warriors (see "Wounds").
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
  hands the wounded over in proportion; a launched party starts with none.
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
  `follow_the_band_to_its_new_people` (run from a `SystemState`) and `push_band_changed_hands_events`; the order of battle
  re-parents its units on the sync. Grievance decays only while `discontent_fraction <= 0` (`grievance_decay`), so
  conquest unrest fades once the band is content.
- **Withdraw.** Home, nothing taken.
- **Feed.** `camp_raided` / `camp_razed` / `camp_conquered`, two rows each (`side=lost|gained`, tokens `band= from= to=
  captives=`), the `band_changed_hands` shape.

Pinned by `tests/war.rs` (the refusals, the launch's debits, Home unchanged beside an away unit, the walk after a moved
camp, desertion on no food, the recall, a checkpoint mid-march, the decoded frame).

### Conquering a people's last band

A conquest flips the camp's band to the conqueror, so the conquered people is left with no band. The world keeps
turning: the turn runs, snapshots for every viewer capture, the order of battle syncs (the bandless people's army
root and units drop out) and nothing panics (`tests/war.rs`, `conquering_a_peoples_last_band_…`).

### The first-turn forfeit of a unit battle

A unit battle that settles on its first round still debits `last_raid_forfeit` and publishes it: the reset in
`resolve_battles` skips any camp with a unit battle in the store, settled or not (a settled battle is pruned at
the start of the next pass). The forfeit is `raid_yield_forfeit_fraction` of the turn's income, as against a pack.

## Species fields

`SpeciesDef.speed` (hexes a turn; `0` = never gives chase) is required positive for a **carnivore** with
`aggression > 0` - a herbivore's `aggression` is how it fights a hunter, not a raid on a camp. `SpeciesDef.battle_success`
(`BattleSuccess`) is what the pack does once it wins at a camp; the wolf ships `sniff_and_leave`.

## Config files

| File | Purpose |
|------|---------|
| `src/data/combat_config.json` → `battle` | `rounds_per_turn` 3, `regroup_blow_share` 0.25, `stray_share` 0.1, `break_point_defence` 0.35, `break_point_attack` 0.2, `pursuit_blow_share` 0.5, `militia_half_share` 0.5, `opening_defence_share` 0.8, `people_on_foot_speed` 3.0. `tiredness_per_round` 0.15, `tiredness_floor` 0.4, `recovery_waiting` 0.1, `recovery_regroup` 0.05, `recovery_overnight` 0.8, `skill_max` 0.5, `skill_trained` 0.15, `train_rate_per_turn` 0.01, `battle_gain` 0.02, `skill_tier_trained` 0.10 / `skill_tier_seasoned` 0.25 / `skill_tier_veteran` 0.40, `surprise_ready_share` 0.5, `surprise_landing` 0.6. All opening values to playtest; the block is required. |
| `src/data/army_config.json` | `ladders` (`decimal`: Ten, Hundred, Thousand, Ten-thousand, Host, Great Host; `reed`: Hearth, Spear, Banner, Host, Great Host, Horde; `modern`: the US Army chain, Squad, Platoon, Company, Battalion, Brigade, Division, Corps, Army) - the level words a faction's units take, one ladder per start archetype (`start_profiles.json` -> `unit_ladder`: `major` `decimal`, `minor` `reed`); a level past the end reads the last word. `home_unit_name` ("Home guard"). Strict loader (`ARMY_CONFIG_PATH`); a blank id or word, a repeated word in a ladder, an empty file or an archetype naming an unknown ladder is a boot panic. Content, not tuning |
