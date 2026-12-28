# Plan: Battles — an attack resolves with the turn, over rounds

Status: **design, early.** The spec for [#850](https://github.com/rwalker123/falcon/issues/850). Parent arc: [#500](https://github.com/rwalker123/falcon/issues/500) (Combat
engine). Raised while designing labor at scale (`docs/plan_labor_at_scale.md`), which leaves *the
militia* to this doc.

## Why this doc exists

Combat today is a single resolution. A predator raid is one call to `combat::resolve_fight` per turn
the pack stays within `predators.raid_radius`, applied to the band side only: the pack takes no
losses and never breaks off. The defenders are whoever fills the Warrior role, and nobody can add to
them when the camp is attacked.

A battle with its own flow, the way most 4X games run one, lets both sides fight it out and lets the
defender call up a militia beside the army.

## Decided

### A battle resolves when the turn resolves

Every seat gives its orders in the same turn and the whole turn resolves after the last seat is ready
(`core_sim/CLAUDE.md` → "Turn Loop"); there is no attacker's turn. A battle fits that loop:

- **The attack is an order.** The attacker orders it like any other order in the turn.
- **The rounds run in the turn's resolution.** The battle plays out as a series of combat **rounds**,
  up to a preset round limit.
- **The panel opens at the start of the next turn**, for both sides, with the round-by-round result.
- **A battle not settled by the round limit carries over.** Each side's orders for the next turn
  include its battle orders — press on, retreat, or change the militia — and the battle resumes when
  that turn resolves. Damage already carries between turns on `combat::DamageLedger`.
- **The defender's first round is answered in advance.** The defender could not see the attack coming,
  so round one's militia comes from a standing setting on the Warrior card: *Militia when attacked:
  None / Half / All*, capped by the weapons the militia can wield, with Half's share a config lever.
  From the next turn on, the defender orders it on the panel like the attacker.

A battle is a pending item the same shape as a diplomacy dealing (`.claude/rules/core_sim/diplomacy.md`
→ "The pending item"): addressed to a people, answered by an order, and silence takes the standing
answer.

Resolving a battle the moment it is ordered was rejected: the result would depend on which seat
ordered first in the shared order window, and the defender would already have given that turn's
orders, perhaps sending away the workers who would have formed the militia.

### A predator attack is a battle that starts in the turn's resolution

Animals give no orders. A pack's attack starts when the turn resolves, the same as an ordered attack,
and the defending player sees the panel when their next turn begins.

### Both sides take casualties, and either side can end it

The fight is ordinary combat, resolved by the combat system, and both sides take losses. Each side
ends the battle in one of three ways:

- **Routed** — its formation breaks (below);
- **Eliminated**;
- **Retreats** — chooses to break off.

The attacker and the defender have the same three outcomes.

### The army defends; the defender can call up the militia beside it

The band's **army** is the Warrior count the player sets, as from the start of the game — a standing
count, not chosen per battle (`docs/plan_labor_at_scale.md` → "Warriors"). Fighting is the warriors'
job; they are never put to work. Training and equipment for warriors come later; the army grows into
a professional one over time.

When a band's camp is attacked, the panel explains the attacker — who it is, its count, its strength —
and shows the band's side: the army and the **militia**. The militia are the band's workers in camp,
armed from the band's spare weapons; the defender picks how many to call up. A work party out past the
camp's range is not in camp and cannot join the militia. The militia leave their work while the
battle runs and go back to it afterwards.

**A predator pack and another faction's raiders use the same flow.**

### The militia musters only with a weapon it can wield

- **Who may wield a weapon is the weapon's config, never code.** A weapon's `jobs` list already says
  who may use it; the militia is one more entry on it. Nothing names a particular weapon: clubs and
  spears are today's catalog, and a weapon added later declares its own wielders.
- **The militia may wield any weapon that lists it**, at the weapon's militia value — spears as well
  as clubs. A hunter who spears a deer can hold that spear in the camp's defence; the lower militia
  value is what keeps a militia member under a warrior with the same weapon.
- **No weapon, no muster.** The militia is capped at the spare weapons it can wield — ones not already
  carried by a warrior. A worker with nothing to fight with stays out of the battle, so a bare-handed
  fighter never enters one.

### Each fighter takes a stance; the army's slider sets the split

- **A stance belongs to each fighter: defence or attack.** Every fighter strikes with their weapon's
  `attack` and guards with its `defense`, whatever their stance. A charge is met with nerve before
  blows — see "Decided: a charge is a test of nerve".
- **Today the stance picks the weapon.** Each fighter takes the best weapon on hand for their stance —
  the highest `defense` for a defender, the highest `attack` for an attacker — among the weapons they
  can wield; with nothing better on hand, they take whatever is available. "Best" reads the weapons'
  declared values; nothing names a weapon. Where a unit stands is the formation's (below).
- **The army has a slider**, *Defence ↔ Attack*, set as a share: 80% defence puts eight of ten
  warriors on defence. It is the first formation's one control (below). It sits on the Warrior card
  and can be moved on the battle panel from the next turn. The opening share is a config lever.
- **The Warrior card has no kit picker.** The slider decides which weapon each fighter takes, so a
  kit choice would be a second answer to the same question. What the slider resolves to is the
  **TOE** (table of equipment) — the word the pool cards already use for the tools a pool's sites
  need (`docs/plan_pool_toe.md`): a link on the card opens it beside the band panel — one row per
  stance and weapon, with how many take it and its attack and defence for that wielder. The army and
  the militia each have one. The card itself carries only a one-line count (*6 armed*, amber when
  some go bare-handed or some militia cannot muster), so it stays the same size when an army has
  many unit kinds.
- **The militia is always defensive** for now, with no slider. A stance is per fighter, so a militia
  slider later is only a control to show.
- **The army arms before the militia.** Within the army, the two stances draw in the slider's ratio,
  so neither takes every scarce weapon.
- **A battle at the camp draws on every weapon in camp** and outranks the hunt that turn. Hunters
  already out on a hunt keep theirs.

### People who do not fight hide

- **While the defence holds**, the people in camp who are not fighting are hidden. They take only a
  small stray share of casualties each round — a config lever, opening low.
- **When the defending side is routed or eliminated**, the attacker reaches the camp and the hidden
  people take the losses.
- This replaces the raid's fixed exposed populace (`predators.raid_exposure`,
  `.claude/rules/core_sim/combat.md` → "Predator raids"): people in camp are no longer an unarmed
  contingent in every fight.

### The chief keeps weapons on hand

Spears wear out, so a band cannot wait for a war to find its weapons breaking. **Every weapon takes a
*keep N on hand* order** on the chief's sheet, beside food, fodder, stone and wood
(`docs/plan_labor_at_scale.md` → "The orders"): clubs and spears today, any weapon added later. The
self-filling bench crafts toward it like the other orders. On a band with no chief, the player sets
it.

### What must survive from the combat engine

From #500, and not up for change here:

- **`resolve_fight` is pure** and deterministic from its seed; callers describe composition
  (contingents), never a single power number.
- **A side is several contingents**, each rolled on its own and carrying its own casualties.

The old hard gate (`max(0, attack − defense)`, exactly zero below it) is **retired** — see "The
roll" below. It made a defence at or above an attack untouchable, which is not how a fight works.
- **Damage carries between turns** on `combat::DamageLedger` — which is what a battle carried over
  into the next turn needs.

## The battle model: units, formations, counters

**A battle is won by breaking the other side's formation.** The play is creating mismatches — getting
your cavalry onto their clubmen while they try to put their pikes in its path. Clubs and spears are
today's catalog; the model below assumes nothing about them, so later unit kinds are new config and
new formations, not a rewrite.

### Units

A **unit** is a group of people fighting with the same weapon and stance: clubmen, spearmen, the
militia, later pikemen, archers, cavalry. It is the combat engine's contingent, given a name and a
place. A unit's kind is what it carries: a mount is gear like a weapon, and it is what makes a unit
*mounted*.

### Formations: positions are directions on the map

- **A position is a direction on the map, not a slot on a board.** A camp sits on one hex with six
  sides. The side the attack comes from is the defender's **front**; the sides beside it are its
  **flanks**; the far side is its **rear**. Where the attacking parties stand on the map is what
  decides which side each one strikes.
- **A formation says which units guard which sides.** The defender's standing formation assigns its
  units to the camp's sides; the militia hold the camp at the centre, with the people who do not
  fight hidden there. The attacker's formation is where its parties are when it attacks: a second
  party coming from another hex strikes a flank.
- **A zoomed-in battle view is where a formation is set up.** It is the map, closer: the camp's hex,
  its six sides and the hexes around it, where the player puts units on the sides they guard and
  sees the parties coming. Zooming in changes the view, not the model.
- **The same rules hold at every scale.** As armies grow, a battle spreads over several hexes and a
  front becomes a line of hexes; a flank is an attack from a second direction and a rear attack is
  encirclement, which also cuts a unit off from its supply (the band supply network) and lowers its
  break point. A camp brawl is one hex; a twentieth-century front is many. Only the number of hexes
  changes.
- **Each round is a list of engagements** — this unit strikes that one with this much of its
  strength — built from the two sides' formations, then resolved by the combat engine. The engine
  resolves whatever list it is handed; the formation is what builds the list.
- **Facing builds the list.** A unit strikes, and is struck by, what comes at the side it guards; a
  unit behind another is out of reach while the one in front of it holds. Units sharing a position
  share its blows by headcount — the brawl rule, kept locally.
- **Range reaches past facing.** A ranged unit strikes any enemy within its range, from wherever it
  stands — across a camp with bows, across hexes with artillery and aircraft; a melee unit strikes
  only what it faces (`RangeBand` already sits on `CombatStats`, and #501 owns the ranged
  pre-phase).
- **A flank or rear attack breaks the formation.** A unit struck from the side keeps guarding, less
  well: its `defense` is cut and its break point lowered. Struck from the rear, both are cut further.
  These are the biggest levers on a rout. Each cut is a config lever; flank and rear are the first
  of several such modifiers — generals and terrain will help a unit defend and hold the same way. The
  weapon's own values stay stated values (`.claude/rules/core_sim/equipment.md`); a modifier is the
  situation's, applied to them in the fight.
- **Units move only by their orders.** Every unit carries one order, given before the turn resolves,
  and simple rules carry it out round by round — the rounds of a turn run with no one at the
  controls. A unit is never picked up and set down elsewhere: it is where it is on the map when the
  battle starts. Between turns the player sees what happened and changes orders, not positions.
- **The orders, to start:** *Hold* (keep the side it guards), *Advance* (close on what it faces),
  *Flank* (go round to an enemy group's open side — see "Facing" below), *Move to* (guard another of
  your own sides or hexes), *Turn* (face another way), *Regroup* (drop back to a defensive position
  when caught out) and *Retreat* (break off — the side's own choice to end the battle). Speed is a
  value the unit carries, from its mount. Each order's exact rules are tried in the prototypes.
- **Pursuit is a standing setting, not an order.** A break happens in the middle of a turn's rounds,
  when no one can give orders, so a group is set in advance to **pursue** a broken enemy or **let it
  go**, beside whatever its order is — a group can Flank *and* pursue. The Warrior card sets the
  default (*If attackers break: Pursue / Let them go*); the camp's army and militia rows on the
  battle panel can change it, and a unit's battle orders in the order of battle can. Pursuit catches only an enemy slower than the pursuers — wolves outrun people.
- **The first round is blind.** Each side's formation is set before the attack is seen — the
  defender's in advance, as with the militia. What a side knows of the other's formation is what its
  **scouts** saw: where the enemy's parties are on the map, and how the camp's sides are guarded. A
  side that did not scout guesses. From the next turn both sides see the battle and answer it with orders.
- **The first formation is the brawl**: one side, every unit on it, blows shared by headcount — what
  combat does today. The army's *Defence ↔ Attack* slider is its one control. Guarding the camp's
  sides arrives with the first slice that has something to place on them.

### Facing: where a flank is

**A flank is relative to the group you attack, never a fixed place on the map.** "Left" and "right"
are only labels for the two sides of a group's facing.

- **Every group faces one way.** It faces whatever engaged it **first**, and keeps that facing while
  the fight goes on: facing never turns on its own. A group not yet fighting faces the way its
  order takes it.
- **Its front, flanks and rear are hexes measured from its facing.** Of the six hexes round a group,
  the one it faces is its front, the two either side of the front are its flanks, and the three
  behind are its rear. At the camp's one-hex scale the same words name the camp's sides.
- **A flank counts only while it is open.** Each side of a group — left or right of its facing — is
  covered while a friendly group holds either hex on that side, its flank or the rear hex behind it.
  In a line of groups the middle ones cover each other, so only the line's ends have open
  flanks: a line is turned by getting round an end, or by breaking through, which makes two new
  ends.
- **Flank and rear come from the angle of arrival, not from the order.** Any blow that lands from a
  group's flank or rear hex takes the flank or rear modifiers (defence cut, break point lowered),
  whether it came by *Flank*, by *Advance*, or by a second party arriving. The same rule tells a
  player why their own group was flanked.

**The *Flank* order names a target, not a direction.**

- The player picks the **enemy group** to flank. The game picks the hex: the nearest one that is
  open, beside the target, and not its front. Where both flanks are open the nearer is taken; the
  player can pick the other hex on the map instead.
- **A group can flank only a target it can get round:** one that is **pinned** — already engaged by
  another of the player's groups, so it cannot turn away — or one it is faster than. This is the
  hammer and the anvil: one group holds the enemy in front while another goes round it.
- **Going round takes time.** A flanking group spends at least a round moving and strikes nothing
  while it moves; the groups it left take the blows meant for it.
- The order is offered only when such a hex exists and can be reached; otherwise it is greyed with
  the reason (*both sides covered*, *faster than you and free to turn*).

**Enemies in front and behind.**

- **The later arrival strikes the rear.** A group engaged from in front and then from behind keeps
  its facing, so the second enemy takes the rear modifiers — the worst place a group can be.
- **Arriving in the same round**, the group faces the stronger.
- **What the player can do:** order the group to ***Turn*** (it takes a round, and the old front
  becomes its rear — worth it only when the new threat is the bigger one); ***Regroup***, if a side
  is still open to fall back through; or send another group to **cover its rear**, which pins the
  attacker there.
- **Encircled** — no friendly group beside it, and every empty hex round it lies next to two or more
  enemy groups, so there is no way out. Enemies in front and behind alone do not encircle a group: it
  can still slip out sideways. Encircled, a group cannot regroup or retreat,
  is cut off from supply, and its break point falls further than a rear attack's. Encirclement is
  how history destroyed armies rather than beat them.
- **A group splitting to face two ways** (an orbis, a square) is a later order, with larger
  formations.

### The field: who is in a battle

A battle has no fixed size. A camp brawl is one hex, and a front is many. What decides who is in it
is reach and movement, both of them values the unit carries, not a radius drawn round the camp.

- **Reach is how far a group can strike from where it stands.** A step for a spear, two hexes for a
  bow, further for guns; for aircraft, the radius they can fly out from their airfield and strike.
  It is the unit's own value, like `RangeBand` (see "Range reaches past facing").
- **A group an enemy in the battle can strike is in the battle**, whether or not the player wanted
  it there. The hexes the enemy reaches are what the battle view shades. The battle starts with the
  attacker's groups that reach the camp, and the groups standing in it.
- **Any other group is in the battle only by order.** *March* sends it toward the enemy until the
  enemy is within its reach, and it joins that round, on whichever side it comes from: a group
  coming up from the side arrives on a flank with no Flank order. *Support* is for a group that can
  already strike from where it stands — guns behind the line, an air wing at its airfield — and it
  joins without moving. Out of the enemy's reach it is not struck back, except by the enemy's own
  long reach (counter-battery fire, fighters, anti-air), which is how later eras answer it.
- **No group joins on its own.** A band ten hexes off keeps working, and every gun in range is not
  pulled into every skirmish.
- **A march moves by the movement model every mover shares.** There is no battle speed: how far a
  group gets in a turn comes from the same rules that move a band or a party across the map —
  terrain, roads, vehicles, mounts, its load — and a round is that turn's movement divided by the
  rounds. A road from a band's camp to the battle brings its army sooner; drawn guns off-road come
  slowly; an air wing does not march at all.
- **A work party is not a fighting group.** It is not in camp, so it is not the militia either, and
  it cannot be called (the rule from "The army defends" above).
- **The battle panel has three lists.** *In the battle* holds the groups in it — a group striking
  from beyond the enemy's reach says so. *On the way* holds the groups marching, each with when it
  joins and on which side. *Could join* holds the player's groups not in it, each with when it would
  join if marched, or *can strike from where it stands*, and its March or Support button.

#### For the implementer: every distance goes through a function, never a number

Movement and reach will each grow a real model — roads, terrain, vehicles, mounts and load for
movement; weapons, ranged phases and airfields for reach. The battle code must not know what any of
those are. **It asks a function, and nothing in it reads a number for either.** No hex counts in
battle code, no `1` meaning "a spear reaches one hex", no `3` meaning "a group marches three hexes a
turn" — not even as a named constant. When the movement model arrives, only the functions' bodies
change; no battle call site moves.

| Question | Function the battle calls | What it returns today |
|---|---|---|
| How far does this group get in a turn, going this way? | `movement::hexes_this_turn(group, from, toward)` | the opening value, a config lever; later the movement model |
| How far does it get in one round? | derived from the above and the rounds per turn, in one place | — |
| How many turns, or rounds, until it is within reach of that enemy? | `movement::rounds_to_reach(group, target)` | the above, stepped along the path |
| How far can this group strike from where it stands? | `reach::strike_reach(group)` | read off the unit's `RangeBand`; melee reads as adjacent |
| Can A strike B now? | `reach::can_strike(a, b)` | distance against `strike_reach(a)` |
| Can this group be called at all? | `battle::is_fighting_group(group)` | armies and the camp's militia; not a work party |

This is the pattern the repo already uses: `carry::per_worker_carry` and
`carry::move_ferry_reach_tiles` are function seams that every caller asks, so a cart or a road
changes one body (`.claude/rules/core_sim/band-carry.md`). The prototypes' numbers (3 hexes a turn on
foot, 2 for a bow, 6 for guns, 12 for an air wing) are placeholders for the functions' opening
values, not rules.

### A unit breaks; a broken formation is a rout

A unit breaks when it can no longer hold its position, and how it broke decides how long it is gone:

- **Surprise breaks it for a short time.** Struck from a flank or the rear, a unit can break before
  its losses are heavy. It runs and regroups: out of the fight for a few rounds, then back in, unless
  it is pursued.
- **A charge can break it before a blow lands.** A charged unit tests its nerve first; one that fails
  breaks for a short time, as a surprised unit does. See "Decided: a charge is a test of nerve".
- **Losses break it for a long time.** A unit whose losses pass its break point cannot hold at all.
  It goes home to rebuild with fresh recruits, and is gone for many turns.
- **A broken unit leaves its side open.** The enemy that faced it is free next round to turn on the
  flank or rear it was covering. Pursuit is what turns a short break into a long one.
- **A side routs when its formation breaks** — when its front gives way. In the brawl the front is the
  one position, so a side routs when the units holding it break.
- **A routed defender's camp is open**: the attacker reaches the people hiding there.

### What history says about breaking

The break point and pursuit levers are set against what battles actually did. Sources, by claim:

- **Armies broke early.** Pre-gunpowder armies broke at about **5–10% killed**: in 17 hoplite battles
  the winner lost about 5% and the loser about 14%, and a loser rarely lost more than a fifth
  (Krentz, *GRBS* 26, 1985); Roman battles of 200–168 BC give about 4% against 16% (Rosenstein, via
  ACOUP, 2022).
- **No fixed percentage holds.** A study of 43 WWII battalion breaks found an average near 40% but a
  range from 1% to nearly 100%, and called a fixed threshold "a gross oversimplification" (Clark,
  ORO 1954, via the Dupuy Institute). US doctrine's 20% attacking / 40% defending has no traced data
  behind it. One Union regiment took 82% at Gettysburg and held; an army routed at First Bull Run at
  about 10–16%.
- **The killing came in the pursuit.** Victors often lost about 5%; the defeated frequently lost over
  half killed or captured where faster cavalry pursued or the army was encircled (Sabin, *JRS* 90,
  2000). At Pharsalus Caesar lost "scarcely two hundred" while twelve thousand were cut down
  "between the battle field and their camp" (du Picq, *Battle Studies*).
- **Flank, rear and surprise broke armies out of proportion to losses.** Victory "was almost always an
  attack from the flank or rear, a surprise action" (du Picq); Dupuy's model prices complete surprise
  at about twice the combat power, fading over three days.
- **Unpursued troops came back fast.** Broken battalions reorganised and attacked again within 4–24
  hours (Clark); the Union army at First Bull Run mostly re-formed. Cavalry pursuit, encirclement and
  losing sight of the leader stopped a rally.
- **A charge rarely hit a steady line.** In almost every account one side flinched: the infantry broke,
  or the horse turned away (Waterloo, Bannockburn, the Spurs, Agincourt, Hastings). Horse got in
  through gaps, flanks or men already running, and did its killing in the pursuit. Omdurman (1898) is
  the outlier, and its account is Churchill's. Arrian's order against the Alans (*Acies contra
  Alanos* §§25–30) is built to make the horse stop: close-packed ranks locking shields to take the
  shock, and missiles hoped to halt the charge before contact (an AskHistorians thread, 2026-12-14).

What the levers take from it:

- **A break is a morale event that losses feed into, not a loss quota.** The break point is low —
  well under half — and a defending unit holds longer than an attacking one. Flank, rear and
  surprise, and later training, generals and terrain, move it more than losses do.
- **A short break is short.** A surprised unit that is not pursued is back within the turn or the next.
- **Pursuit is where the loser's losses come from** — most of them with faster pursuers — which is
  why *Pursue* and speed are levers, not afterthoughts.

### Counters live on the weapon

**A weapon states its values against a kind of target**: a pike states a high `brace` against
mounted chargers; a shield states a high `defense` against ranged strikes. This is the shape a trap's
`attack` bounded by `max_body_mass` already has (`.claude/rules/core_sim/equipment.md`) — a stated
value for a stated target, never a multiplier and never a named weapon in code.

Two values reserved for weapons that need them, each defaulting to one: **strikes per round** (a
fast weapon) and **targets per strike** (an area weapon). The engine multiplies them in.

### The model, run through three cases

**Pikes against cavalry.**
- **Attacker:** its foot comes at the camp from one hex; its cavalry rides round to come from the
  hex beside it, at a flank where it expects clubmen.
- **Defender, round one (blind):** pikes on the side facing the foot, clubmen on the side the cavalry
  comes at. The cavalry charges the clubmen: the horse's shock is high and the club has no brace
  against mounted, so the clubmen break at the charge, and the cavalry pursues into them.
- **The next turn:** the defender sees it. The pikes are ordered to *Move to* the side the cavalry
  came through. The cavalry's next charge meets them: the pike's `brace` against mounted holds the
  line, the charge stalls, and the cavalry has lost its shock for the rest of the battle. Had the
  defender's scouts seen the cavalry ride round, the pikes would have guarded that side from the
  start.
- **Holds:** positions, a counter stated on the weapon, the charge as a test of nerve, the blind
  first round, scouting, answering with orders not by moving units. **Needs:** a mount as gear and a
  *mounted* charger kind.

**A shield wall against archers.**
- **Attacker:** archers in the rear, spearmen at the front.
- **Defender:** a shield wall at the front, clubmen behind.
- **Each round:** the archers strike the shield wall past their own front — range reaches past facing.
  The shields' `defense` against ranged turns most of it aside. The defender's answer is to order a
  mobile unit to *Flank*, round to the archers, who are melee-weak.
- **Holds:** range past facing, defence stated against a strike kind. **Needs:** a *ranged* strike
  kind (from `RangeBand`), and #501's ranged phase.

**A flank attack.**
- **Attacker:** its main party comes at the camp's front; a strong club unit comes from the next hex,
  at a side the defender guards thinly.
- **Round one:** the thin side breaks.
- **Round two, same turn:** the club unit, under a *Flank* order, is free and turns into the
  defender's front from the side. The front is facing forward, so its `defense` is cut and its
  break point lowered. The front breaks, and the defender routs.
- **Holds:** a broken position frees the unit that faced it, a flank attack cuts defence and the break
  point, and a front breaking is a rout.

**What the cases show:** the model expresses all three with units, positions, facing, range, speed and
weapon values against target kinds. None of them needs code that names a weapon. Each needs new kinds
of value — a mount, *mounted*, *ranged* — that arrive with the slice that brings them.

## Prototypes

`docs/prototypes/battles/` holds the interactive prototypes (see its README): the Warrior card with
the army's split and the militia setting; a battle at the camp — the brawl — that runs the
combat engine's shape round by round with every lever in a setup strip, and lets the army *Flank*
round the north-west hex while the militia pins the attacker; and a facing explorer that shows, on a
hex map, the rules of "Facing" above.

What the battle screen settled:

- **The battle panel lists the formation, not the TOE.** One line per group holding a position —
  who (Army, Militia), where (Front), a strength bar (standing, wounded, dead) with a tick where it
  breaks, a broken mark (✕), a pursue mark (»), and its one order for the next turn — marks, not
  words, each with a hover tooltip; their art prompts are `pursue` and `broken` in
  `clients/godot_thin_client/assets/icons/icon_prompts.txt` → "BATTLE MARKS". In the brawl that is
  two lines: the army and the militia, both on the front. Stances and weapons are behind the side's **TOE** link —
  the same TOE panel the Warrior card opens, with its Army and Militia tabs —
  so a new weapon adds a TOE row, never a panel row; more lines come only with more positions. The
  counts are the bar's hover tooltip, which also says what the bar is: the group as it started, its
  colours (still fighting, wounded, dead), and the tick where it breaks. Words like
  *3 of 3 standing · 0 dead, 0 wounded* do not scale.
- **A group breaks as one**, when its losses pass its break point: the stance break points
  weighted by headcount. Breaking is the position's, not the weapon's — a group can no longer hold
  where it stands.
- **The militia's orders are Hold and Regroup.** It holds the camp, so it does not advance, flank
  or pursue.
- **The round log lives in the event dock**, not the battle panel. Battle rows are a third dock
  channel, **Battles**, beside World and System. When a battle starts the dock expands onto Battles
  alone, at every rung; closing the battle panel puts back the player's own dock settings. The
  battle start, a unit breaking and the battle's end are Alerts; a round is Notable. A militia
  shortfall (called but with no weapon they can wield) is a Notable row at the battle's start and a
  line in the Militia TOE — not a line on the panel.
- **The battle panel keeps one summary line for the turn:** rounds fought, and losses on each side.

## Decided after the prototype review

- **A predator pack's fighters are its headcount:** the herd's biomass divided by one animal's
  mass, each at its full `attack`. `aggression` decides only whether the pack attacks at all.
- **The army can pursue in the first turn**, because pursuit is a standing setting (above): the
  Warrior card's *If attackers break: Pursue / Let them go*, beside *Militia when attacked*.
- **A side routs when every group on its front has broken.** The army breaking while the militia
  holds is not a rout. **When both sides break in the same round, the camp is spared.** **A
  *Retreat* gives up the camp**: the attacker has won, and takes its success action.
- **Battles wrap `resolve_fight`; they do not reshape it.** A battle layer builds each round's list
  of engagements, applies *Regroup*'s reduced share of blows, and decides breaks by break points.
  Hunts and raids keep calling `resolve_fight` as they do; within a battle its `victor` and
  `disengaged` are not read. *Advance* does nothing in the brawl — it means something once there is
  ground to close.

## Decided: the roll, close combat, the front, skill, tiredness and surprise

Settled with Ray after slice 1 shipped. **One rule for every fight**: these change
`combat::resolve_fight` itself, so hunts, predation and battles all roll the same dice.

### The roll

- **A blow lands with a chance:** `attack ÷ (attack + defense)`, times the situation (the order's
  share of blows, skill, tiredness, surprise — one landing multiplier per contingent, the seam every
  situational factor plugs into). Equal fighters land half their blows; doubling both sides changes
  nothing, so bronze against bronze plays like stone against stone. **There is no gate**: a weaker
  attacker lands less often, but it still lands.
- **A landed blow does the attacker's attack in damage**, through its own function
  (`blow_damage(attacker, target)`). Armour arrives as a target stat that takes force out of a blow
  that lands, and goes in that function, so no caller changes.
- **Damage still adds up in fractions of a body**, spilling to the next body as it does now. There is
  no escape rule and no healing between turns. A bare-handed hunter makes a kill over a long time —
  a rock, or running a boar to collapse — which is the trickle the fractions already give.
- **A lucky blow** downs its target outright, with chance `(blow damage ÷ toughness) ^ steepness`
  per landed blow (`steepness` a lever, opening 2). It applies in hunts and battles. Rock against boar
  (1 against 20): 1 in 400 landed blows. Rock or trap against mammoth (500): 1 in 250,000 — never in
  practice. A club against a person (6 against 20): 9% of landed blows, which is the lever to watch.
- **Killed or wounded** keeps today's split (more defenders and more defence → more wounded); a seeded
  fight rolls it for each body that goes down.
- **The test is "boar sometimes, mammoth never"**, measured as a before→after table of food per
  hunter for every species, bare-handed, with clubs and with the hunting kit. Species and hunt numbers
  are not retuned to restore old values without Ray.

### Close combat: how many can engage one target

- **At most 4 close-combat attackers engage one target in a round**, whatever the weapon (one lever).
- **Each weapon says how many attack at full strength, and how fast extras fall off**: bare hands 4;
  knives 3, the 4th loses a little; spears 2, the 3rd and 4th lose a moderate amount; clubs 2, the 3rd
  and 4th lose a lot (the wide swing). A species carries the same pair on its combat block.
- **The cap and the full-strength numbers are for a person-sized target and scale with the target's
  size**: both are multiplied by `(target body_mass ÷ person body_mass)^(1/3)` (the person's mass is
  authored in `creatures.json`), and the cap never falls under one attacker. A wolf takes about 3, a
  boar 4, an aurochs 9, a mammoth 17. A battle against people has the factor 1, so the 4 / 2 / 3 above
  hold. One function, `combat::size_factor`, computes it for the fight, the per-hunter rate and every
  forecast.
- **No second rank.** Every attacker needs a clear line to the target; a spear is not wielded over
  the heads of the people in front.
- **Attackers past the cap wait.** Waiting is the **rotation**: each round the most tired fighters at
  the front step back and fresh ones step in, so a bigger group outlasts a smaller one without
  throwing everyone in at once.
- **Ranged and area attacks are different** and are not built yet; the function that counts the
  blows reaching a target has their slots, commented. Ranged: no limit on how many shoot at one
  target; the chance to land falls with distance and cover through the reach seam. Area: a blow hits a
  place, and its damage spreads over everyone standing there, so a packed crowd suffers more.
- **Missiles into a real melee hit each side at the same chance.** Nobody does that on purpose, so
  there is no order for it: a missile group whose target is locked in melee holds or retargets.

### The front: who goes in first

The places at the front are filled from the group's whole pool, ranked by what each fighter would
do against this target — weapon, skill and tiredness all count. **The player sets the ranking**, as an
order beside Hold and Regroup, on the Warrior card and in the battle panel:

- **Strike hard** (the default): the most damage **this round** goes first. The big hitters lead, to
  take the enemy out fast — the choice when you hold the better weapons.
- **Wear them down**: the most damage **before they fall** goes first — how long a fighter lasts at
  the front times what they deal each round. A sturdy fighter who hits back leads; a big hitter with
  poor defence stays fresh at the back; a defender with no attack ranks low too. The enemy spends its
  strength and stamina on the hardest line to break, then rotation brings the fresh big hitters in.
  Shields, when they come, put their bearers in front with no rule of their own.

Both are one ranking with one setting changed (one round, or a fighter's time at the front).

### Skill

- **A group of fighters has a skill level** that raises its attack and defence in the roll: 0 for an
  untrained person, up to about +50% for a seasoned veteran.
- **The army trains.** It is never put to work, so in peace its skill climbs slowly to *Trained*.
  Only battle takes it higher: each round fought adds a little, less each time.
- **The militia starts untrained**, and a militia called up again and again learns a little.
- **Losses and recruits water it down.** Dead veterans take their skill with them and new warriors
  pull the average down, so rebuilding an army after a costly battle takes time.
- **Beasts have no skill level**; theirs is already in their attack and defence.
- On screen: a bar on the Warrior card — *Raw / Trained / Seasoned / Veteran*.

### Tiredness

- **A fighter at the front tires each round**, and a tired fighter lands less often and is easier to
  hit, down to a floor (an exhausted group still fights).
- **Waiting fighters recover**, a group on *Regroup* recovers a little, and everyone recovers most of
  it overnight between turns. The rotation is what makes this matter.
- **Species tire at their own rate** — a wolf pack tires fast, which pushes it to give up early.
- Levers: tiredness per round, the floor, recovery waiting and overnight.

### Surprise

- **A surprised side fights badly in round 1**: only part of it is ready, and those who are land
  fewer blows. A surprised camp's militia arrives a round late.
- **Who is surprised is asked of a function.** Today: a camp is surprised if the attackers were not
  in the band's sight the turn before. Scouting, sentries and ambushes plug into the same function
  later — an army marching into a trap, or an ambush that is ready while the attacker is not.
- Levers: the share of a surprised side that fights in round 1, and how much worse it lands.

### Wolves are a nuisance

- **A species may carry its own break point**; a *sniff and leave* pack (the wolf) breaks at its
  first real losses, so a raid is short. Like every group it loses at least
  `battle.break_min_losses` people before it breaks (2 today, #1028), so a pack of 6 flees
  once 2 wolves are down, not 1. The wolf's attack is tuned so a typical raid on a camp
  with an army costs a wound, not a death; a camp with no army loses a few people. Rival bands are
  where battles get interesting.

## Decided: rival bands — the order of battle, sending a unit, and after the battle

Settled with Ray over the rival-bands prototype (canvas *Rival bands prototypes (#850)*). Wolves
stay one round; this is the next phase of #850. Every choice here is tested against an end state of
armies, divisions and regiments, command and control, and logistics: what ships now is the bottom of
that, not a different model.

### The order of battle

- **A people's army is a tree of units.** Each unit has a leader and a few units under it; the
  smallest units hold the fighters. The tree is as deep as there are warriors to fill it — a rival
  band's is one or two levels, a nation's five or six — and the same panels show it at every depth.
- **The militia is its own tree beside the army**, raised from the workers when the camp is
  attacked. It is never sent anywhere.
- **The war party is a unit of the army.** Sending warriors at a rival camp is drafting a unit and
  giving it an objective; the warriors not drafted are the home unit, guarding the camp.
- **Unit names are the faction's, not the engine's.** The sim stores a unit's *level*; each faction
  carries a naming ladder in config (one people says platoon, company, regiment; another ten,
  hundred, thousand). The level mark drawn above a unit's box (•••, I, III, XX, …) follows the level.
- **A unit may have a leader, with a name and a portrait.** No unit starts with one: a unit with no
  leader marches and fights, and shows "No leader". **A band's chief leads its band's top unit** once
  the band has a chief. Every other leader comes from fighting (#956, "Where leaders come from"
  below). Clicking the portrait opens the leader.
- **The chart shows the whole tree, and any branch folds.** It lives in a view of its own (#981),
  not a panel column: the tree only grows (a nation adds a host beside every guard, and
  the unit ladder runs on up), and a column has no room for it. The view pans and zooms; a folded
  box counts the units it hides. A large tree opens folded so its first look fits the screen.

### Orders are inherited

- **A unit follows the nearest leader above it that has given orders**, unless it has its own. Each
  box says which ("own orders", or "follows 2nd Army"). Changing one setting gives the unit its own
  orders; *Follow …'s orders instead* drops them.
- **The orders are**: objective, posture (Attacking, Holding, Regrouping, Resting), stance (the
  defence share), front line (strike hard / wear them down) and if they break (pursue / let them go).
  So two units against one camp can fight differently: one strikes hard and pursues, the other wears
  them down and lets them go.
- **The Warrior card's stance, front line and pursuit become the home unit's orders.** The card keeps
  the militia call and links to the order of battle.
- **A unit can be moved under another leader** (a neighbour under the same higher leader).
- **Each unit marching on a camp is its own group in the battle**, with its own orders. Those orders
  live in the order of battle on the selected unit, not as rows on the battle panel: a battle
  between peoples can hold dozens of units, so the panel shows the sides' totals, the camp's army
  and militia, and a link into the order of battle (#1048).

### The panel

Settled with Ray over the prototype canvas *Army view redesign (#981)*.

- **Two surfaces: the Army tab reports, the full view commands.** The faction page's Army tab (and
  the wide shell's Army zone) holds no controls: three figures (soldiers, marching, what is learned
  and the battles to the next size), one row per army (never per Squad, so it grows with tribes and
  cities, not with units), one amber line per army with a problem ("2 Squads short of spears"), and
  the button that opens the full view. Every row and line opens the full view on what it names.
- **The full view** (B, Esc closes; a work screen on the panel stage, so the map and the docks stay
  usable around it, #1048): a top bar with the people, the same figures, a problem stepper
  (‹ ⚠ 1 of 5 Squads short ›: each step unfolds the branch, selects the Squad, centres it and opens
  its Equipment), March on… and Recall…; the chart on the left; a fixed detail column on the right,
  beside the tree rather than under it, so nothing the player does in the detail moves the tree.
- **A box says three things**: the unit's symbol and level mark, its name and leader disc (dashed
  with no leader), and its soldiers, with a mark when it is marching or short.
- **A new unit is made in the tree**: the selected unit shows a "+ New <size>" slot among its
  children. When the people cannot make one yet the slot is greyed and says why ("Learn the Hundred
  first · 3 battles"), with the cap sentence on hover.
- **A header names the selected unit**: portrait, level mark, name, size, soldiers (a Squad's
  − / + beside the count). The selected box carries the same highlight, so the panel is never read
  as some other unit's. Clicking the portrait shows the leader. Rename, Move under and Disband are
  housekeeping and sit behind the header's ⋯.
- **Tabs: Orders, Equipment.** Logistics is not a tab; it is the network (#955). Inherited orders
  read in plain ink: following a leader is normal, not a warning.
- **Equipment is Requested / Has / Short** per item. Requested starts at what the fighters need —
  one weapon each, the best for each fighter's stance — and is editable; asking for more than the
  fighters is how a unit carries spares, and asking for fewer sends the rest in bare-handed. Larger
  units show the totals of the units below them.
- **In battle every box also shows** morale, fatigue, a status (Engaged, Holding, Regrouping,
  Resting, Routed; a larger unit counts its routed units) and whether it is in supply.

### Sending a unit, and what it carries

- **A unit sent at a rival camp takes its requested weapons out of the band when it leaves**
  (`issue_party_kit`, freshest first) and returns them when it folds back; what the band cannot give
  stays short.
- **Supplies are food, in turns.** The amount is sized to the march there and back and the player can
  change it; it is drawn from the band's stores at launch, like an expedition's provisions, and rides
  in the unit's pack beside its spare weapons.
- **A unit's supply state is read through one function.** Everything that asks "is this unit
  supplied, and with what" calls it; the logistics network (#955) replaces its insides. Until then a
  unit lives on what it carried.

### Armies that meet on the way

Two units of different peoples on the move do not pass through each other.

- **Contact is a fight.** When a unit ends its step on or next to a unit of another people, a battle
  opens between them. It is a battle in the open: no camp, so no home guard and no militia, only the
  units. It is fought with the same rounds, orders and panel as a camp battle.
- **The loser routs home; the winner goes on.** No Raid, Raze or Conquer: there is no camp to take.
  The winning unit carries on to its target, short of what it lost.
- **Sighting is a decision, not a fight.** When a unit of another people comes into sight, the player
  is told and offered **Attack** (send a unit at it) or **Keep going**. A unit's orders stand until
  changed: given no answer, it keeps going, and the choice stays open while the enemy is in sight.
- **What counts as in sight**: a tile the people sees now, by any of its eyes — its bands, its scouts,
  and its units in the field. A marching unit sees around itself for this purpose (a sight radius
  lever) without lighting up the people's map, which a party away from home does not do.
- **Any unit can be sent at a sighted army**, the home guard included, so a people can march out to
  meet an army coming at its camp. "March on…" lists sighted armies beside bands. A unit sent at an
  army heads for where that army is now, as a march already follows a band that moves; the fight
  opens on contact.
- **The AI weighs a sighted army as it weighs a band**: a weaker army within reach, by its war
  appetite; otherwise it keeps going.
- **Armies of an age may miss each other.** Contact needs adjacency, so on a wide map two armies can
  pass out of sight. Later ages widen sight (scouts, riders, maps) without changing the rule.

### After a battle is won

The attacker's panel offers three orders once the camp falls.

- **Raid**: take goods and captives, within the pack. Goods and the march food share one carry (the
  one carry system); captives walk, capped at a number per warrior guarding them. Captives are
  working people: they join the raiders' band as workers, never as warriors.
- **Raze**: a raid that also burns the stores left behind and wrecks what is built (its fields and
  herds; roads are not razed). The band stays where it is, poorer.
- **Conquer**: the band goes over to the attacker's people through the defection seam, with unrest.
  The unrest is grievance, so it fades once the band is content under its new people and grows while
  it is not — a band that stays unhappy can break away.
- **Withdraw**: come home with nothing. A unit given no order raids after a few turns.
- Every take, cap and unrest figure is a config lever.

### The AI's appetite for war

- **A weight on the AI profile**, with `will_raid` staying the gate: a profile that will not raid
  never attacks; one that will weighs a war against its other wants by this weight. The rover
  profile raids; the forager does not.
- **It attacks only a people it has met**, and only a band it judges weaker, one war at a time.
- What an attack costs in goodwill and treaties is #954.

### Logistics: one network for the whole civilization (#955)

Agreed now, built in #955. Moving material is not military: bands already pool over links that
roads hold open, and shipments and work-party caravans walk goods home.

- **Every store holder is a point on it**: bands, owned stores, army units.
- **Two graphs.** Who asks whom follows the chain of command (unit to its leader's unit, up to home;
  band to tribe to city). How goods travel follows the land: the trails and roads between where the
  points stand, each with travel turns and a capacity a turn.
- **A request is a target less what is on hand** — a unit's Requested plus its turns of food; a
  chief's keep-on-hand order already is one. Eating and wear in battle make new requests, so it runs
  every turn, for as long as a war lasts.
- **Each level shares what it holds by priority**, from the askers' posture and per supply class,
  and passes what is still short up the chain; requests are summed at each level.
- **Goods are in transit** for the road's walking turns, and a road can be cut by the enemy.
- **Porters do the hauling**: capacity is porters times the one carry, sped by the road's rung.
- **Bands move onto it**, replacing per-capita pooling.
- **The network is a map view**, not a panel tab; the Equipment tab's "on the way" opens it on the
  unit.
- **It carries people too**: replacements (#957) are requested and walked to the units short of
  them like any other supply.

### Replacements and training (#957)

Agreed now, built in #957. A war lasts long enough that units must be refilled.

- **Every unit has a full strength**, and a unit below it asks for replacements up the chain of
  command, as it asks for weapons.
- **Recruits come from the people.** A camp, and later a city, trains them over a number of turns;
  while training they neither work nor fight, so making soldiers costs working hands.
- **Training sets a recruit's skill** (the skill above). A raw levy fills a gap fast and fights
  worse.
- **Getting them to the unit is logistics** (#955): the same requests, roads and walking turns.
- **A unit pulled back to Regrouping is first for replacements**, as it is first for weapons.
- **Open:** whether a broken unit rebuilds in place or goes home; whether two weak units can merge.

#### How many: the order of battle asks, a recruitment policy limits

The warrior count a band sets by hand is right at the start and does not scale: nobody clicks to
25,000, and dozens of bands are dozens of counts. At scale the count is an outcome, not an input.

- **The order of battle asks.** Every unit's full strength is how many soldiers the people wants; a
  unit short of it asks for recruits.
- **A recruitment policy limits.** The player sets a share of the people under arms, with an optional
  cap ("10%, at most 2,000"). The same control gives 8 warriors from 80 people and 25,000 from
  250,000. History gives the marks: under about 2% is what a pre-modern state keeps under arms all
  year, 5–10% a call to arms for a campaign, 15–20% total war that wrecks an economy.
- **How soldiers are raised is a method that opens with the ages**: volunteers (the willing, few,
  cheap), levy (each band owes a share; raw, and lost to the fields), conscription (many, needs a
  state that can enforce it), professional (paid full-time; upkeep in food and goods, skilled). The
  price of a draft is the hands it takes; a draft carries no unrest of its own, because strain
  comes from a leader failing to deliver, not from how much he asks — if food falls short, the
  morale cost that already exists applies.
- **The warrior card becomes a readout and the policy** ("8 warriors · 10% of the people · Levy"),
  with an exact count still settable on a single band early on.

#### Governments raise soldiers; the order of battle shows only units (#968)

Two ladders, two words. A **government** is band, tribe, city or nation, each with its own leader.
A **unit size** is Squad, Platoon, Company and so on up the people's naming ladder. Governments
raise soldiers; the order of battle shows only units. Soldiers follow the levy model the
governments already use for work: nothing is borrowed.

- **A band has no soldiers, only its militia**: a count of workers who answer the call, and a war
  party drawn from them to raid. Full-time soldiers start at the tribe.
- **A tribe or city raises a guard**, like a state's national guard: the "Rushford City Guard",
  raised by a levy of workers from its own bands. By default it serves that government: it defends
  that government's lands, moves only within them, and takes its standing orders from that
  government's leader.
- **The nation raises the national army** by a levy from every government below it, and can
  **call up** a guard: the guard then serves under the nation's command, beside the national
  army (never inside it, since a unit only holds units of the size below), and can march
  anywhere, until the nation **releases** it back to its government. Before a nation exists, a guard is all the
  army a people has.
- **The order of battle is one tree of units.** Its root is the people ("Corvasi"), named in the
  full view's top bar rather than drawn as a box (#981); the root's children are its armies, as
  boxes side by side: the national army, once there is a
  nation, and each government's guard, headed by the guard's name ("Rushford City Guard"). Each
  army's subtitle says which it is: "National army", "Guard" or "Guard, called up". There are no
  section headings, and no box for an army not yet formed. No government ever appears as a box;
  the government is only whose guard it is and where it serves.
- **Two settings, one owner each.** The levy (how much a government takes from below) is set by the
  government that takes it, and a lower government cannot refuse it. The guard (how much a
  government keeps for itself) is set by that government. The upper government overrules on its
  levy, never on a lower government's own guard.
- **The levy comes first, within its ceiling.** When there are not enough people for both, the levy
  is filled before the guard; its ceiling (the levy model's "how much the upper level takes" dial)
  is what protects the governments below.
- **The player decides every number.** The player sets settings at the highest government they
  command, and they flow down as defaults, as unit orders do (the nearest government above that has
  a setting). A setting given to a lower government stays pinned, and a new government forming
  above it does not wipe it. Every number shows where it came from ("10% · set by the Nation",
  "12% · this city's own").
- **A guard of zero is allowed.** A government can rely on the armies above it; nothing forces a
  people to have more fighters than the player set. Its bands defend with their militia until an
  army reaches them.
- **On turn 1 there is only the band**, so its militia is all the fighting it has; guards and the
  national army become real as a tribe, a city or a nation forms.
- **Marching is ordered from the root of the order of battle.** March on… and Recall… sit in
  the full view's top bar, for the whole people, never on a unit; the chart ticks who goes (a tick square
  on every unit that can go, a parent ticking its leaves; no food is asked, soldiers pack for the walk). A guard not called up can only
  be sent within its government's lands.

### Where leaders come from (#956)

The whole leader system is #956 and `.claude/rules/core_sim/leadership.md`: one pool per people, posts
at a band, a tribe, a city or an army unit. This is its military part. A war leader is not handed out,
as a chief is not: a chief comes from work that needs organising, a war leader from fighting.

- **No unit starts with a leader**, a new guard included.
- **Military Leaders come from fighting.** A unit banks points for every battle it fights, won or lost;
  a beaten unit that held together learned the most, and leaders come from need, not from winning. Past
  a threshold one of its own warriors becomes a leader and joins the people's pool.
- **The player chooses who leads a unit, always.** A unit post stays empty until then, and the turn orb
  asks. In the field only a leader marching with the unit can take it; pool leaders wait until it is home.
- **No leader means no bonus and no standing penalty.** Losing a leader in a battle shakes that unit for
  the rest of that battle.
- **Every unit above a Squad has a headquarters**: the leader's post and a few people, a unit on the map
  drawn with NATO's headquarters mark. It moves on its own, and its people count toward the soldiers a
  guard is allowed. Enemies can attack it and kill its leader, so it usually stands back from the front.
- **Each level helps all the way down, less at each level**, within its **command range**: a default
  distance that grows with the level, a little more for the leader, times how word travels
  (`docs/plan_logistics.md` §3.8). Built roads carry word further along them.
- **Leaders are people.** They age with the people's own clock, can die in battle, and grow old. They
  live longer than others by a config lever, and an old leader is announced a few turns before
  death, so it is not a surprise.
- **What a leader is good at is learned by doing.** Three statistics, for Military Leaders only for now:
  Daring grows when their unit attacks and makes their units hit harder when attacking; Steadiness grows
  when it defends and lets their units take more losses before they break; Command grows from battles
  fought under their headquarters, which then reaches further and handles more units. They reach the units
  below as help does. A new leader takes after what their unit did.
- **The whole of the statistics is configuration**, every number of it a Workbench lever, and a new one is
  a config entry: a name, what it grows from and what it gives. Civic statistics and other traits
  (#905) and the Logistics one (#1080) join the same list.
- **A headquarters handles a number of units directly under it well**, more with Command. Past that every
  unit below it gets less help; nothing is refused.
- **Bands, tribes and cities are never left without a leader**: someone acts or is raised at once, and
  the player can change it. Only a unit post waits.
- **The clock.** A turn has no stated length, and the people's ageing works out to about a year a
  turn: child to adult about 20 turns, adult to elder about 40, an elder about 5 (65 in all). A
  leader made in battle as an adult, at 1.5 times a normal life, leads for about 40–60 turns, so a
  people of ten leaders loses one about every 5 turns, each covered by a news line.

### Later issues in this arc

- [#955](https://github.com/rwalker123/falcon/issues/955) — the shared logistics network: requests
  up the chain of command, goods over the roads, every turn, for bands and armies alike.
- [#956](https://github.com/rwalker123/falcon/issues/956) — leaders: where they come from (fighting),
  the pool, ageing and succession, their statistics and how many units a headquarters handles.
- [#957](https://github.com/rwalker123/falcon/issues/957) — replacements and training.
- [#954](https://github.com/rwalker123/falcon/issues/954) — the diplomatic cost of an attack.

## Decided: camp under attack

- **A march on a camp stops one hex short** and stands at the gates for one turn (`war.standoff_turns`, `war.standoff_radius`)
  before the battle opens; both peoples are told (Alert). Field battles are unchanged. The gates turn is where a defender
  can sally the home guard or call the militia.
- **The warning is for armies that are coming.** An army is an Alert only when it is seen closing on one of the viewer's
  camps, with the camp, the hexes away and the turns to reach it; the game never says who the real target is.
- **A scout can shadow an army**, keeping it in sight until it goes home, is destroyed, or is lost for
  `war.scout_follow_lose_turns` turns.
- **The battle keeps a round-by-round log** (standing, killed, wounded, broken per group) for the report.
- **An occupied camp shows its deadline** (the occupier's victory order is due by `decideByTurn`).
- **Losing a camp shakes its people**: a one-off morale shock for the camp taken and for each warrior lost defending it.
- **A unit's row remembers its last battle** and its full strength, so the order of battle shows how worn it is.

### Holding and calling for help (#1049)

- **Calling for help goes with holding.** On the gates card, Call for help with Hold selected confirms Hold and
  opens the order of battle in help mode. With nothing or another answer selected it answers nothing.
- **An answer does not take the call away.** The turn orb's answered row keeps Call for help for Hold, Send out and
  Send recon. Move the band away and They mean no harm leave no camp to call for.
- **Answering closes the order of battle.** It was opened only to pick who goes; calling again sends more.
- **A unit on its way says whose call it answers**, and Turn back beside it cancels the walk.

## Decided: scouts and wounds

- **A scout that follows an army is a recon party** (the player's word). It stands at its own sight range from the army
  on its own side, never adjacent. A small party is concealed: others see it only `war.scout_conceal_tiles` hexes closer
  than they see an army, through one sight function shared by units, camps and recon parties.
- **A seen recon party is a target.** It is sighted like an army (`kind` scouts, event `scouts_sighted`, Notable), can be
  chased and fought, breaks early (`war.scout_break_share`) and a broken party goes home, ending its follow. It also
  returns when the army is gone, lost, or its provisions will not cover the walk home; a recall ends it.
- **Walking up to scouts is the army's turn.** An army attacks a recon party only on a turn it did not walk, from
  within `war.contact_radius`; the party steps back in between, so at equal pace the army it follows does not catch it
  unless it is hemmed in. Armies are different: two that meet in the open still fight the turn they meet.
- **A rival army on its way to a camp ignores scouts.** It would only be led off its road.
- **Wounded people are out for a while, and some are lost for good.** Battle and hunting wounds share one pool: out of
  work and fighting for `war.wound_heal_turns`, still eating; then `war.wound_disability_share` can never fight and
  `war.wound_invalid_share` of those can never work. A unit's strength counts only those who can fight.

## Decided: what a sighting tells (#971)

A people knows of an enemy army only what it has seen, and the sim publishes only that, per viewer, like fog of war.
The client never holds more than the player has earned.

- **Certainty builds by watching.** Each turn an army is in sight, the viewer's certainty of it (0 to 1) grows, and
  grows faster the nearer its nearest eye stands: `war.intel_gain_per_turn x war.intel_gain_falloff ^ (distance - 1)`.
  Every eye counts: a camp, a marching force, a recon party. So a recon party following an army learns more the longer
  it follows.
- **The count is a range that narrows.** Its width is `round(size x war.intel_count_spread x (1 - certainty))` on each
  side, placed by a stable seeded draw so the true count is somewhere inside it but not always the middle. At full
  certainty it is the exact count. The range never flickers from turn to turn.
- **Some facts need distance, not just time.** The weapons are read from within `war.intel_weapons_tiles` hexes, and
  the wounded from within `war.intel_wounded_tiles`. A recon party stands 2 hexes off, so it reads weapons; wounded
  need 1 hex, which a camp gets when an army stands at its gates.
- **Orders need following.** A recon party of the viewer following the army learns its stance after
  `war.intel_stance_follow_turns` turns of following, its front order after `war.intel_front_follow_turns`, and its
  pursuit after `war.intel_pursuit_follow_turns`. Formations join this list when they exist.
- **What was learned is kept, with its turn.** Each fact carries the turn it was last seen. Out of sight, the army is
  last seen at that turn, and the card shows what was known then. Nothing is learned while an army is out of sight.
- **One card shows it.** *See their army ›* on the warning and *At the gates* cards, and the army's row on the tile
  card, open the same enemy-army card.

## Decided: Strength, Readiness and the force card (#1003)

A head count does not say how hard an army hits once one side carries spears and the other bare hands, and a list of
kit does not fit a division with dozens of kinds of it. Two figures replace both, the same for every army.

### Strength

- **Strength is soldiers times what they fight with, by one sim function** for the player's own units, a camp and an
  enemy alike. The weapons on hand go to the soldiers best first, by the worth below (so a stance, which a scout may not
  know, does not enter it), the rest bare-handed. Each soldier is worth the damage they deal before they
  fall, against a bare-handed untrained person:
  `expected_damage_per_blow(soldier → person) ÷ expected_damage_per_blow(person → soldier)`. That is the *Wear them
  down* measure the front already ranks by, and it makes a bare-handed person worth exactly 1, so Strength reads as
  "worth this many bare-handed people". A unit's Strength is the sum over its soldiers, rounded to a whole number.
- **Strength counts the soldiers on the roll**, the wounded included: how hard the army hits once it is whole. What it
  can field today is Readiness. Those wounded for good are off the roll and out of both.
- **Skill is not in Strength.** It stays on the Warrior card's bar. Strength is the army's soldiers and kit, which
  scouting can see; skill cannot be seen from a hill.
- **A camp's Strength** is its home guard plus the militia it would call, from the same muster preview the Warrior card
  reads (`camp_preview`); a band moving off has no militia, as the odds bar counts it today.
- **An enemy's Strength is a range from what the viewer has learned**, computed in the sim and published per viewer,
  like the count. The low end takes the low count with the seen weapons, best first, and the rest bare-handed. The high
  end takes the high count with the same seen weapons. The soldiers past the seen weapons are bare-handed at both ends,
  because a weapons read is the army's whole stock, so the range comes from the count alone and is one number once the
  count is certain. The learned weapons keep their tier.
- **Until its weapons are seen there is no Strength to show.** An army whose weapons the viewer has never read
  (`war.intel_weapons_tiles`) has no range: the card says there is not enough to judge and how to learn it ("Get within
  2 hexes to see their arms"), the soldiers line still gives the count, and the odds bar draws the camp's Strength with
  theirs unknown. A force's Strength is known only when every unit in it is.
- **Where it shows.** It replaces the enemy-army card's Weapons tile as the headline, a bar with a solid part (sure)
  and a striped part (could be), and a blue mark for the viewer's camp it is closing on. Under it one line gives the
  soldiers and the main arms: "850–1,300 soldiers · mostly spears, some bows" (the two commonest seen weapons, the
  first "mostly" when it is over half). The full kit list stays on a single unit's own card. In the order of battle,
  the selected unit's header and each army row of the Army tab show Strength beside soldiers; a box keeps its three
  things. The *At the gates* odds bar compares the camp's Strength with the force's Strength range, not heads. The
  AI's War specialist weighs Strength in place of heads in
  [#1010](https://github.com/rwalker123/falcon/issues/1010).
- "Strength" only ever means this. A unit's *full strength* and *strength last battle* on its row become "full roll"
  and "soldiers last battle", since they count heads.

### Readiness

- **Readiness is the share of its Strength an army could field today**, from 0 to 1: the wounded's share of Strength
  taken out, times the fatigue multiplier of its mean tiredness (`fatigue_multiplier`, the battle's own). Tiredness
  lives only in a battle that carries over, so out of battle Readiness is the wounded alone.
- **On screen a 10-step gauge and a word**: Fresh at or above `war.readiness_fresh_at` (opening 0.8), Worn at or above
  `war.readiness_worn_at` (opening 0.5), Battered below. Reason chips name what took it down: "~90 wounded",
  "Tired". Two warning chips sit beside them without moving the gauge, because the sim gives them no effect on the
  fight today: "Hungry" (a marching unit out of food, whose soldiers desert) and, in battle, "Near breaking" (morale
  under half).
- **An enemy's Readiness is learned from right beside it** (`war.intel_wounded_tiles`), with its seen turn, as the
  wounded are now. Further off the gauge says "Get right beside them to see how fit they are."
- It replaces the enemy-army card's Wounded tile, and shows on the selected unit's header in the order of battle.

### The force card

- **A hex holding several units of another people shows the whole force.** The card's header, Strength and Readiness
  are the force's: Strength is the sum of its units' ranges, Readiness is weighted by Strength over the units whose
  Readiness is known.
- **Below them, its units as rows, indented by chain of command.** A row has the level mark, the name, a small Strength
  bar with its range, and a mark for each order learned. Clicking a row opens that unit's own enemy-army card.
- **The viewer makes a unit out at `war.intel_units_certainty`** (opening 0.5) of its own certainty. Units it cannot
  make out fold into one dashed "can't make them out" row carrying their summed Strength range. A unit hangs under its
  leader's unit only when both are made out; otherwise it sits at the top.
- **A hex with one unit opens that unit's card directly**, as today. The player's own units on one hex keep the
  order of battle; the force card is for armies the player only sees.

## Decided: a charge is a test of nerve (#996)

Settled with Ray (#996; built in #1016). A charge is settled by nerve before blows, never by `attack`
against `defense`. The sources are under "What history says about breaking".

- **A charge is any first contact.** The round a unit first comes at an enemy unit, it charges it:
  attackers reaching a camp, or a unit under *Advance* or *Flank* closing in. Anyone can charge, foot
  included; what differs is how hard the charge hits and how well it is met.
- **The charge is the battle layer's, not `resolve_fight`'s.** Breaks are decided by the battle
  layer, so hunts keep their yields. A predator attack on a camp is a battle, so a pack charges too.
- **The charged unit tests its nerve before anyone strikes.** It breaks with chance
  `shock ÷ (shock + steadiness)`, rolled on the battle's seed. The shape is the blow's roll: equal
  values break half the time, and doubling both changes nothing.
- **Shock belongs to the unit kind that charges.** It is a stated value on what the chargers are:
  a person on foot carries a little, a mount as gear much more, and a later vehicle more again. A
  beast states its own on its combat block. A group's shock is its chargers' values weighted by
  headcount, as its break point is.
- **Steadiness is the charged unit's.** It is built from:
  - **its stance**: a fighter on defence is braced, and a group's bracing is its fighters' weighted
    by headcount, as its break point is;
  - **its weapons' `brace`**, a stated value that may be stated against a kind of charger, as any
    counter is ("Counters live on the weapon"): a pike braces hard against mounted chargers and less
    against foot;
  - **its skill**, which raises steadiness as it raises attack and defence;
  - **the situation's cuts**: flank, rear and surprise each cut steadiness, a lever each, beside their
    cuts to `defense` and the break point;
  - **missiles before contact**, which thin the charge's shock — with #501's ranged phase.
- **A charge that is held stalls.** Neither unit strikes the other that round, and the chargers lose
  their shock for the rest of the battle. From the next round the two fight as any units do.
- **A charge that breaks its target becomes a pursuit.** The unit breaks on the spot, for the short
  time a surprised unit is gone, and the chargers pursue under their own pursuit setting. The losses
  come in the pursuit, not at the charge.
- **A charge break counts as any break toward a rout.** A side still routs only when every group on
  its front has broken: in the brawl, an army that fails the test while the militia holds is not a
  rout, and the camp stands.
- **The loss-share break stays.** A unit that held the charge can still break later from its losses.
- **Two units closing on each other in the same round both charge**, and each tests against the
  other's shock.
- **On screen:** a charge broken is a unit breaking (an Alert, with the ✕ mark); a charge held is a
  Notable row in the Battles channel.
- **Opening values.** Foot shock is low against a group on defence: an alert camp almost always holds
  the charge of foot, and a surprised camp breaks noticeably more often. Mounted shock waits for the
  mount.
- **Not here:** a warhorse is often spent after one charge. A charge limited to once a battle, or one
  that tires the horse, is a later choice.

## Decided: sending several units, and muster points (#987)

- **Units are picked in the order of battle, never on a card.** Attack on a sighted army opens the
  order of battle in attack mode, aimed at that army; Call for help opens it in help mode. In both,
  every box that can go carries a tick square, and the player ticks as many as they like. One send
  bar names the target, counts the soldiers ticked, gives their arrival and sends one order per unit.
  Outside the two modes the chart selects one unit as it always has.
- **Arrival is the server's figure.** Help mode reads the station-walk table; attack mode reads
  `attack_walks`, the turns from each unit to each army in sight. Both are timed by one walk
  function at the band walking pace. Against an army it is an estimate, since the army moves.
- **Units sent from different places arrive on different turns, and the first fights alone** until
  the rest join (a chaser joins the battle its target is in). A muster point is how the player
  avoids that.

### Muster points

- **A muster point is a hex the player names**, kept in a list for the people and saved with the
  game. The player adds one in the order of battle by picking a hex on the map and naming it, and
  can rename it, delete it, or star one as the **default**.
- **Optional, and off unless the player set it up.** The send bar's muster picker (attack mode and
  March on…, not help mode) starts on the default point when there is one and on **None** when there
  is not. Picking a point replaces the staggered-arrival warning with when all will be there.
- **Gathering.** Each sent unit marches to the point and waits, *Mustering · 2 of 3 in*. When the
  last arrives they set off together. Mustering happens only before the attack; units come home
  separately.
- **The order carries the hex, not the point.** Deleting or renaming a point does not change an
  order already given.
- **If the army leaves sight while they gather, they still gather.** That is the player's strategic
  choice; recon on the army is how it stays known. Once mustered, the force heads for where the army
  was **last reported** and takes up the chase when it sees it. Today the last report is the
  last-seen position, or the live one while recon follows it. Reports that take time to arrive,
  faster as communications improve, are #1051, and they change only what the report says.
- **On the map**, a muster point is an outline just inside its hex edge in the player's colour, its
  name on hover, shown while the order of battle is open or while units are heading there.
- **The AI musters too.** A rival sending units from different camps at one target gathers them first
  at its own camp nearest the target.

## Open questions

These are feel, and are tried in the prototypes rather than settled on paper.

1. **Rounds.** How many rounds a turn runs, and how much one round does. A round must end with
   something the player can see done — a unit broken, a side given way, ground taken — not one
   exchange of blows. The rounds per turn and what fills one are config levers.
2. **Break points.** The losses that break a unit, how long a surprised unit is gone, and how long a
   broken one is home rebuilding — set against "What history says about breaking" above.
3. **Weapon defence against the hard gate.** *Settled:* the gate is retired; defence lowers the
   chance a blow lands. See "The roll".
4. **What a winning attacker does.** A rout only says the defence gave way; what happens next is the
   attacker's own **success action**, declared per attacker kind in config. A predator sniffs round
   the camp and leaves — hiding from wolves is safe. A raider searches out the hidden people and
   kills or carries them off, or takes stores. How much each costs is open, and is tuned with the
   weapons against beasts (open question 3: a spear militia must kill wolves easily).
5. **The movement model.** A march reads the movement every mover shares, so the battle adds no
   speed of its own, but that model is thin today: a band walks `band_move_tiles_per_turn` (1 hex a
   turn) carrying everything it owns, and nothing yet varies it by terrain, road, vehicle or load.
   An army carrying little should outpace a band moving camp, so load belongs in the model, as it
   already does in the carry. Until the model grows those inputs, the prototypes take a light group
   on foot at 3 hexes a turn (a hex a round), the pace the Flank order already uses.

## Related

- [#500](https://github.com/rwalker123/falcon/issues/500) — Combat engine (the arc)
- [#501](https://github.com/rwalker123/falcon/issues/501) — combined arms: ranged pre-phase, wounds, hit chance
- [#365](https://github.com/rwalker123/falcon/issues/365) — emergent predator raids (when a raid starts)
- [#369](https://github.com/rwalker123/falcon/issues/369) — rival raiders reuse the casualty interface
- [#851](https://github.com/rwalker123/falcon/issues/851) — predator raids damage only the band (held for this design)
- `docs/plan_labor_at_scale.md` — the army is the Warrior count the player sets; warriors are never put to work
- `docs/plan_predators.md`, `docs/plan_hunt_through_combat.md` §4 — the raid and the fight as built
- `.claude/rules/core_sim/combat.md` — as-built combat
