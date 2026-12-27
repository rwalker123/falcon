# Borders — a claim is a promise to act

Issue **#1056** (arc #695). Step 8 of the civilization ladder (`docs/plan_civilization_steps.md`,
"the video's ladder", row 8): *a claimed boundary another polity can recognise or contest*. The
demand that enforces a claim is **#844**'s; the dealings it rides on are
`docs/plan_early_diplomacy.md`'s.

Status: **designed, not built.** Worked out with Ray on 2026-12-17. The open questions are at the
end.

## The rule

- **Early game has no borders, on purpose.** Borders arrive with the city and nation levels of
  orders (`docs/plan_labor_at_scale.md` → "Leaders").
- **No one is ever prevented from entering your land.** A border is not a wall the engine enforces.
  Movement, pathing and reach never read a claim.
- **Diplomacy is the enforcement path.** If a rival is in your land and you do not want them there,
  you tell them to get out *or else*. If they choose "or else", it is up to you to act, with your own
  forces.

## What history says

How ancient peoples said "this is ours", and what the design takes from it:

- **Graves came first.** Burying the dead somewhere marked it as a people's place (the Natufians;
  megalithic tombs in Neolithic Europe). Belief already counts the dead underfoot.
- **The offence was taking without asking, more than being there.** Hunter-gatherer peoples
  expected a visitor to ask before taking food or water from another group's country.
- **A boundary stone meant nothing until both sides swore to it.** Lagash and Umma's line was set
  by a third king, Mesilim of Kish. Umma tore the stone out and took the fields; Lagash went to war
  and made Umma swear by the gods not to cross again (the Stele of the Vultures). Umma later farmed
  Lagash land by paying barley for it, and stopping the payment meant war again.
- **Moving a marker was cursed.** Babylonian boundary stones (kudurru), Deuteronomy's "cursed is he
  who moves his neighbour's landmark", Rome's god Terminus.
- **Most borders were zones, not lines.** People crossed them constantly. States watched choke
  points and answered raids with raids. In the end, a people held what it could defend and kept an
  eye on.

## Three layers, each owned by one system

| Layer | What it is | Who sets it |
|---|---|---|
| **Control** | How firmly a people holds each hex | computed every turn, never set by the player |
| **Claim** | A statement: *"I will defend this"* | the player (or the AI), by setting a stone |
| **Recognition** | Whether another people accepts the claim | each other people, through a dealing |

A claim has **no strength of its own**. It is a piece of land and a promise. The strength behind it
is control (can you hold it) and diplomacy (will others honour it).

### Control

Per hex, per people, recomputed each turn from systems that already exist:

- **Distance to the people's bands.** Every band radiates, weighted by its size: a city far, a camp
  a hex or two.
- **The dead.** Land within a band's ancestors' reach (the violet outline, `belief.md` → "Kin relay
  the reach") is strongly held. That reach is an **input to control, never its boundary**: it is the
  migration walk test, and growing it would also move migration and morale.
- **Use.** Hexes a people works or has built on, including the logistics network's fixed works on a
  route: kept roads, depots, caches and relay posts (paying a road's upkeep is presence,
  `plan_contact_and_logistics.md` Q5). Passing lane traffic does not count: it is transit, not
  holding. A people's own kept road through another's claim gives it control there too; that becomes
  a claim only on frontier, the one state two peoples can claim at once.
- **Force.** A unit stationed on or beside a hex. **A unit that cannot be supplied cannot stay**, so
  in practice the frontier a people can hold is as far as its depots and caches reach
  (`docs/plan_logistics.md`, PR #1058).
- **Watching.** Sight of the hex, **one hex** beyond where the people stands. Sight further out does
  not count.
- **Heritage** strengthens control near home; **Influence** extends how far it reaches
  (`docs/plan_heritage_and_influence.md`). Both are thin today and grow as later systems feed them.
- **Watchtowers** (later, #1068) raise control of the hexes around them, learned by stationing units
  out in the open, for instance escorts guarding a lane.
- **Checkpoints** are the logistics network's **border-crossing** holder (`plan_logistics.md` §7, #1082):
  logistics owns the building; borders reads it as control, and as the place where heartland
  permission, transit rights and tolls are asked and paid.

Control is never shown as ownership. It decides **where a stone can go** and **what you can say**
on a hex.

### The three states of a claimed hex

A claimed hex takes a state from its control. The state decides what a foreign presence means and
which diplomatic actions are open.

| State | What makes it | A foreign force there |
|---|---|---|
| **Heartland** | the city centre and the built, worked land around it | must **ask permission**, army or not. Entering without asking and being accepted is an offence in itself: the warning was given when the claim was made. |
| **Held** | claimed land with use, force or one-hex sight behind it | does not ask. You can tell it to **get out** (#844's demand). |
| **Frontier** | claimed land that is far, empty and unwatched | does not ask. You can make a **request** to leave: the same act as a demand (refused and not acted on, it fades the claim), but enforcing it weighs less with other peoples, because the claim behind it is thin. |

A watchtower lifts a frontier hex to held: raising control is how a people opens stronger actions on
a piece of land.

**A lane is a foreign force**, as a standing presence along its tiles (`plan_logistics.md` §3.6, #1076;
§7). Paths stay claim-blind: a lane is routed exactly as it would be with no claim, and the claim
decides only what diplomacy can say about it. Through heartland it needs permission, and a
**standing** permission for a lane is a treaty term, **transit rights** (#1066). On held land it can
be told to get out, and on frontier asked to leave, like anything else.

### The claim

- **A claim is a statement: "I will defend this."** It is the same act as #844's request, *"I will
  act if you don't"*, said **in advance and about an area**. That adds two things a one-off request
  cannot: trespass into heartland is an offence with no demand needed, and other peoples can
  recognise it.
- **Stones mark the edge.** Setting a stone is one act; it claims the land inside the stones and
  within the people's control. Each hex inside is then tracked on its own: its state, how far its
  claim has faded, whether it is contested.
- **A stone can go only where the people has control.** No stone three valleys away where it has
  never been. A stone at the weak frontier is allowed; the claim there is only as good as the
  control behind it.
- **Land you work but have not claimed** is yours until someone takes it. #844's demand still
  applies there; the claim only says ahead of time that you will defend it.
- **Holding a claim costs nothing.** Other peoples wanting it is cost enough.
- **A claim ends with its city** (#1088). When the city is conquered, absorbed or abandoned, its claim
  ends. A conqueror takes the land unclaimed and must set its own stones; recognitions given to the
  old claim do not carry over.

### Recognition

Announcing a claim is a **dealing**. Each people answers for itself, and the answers cost
progressively more:

1. **Silence** — not recognised. Recognition is opt-in. No cost.
2. **"I don't recognise it"** — a bigger hit to relations than silence.
3. **"Time to pick a side."** The claimant can force an answer. Refusing to give one is the biggest
   hit, worse than a plain no.

The hit falls on **the claimant's goodwill toward the rival**. A refusal to answer a forced question
also counts against the rival's **word** (below) with every people who hears of it: dodging is a kind
of broken faith.

**Recognising a claim is a promise** — a treaty term (`docs/plan_early_diplomacy.md` → treaties). A
people that recognised it and then trespasses without asking, or ignores a demand, breaks that
promise.

### Enforcement

**Enforcement is the "or else" happening**: attacking the trespasser's forces inside the claim with
the combat that exists, cutting the trespasser's lanes inside the claim (interdiction,
`plan_logistics.md` §8, #1083, a cheaper "or else" than a battle: starve them out), or diplomatic pressure
(ending a treaty, stopping trade, refusing dealings). No new mechanism. A unit foraging inside
another people's claim is taking without asking: an offence in heartland, grounds for a demand in
held land.

It runs both ways: a people's own lanes through a rival's claim, recognised or not, can be told to
get out or cut. Routing a lane through an unrecognised claim is a risk taken knowingly.

**What the claim changes is how other peoples judge it.** Each third people judges by its own
recognition: one that recognised the claim sees enforcement as **defence**; one that did not sees
**aggression**. A border some neighbours recognise is cheap to defend against some rivals and dear
against others. Peoples who recognise each other's claims, and judge disputes the same way, are how
alliances form.

### A claim fades when it is not backed

- **Failing to back a claim weakens it**, hex by hex, until it is gone. Then anyone can claim the
  land.
- **What counts as failing:** a demand the rival refused and you did not act on, **or** an implicit
  one: a foreign force entered your heartland without permission and you did nothing.
- **A trespasser in held or frontier land you never challenged costs nothing.** You are allowed to
  tolerate visitors.

### Contested land

- **Two peoples can claim the same hex only on the frontier.** The hex is **contested** until one
  claim fades. Either claimant can ask the other to leave (a request, as on any frontier); third
  peoples judge the fight by which claim they recognised.
- **A contested hex stays contested whatever either side builds there** (agreed, Ray 2026-12-17;
  #1067). Use, force or a watchtower raises the builder's control, which makes its enforcement weigh
  more and its claim slower to fade, but it does not make the hex held for one side or drop the
  other's claim. The contest ends only when one claim fades, or by arbitration (#1072).
- **Heartland and held land change hands only through fading.** The holder failed to back the
  claim, it faded, and then another people claimed it.
- **A claim made on a rival's claim** (agreed, Ray 2026-12-18):
  - On its **heartland or held** land it cannot be made; those hexes are not offered.
  - On its **frontier** it can, and the hex is contested at once.
  - The rival takes it as an answer of *"I don't recognise it"* to its own claim, with that answer's
    hit to its goodwill toward the claimant (Recognition, above).
  - A people that had **recognised** the rival's claim breaks that promise by claiming over it, which
    counts against its word with every people who hears of it.
  - The rival learns of it when it sees the new edge, or when the news reaches it, as an announcement
    does.

### Pay to stay

A demand has a third answer besides leave and "or else": **pay to stay**, as Umma farmed Lagash land
for barley. It goes through the existing exchange design (a priced offer, a standing agreed-trade
term for a recurring payment). It is an early-game answer, because #844's demand exists before any
border; once borders exist the same answer covers a claim. It belongs to #844. Its recurring form
on a lane is a **transit toll**: a standing payment the logistics network carries on the lane
(`plan_logistics.md`, #1082).

### A people's word

Goodwill is how one people feels about another, and it fades and can be bought with gifts ("goodwill
is really a bribe"). **A people's word** is a separate record per pair: promises kept and broken,
claims backed and abandoned, forced questions dodged. It fades slowly if at all, and gifts do not
buy it back. Goodwill says how they feel about you; their word says how far you can trust them.

**As built (#1062).** `PeoplesWord` holds, per ordered pair, three components. Kept grows each turn a
treaty stands (up to a cap). Broken is a treaty ended by its breaker. Unpaid is a shipment whose
payment its receiver could not make when it arrived. The word is the sum and sits in `-1..=+1`.
It fades far more slowly than goodwill, and a gift moves goodwill only. A breach or an unpaid
shipment is known to both peoples at once. The AI takes a treaty only from a people whose word is
not doubted, and trades follow goodwill: a lopsided deal in its favour overcomes bad goodwill. The
mechanism and levers are in `diplomacy.md` → "A people's word".

### Why a rival honours a claim

Four reasons, weighed the same by the AI and shown to the player:

- **Your force** — they would lose the fight (army Strength, #1003).
- **Your record** — you have backed your claims before.
- **What they would lose** — treaties, trade, goodwill with you.
- **Their own word** — they recognised the claim.

### The diplomat: your people at their fire

There is no "diplomat" unit. Two built things carry diplomacy in person, and borders use both
(`docs/plan_contact_and_logistics.md` → "Settled by #774"; `diplomacy.md` → envoys):

- **The envoy** carries a proposal to a camp, waits for the answer, and walks home with it.
- **The stationed party** lives with another people's band. Today it raises the host's goodwill
  toward its people each turn and sends news home.

**An announcement travels like a treaty**: over a road, or by envoy to a people with no road to you
(#1065).

**A stationed party is your voice at the host's fire** (#1071):

- **It weighs in recognition.** A people with your people living among it leans toward recognising
  your claim. In the AI it is a term in the recognition decision beside the four reasons, scaled by
  how many are posted and for how long.
- **A forced answer put through it costs more to dodge.** Refusing to answer someone sitting at your
  fire is a plainer insult than letting an envoy walk home empty-handed.
- **Permission is asked and answered through it at once.** A people with a party posted at yours can
  ask to cross your heartland without a round trip, and you can ask theirs the same way.
- **It lets the host judge your real strength.** Without one, a rival judges your force by what it
  can see; with one, it knows (`plan_contact_and_logistics.md`'s channel table names diplomats as
  the strongest channel). A strong people gains from being watched; a weak one may prefer not to be.
- **Recalling it is a signal.** Pulling your people out of a rival's camp before enforcing a claim is
  seen as what it is.

**Arbitration needs a party at both fires** (#1072): a people can offer to settle another pair's
contested frontier only with parties stationed with both, and a good word with each.

### The AI

The AI does what a player does with the same reasons: sets stones where its control is, answers
announcements, forces answers, backs or abandons its claims, and honours or tests other peoples'
claims by the four reasons above.

## On screen

Agreed with Ray 2026-12-18 (#1090), from the prototype at
https://claude.ai/artifact/8oqxNuUnH23xsXhU1jmQgf.

**One word: claim.** The player makes a claim; nothing on screen says "stone". The stone is a
picture only: the small standing stones along a claim's edge, and the icon on the button. The words
in this plan ("setting a stone", "boundary stones") are the design's, not the screen's.

**The map**
- **One line per people, round its claim, in its colour,** on the hex edges, over a dark under-stroke.
  Nothing is drawn inside it. Stones stand on the line at mid and near zoom and drop out at far zoom.
- **A fading claim's line goes faint**, hex by hex, as the claim fades.
- **The line is a map layer**, `Borders`, on the minimap's ☰ map-layers list, on by default.
- **A rival's claim is drawn only where you have seen**, through the fog of war as it stands: unexplored
  land shows no line, and land seen but out of sight shows the line as you last saw it. Your own claim
  is always drawn.
- **The three states are an overlay, `Claims`,** on the minimap's ◐ channel list beside the existing
  channels: each people's colour at three strengths (heartland strongest, frontier lightest), and a
  contested hex striped in both colours. Its legend is the legend button's, as for every channel.
  It follows the same fog rule as the line, and so does the hex card's row: a rival's state and
  fading show only where you have seen, as you last saw them.
- **The violet reach outline is unchanged** and stays a band's: it shows for a selected band, never
  for a city, and is not a claim edge.
- **The hex card gains one row** under the land facts, only on a claimed hex: an icon for the state
  (a house for heartland, a flag for held, a standing stone for frontier), whose claim it is
  (`Yours`, a people's name, or `Contested`), the state's name, and a ⚠ when the claim is fading.
  While making a claim it adds a small bar of the city's own control on that hex, with its numbers
  on hover. A rival's control is never shown: its real strength is known only through a stationed
  party.
- **Control is shown only while making a claim** (below). It is never a standing overlay, because
  its job is to answer "where can the claim go?". It has no view of its own, not even for tuning:
  its weights are judged by eye in the `Make claim` lighting when that is built (#1064), on a real
  map (agreed, Ray 2026-12-18).

**The city page** (the Band/City dock's city page, #865) gains a `CLAIMS` column, the only place a
claim is made or managed, because only a city claims:
- **Counts** of the city's heartland, held and frontier hexes as icons, and a ⚠ count of fading
  hexes, each with its words on hover.
- **`Make claim`**: the map lights the hexes where the claim can go, brighter where the city's control
  is stronger, and darkens the rest; the targeting banner reads `Make claim: click a lit
  hex`, with `Done`. Each click extends the claim out to that hex. Hexes on a rival's heartland or held
  land are never lit (Contested land, above). It is one more map pick beside the band verbs' and
  the muster pick, on the banner they already use (`TargetingController`, `targeting.md`), so Esc
  cancels it and a refused click gets the same hint at the cursor; it is not a new bar.
- **One row per people the city has met**, icons only, words on hover:
  - *Ours*: does it recognise our claim (a tick, a question mark for no answer, a cross for refused,
    a dashed stone for no claim near it).
  - *Theirs*: do we recognise its claim, the same marks.
  - *Word*: five dots, promises kept and broken, hollow while untested (#1062).
  - *Holds them*: the four reasons a rival honours a claim (force, record, what it would lose, its own
    word), each bright, half-lit or dim by how much it weighs.
  - A horn button, **Make them answer**, only while that people has not answered.
- **A band's page shows no borders.** Its Peoples tab stays as it is.

## Knowledge

**No knowledge gates the core loop.** Reaching a city is the gate: stones, recognition, the demand
and enforcement need nothing more. Diplomacy needs no knowledge today either; dealings are limited
only by connections and envoys. Knowledge makes borders stronger, learned by doing, the way every
lesson is (`intensification_ladder.json`):

| Knowledge | Area | Learned by | What it does |
|---|---|---|---|
| **Watchkeeping** (new) | war | turns a unit stands stationed out in the open, e.g. along a trade route | unlocks **watchtowers**, which raise control around them and can lift frontier land to held (#1068) |
| **Writing** (exists) | lore, records | keeping books | an **inscribed stone**: its claim fades more slowly when not backed, because a written claim is harder to deny (#1069) |
| **Oaths** (new) | lore, rites, after Ritual | turns a treaty stands unbroken | recognition becomes a **sworn promise**: breaking it costs much more of the breaker's word, and kept oaths count for more (#1070) |
| **Messengers** (exists) | lore, rites | keeping far kin in touch | news of an announcement, a broken promise or a dodged question travels at the speed of the information media (`plan_logistics.md` §3.8), the same rows logistics requests ride; Messengers and relay posts carry it further and faster |

## Diplomacy paths

Three ways to play borders, from the design as it stands, and each a purpose an AI personality can
hold (`docs/plan_ai_opponents.md` → "A personality is a purpose, not a route to food"):

- **The strong.** Claim widely and back every claim by force. The record does the work.
- **The trusted.** Keep its word, recognise others' claims, gather recognitions. Alliances grow from
  peoples that recognise each other's claims and judge disputes alike; they are designed on their own as
  leagues (#1089, [`plan_leagues.md`](plan_leagues.md)), and borders supplies inputs only.
  Later, **Arbitration**: a trusted people settles another pair's boundary, as Mesilim of Kish did for Lagash and Umma, and
  gains Influence (#1072).
- **The payer.** Answer demands with pay to stay; buy access instead of fighting for land.

The trusted path is where step 11's other route begins, confederation with peoples that are not
yours (#695). That is beyond this plan; it is named so the plan does not close it off.

## Build order

Everything here works at city level. A nation adds only that its claim covers its member cities, so
borders are built for cities now and nations inherit them. Each slice is playable on its own, and each
carries its own AI half.

| Slice | Issue | Needs first |
|---|---|---|
| The demand, with pay to stay | #844 | — |
| A people's word (done) | #1062 | — |
| Control, computed with no view of its own | #1063 | — |
| Rename "Open Borders" to Hospitality (done) | #1061 | — |
| Boundary stones and the three states | #1064 | #1063, #1061, #917 (AI peoples reach a city), #1088, #1090 |
| Recognition | #1065 | #1064, #1062, #829 (the AI starts dealings) |
| Permission and trespass | #1066 | #1065, #844, #1086 |
| Fading and contested frontier | #1067 | #1066, #1087 |
| Watchkeeping and watchtowers | #1068 | #1063 |
| Inscribed stones | #1069 | #1067 |
| Oaths | #1070 | #1065, #1062 |
| A stationed party speaks for its people | #1071 | #1065 |
| Arbitration | #1072 | #1067, #1071, #1062 |
| A nation's claim covers its member cities | #1085 | #1064, #879 (the nation by confederation) |

## What exists today

- **Hospitality** (`FactionHospitality`, `factions.md` → "Hospitality") is consent, read
  through one function, `admits`: whether a people takes in another people's leavers (the unhappy
  trickle and defecting parties), hosts their stationed parties, and lets them into the breeding shed.
  It is also a **treaty term** (hospitality), and withdrawing it from a treaty partner ends the
  treaty. It never gates movement. It was called "Open Borders", a name that collided with real
  borders; the setting and the treaty term were both renamed Hospitality (agreed, #1061, done).
- **#844** — the demand, complying and refusing, and the hostile state after. Whether peoples have
  a wider war state (peace, cold war, war, truce) is #1073's; borders defines none. **While two
  peoples are at war, their standing agreements and border crossings (checkpoints) stop** (Ray,
  2026-12-17), so transit rights and tolls between them lapse with them.
- **Logistics** — `docs/plan_logistics.md` (#955, PR #1058): lanes, holders, interdiction and the
  information media. Borders reads them; logistics owns them. A holder in contested land counts as
  Use for whoever keeps it, so building one there presses a frontier claim.
- **Goodwill and treaties** — `diplomacy.md`. A treaty breach already costs goodwill
  (`goodwill.broken_treaty`) and now also the breaker's word (`word.broken_treaty`).


## Proposed decisions, not yet agreed

Each is recommended and filed as an issue that opens with the proposal; none is agreed until Ray
says so. The slice that needs it is blocked by it where the answer changes what gets built.

| Question | Proposal | Issue |
|---|---|---|
| What being judged an aggressor costs | the same as attacking another people (#954), in the judging people's eyes; defence costs nothing | #1086 |
| A rival pulls up your stone | allowed; an offence you may answer, and left unanswered it fades the claim | #1087 |
| How control weighs its inputs | a weighted sum clamped to 0..1, every weight a Workbench lever | #1063 |
| How far a line of stones reaches | bounded by control, no reach number of its own | #1064 |
| How long a permission lasts | until the force leaves the claim, or a lever's turns | #1066 |
| How fast an unbacked claim fades | a lever's share per unbacked event (opening 25%), after a lever's wait (opening 2 turns) | #1067 |
| How Arbitration is learned | turns stationed with two peoples at once while holding a treaty with each | #1072 |

## Waiting on other designs

- **#844**: the hostile state after a refused demand.
- **#1073**: the war state (the rule that agreements and border crossings stop in war is decided).
- **#917**: AI peoples reaching a city, without which no rival is on the other side of a border.
