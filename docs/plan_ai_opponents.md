# AI opponents — what fills a seat, and how you swap it

**Built on `docs/plan_multiplayer_seats.md`, which is not restated here.** That document says the sim
knows seats and never who fills one. This document is about the things that fill them.

Issue #287 decided the architecture; #645 builds the first one. **The buildable shape of a player
process — orchestrator, specialists, arbiter, and how each is measured — is `docs/plan_ai_driver.md`.**

---

## 1. There is no AI system in the sim

**An AI is a player process.** It connects to the command and stream ports, claims a seat, receives
that seat's frames, and sends commands. It is the Godot client with a different thing where the human
is.

That is the entire integration story, and it is short on purpose. Everything below happens **inside a
player process**, where the simulation cannot see it and does not care.

```
                 ┌──────────────────┐
   Godot client ─┤                  │
   AI player   ──┤   sim server     │   one command intake, one seat per faction,
   AI player   ──┤  (orchestrator)  │   one frame per seat. No branch on occupant.
   remote human ─┤                  │
                 └──────────────────┘
```

### The crate boundary that makes this compiler-enforced

A new binary crate, `sim_ai`, that depends on **`sim_runtime` only** — the wire types — and **not on
`core_sim`**. It cannot reach into the world because it cannot link the world. "The AI may not read
the simulation directly" stops being a review comment and becomes a build error.

`core_sim` does not depend on `sim_ai` either. Nothing in the workspace connects them but a socket.

## 2. What a player process is

Four stages, and they are the same four in every strategy AI ever shipped. Naming them separately is
what makes a brain swappable, because a new AI usually replaces only one.

| Stage | Here |
|---|---|
| **Perceive** | Decode the seat's frame. The frame **is** the view — there is no second representation of "what this faction can see", and there must not be, because a parallel one drifts from the one the player is served. |
| **Evaluate** | Score what's possible. Personality lives here. |
| **Select** | Pick. |
| **Act** | Emit `CommandPayload`s. |

Plus two cross-cutting things: **personality** (§4), and **commitment** — what stops it re-deciding
from scratch every turn (§4's ⛔).

### The action vocabulary already exists

`sim_runtime/proto/command.proto` defines ~50 named, faction-tagged, serializable actions —
`MoveBand`, `Cultivate`, `HuntFauna`, `AssignLabor`, `BuildOrder`, `SendTradeExpedition` — with a
text form on top in `command_text.rs`. **That is a finished tool API.** The published Civ VI LLM work
had to hand-build "over 70 tools" to reach the same place.

### The brain interface, inside the process

```rust
pub trait Brain {
    fn decide(&mut self, frame: &Frame, rng: &mut impl Rng) -> Vec<CommandPayload>;
}
```

This is a `sim_ai` concern, not a simulation concern. Swapping brains does not touch the server.

Three ship together, because three is the smallest number that proves the plug is real:

| Brain | Purpose |
|---|---|
| `PassBrain` | Submits end-turn. Today's behaviour, named — the control in every comparison. |
| `ScriptedBrain` | Replays a fixed command list. **The test fixture**: it makes AI-driven turns assertable without asserting on utility scores. |
| `UtilityBrain` | The real one. Reads an `AiProfile`. |

An LLM brain, an RL brain, and a half-finished experiment are further impls — or entirely separate
programs in another language that never link `sim_ai` at all. Both are seats; the sim cannot tell.

## 3. Choosing the brain pattern

| Pattern | For | Against |
|---|---|---|
| **Utility** — score candidates, take the best | Personality is *literally a weight vector*. Degrades gracefully; a new consideration is a new term. Decisions are explainable. | No lookahead. Oscillates without §4's commitment term. |
| **Behavior tree / FSM** — ordered fallback | Cheap, predictable, good tooling elsewhere. | **Personality can only gate branches on/off, never tune degree.** Wrong data model for continuous vectors. Ruled out as the primary layer. |
| **GOAP / HTN** — plan toward a goal state | Real multi-step plans, which utility cannot do. | Expensive per turn, hard to debug, needs an action-precondition model we don't have. A plausible later replacement for the goal layer. |
| **Two-layer: slow goal over fast utility** | What the genre converged on. Makes the LLM tractable (§5) and difficulty honest (§6). | Two things to tune instead of one. |
| **Learned (RL / LLM)** | §5. | Not a shortcut to a competent opponent — the research is unambiguous. |

**The two-layer shape, concretely:** a **goal layer** runs every N turns and picks a stance plus a
few priorities ("expand", "consolidate the herd", "go meet people"); a **utility layer** runs every
turn and scores actions *conditioned on that stance*.

It is not a compromise, it is the convergent answer:

- **Civ V/VI** — grand strategy → strategy → operational → tactical, with flavors selecting the grand
  strategy, and flavors mattering "more in the early game, while later the actual game situation
  becomes more important."
- **Stellaris** — personality archetype → behaviors → numeric modifiers → `ai_budget`.
- **AI War 2** — an AI "consciousness" that "approaches strategy at a grand level rather than
  focusing on individual battles", allocating budgets downward.
- **Vox Deorum (Civ V, Dec 2025)** — LLM on macro-strategy, algorithmic AI on tactics.

**Recommended: the two-layer shape, with the goal layer initially a constant stance.** A utility
layer under a fixed stance is a working opponent and commits nothing about the goal layer's design.

## 4. Personality — what a people wants, and the failure

### ⛔ A personality is a purpose, not a route to food

**The first build got this wrong**, and the bench showed it. Its archetypes (`expand`, `consolidate`,
`seek`) say where a people moves. Its weights (`food_security`, `land_claim`) are two routes to one
end: the `Land` specialist ranks ground by the food it would yield, and its alarm fires when the
ground cannot feed the band. So every profile wanted the same thing, more food, and differed only in
how it walked there. On the eight bench seeds the shipped weights, an even 50/50 budget split and a
model's own budgets all ended within noise of each other (PR #999). Moving budget between two routes
to food is not character.

**A personality is what a people is *for*.** Food is the purpose of one personality. For every other
personality it is a means, and it is sized to serve that purpose.

### The stances are purposes

A profile names one or more **primary stances**. These are the purposes it holds when nothing is
pressing it:

| Stance | What it wants | What food is to it |
|---|---|---|
| **Growth** | More people, better ground, a larder that grows | The goal: maximise the surplus and the population it feeds |
| **Military** | An army able to do what its military goals require | A constraint: enough for the general population *plus* the army it wants, not the most it could make |
| **Trade / commerce** | Goods others want, and the exchanges that move them | A constraint, plus a good to trade |
| **Faith** | (the faith system's own ends, once it exists) | A constraint |

A people's character is the **combination** of its primary stances.

**Expansion is a modifier, not a stance.** Any stance can be expansionist or not. An expansionist
military people takes ground by force. A non-expansionist one holds what it has and fights to defend
it. An expansionist growth people claims new ground to feed more people. An expansionist trading
people reaches for new partners and routes.

### Stances shift with circumstances, and go back when the trigger clears

**A people can take up a stance its personality does not hold when circumstances call for it.** A
growth people arms up when a neighbour threatens it. **When the trigger goes away, it returns to its
primary stance(s).** The shift is a response, not a new character. So a people's stance over a game
reads as its personality interrupted by events, never as a drift into a different people.

**Two circumstances are triggers**, and both shift the people to Military:
- **A threat**: a foreign army within reach, or one of its bands attacked. It clears after a run of
  quiet turns (a lever).
- **A planned attack**: the goal layer has decided to attack someone. The army that attack needs is
  raised ahead of it. The trigger clears when the attack is made or dropped.

**Famine is not a trigger.** Hunger is `Food`'s alarm under every stance already. Making it a stance
would turn every people into Growth whenever it went hungry.

This is the orchestrator's real decision. A goal layer (utility or LLM, §5) reads the situation each
re-plan and answers two questions:
- **Which stances are active now:** the primary set, plus any the circumstances call for.
- **Whether the trigger behind a shifted stance still holds.** If it does not, the stance is dropped
  and the primary set comes back.

### Army size follows the military's goals

**A military people's army is sized by what it intends to do with it**, not by a personality
number. The goal layer decides whom to attack and what to defend against. The army it wants is what
those decisions need. The food it wants is then what feeds that army and the general population.

So for a military people the chain runs **intentions → army → food**. For a growth people it runs
**food → people**. The same `Food` specialist serves both, scored against different targets.

### How this lands in the AI (`docs/plan_ai_driver.md`)

Structurally nothing changes. The orchestrator still turns personality into a `Plan`. The specialists
still propose. The arbiter still disposes.

What changes is what the plan says:
- **The stance names the active purposes**, not a direction of travel.
- **`Food`'s goals are derived from the purposes.** Under Growth they are a surplus to maximise.
  Under Military they are the need of the population plus the wanted army, with a reserve.
- **The budgets split between food and the purpose's own specialist:** `War` for Military,
  `Dealings` for Trade. They no longer split between two routes to food.

The Stellaris split below still holds, with new contents:
- **Archetype** — the primary stance(s), a small named set. Discrete.
- **Behaviors** — booleans that gate whole action classes. *Will* it raid? *Will* it trade?
  Unchanged.
- **Modifiers** — values that shape choices *within* a purpose. Kept to the few that change a
  decision the AI actually makes:

| Modifier | What it decides | Applies to |
|---|---|---|
| `expansionist` | Whether the people takes new ground for its purpose, or holds what it has | Every stance |
| `reserve_turns` | How many turns of need the larder keeps in hand. Under Growth it is a floor beneath the surplus; under every other stance it is the whole of the food goal | Every stance |
| `fight_odds` | The strength ratio it wants before it attacks. Low is bold, high is cautious | Military, and any stance shifted to Military |
| `commitment` | The margin a new stance must win by before it replaces the one in force (the hysteresis below) | Every stance |

**Army size is not a modifier.** It follows the goal layer's intentions (above), so a profile never
names a number of soldiers. **Trade and Faith carry no modifiers yet**: `Dealings` makes no offers and
there is no faith system, so a number for them would steer nothing. Each gets its modifiers when the
system it steers exists.

`reserve_turns`, `fight_odds` and `commitment` replace values the profile already carries
(`goals.runway_turns`, `weights.war_appetite`, `commitment`). The `weights` block goes: its
`food_security` and `land_claim` are the two routes to food this section retires.

As a config file, `ai_profiles.json`, belonging to `sim_ai`, because the simulation has no business
knowing it exists. An illustration:

```json
{
  "warband": {
    "stances": ["military"],
    "behaviors": { "will_raid": true, "will_trade": false },
    "modifiers": { "expansionist": true, "reserve_turns": 6, "fight_odds": 1.2 },
    "commitment": 0.7
  }
}
```

### What is built (PR #999)

- **The profile** names its primary `stances` and its `modifiers` (`expansionist`,
  `reserve_turns`, `fight_odds`) beside `behaviors` and `commitment`. Five ship: `forager` (growth),
  `rover` (growth, expansionist, raids), `warband` (military, expansionist), `garrison` (military,
  holds), `trader` (trade).
- **The rules orchestrator** (`RulesOrchestrator`) adds Military while a threat or a planned attack
  holds, and drops it when the trigger clears. A threat clears after `tuning.threat_clear_turns`
  quiet turns. The rules plan an attack only for an expansionist people that raids, and rest
  `tuning.attack_rest_turns` after one is made or dropped.
- **Food's goals come from the active purposes** (`tuning.purposes`), with the profile's reserve as
  the runway goal. Budgets are equal shares over `Food` and `Land`.
- **`War` acts only on the plan's war goals**: an aim (attack a named band, or defend) and the army
  that aim needs. An expansionist people conquers a camp it wins; one that holds, raids it.
- **The LLM goal layer** chooses the planned attack and the army size; the threat and the return
  home stay with the rules.
- **Not built:** Trade's own specialist (`Dealings` still only answers), Faith (no system),
  territory rules for an expansionist growth or trading people beyond `Land`'s split.

### ⛔ Flavors alone produce noise, not character

Civ V's modders scrapped most of the flavor system because it "largely left AI decision-making up to
chance", and flavors "were generally not good at creating long-term planning or predictive behavior
models". Their fix was **hysteresis**: weight the current decision by what the AI has already been
doing, so a civ that has been fighting keeps leaning toward fighting.

Here that is the `commitment` margin on a stance shift, **and the return to the primary stances**. A
shifted stance holds while its trigger holds, so a people does not flip on every small change in the
world. It also always comes home, so a people reads as itself. **Personality is expressed over time,
not per turn.** A pure weighted sum re-decides from scratch every turn, and a player reads that as
randomness, then blames the weights, which are innocent.

### Where this sits on the existing pillars

- **Scarcity drives the real decision.** Scoring against genuinely scarce, unequal land is the
  opponent-side expression of it. A military people's "enough food" is the same scarcity, spent on a
  different purpose.
- **Emergent, not quota.** Weights that shape choices, rather than a script that repaints outcomes
  toward a target, apply it to a rival.

### Open questions

- **Faith** waits on a faith system in the simulation.

## 5. The LLM

Three findings, pointing the same way.

**Full-game LLM play is not solved.** CivRealm (Freeciv, ICLR 2024): "both RL- and LLM-based agents
struggle to make substantial progress in the full game" — competent in mini-games, lost in the whole
thing. The stated cause is the state-action space, with the observation space growing from 10^15 to
10^650 across eras, and sparse delayed rewards on top. An LLM handed the whole game is not an
opponent.

**The hybrid works, and produces the thing actually wanted.** *Vox Deorum* (arXiv 2512.18564,
Dec 2025) puts the LLM on macro-strategic reasoning and delegates tactical execution to the existing
algorithmic AI. Across **2,327 complete games** against Vox Populi's enhanced Civ V AI it was
competitive — and produced "distinctive playstyles diverging from both traditional AI and each
other". **That is the prize.** Not a harder opponent: a recognisably *different people*, which is
what personalities are for.

**Cost and latency are the deployment blocker**, named in that paper's own abstract. Per-turn,
per-seat model calls in a game with several rivals do not ship.

### So the LLM is the goal layer, never the action layer

§3's slow layer is the socket. It runs every N turns. It returns a stance and a handful of
priorities — tens of tokens, not thousands. It is cacheable, and on failure or timeout it falls back
to the scripted goal picker and loses only flavour.

**And its non-determinism is free.** Because a seat emits commands into the log, a rollback replays
what the LLM decided and never calls the model again. The determinism suites are untouched.

### A custom model, long term

Fine-tuning needs trajectories, and **the command log already records them**. Every human game and
every utility-AI game produces `(state, action)` pairs in the shape a model trains on. Nothing needs
building for this — it needs *not breaking*, and the two properties that keep the option alive are
already architectural requirements: frames are the perception, commands are the action.

## 6. Difficulty is decision quality

Decided now, because deciding it late produces material advantage by default — the rival gets +25%
food and the player correctly reads it as cheating.

| Lever | Easy | Hard |
|---|---|---|
| **Selection noise** | Sample among the top-k scored actions | Take the argmax |
| **Goal cadence** | Re-plan rarely; stale stances | Re-plan often; reacts to the player |
| **View horizon** | A more decayed memory of what it saw | Full fog-legal knowledge |

The first is the elegant one: the AI evaluates *correctly* at every difficulty and only its
follow-through varies, which is how a weak human plays. No bonuses, no fog exemptions, nothing for a
player to correctly call cheating.

All three are levers on one brain. **Difficulty is not a different AI**, and the seat architecture
makes material advantage awkward to add even if someone wanted it — a seat has no private entry point
to grant a bonus through.

## 7. `StartProfileOverrides::ai_profile_overrides` — delete it

Parsed, ships populated (`scout_bias: 0.2`, `camp_rotation_period: 6` in `late_forager_tribe`), read
by nothing.

It is on the wrong axis twice over. `StartProfileOverrides`' own doc comment says *"a profile does
not say who plays the world"* (`start_profile.rs:127`) — a start profile is **per campaign** and AI
tuning is **per seat**, so two rivals in one game would share one `scout_bias`. And under §1 the
simulation should not carry AI tuning at all; it belongs to `sim_ai`, on the other side of a socket.

Replaced by `ai_profiles.json` (§4). Delete the field and the config block, so no future reader
concludes the AI *is* tuned by scout bias.

## 8. Out of scope

Combat behaviour (#369), diplomacy (#231). Both are seat occupants' concerns once they exist, and
neither changes anything here.

---

## Sources

- [CivRealm: A Learning and Reasoning Odyssey in Civilization for Decision-Making Agents](https://arxiv.org/abs/2401.10568) — the dual tensor/language interface over one state, and the full-game failure result
- [Vox Deorum: A Hybrid LLM Architecture for 4X / Grand Strategy Game AI — Lessons from Civilization V](https://arxiv.org/abs/2512.18564) — LLM-on-macro-strategy, 2,327 games, distinctive playstyles
- [Stellaris AI modding](https://stellaris.paradoxwikis.com/AI_modding) — archetype / behaviors / modifiers, and `ai_budget`
- [The Modders Who Decided to Overhaul the AI in Civilization V](https://www.vice.com/en/article/the-modders-who-decided-to-overhaul-the-ai-in-civilization-v/) — why pure flavors failed, and the hysteresis fix
- [CIV5AIGrandStrategies](https://modiki.civfanatics.com/index.php?title=CIV5AIGrandStrategies) — the layered grand-strategy model and how flavors select into it
- [AI War 2: AI Mechanisms](https://wiki.arcengames.com/index.php?title=AI_War_2%3AAI_Mechanisms) — budget-driven grand-level allocation
- [Game AI Planning: GOAP, Utility, and Behavior Trees](https://tonogameconsultants.com/game-ai-planning/) — the pattern trade-offs in §3
