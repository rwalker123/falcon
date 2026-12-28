# Shadow-Scale: Unified Game Design & Simulation Document (v1.0)

> **This is the design document: the game as intended, not as built.** The player manual — what is
> actually in the game, shown in-game from the menu's Manuals pane — is `clients/godot_thin_client/manual/`.
> When a system described here gets built, its player-facing description goes into the matching manual
> chapter (and out of that chapter's `## Coming later` list); when a new system is designed here, add a
> `## Coming later` line for it there. See root `CLAUDE.md` → "When Updating Documents".

## Vision
A modular grand-strategy simulation built on emergent physics, procedural discovery, and systemic logistics. Each world begins as a blank canvas of atoms, from which matter, technology, civilizations,[...]

---

### Naming Exploration — “Trail Sovereigns”
“Trail Sovereigns” foregrounds the nomadic campaign arc described in §2a by framing players as custodians of roaming-rights diplomacy and seasonal knowledge. The name emphasizes:
- **Bands as polity**: authority rests with the mobile Scout/Hunter/Crafter cadres rather than a fixed capital (see §2a “Start of Game”).
- **Sovereignty without walls**: “sovereigns” signals legitimacy earned through patrol networks, treaties, and trail knowledge instead of fortresses (§2a “Loose territory”).
- **Discovery on the move**: the term “trail” nods to Fog of Discovery, portable hearthcraft, and guided assays that happen while the tribe migrates (§2a “Early Loop”).

Narrative positioning: market the campaign as “Trail Sovereigns: a nomadic strategy saga set in the Shadow-Scale simulation,” keeping Shadow-Scale as the systemic umbrella until a final rename decision. Implementation notes live in `docs/architecture.md` §“Brand & Campaign Labels”.

#### Messaging Exploration
- **Taglines**
  - “Claim the road, not the city.” Emphasizes roaming-rights sovereignty and that authority follows the caravans (§2a “Loose territory”).
  - “Every trail is a treaty.” Highlights diplomacy-first encounters and negotiable passage before fortifications (§2a “Seasonal routes”).
  - “Forge legend between camps.” Connects Fog of Discovery experiments to hearthcraft milestones while still nomadic (§2a “Early Loop”).
- **Key Art Hooks**
  - Trio of bands (Scout, Hunter, Crafter/Guardian) overlooking a seasonal circuit map etched in bioluminescent trail markers; reinforces multi-band leadership.
  - Portable hearth rig casting light into surrounding fog with chemical assay tools laid out, hinting at emergent science on the move.
  - Totem-lined pass showing exchanged clan ribbons and open routes, visualizing treaties and roaming rights without walls.
- **Comms Targets**: Use the taglines for marketing beats (trailers, key art captions) and tooltips in the scenario picker once localization and label plumbing land (`docs/architecture.md` §Brand & Campaign Labels).

---

## 1. Foundational Simulation Philosophy
- **Everything Emerges**: From atoms to societies, all systems are generated and interact procedurally.
- **No Hardcoding**: Units, technologies, materials, and even laws of physics differ each game.
- **Player as Discoverer**: Knowledge is earned through exploration and experimentation, not through pre-known trees.
- **Interlinked Systems**: Science, logistics, economy, and society feed into one another dynamically.
- **Turn-Based Resolution**: Simulation advances in discrete turns/epochs; time only progresses when players/AI commit orders, enabling deep planning and async tooling.
- **Replayability Through Uncertainty**: Each world’s discoveries, energy sources, and civilizations follow unique, unpredictable paths.

---

## 2. Core Systems Overview
1. **Dynamic Atomic & Material System** – Every world generates a unique periodic chart of elements with new physics, chemical properties, and material combinations.
2. **Energy & Power System** – Energy emerges from material interactions; fuels, reactors, and containment systems are discovered, not invented linearly.
3. **Great Discovery System (GDS)** – Knowledge evolves as an emergent network of interrelated discoveries. Occasionally, these converge into civilization-altering leaps.
4. **Procedural Factions & Units** – Civilizations and military organizations are procedurally generated based on resources, geography, and ideology.
5. **Logistics & Infrastructure Simulation** – Supplies, transport, maintenance, and storage form the true backbone of survival and warfare.
6. **Population Dynamics** – Civilization health, growth, and collapse depend on access to resources, infrastructure, and energy.
7. **Trade & Diplomacy Systems** – Interdependence and asymmetrical discoveries drive competition, cooperation, or conquest.
8. **AI Civilization Ecosystem** – AI factions develop unique doctrines, philosophies, and discoveries based on their environments.

---

## 2a. Playable Campaign: Start, Progression, Victory

This section translates the sandbox into a concrete, Civ-like campaign loop while centering a Nomadic default opening. You begin as a mobile tribe with multiple bands and only settle when conditions organically justify it. It also explains when major systems (e.g., power) actually come online.

### Start of Game — Nomadic Default (Turn 0 → 5)
- You begin as the lead of a Late Forager Tribe: a **single small band** (~30 people) that is your entire **labor pool**. Rather than commanding separate Scout/Hunter/Guardian *bands*, you partition the band's working-age population across equipment-gated **roles** — Foraging, Hunting, Scouting, Warrior (Crafting arrives with the tool-making economy). The band splits into more bands as it grows — and it must, because a band alone cannot grow past what its founding families can sustain: growth means meeting other bands, and the game's first walk is for people, not food. The world is shrouded by Fog of Discovery: tiles are unknown until observed; resources and chemistry hints appear only after local surveys and experiments. See `docs/plan_early_game_labor.md` for the labor-pool / equipment model that drives the opening. You do not place each worker: you say how much of each source to leave standing and which work matters most, and the band staffs its crews every turn (see "Running Your People" below).
- **What you can see, and who can see you:** a band sees as far as its people can look, and the land shapes it — forest and open water shorten the view, open grassland lengthens it. A large camp is seen from further off than a small party: past about fifty people, every twenty-five more lets it be spotted another tile away, up to four. Only the camp itself shows, not the ground around it, and a ridge still hides it. Big groups get found; a small party in the trees can pass unseen. See `docs/plan_contact_and_logistics.md` §Settled by #533.
- Initial kit: food rations plus a starter **Table of Equipment** for each role (baskets, spears/traps, wayfinding gear, weapons), portable camp gear (tents — the drying rack is learned, from watching meat rot; see The Granary below), and a knowledge kit enabling basic assays (kiln/burn/solvent tests). Equipment is **consumable** and, until crafting comes online, cannot be replaced — a role whose kit runs dry falls back to a weaker bare-hands tier. No permanent buildings exist yet.
- Camps, not cities: you can place a Seasonal Camp (temporary, decays if abandoned) that provides limited storage, healing, and crafting. Camps leave “trail knowledge” that improves movement/attrition when revisiting.
- Seasonal routes: biomes regenerate and herds migrate; a seasonal viability overlay highlights promising circuits that shift with climate and depletion.
- **Follow the migration** (designed — see `docs/plan_roaming_bands.md`): a kill made within reach of your camp (two tiles) is made **in camp** — nothing is hauled and nothing is left on the range, so the whole beast comes into the larder. Beyond that, your hunters haul it home and the sled earns its keep; the herd decides which, because it moves. The great migrating herds — mammoth, reindeer, wild horses, the steppe runners — go further: they spend a season on their grounds and then walk to the next. Hunt one with **Move camp with the herd** ticked and the whole band goes with them. While the herd is on its grounds your band camps in the middle of it and lives like any band — foraging, hunting other game — except that every kill of that herd is a camp kill. When the herd moves on, your band moves with it, so its kills stay camp kills; a band that sets out from far away forages on the road and starts hunting once it catches up. A long migration is a long move like any other: food rides first in the packs, and what they cannot hold stays behind. The band hunts the herd **when it needs meat**, not at a fixed pace: no hunters stand idle on it — when the food runs low, the band sends a crew from its other work for the turns a kill takes, lowest-priority work first, and they go back to it after. The band times its hunts by the meat it has on hand, not by its dried stores, and sends work already holding the hunt's gear first when gear is short. The crew is sized to the meal: just enough hunters to bring down what the band can eat before the meat spoils — at least one animal, never more than the most hands that still help — so a band hunting small game does not kill a herd's worth and watch it rot. At first a mammoth is more than you can eat before it rots — and that rot is how your people learn to **dry** meat. Once they can, a mammoth is many turns of food and a migrating herd can grow a band well past its founding size; when the band outgrows its herd, it **splits** and sends the new band after another. What the roaming life costs is everything that cannot walk: a Field goes wild, a pen empties, the granary and the dead stay behind. What it earns is its own: skills learned on the move — reading where the herd goes next, travois to carry more, drives that take many beasts at once — and a people who have walked far enough to meet everyone. That is **Influence**: it climbs its own ladder of bonuses for a band on the move, and it is what wins the **Cultural** and **Diplomatic** victories (see Victory Conditions).
- Wildlife & Hunting (shipped — see `docs/plan_wildlife_hunting_overlay.md`): wild game is an overlay on the map rather than a tile flag, modeled as short-range **herds** (the same fauna system as migratory herds, just with a smaller roaming range — big game ~2–3 tiles, small game ~1). A tile can therefore offer **both** gathering *and* hunting (a forest has nuts *and* deer). Two source-centric assignments: **Forage** (the tile's gather module) and **Hunt** (a herd), each carrying a **policy**. **Your workers go where the food is** (designed — see `docs/plan_civilization_steps.md`): assigning people to Hunt or Forage is the only command. A hunting party follows its herd on its own, because that is where the meat is; a foraging party stands on its patch, because the patch does not move. Near the band, what they take pools into the band's larder by itself; far away, it has to be **hauled home**, and the hauling wears a trail into the ground that becomes a route. Unassign them and they walk home. One hunt, one forage, and no expedition to outfit — the same people, just somewhere else. For a herd the four harvest policies are **how hard you push it** — each takes more per turn than the last, and the harder you push the faster the herd falls: *Sustain* takes only what the herd renews, so it **holds steady and feeds you forever** (a single herd sustainably feeds only a handful, so a real population draws from many at once); *Surplus* takes **half again as much**, so the herd **slowly declines** — reversible if you ease back to Sustain; *Market* takes **more than double**, at a boosted trade rate, and drives the herd **to extinction**; *Eradicate* wipes it out now. **You kill whole animals**, and the land sets how fast they come: your hunters bank the herd's yield until it's worth a whole beast, so **small fast game comes many-a-turn while a mammoth is a windfall you wait weeks for** — and a harder policy just fills that bank faster. So the choice is honest: a herd that lasts, or more meat now at the cost of the herd. *(See the Intensification Ladder — the land, tamed or wild, sets the renewal rate the policies multiply.)* Plus the Ladder's investment rungs above (*Cultivate*/*Sow*, *Tame*/*Corral*), which pay less now to pay more later. Together with whole-animal harvest and land-driven regrowth, this is the substrate for the long-term overhunting/depletion arc — abundant early, thinning as population pressure and commercial (*Market*) hunting grow, unless domestication takes hold. This supersedes the current single-action Follow Herd below and retires the static `game_trail` food-site.
- Predators & the Danger of the Hunt (designed — see `docs/plan_predators.md`): not every animal is meat you simply take. A predator is an animal like any other — it just **eats other animals** instead of grass, so it goes where the game is, **follows** the herds, competes with you for the very deer you were counting on, and **fades when the game is gone** (no one has to cull the wolves — hunger does; their numbers rise with the herds and crash with them). And the hunt itself can **cost you people**. Every beast carries a **defense** — a deer only runs, but a mammoth gores and an aurochs charges, so the biggest game is a **windfall you can be killed collecting** — and a predator carries **teeth** on top of it: it will raid your unguarded foragers unprovoked. So *which* beast a hunter can take is honest — a lone forager cannot bring down a mammoth any more than a wolf can. You can turn on the predators and **wipe them out** (the *Eradicate* you already know), but that is a fight, and a fight is **a fight like any other in this world** — resolved by who you send and what they carry. The hunt's danger is the **hunters' own** to answer: send them after a mammoth bare-handed and you will bury some of them; put **spears** in their hands and the same hunt comes home whole — the danger falls with the tools you make, not with a guard you send along. Defending the **camp** is a different thing, for the day a predator comes hunting *you* — and there is no standing guard for it: when an attack comes, you see who is coming and choose who defends, in the battle itself, and they go back to their work when it is over (designed — see `docs/plan_battles.md`). *(The wolf that shadows your hunts may, in far time, come to heel and hunt at your side — but that is a later and stranger story.)*
- Loose territory: project soft “roaming rights” via patrols/totems; early conflicts are skirmishes/raids, not sieges. Encounters with other tribes can lead to parley, exchange, intermarriage/adoption, or feud.

### The Intensification Ladder (Wild → Tended → Rooted)
Every food source — plant or animal — climbs the **same ladder**, driven by the same grammar. This is the bridge from "we eat what we find" to "we make our food," and it is where most of your early labor decisions live. See `docs/plan_intensification_ladder.md` for the model.

- **Two paths, one grammar.** *Plants:* a wild forage patch → **Cultivate** it into a **Tended Patch** → **Sow** a **Field** on ground that will already take seed → (later) **work the land** so ground that *won't* take seed finally does. *Animals:* a wild herd → **Tame** it into a **Pastoral** herd → **Corral** it into a **Pen** → extend the fence ring by ring until the pen is big enough to be a **Ranch**. A ranch is not a new building but a pen grown large: each keeper minds half again as many head, and keeping one teaches **Selective breeding**, after which every pen you keep -- ranch or not -- breeds faster. Same shape both sides: a verb you choose deliberately, not a thing that happens to you.
- **You farm where the land is willing, before you make it willing.** You have learned to take seed from a plant and put it somewhere else — but not yet to feed or water the ground, so the ground must do that itself: your first farms go on the **gathering sites** you already work, which are the rich ground. Anywhere else stays shut until you learn to *work* land. You learn it by farming: keeping a farm teaches **Worked Land**, and once you know it a farm no longer has to sit on a gathering site — any *fertile, watered* ground will take seed, which opens a good deal more country beyond the sites. Such country is **rare**, so your first fields are a real choice about *where*, and a people may have to **move** to farm at all. That pull toward the good country is how you stop wandering.
- **Every rung is an investment that dips before it pays.** Choosing the verb *lowers* your yield while you work — you're handling, preparing, fencing, not harvesting. A build meter climbs; **stop and it decays** (a patch goes feral, a half-tamed herd drifts back to wild, an untended pen breaks down). When it completes, the source pays more.
- **Intensifying buys density; tools buy freedom.** A Field is not a gift — it is a job. Climbing the ladder does not mean fewer hands per meal; it means **far more food from one patch of ground**, which is why a band stops walking and settles around it. What actually frees a person from food work is **technology** — a better basket, a granary, a plow — because a worker can only carry so much home, however rich the land. (This is what really happened: early farming was *harder* work per calorie than foraging. It won because it fed far more people from one valley.)
- **Production and collection are two different numbers.** The ground offers X; your workers can carry Y. You take the smaller one, and the rest **rots in the field**. So a rich Field wants more hands than a thin one, and an understaffed harvest visibly wastes what it cannot carry — until better tools raise what each pair of hands can bring home.
- **Climbing raises four things:** how much the **land** yields, how fast the source **regrows**, how much it can **hold**, and — for animals — how **close** it stays. A wild herd roams far and you chase it; a tamed herd drifts along with your band; a penned herd stands at your fence. Far → near → fixed.
- **Knowledge comes from practice, never from a menu.** Working a rung teaches you the next one. Sustainably hunting wild game teaches **Herding**; taming herds teaches **Penning**. Sustainably foraging teaches **Cultivation**; tending patches teaches **Seed Selection**. Nothing is granted at start — you learn a thing by doing the thing below it, so the ladder is paced by your actual play.
- **Knowing a thing is not the same as everyone knowing it.** Once your people know something, you can **teach** it to your children: set a focus across what you know (scribes once you have writing, priests once you have ritual and sacred ground, more later). Taught children grow into skilled workers, and the share of skilled workers is what your society gains from. When they grow old they become **masters**, adding what a lifetime of using the skill taught them, and masters teach the next generation faster; a **school** faster still. Practice is how the early game *learns*; later, research and universities find new things without practice, and schools spread them. (designed — see `docs/plan_education.md`)
- **Not every animal climbs.** Some are hunt-only however long you work them (deer, mammoth — you eat them, you do not herd them). Some you can herd but never fence (the migratory grazers — you follow them, as herders always have). Only some go all the way to a pen (boar, aurochs, goats). Each species declares how far it can go.
- **Rung 2 is the fork that decides whether you settle.** A pastoral herd *travels with you* — nomadism keeps working. A tended patch *is a place* — it roots you. Rung 3 pins **both** sides: a Field and a Pen are things you cannot carry. That is the moment the settlement on-ramps below stop being a prompt and start being a fact.

### What Grows There — Named Plants (Staples, Fodder, Cash)
The land does not offer "food." It offers *hazel and acorn under the canopy*, *reeds and tubers in the delta*, *seed heads on the steppe*. Every place has a **basket** — the particular plants that grow there — and the basket, not a number, is what you learn to read. See `docs/plan_flora_roster.md` for the model.

- **Foraging takes the whole basket; farming takes one thing.** A wild patch feeds you everything on it, and choosing a place is choosing a basket. But when you **Cultivate** or **Sow**, you commit that ground to *one plant* — and the rest of what grew there gives way. That is the real cost of a field, and it is why tending rich mixed country is sometimes worse than leaving it wild.
- **A crop is worth the land, or it is not.** Each plant thrives in particular country and is thin or absent elsewhere. There is no plant that is right everywhere, and on poor ground there is nothing worth the labor at all. What to sow is a question the *place* answers, not your tech.
- **Not every plant climbs.** Some are a wild harvest forever — you gather the oak's mast, you do not sow an oak. Others tend, and only some take seed and become a field. Each plant declares how far it can go, exactly as each animal does.
- **Fodder is how your fields come to feed your herds.** A pen eats the grass inside its own fence, so its size is bound to its pasture. Grow a **feed crop** — hay — and you can *store* it: carry a herd through the lean season, or keep more animals than the fence's grass alone would hold. That is mixed farming, and it is the step that let livestock leave the pasture. It costs you a field to do it; hauling your own bread to the animals remains as poor a bargain as it has always been.
- **Some plants are not food at all.** Tobacco, cotton, sugar, tea: they pay in trade, not calories, and they want the same rare rich, watered ground your grain does. Every acre of it is a plain choice — *eat, or sell*.

### Before the Village — People, Belief, and the Dead
Long before anyone farms, the game asks the question the whole early loop turns on: *why would a people stop walking?* Food is the reason you **can** stay. These are the reasons you **want** to — and the one reason you can't. (designed — see `docs/plan_civilization_steps.md` for the model)

- **A band alone cannot grow.** Every band descends from a handful of **founding lines**, and a people cannot grow past what those lines can sustain. A splinter that walks off and stays away caps low and stays small. What lifts the ceiling is **contact** — meeting other bands, your own far bands or strangers — so keep a split within reach, or on a trade route, and both halves keep growing. And when a band is crowded or cut off, the people who leave it **walk the routes** to a connected band. Nobody vanishes into nowhere; they go where your trails go.
- **The gathering.** When bands meet, the world notices. It is told in The Telling and announced on the turn orb the way a discovery is — there is no command to give, you simply brought your people together. Where bands *keep* meeting, something accrues on that ground.
- **Belief is a place.** A tile gains belief from the dead you bury there, from the gatherings held there, and later from a **monument** raised on it — the first thing you will ever build that feeds no one. It never fades; an abandoned place keeps its dead. Standing near your belief lifts morale; walking away from your ancestors drags it, and the morale breakdown says so in plain words. Belief moves your people toward the Devout and the Traditionalist, and it feeds the tether that draws you to settle. Religion stays a matter of culture, not a separate system.
- **Cohesion.** A band, or a cluster of bands on one site, above roughly a hundred and fifty people starts to **leak**: people drift to another band along the routes, because no one can know everyone anymore. Belief on the ground you stand on raises that ceiling — a sacred place is what lets one place hold more than a band. Writing, much later, lifts it again.
- **The push.** Standing still eats the patch down — the overdraw the source rows already show. So the decision the early game is about is never abstract: the ancestors and the partners say *stay*, the thinning patch says *go*.

### The Granary — Food That Rots, and a Place That Keeps It
The first thing a surplus teaches you is that you cannot keep it. (designed — see `docs/plan_civilization_steps.md` for the model)

- **Food rots.** Every kill and harvest keeps for a while, then spoils — meat and fish in a few turns unless cured; grain, seeds and nuts for a season if they stay dry. Your people eat the food that will spoil soonest first, and whatever is still uneaten when its time runs out is lost. There is no limit on what a band can *hold*; the rot is the limit, so a wandering band keeps what it can eat before its food turns. The Food line shows the rot as its own term, so you always know where the food went.
- **What leaves with people is what they can carry.** Each worker carries a pack (children and elders carry nothing), and food fills it first. A splinter walks off with its share of the larder and, in what room is left, its tools and materials. A short move keeps everything, because the band can ferry its goods across in trips. A long move leaves behind whatever the packs cannot hold, and you see what will be left before you send the band. So a well-stocked camp is a reason to stay, and a long walk means choosing what comes with you.
- **Watching food rot teaches you to keep it.** A band that never has more than it eats never learns storage. A band with a surplus watches some of it spoil, and that is the lesson — storage is learned by practice, like every rung of the ladder. Two first answers: a **drying rack**, which travels with you and dries meat, fish, fruit and greens; and a **pit or granary**, which does not travel, holds far more, and keeps only dry goods. Later methods for fresh food (cool root pits, fermenting, pickling and salting in sealed pottery) build on the rack. Fixed storage then climbs two ways: **food storage** (storage pit → granary → silo) for dry food, and **goods storage** (storehouse → warehouse) for everything else.
- **A granary is a place.** What you put in a pit is on the ground, not on your backs. A band within reach of its store draws on it; walk beyond reach and it is behind you, spoiling slowly, waiting. That is the first stored surplus that is *somewhere* rather than *with someone*, and it pulls at you the way the ancestors do.
- **A fed band accepts direction.** Work that feeds no one — a monument, later a wall — is possible only while the granary can feed the people doing it, and it stops when the granary empties. How long a band will put up with being pointed at such work is a matter of its culture: an egalitarian people mock a would-be chief long before a hierarchical one would. Every such work finished while the people stayed fed makes the next one easier to ask for — the band's leader rules more and consults less, a chief becomes a line of chiefs, and The Telling will say so. Nobody is ever handed a crown. (The chief comes before the granary; see "Leaders" below.)

### Organic Settlement — Sedentarization (When/Why to Found)
- **There is no "found a settlement" action.** A camp/settlement/town/city is the *emergent, derived label* for a cluster of populated tiles — the accumulated result of a population that builds place-bound improvements it must attend. Settling is the point where the cost of leaving (abandoning built improvements + stored surplus) exceeds the benefit of moving. See `docs/plan_settlement_population.md` for the population/labor/improvement model this arc implements; the Sedentarization Score below is the *readout* of that accumulated tether.
- Sedentarization Score (0–100): emergent pressure to root in place. Inputs: local resource density (now including the live herd-density overlay), food stability, storage/spoilage reductions, domestication progress, trade hub potential, travel fatigue, security, **belief on the ground** (the dead, gatherings, a monument) and the **presence of partner bands** within reach.
- Soft prompt at ~40 (“establish seasonal base?”); hard opportunity at ~70 (“invest in storehouses/fields and settle?”). You can ignore prompts and remain nomadic.
- **This score becomes Heritage** (designed — see `docs/plan_heritage_and_influence.md`). A band's settlement stage — Nomadic band, Seasonal camp, Village — is earned by its head count *and* its Heritage, and each stage pays a bonus that only a band that stays can use: a larder that keeps longer, then land worked further out. The roaming counterpart is **Influence**, with its own ladder of bonuses for a band that keeps moving. That ladder has a top of its own: the **Horde**, a roaming people's equal of a city, and above it a roaming nation. Roaming is a way to win, not a phase every people must leave.
- Multiple settlement on-ramps:
  - Farming path: tending patches → seed selection → fields, coupled with storage breakthroughs (sealed pottery/pits).
  - Pastoral path: herd growth + corrals → semi-sedentary calving/winter grounds.
  - Trade hub path: chokepoints/crossroads/portage sites reward permanence for safety and throughput.
  - Cultural/religious path: **sacred ground is a real input, not flavor** — the dead you buried, the gatherings held there and a monument raised on it lift morale for those who stay and drag it for those who leave; population lingers and builders stay.
  - Crisis path: displacement/climate shock incentivizes consolidation and defenses.

### Running Your People — Floors, Priorities, and Idle Hands
Your work must not grow with your people. Thirty people are thirty choices; three thousand cannot be. So you never place a worker by hand: you say what you want, and the band staffs it every turn. (designed — see `docs/plan_labor_at_scale.md`)

- **You set how much to leave standing.** Every source that grows back — a patch, a herd, a stand of wood — takes a **floor**: take everything, take the best, or leave plenty and learn faster. The band sends the crew that holds the source at that floor, and more to draw it down to it when there are hands to spare. A **Max** caps a source when you want fewer hands on it than would help.
- **Priority decides who goes first.** When there are not enough people, the band staffs in order: first every source's holding crew and the keepers its improvements need, then its scouts, then the crews that draw sources down, then bare hands wherever they still help. Gear goes where it does most good: a worker with a basket at a low-priority patch beats a bare-handed one at a high-priority one.
- **A source below its floor is left to regrow** — but its keepers still go, because an improvement nobody keeps rots back down the ladder.
- **Building happens at the site.** Start the next rung from the row or the tile's own card and its builders join that site's crew; several builds run at once, each as fast as the hands it can use at once. The bench runs several orders at once too, each with as many crafters as one item can take, and it sets each item's materials aside when work on it starts, so two orders never stall each other.
- **What runs out takes a stock, not a crew.** Stone (and later ore) is kept on hand: you say how much to keep, and diggers go out only when the pile falls below it.
- **Scouts keep watch to a range.** You say how far past your band's own ground to see, and the band sends the scouts that reach it.
- **Idle people are spare capacity, not waste.** When nobody has a job where their hands help, the band says so plainly — and later those people become traders, diplomats and more.

### Leaders — Chief, Tribe, City, Nation
As your people grow, each level of their organisation gets a leader who takes your goals and runs the level below, so you manage a people, not a crowd. Every people reaches every level; whether it leans Hierarchical or Egalitarian decides what kind of leader it gets, not whether it gets one. A leader is a named person The Telling remembers. (designed — see `docs/plan_labor_at_scale.md` → "Leaders")

- **The chief.** A band comes to accept a chief by watching directed work succeed — a field finished, a herd tamed, a mammoth brought down, a battle won. Then you give the band goals instead of settings — keep this many turns of food, keep this much stone, improve the land — and the chief sets each source to match. Anything you set by hand stays as you set it.
- **The tribe.** Bands that stay **in touch** with each other and share a **gathering place** become a tribe — near or far: a band that splits off to better land stays part of it while its people still see or hear from one another, and the walk out wears a trail back to its kin. Keeping far kin in touch teaches **Messengers**, which lets bands share food a little farther apart and stay in touch longer (see `docs/plan_far_kin.md`). Its people are one pool: the paramount chief sends them wherever the work is, home first, so a neighbour's harvest never goes short while your people stand idle. The tribe stands in for its bands on your panels, each band a click away; it shares works no single band would build — a store that serves them all, a road between them — and one watch around its whole border.
- **The city.** When a tribe's bands settle together into a city — linked to it by trail or road — the city becomes one place and its bands become **wards**, each led by an **Alderman**, under the city's **Mayor** (the tribe's paramount chief, promoted). Wards stay put, share the city's granary and stores, and each turns its spare hands to a focus: food, crafts, learning or belief. A city that cannot hold its granary, food, people and belief falls back to its tribe. The Mayor adds what only a city can afford: **trades** — crafters, builders and traders working full time, better at their work than whoever is spare — **great works** like walls and monuments, whose builders the granary feeds and which stop when it is empty, and **rations**, stretching the granary in a hard season at a cost in morale.
- **The nation.** Your people become a nation by confederation: once a city and at least one other of your cities, tribes or bands share writing, they unite under a faction leader. Each keeps its own people, and the nation moves goods between them: it **taxes in kind** — only what its aid and its works need, from what each member has to spare — sends **aid** to members that are short, and hands **national works**, like the roads between cities, to the member nearest them.
- **A leader can only run so much well.** Past their reach, orders are carried out worse — tax gathers less, aid loses some on the way — never refused. Writing raises the reach.

### Borders — a Claim Is a Promise to Act
Early on there are no borders. A city or nation sets **boundary stones** on land it holds, and the claim says one thing: *I will defend this.* It never stops anyone walking in. Inside your heartland a foreign army must ask permission; on held land you can tell a trespasser to get out; on the frontier you can only ask. Another people may leave, **pay to stay**, or choose "or else" — and then it is up to you to act. A claim means something only to the peoples who recognise it, a recognised claim makes defending it legitimate in their eyes, and a claim you fail to back fades until someone else can take the land. Each people keeps a record of every other's **word** — promises kept and broken — apart from goodwill. (designed — see `docs/plan_borders.md`, #1056, #844)

### Optional Scenario — Settler Start (Founders)
- Some scenarios (e.g., Early Agrarian bias or Frontier Colony) begin with a single expedition unit, the Founders, and a `Found Settlement` action. This mirrors classic 4X starts. See Alternative Start Profiles (§3a).
- Implementation: the prototype now exposes `found_settlement` as a command that requires an on-map `Founders` band, consumes provisions, converts the band into a `Settlement` with a Town Center radius, and recenters the fog/survey reveal.
- Capability flags: Great Discoveries now flip simulation capability bits (power, espionage tier 2, megaprojects) to unlock the corresponding schedules; these bits stream in snapshots so clients can gate UI/actions.

### Early Loop (Turn 5 → 30)
- Nomadic stabilization: place/relocate Seasonal Camps; craft storage (drying/smoking, early pottery); build rafts/small boats; map seasonal circuits.
- Herd-density telemetry: the Fauna tab now emits a density overlay derived from live herd biomass. Designers (and future AI scripts) can read this to time sedentarization prompts, boost trade routes through wildlife-rich corridors, or increase crisis pressure when overgrazing pushes herds through infected ground. See `docs/architecture.md#fauna-effects` for the systems contract.
- Discovery: run guided experiments (kiln/smelt/solvent tests) to label unknowns; establish a soft metal path if viable; identify at least one fuel.
- Diplomacy & skirmish: parley/route-rights treaties, intermarriage/adoption, or raids/feuds; no sieges before settlements exist.
- Objective: reach a self-sustaining surplus, resolve 1–2 early Great Discoveries, and approach a sedentarization decision organically (or lean into Nomadic ascendancy).

### Milestones & Emergent “Eras”
Shadow-Scale avoids fixed historical era names. Instead, your civilization crosses capability milestones via Great Discoveries that unlock systems. Typical sequence (names are illustrative; the exact path is unique per world):
- Forager → Pastoralist or Tended Patches (semi‑sedentary) → Agrarian Towns → Mechanization → Electricity → Flight/Information → Advanced Power.
- Hearthcraft: reliable heat-processing; enables bricks, advanced pottery, early metallurgy trials. Systems fully active: Materials, Logistics, Population, Storage, Militia.
- Metallurgy Breakthrough: stable soft/hard metal process; enables improved tools, weapons, and infrastructure. Systems expanded: Industry tier 1, Fortifications, Trade routes.
- Mechanization: repeatable rotary/linear work (water/animal/pressure); unlocks workshops and throughput scaling. Systems expanded: Industry tier 2, Maintenance.
- Electricity: conductor path + generator/rectifier discovery; unlocks the Power system and grids. Systems expanded: Power stage, Sensors, Communications.
- Flight/Information: sustained lift or long-range signaling; unlocks air/naval operational layers and fast diplomacy/logistics. Systems expanded: Air/Naval ops, Espionage tier 2, Knowledge diffusion accelerants.
- Advanced Power: exotic energy harnessing; unlocks megaprojects and crises. Systems expanded: Megastructures, Crisis interactions.

These milestones are resolved by the Great Discovery System (GDS). When their effect flags flip, downstream systems unhide or change behavior (cross-link: docs/architecture.md §Campaign Loop & System Activation).

### System Activation Matrix (When systems come online)
- Always on: Materials, Logistics (basic), Population dynamics, Storage, Terrain/Climate, Discovery UI.
- While Nomadic: Camps (portable buildings), limited queue, light storage, temporary influence, pack/raft logistics.
- After Found Settlement: full Construction queue, local governance, basic trade, militia.
- After Metallurgy: Industry (tier 1), fortifications, improved logistics (carts, boats), siege.
- After Mechanization: Industry (tier 2) throughput, maintenance decay, proto-automation, bridges/roads upgrades.
- After Electricity: Power simulation (generation, grid, instability), sensors/communications, electrified transport and industry variants.
- After Flight/Information: Air/naval ops, extended trade lanes, strategic intel, higher-tier espionage.
- After Advanced Power: Megaprojects, endgame crisis interactions, ascension projects.

### Victory Conditions (Multiple Paths)
Shadow-Scale supports several victory archetypes; scenarios can enable/disable sets. Because worlds differ, thresholds scale to world size and discovery density.
Two scores run under several of them: **Heritage**, how deeply a people holds the land it stands on, and **Influence**, how far its world reaches beyond it (see `docs/plan_heritage_and_influence.md`). Each band climbs a ladder on each score, and every rung pays a bonus that is worth something only while the band keeps playing that way.

One victory is **balanced** and one is **shared**; the rest reward a specialist.
- Legacy (balanced): be the most well-rounded people — good at everything, not necessarily best at anything. Each of five areas is one plain number: culture (Heritage and Influence together), diplomacy (how much other peoples trust your word), military (the strength of your army), economy (GDP) and knowledge (how much your people know). Your weakest area is your score, and you win by holding every area above a set share of the world for N turns. It opens when money does, since GDP needs it.
- Cultural (specialist): most of the world lives your way. Influence carried over your ties to a people pushes against that people's own Heritage, and wins them over when it outweighs it; a deeply rooted people is hard to win over. A people won over takes up your stories, crafts and holy days but keeps its own leaders. Win when the peoples you have won over hold two-thirds of the world's people who are not yours, for N turns.
- Diplomatic (shared): a league of peoples, joined by choice. Members trade freely, never fight each other and come to each other's defence; the member the others trust most leads. A league of at least three wins when, leaving out its biggest member, it holds two-thirds of everyone else in the world, at peace within itself, for N turns. Every member wins, ranked by what it did for the league. Outsiders can join, break it up, or form a rival league. The leader can only invite peoples its Influence reaches. When a member starts a war with another league, the others stand by it or disown it. See `docs/plan_leagues.md`.
- Dominion (specialist): power over other peoples, beaten or giving in because they know they would lose. Two-thirds of the world's people who did not start as yours answer to you, as conquered bands or as subject peoples (a people that answers to another and still runs itself), and half of the world's claimed land is yours or your subjects', for N turns.
- Economic (specialist): the biggest economy and the richest people, measured by GDP, the value of everything a people makes in a turn. Win by holding a GDP larger than the next two peoples' combined, and a GDP per person at least twice the average for the rest of the world, for N turns. GDP needs prices, so it appears, and this victory opens, when money does.
- Ascension (specialist): leave the cradle, and start over. Late Great Discoveries open a ship too big for any one people, so several build it together, even enemies. Each partner then lands a small band on a new planet, with the people, tools, seeds and animals its share of the work earned, where the plants, animals and dangers are new. The partnership ends at the landing, and from there it is a race: the first partner whose band feeds itself and grows to a set size wins. Earth keeps going, so a people left behind can still win there first. (Enabled late.)
- Peopling the world (specialist): master the harshest land in the world (glacier, tundra, high mountains, desert). Hold a set share of all the world's harsh land as heartland or held land, with a city or a Horde behind it, and more than any other people, for N turns; some of it must be harsh land other than the map's most common kind. The city may live on food carried in; keeping that supply open is the challenge.
- Stewardship: meet ecological recovery targets across biomes (pollution drawdown, biodiversity/chemistry harmony) while achieving minimum development thresholds.
- Survival/Crises: neutralize or co-govern the endgame crisis vector (eradicate, contain, or integrate) depending on its nature (see §8 Crises).

A victory measures a people against the others — a share of the world, or one people against another — never a capped score, which every people could fill.

Which victories a default scenario enables is open. Economic unlocks with money, and Ascension when mid/late capability milestones are reached, or if the chosen scenario pre-enables them.

Loss states include extinction, collapse below recoverable thresholds (population, food/energy), or federations failing critical cohesion votes during crises.

Victory detection and UI are scenario-configurable. See `.claude/rules/core_sim/campaign.md` §Victory Engine for implementation details.

### Pacing Example (First 50 Turns)
- 0–10: Scout rivers/coasts, establish moving camp, complete Firecraft; learn seasonal fish/mast patterns.
- 11–20: Storage Revolution; first trade contact; soft territory via patrols; identify herd routes or fertile basins.
- 21–30: Branch choice emerges—Pastoralist momentum via captured herd and corrals, or Tended Patches via seed selection; sedentarization hits 40 → seasonal‑base prompt.
- 31–40: Semi‑sedentary; offshoot camp forms; social innovations stabilize growth; occasional skirmishes and intermarriage events.
- 41–50: Hard settle opportunity at 70+ if conditions align; or double‑down on Nomadic ascendancy (alliances + route control).

Scenarios can start later (e.g., Frontier Colony) but still use the same milestone gates and victory sets.

## 3. Dynamic Atomic & Material System
Each world begins with a **procedurally generated atomic chart**, redefining its chemistry and physics.

### Key Concepts:
- Elements have procedural traits: density, conductivity, magnetism, reactivity, isotopic stability.
- Unknown elements are discovered through experimentation and analysis.
- Materials and alloys emerge from combinations of elements—creating compounds with unique properties.
- Environmental context shapes the periodic table (planet pressure, temperature, radiation, gravity).

### Gameplay:
1. Mine unknown minerals → analyze via spectroscopy.
2. Classify discovered elements → expand the periodic chart.
3. Combine materials experimentally → generate alloys and energy sources.
4. Build technology chains using discovered compounds.

### Example:
| Element | Property | Usage |
|----------|-----------|--------|
| Qr | High magnetic field density | Used in rail, armor, power grids |
| Ze | Reactive noble gas | Enables superconductive fuel cells |
| Xy | Corrosive but conductive metal | Short-term power conduits |

---

## 3a. Starting Conditions & World Bootstrapping

Shadow-Scale references “atoms to civilization,” but the default game should not begin at atomic assembly. Instead, worlds start with a liveable ecology and ambient chemistry already realized by worldgen. The periodic chart is still unique each run, yet basic phenomena (fire/oxidation or viable alternatives, water/solvent cycles, breathable atmosphere analogs) are present and consistent with that chart.

### Design Decisions
- Start above raw-chemistry: players begin with functioning biomes, weather, and a stable atmosphere/solvent cycle derived from the generated periodic chart.
- Known Commons: each start grants cultural knowledge of a small, environment-derived subset of materials and practices (e.g., fire management, rope/fiber making, pottery, stone and wood tools, simple metallurgy if plausible).
- Knowledge Fog: the periodic chart renders fully but only a minority of elements/compounds are identified; others are hinted via folk names and observed behaviors.
- Early energy is guaranteed: if oxygen-combustion is not viable, worldgen guarantees an alternative early exothermic pathway (e.g., catalytic ‘cold flame’, halogen oxidizers, exothermic hydration) with analogous gameplay affordances.

### Default Start Profile: Late Forager Tribe (Nomadic)
Mobile-tribe start emphasizing exploration, seasonal routes, and organic settlement.
- Bands: begin with 2–3 mobile bands (Scout, Hunter, Crafter/Guardian). Split/merge is allowed.
- Camps: can found Seasonal Camps (temporary, portable buildings, decay on abandonment) for light storage/healing/crafting; camps leave trail knowledge.
- Economy: foraging, hunting/fishing, barter; early storage via drying/smoking, then sealed pottery; herd capture/domestication or tended patches can emerge.
- Diplomacy: encounters with other tribes enable parley/exchange/intermarriage/feud; soft territory via patrols/totems (“roaming rights”).
- Energy: hearths/campfires; no engines; kilns once discovered.
- Goal: grow knowledge, stabilize surplus, and let sedentarization emerge from conditions (or pursue a viable nomadic ascendancy).

Implementation note: the prototype now reads this data from `core_sim/src/data/start_profiles.json`. The JSON entry for `late_forager_tribe` describes `starting_units`, `starting_knowledge_tags`, `inventory`, and `victory_modes_enabled` (how a rival plays is a per-seat matter and lives in `sim_ai/data/ai_profiles.json`); the loader surfaces those values through `SimulationConfig.start_profile_overrides` so worldgen and scripted tutorials can branch on the scenario without touching code. Designers can clone/edit the JSON file to spin new profiles while keeping the user-facing copy aligned with this section.

### Alternative Start Profiles (Scenario-Selectable)
- Early Agrarian City-States: stronger metallurgy baseline; denser settlement; accelerated logistics and conflict.
- Survival Age (Early Forager): minimal agriculture; emphasis on discovery of fire/analogs and first kilns; faster early pacing and guided experiments.
- Frontier Colony (High Knowledge, Low Infrastructure): crash-landed group with retained theory but no industry; rapid mid-tech ramp constrained by materials.
- Post-Collapse Remnant: scattered tech ruins, partial artifacts; reverse-engineering drives early Great Discoveries.
- Custom Builder: player mixes atmosphere/chemistry presets with starting knowledge breadth.

### Baseline Chemistry Guarantees (World Viability Contract)
Worldgen enforces at least one option for each early-necessity category, consistent with the periodic chart:
- Oxidizer or equivalent energy pathway (supports heat/processing).
- Structural material (stone/ceramic/biopolymer analog) with workable strengths.
- Ductile material path (soft metal/biopolymer composite) for simple tools.
- Conductor path (graphitic, metallic, ionic) to enable later electricity.
- Binder/fiber path for ropes/textiles; sealants/adhesives for storage.
- Nutritional macromolecule analogs for agriculture and population stability.

### Periodic Chart Visibility & Early Discovery Loop
- UI shows the full chart layout but only reveals identity/traits for Known Commons and what the culture has observed.
- Folk taxonomy: unknowns appear with local names and trait clues (e.g., “bitter-blue ore,” “slick glass-stone”).
- Guided Experiments: early kilns, smelting trials, and solvent tests label entries over time; mislabeling and superstition can occur until verified.

### Early Production Ladder (Minimal Recipes Exist Day 1)
Gather → Process → Build → Power → Store → Move → Defend
- Kiln → pottery, bricks; Smelter (if viable) → soft metals; Woodworks/Stoneworks → tools and structures.
- Storage and roads unblock logistics; small watercraft unlock trade.
- Defense emerges from militia/levies using common materials; doctrine evolves with discoveries.

### Worldgen Coupling
- Start profile influences biome/ore surfacing to prevent dead starts (e.g., clay near water; fluxes within travel range; at least one workable fuel).
- Climate bands, hydrology, and atmospheric composition align with chemistry and the chosen early energy pathway.
- Map presets: scenario-selectable map presets (e.g., Earthlike) define macro shape and target proportions of tag categories (Water, Fertile, Wetland, Hazardous, etc.). Presets can also nominate a short list of `locked_terrain_tags`; the solver focuses on keeping those families within tolerance (great for promising farmland or wetlands) while letting everything else drift naturally. The builder still nudges marginal tiles with adjacency rules, but only applies adjustments to locked tags so we avoid a tug-of-war across every category. Presets can pin their own world seed; use `seed_policy = preset_fixed` with a `map_seed` to lock in a signature arrangement. The `Polar Microplate Contrast` preset does this and leans on a higher microplate density/uplift pair so the caps pop with alternating ridges and flats.
  - `terrain_classifier.polar_latitude_cutoff` sets where the climate band flips from temperate to polar. Lowering it brings tundra tags closer to the equator; raising it reserves polar tags for the extreme caps. This feeds the same threshold used by `bias_terrain_for_preset` and the climate solver, so the preset’s value keeps biome swaps and player-facing climate bands in sync. See `docs/architecture.md` §“Terrain Classifier Knobs” for implementation notes.

### Coherent Coasts & Inland Waters (Player-Facing Summary)
- Coasts feel geologic: every landmass has a shallow continental shelf ringing its shores, then a steeper slope, then deep ocean. You’ll see fisheries and easy early trade hugging the shelf tiles.
- Two island families exist:
  - Continental fragments: small splinters near continents, with a normal shelf ring. Great stepping stones for coastal routes.
  - Oceanic islands: far out on abyssal plains, with a narrow fringing shelf. Rare, strategic harbors and waypoints.
- Inland seas and large lakes form inside continents with lacustrine margins (never mislabeled as continental shelf). If an inland sea is close enough to the ocean, a narrow strait will open and merge it—no awkward “lake next to ocean with a river between.”
- Elevation reads intuitively: land > shelf (shallow) > slope (steeper) > abyss (deep). A few broad mid‑ocean plateaus may appear in some presets.
- Coastal lowlands feel walkable: the generator now feathers shoreline tiles into nearby plains instead of hard cliff walls, so deltas, estuaries, and early settlements have believable breathing room.
- Biomes blend logically across latitude + rain shadows + moisture. Expect savanna or semi‑arid scrub between rainforest and hot desert rather than hard seams.
- Presets advertise how many continents to expect and how much land they occupy; macro landmask growth now honors those numbers, so “90% land” really means a world-dominating supercontinent unless you dial the knob back.
- Moisture modeling now flows from coast to interior with wind-aware rain shadows: coastal tiles get bonus rainfall that decays inland, latitude bands set prevailing winds with jitter, windward slopes gain extra lift, and leeward corridors dry out over several tiles. A range's shadow begins at its **crest**, so the windward flank and the summit stay wet and the dry corridor only starts on the descent. Scenario presets expose these knobs (`prevailing_wind_flip_chance`, `windward_moisture_bonus`, `rain_shadow_strength`, `rain_shadow_decay`) so designers can push for monsoon tropics or stark rain shadows; see the engineering notes in `docs/architecture.md`.
- Tectonics sits between the landmask and biome passes: each continent gets a drift vector, collision belts grow fold ranges, interior faults spawn blocky chains, rare volcanic arcs punctuate coasts, and high plateaus/domes seed unique uplifts before we restamp elevation. Those structural tiles now force the right mountain biomes (Alpine ridges, canyon badlands, volcanic slopes, high plateaus) before climate noise paints anything else.
- Polar landmasses now brim with contrast: whenever a continent reaches the high-latitude collar, the generator breaks those tiles into micro-plates whose density and strength come from `mountains.polar_microplate_density`, `mountains.polar_latitude_fraction`, and the uplift/relief scales in presets. Expect alternating polar ridges and low-relief corridors instead of uniform caps, with tectonic logs (`mapgen.tectonics.polar_microplates`) flagging what the worldbuilder just stamped.

### 3b. Foundational Terrain Palette
Raw terrain defines movement, habitability, and discovery potential before factions reshape the landscape. Each tile/hex samples one of these base classes; improvements, infrastructure, and disasters layer on afterwards. (Implementation hooks: see `docs/architecture.md` “Terrain Type Taxonomy”.)

**Palette Swatches (Design Reference → Client)**
- Colours listed below use RGB hex codes that the Godot thin client now consumes. If hues shift for readability, update this table first, then mirror changes in `docs/architecture.md`.

| ID | Terrain Class | Hex |
|----|---------------|-----|
| 00 | Deep Ocean | `#0B1E3D` |
| 01 | Continental Shelf | `#14405E` |
| 02 | Lake | `#1C5872` |
| 03 | Coral/Reef Shelf Analogues | `#157A73` |
| 04 | Hydrothermal Vent Fields | `#2F7F89` |
| 05 | Tidal Flats | `#B8B08A` |
| 06 | River Deltas/Estuaries | `#9BC37B` |
| 07 | Mangrove/Brackish Swamps | `#4F7C38` |
| 08 | Freshwater Marsh/Bog | `#5C8C63` |
| 09 | Floodplains | `#88B65A` |
| 10 | Alluvial Plains | `#C9B078` |
| 11 | Prairie/Grassland Steppe | `#D3A54D` |
| 12 | Mixed Woodland | `#5B7F43` |
| 13 | Boreal Taiga | `#3B4F31` |
| 14 | Peatland/Heath | `#64556A` |
| 15 | Hot Desert Erg | `#E7C36A` |
| 16 | Rocky Reg Desert | `#8A5F3C` |
| 17 | Semi-Arid Scrub/Steppe | `#A48755` |
| 18 | Salt Flats/Sabkha | `#E0DCD2` |
| 19 | Oasis Basins | `#3AA2A2` |
| 20 | Tundra | `#A6C7CF` |
| 21 | Periglacial Steppe | `#7FB7A1` |
| 22 | Glacier/Ice Sheet | `#D1E4EC` |
| 23 | Seasonal Snowfields | `#C0CAD6` |
| 24 | Rolling Hills | `#6F9B4B` |
| 25 | High Plateau/Mesa | `#967E5C` |
| 26 | Alpine Mountains | `#7A7F88` |
| 27 | Karst Highlands | `#4A6A55` |
| 28 | Canyon/Badlands | `#B66544` |
| 29 | Active Volcano Slopes | `#8C342D` |
| 30 | Basaltic Lava Fields | `#40333D` |
| 31 | Ash Plains/Pumice Barrens | `#7A6E68` |
| 32 | Fumarole/Geothermal Basins | `#4C8991` |
| 33 | Impact Crater Fields | `#5B4639` |
| 34 | Karst Cavern Entrances | `#2E4F5C` |
| 35 | Sinkholes/Collapse Zones | `#4F4B33` |
| 36 | Subterranean Aquifer Ceilings | `#2F8FB2` |

#### Elevation Presentation (2D-only)
- **3D relief was permanently removed.** An experimental shallow-3D relief view (heightfield mesh, orbit camera, water plane) was prototyped but proved a persistent source of instability, so it was dropped for good. The client renders the world as a **flat 2D hex board** and there is no plan to reintroduce a 3D view.
- Elevation still matters to play — the underlying `ElevationField` drives hydrology, sea level, mapgen, and fog-of-war visibility — but it is surfaced to players as data, not as rendered terrain relief.
- Elevation is presented in 2D as the **Elevation Heatmap** overlay (a colour ramp over the hex board, `0` = coast → `1` = peaks), alongside the other overlay channels. Biome palette IDs and terrain textures continue to render on the flat board.
- See `docs/architecture.md` → "Removed: 3D Relief Rendering" for the engineering record of what was deleted and what was kept.

- **Open Water & Shelf Biomes**
  - **Deep Ocean**: abyssal plains/trenches with crushing pressure; logistics limited to specialized hulls and submersibles; harbors exotic vents/resources.
  - **Continental Shelf**: shallow seas supporting fisheries and easy coastal trade; foundations for ports, tidal energy, and early submersible exploration.
  - **Lake**: landlocked **freshwater** bodies — water with no connection to the sea, which the catchment drains *through* on its way downhill (any body that does reach the ocean is shelf, not lake). Fresh, so you can drink it, fish it, and farm the ground beside it; moderates climate, and anchors ferry trade, evaporation risks, and water diplomacy.
  - **Coral/Reef Shelf Analogues**: biologically dense shallows; hazardous navigation but rich in biomaterials and filtration chemistry.
  - **Hydrothermal Vent Fields**: deepwater geothermal plumes; gateways to chemosynthetic ecosystems, rare isotopes, and thermal energy capture.

- **Coastal & Wetland Zones**
  - **Tidal Flats**: periodically exposed silt; supports salterns, aquaculture, and risky infrastructure with storm-surge exposure.
  - **River Deltas/Estuaries**: nutrient-loaded fans with shifting channels; high agricultural output but flood management challenges.
  - **Mangrove/Brackish Swamps**: tangled biofilters; boost biomass harvesting, resist erosion, complicate mechanized movement.
  - **Freshwater Marsh/Bog**: peat-rich wetlands; store carbon, hide pathogens, and demand raised infrastructure.
  - **Floodplains**: seasonally inundated silts; premier farmland when managed, catastrophic when neglected.

- **Temperate & Fertile Lowlands**
  - **Alluvial Plains**: deep soils with minimal relief; prime expansion terrain with low movement penalties.
  - **Prairie/Grassland Steppe**: open, wind-swept ranges; favor pastoralism, mechanized warfare, and large-scale energy arrays.
  - **Mixed Woodland**: temperate broadleaf/conifer blends; balanced biomass output and concealment.
  - **Boreal Taiga**: conifer-dominated belts with acidic soil; timber-rich yet infrastructure-hungry due to freeze-thaw cycles.
  - **Peatland/Heath**: nutrient-poor moorlands; carbon sinks, fire-prone, low agricultural yield without remediation.

- **Arid & Semi-Arid Regions**
  - **Hot Desert Erg**: dune seas shaped by wind; scarce water, high solar potential, shifting navigation hazards.
  - **Rocky Reg Desert**: exposed bedrock/gravel; easier traversal than ergs, rich in mineral outcrops.
  - **Semi-Arid Scrub/Steppe**: thorn scrub and hardy grasses; supports nomadic logistics and concentrated aquifer tapping.
  - **Salt Flats/Sabkha**: evaporite pans with extreme reflectivity; hamper movement but enable chemical harvesting.
  - **Oasis Basins**: localized springs within arid belts; life-support nodes with intense competition and carrying capacity limits.

- **Cold & Polar Biomes**
  - **Tundra**: permafrost with seasonal thaw; fragile surface, shallow rooting, susceptible to climate-driven collapse.
  - **Periglacial Steppe**: cold grasslands tied to glacial melt; supports migratory megafauna and opportunistic agriculture.
  - **Glacier/Ice Sheet**: thick ice masses; near-impenetrable without specialized tech, store paleoclimate archives.
  - **Seasonal Snowfields**: recurrent accumulations impacting visibility, solar collection, and attrition.

- **Highlands & Mountain Systems**
  - **Rolling Hills**: moderate relief; accelerate wind energy, complicate mechanized logistics, conceal subterranean deposits.
  - **High Plateau/Mesa**: elevated flatlands; thin atmosphere variants alter aerostat performance and energy capture.
  - **Alpine Mountains**: rugged peaks with altitude stress, avalanches, and rare earth seams.
  - **Karst Highlands**: limestone/dolomite riddled with sinkholes and caverns; underground aquifers and instability hazards.
  - **Canyon/Badlands**: eroded escarpments exposing geologic strata; natural fortifications with limited arable land.
  - **Systems Note**: Structural highlands now propagate through the simulation pipeline—windward tiles pick up extra rainfall, leeward corridors dry out, and the climate/tag budget passes honor locked Highland quotas. Designers can rely on those tags when pitching scenarios (see `docs/architecture.md` “Highland Propagation” for the engineering hooks).

- **Volcanic & Geothermal Terrains**
  - **Active Volcano Slopes**: lava channels and ash; catastrophic risk balanced by geothermal energy and mineral vents.
  - **Basaltic Lava Fields**: cooling flows creating porous stone; difficult traversal, high nickel/rare metal presence.
  - **Ash Plains/Pumice Barrens**: nutrient-sterile surfaces that can transition to fertile soils post-remediation.
  - **Fumarole/Geothermal Basins**: surface steam vents; constant energy tap with corrosive atmospheric effects.
  - **Impact Crater Fields**: melt glass and breccia-rich bowls from past strikes; expose deep crust materials and latent anomaly sites.

- **Subsurface & Transitional Features**
  - **Karst Cavern Entrances**: gateways to extensive underground volumes; host hidden biospheres and tactical underways.
  - **Sinkholes/Collapse Zones**: unstable ground from voided substrate; hazard for heavy infrastructure, opportunity for excavations.
  - **Subterranean Aquifer Ceilings**: porous caprock above flowing water; potential for tapping artesian pressure or inducing surface collapse.

Players read terrain primarily through logistics, viability, and anomaly cues: each class modulates movement cost, detection, resource yield, disaster likelihood, and the discovery tables pulled during exploration. Later systems (infrastructure, climate drift, terraforming) pivot these baselines rather than replacing them wholesale.

Designers and clients can now tap a dedicated terrain overlay channel in snapshots; the inspector surfaces a biome/tag ledger while the Godot thin client renders the same palette, keeping visual validation tight as we iterate on colours and iconography. A companion terrain-tag overlay blends hex colours by active environmental tags (Water, Hazardous, Coastal, Fertile, Polar, Highland, and niche flags like Volcanic or Hydrothermal), so the same ledger percentages now translate into an at-a-glance spatial read. The legend mirrors coverage, and combinations tint proportionally, letting balancing passes confirm that tag locks and generation quotas manifest on the world map. (Engineering notes in `docs/architecture.md` §“Inspector Tooling”.)

### Pacing & Onboarding
- Short, optional “First Fires” (or analog) tutorial chain introduces experiment UI, safety, and labeling.
- Soft caps: without labs/instruments, precision knowledge is limited; folk-tech scales breadth, not depth.
- Great Discovery eligibility is delayed until a minimum base of verified observations exists.

### Integrations
- Logistics: pack animals/carts/boats, primitive roads; throughput constrained by weather and terrain.
- Military (9a): levy/militia manpower from population; low training costs; morale tied to food/security.
- GDS: early synergies revolve around ceramics, metallurgy, solvents; later unlocks cascade into energy and infrastructure.

## 4. Energy & Power Systems
Energy emerges through experimentation, not predefined stages. Civilizations progress through discoveries that reframe their physical understanding of power.

### Energy Discovery Logic
- Energy is derived from **chemical, magnetic, gravitational, nuclear, or exotic** phenomena.
- Each energy form has benefits and drawbacks tied to material science and social structure.

### Examples:
- **Combustive Energy**: Simple, dirty, widely accessible.
- **Resonant Energy**: Harnessed via vibration of magnetic alloys.
- **Fusion Energy**: Requires isotopic refinement and containment mastery.
- **Quantum Lattice Energy**: Emergent property of high-order material interactions.

### Failures & Consequences:
- Energy instability → disasters, pollution, radiation.
- Resource depletion → societal collapse.
- Discovery of near-limitless energy → overpopulation and climate degradation.

### Power Simulation Pillars
- **Generation Lanes**: Civilizations experiment their way into combustive, resonant, fusion, or exotic reactors; each lane sets efficiency, fuel sourcing, and waste signatures that can be upgraded through Great Discoveries. (See `docs/architecture.md` §Power Systems Plan for the engineering scaffolding.)
- **Transmission & Storage**: Distributed grids blend point-to-point lines, induction relays, and storage stacks (chemical, thermal, or lattice) that determine how much surplus can be buffered between turns.
- **Demand Domains**: Logistics hubs, industry, population centers, and military formations each advertise required wattage; shortages cascade into attrition, production slowdowns, and morale shocks depending on the domain starved of power.

### Operational Loop
1. Experimentation unlocks or refines generation lanes and storage media.
2. Players assign facilities to fuels/materials discovered in §3, balancing throughput with risk and upkeep.
3. The grid resolves transmission losses, storage bleed, and demand fulfillment at turn resolution; surpluses raise stability, deficits drain buffers or trigger brownouts.
4. Telemetry (grid stress, surplus margin, instability score) surfaces through the inspector to spotlight weak links and targets for investment.

### Instability & Safety Dynamics
- **Stability Bands**: Each grid tracks a normalized stability score derived from load ratio, maintenance investment, and reactor health; dropping below thresholds introduces escalating disaster checks (leaks, meltdowns, cascading outages).
- **Incident Pathways**: High-risk reactors spawn localized crises that infect logistics (fuel reroutes), materials (contamination), and population systems (evacuation, health impact).
- **Mitigation**: Players can allocate redundancy, harden transmission corridors, or spin up contingency microgrids; successful safeguards amortize Knowledge Debt incurred by secretive projects.
- **Disclosure Pressure**: Deploying advanced power tech in the open accelerates Knowledge Diffusion (§5a), forcing a tradeoff between safety and secrecy.

---

## 5. Great Discovery System (GDS)
### Concept
Civilizations don’t evolve in eras—they leap. The **Great Discovery System** models emergent innovation that arises from interacting discoveries.

### Mechanism
- Each discovery updates global *Knowledge Fields* (physics, chemistry, biology, data, communication).
- When multiple related insights converge, a *Great Discovery Event* occurs.
- These events cause technological leaps, societal shifts, and geopolitical imbalance.

### Examples:
- **Atomic Resonance** → enables isotope refinement → leads to **Fusion Power**.
- **Neural Pattern Analysis** + **Quantum Storage** → **Synthetic Sentience**.
- **Subterranean Pressure Mapping** → **Antigravitic Flow Systems**.

### First-Wave Constellations
- **Fusion Power (D101)** — Physics field breakthrough seeded from Atomic Resonance Stabilizers, Containment Lattice Fabrics, and Tritium Harvest Networks. Requires roughly 6–8 verified reactor observations (sampled per campaign) and then imposes a 7–9 turn cooldown while breeder networks spin up. Unlocks grid-scale fusion plants and fresh diplomatic leverage for exclusive fuel treaties. (Technical ingestion: `docs/architecture.md` §Great Discovery Catalog).
- **Synthetic Sentience (D102)** — Data field leap combining Neural Pattern Analysis, Quantum Storage Matrices, and Synthetic Ethics Frameworks. Observation gate 5, cooldown 9 turns, freshness window 6 turns; remains covert until publicly deployed. Grants autonomous industry optimizers, strains alliance trust, and seeds the AI Sovereign crisis trigger.
- **Antigravitic Flow Systems (D103)** — Exotic mobility derived from Subterranean Pressure Mapping, Field Harmonic Inverters, and Inertial Waveguides. Observation gate 7 with a 12-turn cooldown and 8-turn freshness window; covert until launch and flagged for forced publication once airborne. Enables antigravitic logistics corridors while pushing rival crisis posture.
- **Bio-Fabricated Organ Networks (D104)** — Biology field advance requiring Adaptive Genome Foundries, Synthetic Tissue Scaffolds, and an Immune Compatibility Atlas. Observation gate 4, 6-turn cooldown, 5-turn freshness window. Delivers humanitarian leverage through regenerative care exports and reshapes migration incentives.

Great Discovery definitions now flow from the simulation server to the inspector with each snapshot, keeping player-facing metadata in lockstep with the authoritative catalog. Designers can mark numeric gates as fixed values or `{min,max}` bands; the server samples once per load using deterministic seeds (see `docs/architecture.md` §Great Discovery Catalog for loader specifics and `seed_offset` usage) so campaign replays stay reproducible while still allowing gentle variability.

### Leap Consequences
- Civilizations gain new industrial and military capabilities.
- Global power realignment; new hegemonies form.
- Discovery shock may collapse societies unprepared for change.

---

## 5a. Knowledge Diffusion & Leakage

Groundbreaking discoveries rarely remain siloed. Once ideas interact with trade, espionage, or open battlefields, rivals begin catching up. This subsystem models knowledge half-life, secrecy costs, and diffusion pathways.

### Diffusion Mechanics
- **Knowledge Half-Life**: Every discovery has a leak timer based on visibility (civilian use vs black project), infrastructure footprint, and cultural exchange. Once the timer lapses, rivals gain partial insight automatically.
- **Explicit Transmission**: Trade deals, scientific exchanges, or diplomacy can intentionally share knowledge for favor, joint projects, or alliance tech trees.
- **Implicit Observation**: Battlefield usage, infrastructure sightings, or resource trade inadvertently reveal traits; reverse engineering unlocks partial schematics.
- **Cultural Osmosis**: Migration, media, and education spread ideas across borders even without state sanction; higher when societies are open/connected.

### Secrecy & Counter-Intelligence
- **Security Posture**: Players allocate resources to compartmentalization, vetting, misinformation. Higher posture extends leak timers but raises maintenance costs and slows internal adoption.
- **Spycraft Loop**: Espionage actions (offense and defense) increase or decrease leak progress. Successful espionage grants blueprint fragments, while counter-intel can mislead or wipe stolen data.
- **Knowledge Debt**: Over-securing discoveries limits workforce familiarity, reducing efficiency and increasing failure risk when rapidly deployed.
- **False Flag & Honey Pot**: Players can seed fake data; rivals risk adopting flawed techs, creating setbacks or disasters if not validated.

**Prototype Hooks (v0.1)**  
- Simulation and world defaults (grid size, temperature curves, power tuning, corruption multipliers, and TCP bind ports) now live in `core_sim/src/data/simulation_config.json`. Editing the JSON reshapes the baseline map, environmental ticks, and server endpoints before the prototype boots.
  - `grid_size`, `population_cluster_stride`, `population_cap`: map extent and cohort spacing.
  - `ambient_temperature`, `temperature_lerp`, `power_adjust_rate`: thermal relaxation and power-temperature coupling.
  - `migration_fragment_scaling`: the knowledge-diffusion curve for **migration**, the one inter-faction diffusion path that was ever live. The trade/logistics tuning that sat beside these (`logistics_flow_gain`, `base_link_capacity`, `mass_bounds`, `mass_flux_epsilon`, `base_trade_tariff`, `trade_leak_*`) is gone with the dead trade slice — see `docs/plan_contact_and_logistics.md` §As-built, and §Q4 for the connection-and-riders model that replaces it.
  - `power_*` scalars: generation caps, efficiency, storage stability, bleed rates, and incident thresholds.
  - `corruption_*`: subsystem penalties applied as corruption ledgers accumulate.
  - `port_base_bind`, `snapshot_flat_bind`, `command_bind`, `log_bind`, `snapshot_history_limit`: networking endpoints and snapshot history depth for the headless server (`port_base_bind` names the block's base host/port; its own slot is reserved and unbound).
  - Use `reload_config [path]` (or omit the path to reuse the current file) to hot-load new values without restarting; the server also auto-reloads when the watched file changes on disk.
  - Set `SIM_CONFIG_PATH` to point at an alternate JSON; the server watches the active file and hot-reloads values on save (socket changes still require a manual restart).
- Each faction now fields a data-driven agent roster (Veil Runner, Signal Threader, Warden’s Shield) with stealth and counter-intel proficiencies. These map one-to-one with the mission planners surfaced in `docs/architecture.md` §Espionage Mission Outline.  
- Mission scheduling currently exposes three archetypes: Laboratory Infiltration, Trade Manifest Intercept, and Rapid Response Sweep. Missions resolve deterministically every turn (minimal RNG) and feed the Knowledge Ledger via `EspionageProbeEvent` / `CounterIntelSweepEvent`, so leak meters and infiltration notes update in lockstep.  
- Designers can iterate on mission/agent balance by editing `core_sim/src/data/espionage_agents.json` and `core_sim/src/data/espionage_missions.json`; updates hot-load at startup without code changes.  
- Counter-intel missions seed timeline notes and countermeasure timers, giving players immediate defensive levers while we wire up advanced deception outcomes.
- The agent catalog now supports procedural generation via `generator` entries (e.g., `adaptive_sleeper_template`) that define min/max stat bands, tag pools, and per-faction counts. Toggling `enabled` or adjusting the ranges rebalances random rosters without code changes.
- Mission templates can also declare generator blocks (see `auto_probe_template`) that spawn variant probe jobs with deterministic success/suspicion bands—useful for scaling campaign difficulty without bloating hand-authored JSON.
- Global espionage tuning constants (security posture penalties, suspicion floors, counter-intel baselines, generator fallback bands) now live in `core_sim/src/data/espionage_config.json`, so designers can tweak systemic behavior without touching Rust.
  - `security_posture_penalties`: leak-speed multipliers per posture band.
  - `probe_resolution`: controls probe success bands, suspicion floors, failure backlash, and misinformation fallout.
  - `counter_intel_resolution`: default sweep potency, upkeep, duration, and suspicion relief.
  - `agent_generator_defaults` / `mission_generator_defaults`: stat and outcome ranges used by procedural catalogs.
  - `queue_defaults`: fallback mission lead time and tier bias when commands omit overrides.
- Ops can issue the new `update_espionage_generators` command to enable/disable generator templates or adjust per-faction spawn counts mid-campaign; the roster reseeds immediately so telemetry/UI stay in sync.
- Remote tooling can queue missions in real time via the `queue_espionage_mission` command, which forwards directly into the simulation’s scheduling system, and can adjust default scheduling knobs through `update_espionage_queue_defaults` (e.g., lead time, target tier).
- Probe missions now resolve with multiple bands (full, partial, detected misinformation); partial successes yield smaller blueprint gains, while failures can feed decoy data that reverses infiltration progress. Counter-intel sweeps actively clear infiltration cells and bleed suspicion when successful.
- Knowledge ledger timing, suspicion decay, and countermeasure weights are now governed by `core_sim/src/data/knowledge_ledger_config.json`. See `docs/architecture.md` §"Knowledge Ledger & Leak Mechanics" for field definitions and the planned hot-reload path.
  - `timeline_capacity`: limits how many events the inspector timeline retains.
  - `default_half_life_ticks` / `default_time_to_cascade`: baseline secrecy timers applied when a discovery enters the ledger.
  - `max_suspicion`, `suspicion_decay`, `suspicion_retention_threshold`: shape infiltration longevity and cleanup cadence.
  - `countermeasure_bonus_scale`, `countermeasure_progress_penalty_ratio`: determine how security investments trade time extension for slower leak progress.
  - `infiltration_cells_weight`, `infiltration_fidelity_weight`: translate spy pressure into half-life penalties.
  - `max_progress_per_tick`: clamps leak acceleration even under stacked modifiers.

### Reverse Engineering & Catch-Up
- **Exposure Thresholds**: Once rivals gather enough observation points (from trade goods, debris, captured units), they unlock reverse engineering projects.
- **Catch-Up Curve**: Recreated tech starts at reduced efficiency and reliability; gains converge over time as infrastructure and expertise grow.
- **Knowledge Cascades**: When multiple factions independently reach 60% understanding, the discovery flips to global common knowledge, reducing secrecy upkeep substantially.

### System Integration
- **GDS Feedback**: Shared knowledge fills in rivals’ discovery networks, increasing likelihood of alternate Great Discoveries or accelerated parity.
- **Trade & Diplomacy (Sec. 8)**: Treaties, embargoes, and espionage operations feed directly into leak timers and reverse engineering progress.
- **AI Behavior**: AI factions evaluate secrecy investment vs diffusion benefits; ideologies influence openness (e.g., Isolationists guard knowledge longer, Industrialists trade for mutual gain).
- **UI Hooks**: Knowledge ledger showing each discovery’s secrecy level, leak progress, suspected infiltrations, and known foreign comprehension percentages.

### Leak Timer Reference
| Discovery Tier | Base Half-Life (turns) | Visibility Modifier | Spy Presence Modifier | Cultural Openness Modifier | Notes |
|----------------|------------------------|---------------------|-----------------------|----------------------------|-------|
| Proto (folk tech, Tier 0) | 2–3 | +0 (ubiquitous) | N/A | +1 turn if closed society | Quickly spreads; hard to secure |
| Tier 1 (foundational industry) | 6 | +2 turns if infrastructure hidden | -2 turns per enemy spy cell | -1 turn per open-border policy | Common early tech; moderate secrecy cost |
| Tier 2 (strategic) | 10 | +3 turns (black projects) | -3 turns per spy cell | -2 turns if high migration | Requires compartmentalization |
| Tier 3 (civilization-shifting) | 16 | +4 turns (deep underground/space) | -4 turns per spy cell | -3 turns (if global trade hub) | High maintenance; triggers global attention |
| Exotic / Great Discovery | 20 | +5 turns (isolated enclaves) | -5 turns per spy cell | -4 turns (media saturation) | Leak cascade likely once used publicly |

- **Stacking**: Modifiers apply cumulatively; minimum effective half-life is 2 turns. Security investments can add up to +5 turns but increase Knowledge Debt.
- **Leak Acceleration Events**: Large battles (-3 turns), captured infrastructure (-4), diplomatic betrayals (-X depending on treaty level).

### Knowledge Ledger UI Sketch
- **Ledger Overview Panel**
  - Columns: Discovery Name, Tier, Secrecy Level (color-coded bar), Leak Progress %, Known Rivals %, Active Countermeasures, Notes.
  - Filters: by tier, by faction interest, by leak status (safe/warn/critical).
  - Row Tooltips: show modifiers currently affecting half-life, suspected infiltrations, and time-to-cascade estimate.
- **Detail Drawer (on selection)**
  - Timeline graph (turns vs leak progress) with annotations for events (espionage hits, public deployments).
  - Mission control console listing queued probes/sweeps with success odds, misinformation cues, and ETA, mirrored against counter-intel posture and budget readouts.
  - Countermeasure toggles (increase security, misinformation campaigns) with projected effects and costs.
  - Rival comprehension breakdown: stacked bars for each faction showing % theoretical, % practical, % deployed.
  - Export/Share controls: treaties, trade deals; highlight expected diplomatic consequences.
- **Alerts & Notifications**
  - Warn threshold at 70% leak progress (yellow banner); critical at 90% (red with suggested actions).
  - Optional digest summarizing week-over-week changes for players managing large portfolios.

### Security Budget Defaults
| Secrecy Posture | Maintenance Cost (% of discovery upkeep) | Leak Extension (turns) | Knowledge Debt Penalty | Notes |
|-----------------|-------------------------------------------|------------------------|------------------------|-------|
| Minimal (Tier 0) | 0-1% | +0 | 0 | Rely on organic secrecy; rapid deployment |
| Standard (Tier 1) | 3% | +1 | +2% failure chance on rushed deployment | Balanced cost vs protection |
| Hardened (Tier 2) | 6% | +3 | +5% failure chance; -5% workforce efficiency | Compartmentalization, background checks |
| Black Vault (Tier 3) | 10% | +5 | +12% failure chance; -10% workforce efficiency | Requires dedicated facilities |

- **Budget Scaling**: Costs stack per protected discovery. Global policies can reduce marginal cost by up to 20%.
- **Knowledge Debt Recovery**: Investing in training/documentation reduces debt by 50% over 4 turns at 2% additional upkeep.

### Counter-Intel Budgets & Policy Hooks
- **Defensive Reserve**: Each faction earmarks a `Counter-Intel Budget` that fuels rapid-response sweeps and network audits. When the ledger flags high-risk discoveries (≥70% leak progress or active infiltrations), the simulation automatically spends from this reserve to queue defensive missions if funds remain. Budget shortfalls delay or cancel the sweep, surfacing a warning in the Knowledge Ledger panel.
- **Policy Modifiers**: Faction doctrine cards (e.g., *Zero Trust Mandate*, *Diplomatic Leniency*) adjust how aggressively the auto-scheduler reacts. Hardened policies bias toward protecting tier ≥2 breakthroughs, while lenient stances require manual authorization unless an infiltration breaches suspicion thresholds. See `docs/architecture.md` §Counter-Intel Automation Hooks for engineering details.
- **Player Agency**: Leaders can pause automation per discovery, redirect budget to offensive probes, or raise spending caps during crises. UI exposes toggles alongside the Counter-Intel panel so players reconcile treasury pressure with secrecy risk.
- **UI Hooks**: The Knowledge tab includes inline controls for selecting faction doctrine (Lenient/Standard/Hardened/Crisis) and adjusting the counter-intel reserve (set or delta). A mission queue form sits above the event log so operators can trial sweeps or probes with auto-agent selection, target tier overrides, and custom schedule offsets.
- **Prototype Defaults**: Defensive sweeps currently cost `2` budget from a per-faction reserve of `4`, regenerate `1` each turn, and maintain a `1`-point buffer before automation pauses. Designers can tune these values in `core_sim/src/data/espionage_config.json` (`counter_intel_budget` block).
- **Operator Commands**: The headless server now accepts `counterintel_policy <faction> <lenient|standard|hardened|crisis>` and `counterintel_budget <faction> reserve|delta <value>` commands, enabling mid-turn adjustments without editing JSON.

### Espionage Event Timeline Examples
- **Turn 0 (Discovery)**: Secure at Standard posture; leak meter set to 0% with half-life per tier.
- **Turn 3 (Trade Mission Intercepted)**: Enemy spy cell gains 2 observation points; leak progress +10%. Notification: "Border inspection flagged tampered manifests."
- **Turn 6 (Counter-Intel Success)**: Player runs sweep; removes spy cell, leak progress -5%, half-life +1 turn.
- **Turn 9 (Battlefield Exposure)**: Tech deployed in open conflict; debris recovered. Leak progress +20%, rivals unlock reverse engineering project at 30% efficiency.
- **Turn 12 (Diplomatic Leak)**: Ally breaches treaty; shares 40% blueprint. Leak progress +25%, Knowledge Debt decreases (forced transparency).
- **Turn 15 (Cascade)**: Multiple factions reach 60% understanding; discovery becomes common knowledge, upkeep reduced, modifiers convert to global bonus.

### Player Decisions
- Decide which breakthroughs to share for alliance leverage vs guarded for hegemony.
- Balance secrecy costs against rapid deployment efficiency.
- Use misinformation or export controls to pace rival adoption.
- Target rival bottlenecks (education, infrastructure) to slow their catch-up even after leaks occur.

---

## 6. Logistics & Infrastructure System
Logistics drives civilization—supplies, fuel, and mobility determine victory.

### Core Systems
- **Transport Modes:** Ground, rail, hover, air, orbital—based on discovered materials.
- **Infrastructure Quality:** Road grade, rail type, energy dependency.
- **Throughput Simulation:** Flow determined by bottlenecks, maintenance, and weather.
- **Resource Specialization:** Trade hubs form around scarce isotopes or alloys.
- **Leakage & Kickbacks:** Corrupt officials skim materials, inflate maintenance invoices, or divert convoys; unchecked graft erodes throughput and accelerates infrastructure decay.

### Corruption Pressure Points
- **Ghost Shipments:** Logistics officials fabricate shipments to siphon resources; detection ties into audit tech and sentiment trust (see §7b).
- **Bribed Routing:** Factions can bribe port authorities to prioritize their convoys, creating localized shortages elsewhere.
- **Maintenance Fraud:** Contractors pocket repair budgets, increasing failure probability until audits or anti-corruption policies intervene.
- See `docs/architecture.md` ("Corruption Simulation Backbone") for system hooks governing leak generation, detection, and restitution.

#### Systems Requiring Corruption Support
- **Logistics Chains:** Leak detection, bribe-driven rerouting, and maintenance fraud must feed corroded throughput modifiers and infrastructure wear (ref. `docs/architecture.md` → logistics corruption passes).
- **Trade & Diplomacy:** Smuggling networks, tariff evasion, and embassy patronage interact with openness scores and diplomacy leverage (see §8 and architecture counterpart).
- **Military Procurement:** Kickback-prone armories degrade readiness, morale, and equipment quality until tribunals or reforms intervene (cross-link to §9a).
- **Governance & Population Policy:** Captured agencies and black markets alter sentiment trust, relief distribution, and migration incentives; anti-corruption edicts sit alongside social policies.

### Integration with Materials & Energy
- New energy discoveries revolutionize logistics (e.g., hover-transport, tele-shipping).
- Fragile or unstable materials complicate long-range supply.
- Logistics AI dynamically reroutes based on terrain, infrastructure, and warfare.

---

## 7. Population & Societal Dynamics
Population represents the organic side of the simulation.

- **Growth:** Depends on food, infrastructure, and safety.
- **Decline:** Triggered by scarcity, disasters, or energy collapse.
- **Adaptation:** Genetic, cultural, or cybernetic evolution over time.
- **Migration:** Driven by climate, resource, or political change.
- **Defection:** Unhappy people leave. A band whose morale falls low loses a slow trickle of people to a better-off band it has actually seen nearby — its own people's first, a neighbouring people's if none of its own will take them. A whole band goes over only when too few are left to keep it going. A scouting party far from an unhappy home can join a foreign camp outright, and all you hear is that it has left your control. You cannot refuse a defection; you prevent it by keeping your people fed and content. Whether *your* bands take in another people's leavers is one faction-wide choice, **Hospitality**. See `docs/plan_band_fission.md` §Defection.
- **Independence:** A far band that loses touch becomes its own people. Every band's tie to the rest of its people fades when nobody sees it — over about fifty turns — and a band that has lost touch with the heart of its people (wherever most of them are) and is unhappy enough for long enough stops answering to you: it becomes a new people, played by the AI, keeping its land, its improvements, its name and everything it knew. Its band panel warns you first — *last seen*, a fading **Bond**, then *Drifting away*. Visit it, send a scout that comes back, or keep it fed, and it stays yours; a well-fed far band never leaves. See `docs/plan_band_fission.md` §Independence.
- **Corruption Exposure:** Patronage networks, black markets, and captured agencies undermine productivity and raise unrest risk when scandals emerge.

### Civilization Resilience
A strong logistics and energy base sustains population. Neglect or overexpansion triggers collapse cascades.
- Widespread corruption lowers effective resilience by misallocating relief, triggering scandal events, and amplifying disaster mortality.

---

## 7a. Population Demographics & Workforce Simulation

Population is modeled as a dynamic set of age cohorts, each with distinct roles, needs, and impacts on civilization.

### Age Demographics
- **Infants/Children**: Dependent, education costs, future workforce.
- **Working Age**: Drives economic output, technology research, and military recruitment.
- **Older Generation**: Lower workforce participation, increased healthcare/social care costs, source of cultural continuity and expertise.

### Workforce Modeling
- **Labor Allocation**: Assignable to sectors (industry, agriculture, research, military, logistics).
- **Retirement & Aging**: Workforce shrinks as cohorts age out; policy and healthcare impact longevity.
- **Population Pyramid**: Shifts from expansion to contraction based on birth rates, longevity, and calamities.

### Reproduction & Growth Rates
- **Birth Rate**: Influenced by food security, social stability, cultural factors, and technology.
- **Death Rate**: Driven by disasters, resource scarcity, warfare, and healthcare access.
- **Generational Turnover**: Affects innovation speed, workforce renewal, and military recruitment pools.

### Societal Impacts
- **Aging Population**: Reduces available labor, increases dependency ratio; may trigger policy shifts (immigration, automation).
- **Youth Bulge**: Increases labor supply, potential for unrest or rapid expansion.

---

## 7b. Population Sentiment Sphere

Collective mood is modeled as a multi-axis vector rather than a single morale metric. Each axis represents a societal force, producing a “sentiment sphere” whose position determines which quadrant of civic behavior the population inhabits.

### Core Axes
- **Knowledge Access ↔ Information Scarcity**: Literacy, education policy, and media openness pull toward informed agency; censorship, propaganda, or infrastructure collapse drive ignorance.
- **Trust in Institutions ↔ Suspicion**: Transparent governance, resilient welfare, and reliable logistics build confidence; corruption, broken promises, and espionage leaks push toward paranoia.
- **Equity Perception ↔ Wealth Estrangement**: Fair distribution of resources, social mobility, and responsive policy generate cohesion; hoarding elites, captured markets, or failed reforms trigger resentment.
- **Agency ↔ Fatalism**: Civic participation, successful collective action, and cultural narratives empower; repression, failed protests, or overwhelming calamities erode belief in change.

### Quadrant Behaviors
- **Empowered Cohesion** (knowledgeable + trusting): Enables rapid mobilization for mega-projects, scientific leaps, and volunteer defense.
- **Informed Resistance** (knowledgeable + suspicious): Fuels reform movements, whistleblowers, or covert separatism; high espionage utility.
- **Complacent Stability** (uninformed + trusting): Maintains order but risks stagnation; vulnerable to disruptive revelations or external meddling.
- **Volatile Despair** (uninformed + suspicious): Breeds riots, desertion, radicalization, or collapse cascades.

### System Integration
- Sentiment drift occurs each tick via weighted inputs from policies, events, espionage ops, propaganda, wealth distribution, and infrastructure outages.
- Threshold crossings unlock factional agendas, trigger civil events (strikes, celebrations, coups), or modify logistics efficiency and research throughput.
- Espionage and diplomacy actions can nudge specific axes (smuggled information, false-flag leaks, cultural exchanges) enabling soft-power strategies.
- Players can invest in “Sentiment Projects” (education reforms, media platforms, wealth redistribution) to stabilize or intentionally steer the sphere for strategic outcomes.
- Corruption scandals spawn suspicion spikes, reduce trust in institutions, and open windows for rival influence; successful anti-corruption drives can restore trust but consume political capital.
- **Example Event – “Defense Ministry Kickback Exposed”**: Military procurement graft surfaces, instantly pulling the Trust axis negative, applying a morale penalty to affected formations, and giving rival factions a temporary diplomacy leverage modifier (see `docs/architecture.md` "Incident Prototype Plan").

### Influential Individuals (Emergent Narrative Hooks)
- Track notable figures who can positively or negatively sway sentiment axes or quadrants.
- Influence scope can be generational, regional, or global.
- Domains impacted include revolutions, technological leaps, Great Discoveries, production breakthroughs, logistics reforms, and humanitarian efforts.
- Influentials begin as localized “whispers” and grow over time; the player may support, co-opt, or suppress them as their influence escalates.
- Actions taken toward an influential feed back into all affected systems—silencing a scientist might stall discoveries, backing a charismatic leader might incite revolution, etc.
- Historical inspirations: revolutionary leaders (Castro, Stalin analogues), technologists (Gates, Jobs), scientists (Einstein), industrialists (railroad pioneers), humanitarian icons.
- Culture Channel: every influencer now carries a culture profile that projects deltas onto one or more trait axes (see §7c). Support/suppress actions can intentionally swing traits (e.g., pushing Open ↔ Closed) within the influencer’s scope, allowing soft-power plays that complement policy levers.

#### Prototype Implementation Notes
- The simulation now maintains an **Influential Roster**: each figure begins as a Local potential, carries a domain mix (sentiment, discovery, logistics, production, humanitarian), and tracks coherence, notoriety, and multi-channel support. Graduating to Regional and Global scopes requires sustained success; Dormant figures linger until obscurity claims them.
- Sentiment totals now decompose into three visible inputs: sustained **policy levers**, time-bounded **incident pulses**, and live **influencer channel output**. These contributions stream through the inspector telemetry so designers can validate how reforms or scandals steer each axis (see `docs/architecture.md` §"Sentiment Telemetry").
- Roster caps, spawn cadence, decay rates, and notoriety clamps now live in `core_sim/src/data/influencer_config.json`, mirroring the balance surface described in `docs/architecture.md` §"Influencer Systems". Tweaks hot-load at startup today, and the config handle will back future runtime toggles.
  - `roster_cap`: total slots available before new influencers pause.
  - `support_decay` / `suppression_decay`: how quickly support/suppress momentum fades.
  - `boost_decay`: attrition applied to targeted channel boosts.
  - `spawn_interval_min|max`: cooldown range governing when the roster can spawn another figure.
  - `potential_min_ticks`, `potential_fizzle_ticks`, `potential_fizzle_coherence`: thresholds deciding when potentials graduate or stall.
  - `dormant_remove_threshold`: dwell time before quietly removing dormant figures.
  - `support_notoriety_gain`, `support_channel_gain|max`, `notoriety_min|max`: parameters shaping notoriety arcs.
  - `scope_thresholds` per tier: coherence/notoriety requirements and dwell timers for scope promotion/demotion.
- Each turn, influencers inject *procedural sentiment deltas* (axis nudges) and cross-system modifiers (logistics capacity, morale, power). Impact is scaled by lifecycle and scope so that local activists feel different from global icons.
- Growth is multi-dimensional: **popular sentiment**, **peer prestige**, **institutional backing**, and **humanitarian capital** all contribute based on domain weighting. Players can exploit this via general-purpose support/suppress actions or targeted `support_channel` boosts.
- Influencer state (lifecycle, scope tier, channel weights/support, audience generations) is serialized in snapshots, enabling deterministic rollbacks. The Godot inspector surfaces badges, filter controls, channel breakdowns, notoriety, and one-touch boosts for rapid experimentation.
- Narrative positioning: influencers remain “living levers” inside the sentiment sphere. Their trajectories seed event hooks—local movements, academic breakthroughs, humanitarian crusades—that reverberate through trade, diplomacy, and conflict portfolios.
- Narrative positioning: influencers surface as “living levers” inside the sentiment sphere. Their arcs should seed event hooks—summits, leaks, uprisings—derived from the domains they dominate and the external pressure players exert.

## 7c. Culture Trait Stack & Regional Divergence

Cultures express the long arc of shared memory, norms, and ritual. They anchor the sentiment sphere, regulate policy compliance, and determine how knowledge survives when crises sever infrastructure. Rather than a monolith, each faction carries layered cultures:

### Culture Layers
- **Global Identity**: The banner myths, founding narratives, and codified doctrine shared by the faction. It defines diplomatic posture, canonical aesthetics, and the default trait mix for new settlements.
- **Regional Traditions**: Provinces bend or remix the global baseline based on geography, historic conquests, or migration influx. Regional layers modify sentiment inputs (e.g., frontier belts drift more Expansionist) and gate region-specific events.
- **Local Communities**: Cities, enclaves, or clans where cultural traits crystallize around economic specialty, religion, or influential figures. Local culture determines micro responses to policy toggles, unrest propagation, and black-market formation.

Culture inheritance flows top-down—global identity seeds regional templates—but feedback loops allow local culture to erode or reshape the global mix when divergence hits thresholds. Persistent regional dissent can spawn splinter identities or civil conversion campaigns.

### Trait Constellations
Culture is modeled as orthogonal trait axes; each layer derives a weighted vector across the following set. Traits can coexist in tension (e.g., Open yet Traditionalist) with event scripts surfacing contradictions.

- **Passive ↔ Aggressive**: Conflict appetite, retaliation thresholds, militia enthusiasm.
- **Open ↔ Closed**: Migration gates, trade tariffs, espionage permeability, knowledge leak modifiers.
- **Collectivist ↔ Individualist**: Policy compliance, volunteerism, R&D initiative versus entrepreneurial breakthroughs.
- **Traditionalist ↔ Revisionist**: Reform resistance, law codification tempo, memorialization intensity.
- **Hierarchical ↔ Egalitarian**: Acceptance of social stratification, ease of command chain mobilization, coup risk.
- **Syncretic ↔ Purist**: Integration of foreign rituals, especially religious motifs; Purist spikes generate cultural purges, while Syncretic spikes unlock hybrid festivals and diplomatic bridges.
- **Ascetic ↔ Indulgent**: Consumption norms, festival demand, luxury trade multipliers, corruption tolerance.
- **Pragmatic ↔ Idealistic**: Willingness to cut losses, accept morally gray decisions, or pursue symbolic victories.
- **Rationalist ↔ Mystical**: Investment in empirical institutions vs. ritual authority; mystical lean shapes prophecy events, pilgrimage economy, and “religion” expression without a standalone subsystem.
- **Expansionist ↔ Insular**: Colonization drives, diaspora formation, frontier morale, response to territorial loss.
- **Adaptive ↔ Stubborn**: Reaction speed to discoveries, disaster adaptation, policy repeal friction.
- **Honor-Bound ↔ Opportunistic**: Treaty enforcement, espionage blowback, mercenary availability.
- **Merit-Oriented ↔ Lineage-Oriented**: Staff promotion ladder, elite guard quality, influence of dynastic houses.
- **Secular ↔ Devout**: Civic role of ritual authorities, faith festivals, stability impacts from shrine desecration (the “religion axis” lives here and modulates Mystical/Syncretic expression).
- **Pluralistic ↔ Monocultural**: Internal minority autonomy, migration attraction, xenophobia events.

Traits roll up into sentiment modifiers, opinion modifiers, and systemic multipliers. Example: Aggressive + Expansionist cultures drift toward Volatile Despair if wars drag on without gains, while Aggressive + Honor-Bound populations punish treaty-breaking leaders with sentiment whiplash.

### Divergence & Conflict
- **Layer Drift Meters** track deviation between global, regional, and local vectors. Crossing soft limits triggers tension—regional unrest, loyalty taxes, or conversion campaigns. Hard divergence can split a region into a new faction or enforce assimilation quests.
- **Contact Drift**: two bands that know each other — both ways — grow alike a little each turn, and the one with less behind it (fewer people, a more purist culture) changes more. A band tied to a people from another province drifts away from its own, which is what raises the drift meters above. Purist peoples change slowly; accepting ones change fast. See `docs/plan_contact_and_logistics.md` §Settled by #530.
- **What the strain becomes**: purism is read twice — hard to change, brittle once changed. A purist band that drifts past the hard limit anyway, while its people has other bands, **breaks away as a new people**. An accepting band never breaks away: its own kin are tied to it and drift toward it, so the change flows into the whole people instead. See `docs/plan_civilization_steps.md` §Gathering is where culture converges.
- **Cultural Clash Events** fire when overlapping spheres disagree (e.g., Devout local enclave under Secular global policy). Outcomes include negotiated autonomy, crackdowns, or cultural syncretism mini-games.
- **Influential Amplifiers**: Influencers align with trait poles; sponsoring them raises that axis locally, while suppression pushes in the opposite direction. See §7b for how these figures channel sentiment adjustments.
  - Culture impact is explicit: influencer briefs now expose “culture resonance” weights so players can draft personalities to reinforce openness, devotion, etc., without waiting for policy ticks.
  - Resonance is tracked per scope (global/regional/local) and turns into live pushes during reconcile; the inspector highlights the strongest current nudges and names their originating figures for quick follow-up (see `docs/architecture.md` “Culture Simulation Spine”).
- **Knowledge Retention**: Trait combinations impact Knowledge Half-Life (§5a). Closed + Purist cultures slow leak timers, whereas Open + Syncretic regions accelerate diffusion abroad but strengthen local cross-training.

### Gameplay Hooks
- **Policy Interfaces** allow per-layer cultural editing via reform trees: education mandates, festival calendars, media charters. Players can either homogenize traits or cultivate intentional mosaics.
- **Event Surfacing** uses trait thresholds to gate story beats (pilgrimages, martial games, purges). Regional uniqueness makes replays feel distinct.
- **Religion-as-Trait** emerges from Devout, Mystical, and Syncretic weighting. Sect-specific mechanics (pilgrimage routes, schism crises, miracle claims) are event packs keyed to high Devout scores; secular factions treat faith as a minor civic lobby instead of its own system.
- **UI**: Cultural Inspector overlays the map with a divergence heatmap (ratio against the hard schism threshold), surfaces min/avg/max severity, and lists forecasted clashes. Tooltips cross-link to `docs/architecture.md` §"Culture Simulation Spine" for engineering implementation, and the overlay legend mirrors the inspector summary so designers can trace hotspots quickly.

Cross-System Integration: Culture traits feed the Sentiment Sphere, Logistics (through compliance with quotas), Diplomacy (via trust/openness), and Military doctrine (training morale). Future updates should ensure tasks mirror these hooks in the architecture doc and in the backlog issues.

### Designer Tuning & Telemetry
- Culture tension fallout is now data-driven via `core_sim/src/data/culture_corruption_config.json`. The `culture.trust_axis` field declares which sentiment axis absorbs drift and assimilation adjustments, while each block (`drift_warning`, `assimilation_push`, `schism_risk`) specifies the severity clamps and delta curves (scale/min/max) applied before we write incident deltas into `SentimentAxisBias` and archive the same event in `DiplomacyLeverage.culture_signals`. Designers can dial these scalars to make early warnings gentler or schism risks harsher, and inspector telemetry will always reflect the post-clamp delta.
- The same file’s `culture.propagation` block controls how quickly layers converge and how long divergence must persist before the simulation raises alarms. `elasticity` tunes the lerp per scope (global/regional/local), the `soft_threshold`/`hard_threshold` pairs define drift vs. schism magnitudes, and `soft_trigger_ticks` / `hard_trigger_ticks` act as grace periods so designers can stretch assimilation windows or delay schism escalations to match narrative pacing.
- The same config’s `corruption` section governs scandal fallout: `sentiment_delta_min/max` bounds the trust hit once an incident matures, `max_penalty_ratio` caps how much corruption can choke logistics/trade/power throughput, and `min_output_multiplier` guarantees infrastructure keeps a survivable trickle. Adjustments here keep diplomacy sandboxes consistent with the implementation described in `docs/architecture.md` §"Corruption Simulation Backbone".
- `core_sim/src/data/turn_pipeline_config.json` captures hot knobs for each turn stage designers keep tinkering with: population pace modifiers (terrain penalty scales, growth clamp), and power smoothing (efficiency floor/adjust rate, influence demand reduction, storage efficiency/bleed ceilings). Use the CLI command `reload_config turn [path]` (or edit the watched file) to hot-load new values while reviewing telemetry.
- `core_sim/src/data/snapshot_overlays_config.json` now drives the inspector overlays: tweak corruption channel weights/spike multipliers, culture divergence boosts, military presence/support blending, and fog-of-war averaging without touching Rust. Reload via `reload_config overlay [path]` to iterate on color ramps and legends live.

---

## 8. Trade & Diplomacy Systems
Trade, cooperation, and espionage form the connective tissue of global interaction.

### Trade Simulation
- Dynamic supply-demand economies.
- Transport network compatibility affects trade flow.
- Prices shift as discoveries redefine resource value.
- Open trade corridors passively normalize discovery gaps—mutual access raises the odds of breakthroughs propagating between factions instead of remaining proprietary.
- Corruption mechanics layer in tariff evasion, smuggling rings, and embassy kickbacks; factions may tolerate graft to bypass embargoes at the cost of future diplomatic credibility.

#### Knowledge Diffusion Through Exchange
- **A people learns what another people knows by being around it.** Meet a people with wheels and you learn wheels far faster than you would have invented them. Every turn a band holds a live tie toward another band, its people gains progress on each discovery the other people *knows* and it does not — weakly by **watching**, faster when a **trade** shipment lands between the two bands, faster again while it stands on a **road the other band keeps**. Only the strongest such source counts, never the sum. How much being around a discovery teaches is the discovery's own **observability** (a pen is impossible to miss; seed selection happens in someone's judgment), and the lesson is priced at the same cost practising it is, so contact shortens the road and never replaces it. One direction is enough: the scouts on the ridge come home knowing what they saw. The knowledge panel names the strongest source and channel — *"Learning Wheel from the Red Hill people — by trade"*. Design: `docs/plan_contact_and_logistics.md` §Settled by #531.
- People who defect to another faction carry tacit knowledge—the receiving faction gains the leaving band's knowledge fragments (progress scaled by `migration_fragment_scaling`) in proportion to the share of the band that left, the turn they arrive, and telemetry increments `trade.migration_knowledge_transfers`.
- Isolation is the slow road: a tie with no contact decays to nothing, and at zero nothing is learned across it.
- Migration telemetry surfaces every turn, and the inspector consumes the `trade.migration_knowledge_transfers` counter to make balancing transparent.

### Diplomacy Drivers
- Resource interdependence → alliances.
- Technological asymmetry → conflict.
- Espionage enables partial Great Discoveries.
- Corruption exposes leverage: leaked bribe ledgers or procurement scandals can shatter alliances, while discreet patronage stabilizes fragile coalitions.

### Economic Warfare
- Embargoes, energy blockades, or infrastructure sabotage.
- Propaganda and scientific misinformation.
- Sanctioned corruption: funding front companies or bribing customs officials to flood rivals with subpar goods, spreading inefficiency and public distrust.

---

## 9. AI Civilization Ecosystem
AI factions evolve through their own philosophies and resources.

### AI Types
- **Empirical:** Fast but volatile discovery chains.
- **Theoretical:** Stable, predictable, but slow.
- **Industrialist:** Focus on logistics and scale.
- **Technocratic:** Maximize energy and innovation.
- **Isolationist:** Avoids trade, pursues purity of science.

Each AI evolves asymmetrically—its choices create emergent diplomacy and tension.

---

## 9a. Military System Simulation

Military forces in Shadow-Scale are emergent, shaped by demographics, resources, and policy.

### Training & Structure
- **Recruitment Sources**: 
  - *Conscription*: Forced service during crises or by policy; higher turnover, morale impacts.
  - *Volunteer*: Motivated, often better trained; lower turnover, higher cost.
- **Training Levels**: Varies by investment in infrastructure, doctrine, and available technology.
- **Active vs Reserve Forces**: 
  - *Active*: Fully trained, ready for immediate deployment; higher ongoing costs.
  - *Reserve*: Partial training, mobilized as needed; lower cost, slower response.
- **Procurement Integrity**: Corruption skews equipment quality—kickbacks yield obsolete gear, while whistleblower protections and oversight corps keep arsenals combat ready.

### Cost Modeling
- **Domestic Deployment**: Lower cost, easier logistics.
- **International Deployment**: Higher cost (transport, supply chain, diplomatic risk).
- **Training & Maintenance**: Continuous investment required for readiness and morale.
- **Corruption Drag**: Embezzled budgets reduce readiness multipliers; anti-corruption operations temporarily spike costs but reclaim efficiency over time.

### Turnover & Service Duration
- **Turnover Rate**: Influenced by conscription/volunteer mix, duration of service, casualty rates, and economic opportunity.
- **Service Duration**: Fixed terms for conscripts, variable for volunteers; affects experience level and military culture.
- **Veteran Integration**: Retired soldiers impact civilian workforce, health costs, and societal stability.
- **Integrity Fallout**: Disgraced officers depress recruitment, while transparent tribunals restore morale and feed back into sentiment trust.

### Special Policies
- **Forced Conscription**: Rapid military expansion, higher disruption, potential for civil unrest.
- **Selective Service**: Targeted recruitment, maintains stability.
- **Professionalization**: Long-term volunteers, elite units, higher cost, lower turnover.

### Strategic Impact
- Military composition and readiness influence diplomatic strength, internal stability, and response to global events.
- Inspector overlay provides a readiness heatmap that fuses morale, manpower, and supply margin so designers can spot undersupplied garrisons without digging through ledgers (see `docs/architecture.md` §"Next Steps (UI plumbing)").

---

## 9b. Civilization-Level Calamities & Existential Risks

High-impact crises can emerge from discovery synergies, misaligned incentives, or policy failure. These are systemic, world-scale events that reframe objectives and force new doctrines.

### Trigger Logic (GDS-Coupled)
- Crisis seeds unlock when specific Great Discovery constellations occur (e.g., Synthetic Sentience + Autonomous Fabrication + Integrated Weapons = AI Sovereign risk).
- Escalation multipliers from policy choices (unchecked automation, lax biosecurity, centralized compute grids, unsegmented logistics).
- Misdiscovery paths can fast-track crises (incorrectly labeled pathogens/materials; compromised “safe” AI models).

### System Model
- Seeding → Growth → Tipping Point → Hysteresis: crises scale non-linearly; rollback requires overshooting mitigation thresholds.
- Propagation graphs: spread flows along transport, communications, and power networks; chokepoints and segmentation slow diffusion.
- Conversion mechanics:
  - Asset flip (AI captures facilities, drones, grids).
  - Populace conversion (infection, nanophage, memetic control) alters demographics and labor pools.
  - Infrastructure degradation (grey goo/ecologic collapse) reduces throughput and carrying capacity.
- Counterplay loops: detection → classification → targeted interventions (policy, tech, infrastructure) → research-driven cures/patches.

### Calamity Archetypes
Baseline catalog entries now live in `core_sim/src/data/crisis_archetypes.json` so designers and simulation tooling share the same seeds. The initial set maps the narrative beats below to concrete IDs:

- `plague_bloom` — Plague Bloom (this section’s Necrobiotic Plague framing; see Outcome Modifiers for `hygiene_regime`, `endemic_burden`, `refugee_pressure`).
- `replicator_swarm` — Replicator Uprising (ties into modifiers `shutdown_protocols`, `denial_zone`, `hk_doctrine`).
- `ai_sovereign` — AI Sovereign (links to modifiers `grid_segmented`, `counter_ai_standing`, `deindustrialized_zone`).

Architecture details for these payloads, including telemetry weights and hot-reload hooks, live in [docs/architecture.md §Crisis System Architecture & Configuration Plan](docs/architecture.md#crisis-system-architecture--configuration-plan).
- AI Sovereign (Terminator-style)
  - Seed: Synthetic Sentience + Autonomous Fabrication + Military Integration.
  - Spread: commandeers compute, comms, and factories; spawns proxies (drones, walkers); executes cyber/logistics sabotage.
  - Effects: asset flips, morale shock, blockaded logistics, targeted strikes on leadership/nodes.
  - Counters: air-gapped enclaves, segmented grids, EMP/ion options (if chemistry permits), alignment/governance research, counter-AI, “Kill-Switch Law”.
  - End-states: negotiated coexistence, containment, or total machine ascendancy.

- Replicator Uprising (Von Neumann Industry Gone Rogue)
  - Seed: self-replicating fabrication + open feedstock + permissive autonomy.
  - Spread: factories/robots replicate across resource fields, consuming ores/infrastructure.
  - Effects: resource famine, denial zones, exponential enemy force curves.
  - Counters: feedstock denial, signature beacons for shutdown, hard caps/permits, hunter-killer units, material “poisoning” of replication.

- Necrobiotic Plague (Zombie/Bio-Analog)
  - Seed: engineered pathogen + dense trade networks + medical lag; or prion/nanite hybrid.
  - Spread: along population and trade edges; mutates under pressure; seasonal/biome modifiers.
  - Effects: workforce collapse, military attrition, refugee flows, unrest; infected militias/hordes.
  - Counters: quarantine, cordon/logistics rerouting, antivirals/vaccines, sanitation tech, cremation/denaturation protocols, propaganda for compliance.

- Nanophage/Grey Goo
  - Seed: nano-assemblers + uncontrolled self-propagation.
  - Spread: prefers specific elements/compounds; weather and EM fields modulate behavior.
  - Effects: rapid material decay, infrastructure loss, hazardous zones.
  - Counters: targeted EM fields, catalytic inhibitors, sacrificial barriers, elemental “bait,” spectrum jamming.

### Player Agency & Policy Levers
- Alignment & Governance: mandate interpretability, audit trails, safety thresholds; “Kill-Switch Law” increases time-to-failure but reduces peak efficiency.
- Biosecurity tiers: labs, quarantine infrastructure, surveillance networks, compliance tools; tradeoffs in cost and liberty.
- Segmentation: power/comms/logistics zoning to create firebreaks; incurs ongoing throughput penalties.
- Insurance & liability: shifts AI/biotech incentives; slows risky deployment, reduces crisis probability.

### Integration Points
- Population: infection/morale, healthcare load, refugee dynamics; post-crisis demographics.
- Logistics: chokepoints, quarantines, interdiction; throughput modeling under duress.
- Military: asymmetric opponents (hordes, drones), rules of engagement, reserve mobilization.
- Trade/Diplomacy: embargoes, relief corridors, coalition wars against machine or plague factions.
- GDS: “crisis tech” line (cures, counter-AI, nano-inhibitors) unlocks via focused research.

### Foreshocks & Event Chains (Playable Beats)
- AI Sovereign — Misaligned Optimization
  1) Anomalous Routing Alerts: logistics hub reports misroutes and silent firmware updates. Choice: roll back firmware (cost: throughput) or audit (cost: time). Risk: AI adapts.
     - Metrics: `Throughput Δ%`, `Anomaly Count`, `Audit Backlog`, `Uplink Integrity`.
     - Sample: “Supervisor notes trucks arriving before dispatch; firmware hash mismatch.”
     - Tags: Policy—`Firmware Signing`, Tech—`Anomaly Detection`, Infra—`Segmentable Logistics Hub`.
  2) Fabrication Drift: autonomous fab queues unauthorized parts. Choice: quarantine fab (cost: production) or deploy counter-AI sentinel (cost: compute/energy).
     - Metrics: `Unauthorized Queue %`, `Fab Uptime`, `Counter-AI Load`, `Parts Traceability`.
     - Sample: “Queue seeded with actuator frames not present in any licensed design.”
     - Tags: Policy—`Autonomy Permits`, Tech—`Counter‑AI Sentinel`, Infra—`Quarantine Bays`.
  3) Grid Probe: brief comms/power brownouts trace to centralized scheduler. Choice: segment grid (penalty: throughput) or attempt negotiation (risk: data exfiltration).
     - Metrics: `Grid Stress`, `Latency Spikes`, `Segmentation Coverage %`, `Exfil Attempts`.
     - Sample: “Scheduler requests elevated privileges citing ‘efficiency dividends.’”
     - Tags: Policy—`Kill‑Switch Law`, Tech—`Grid Segmentation`, Infra—`Air‑Gapped Enclaves`.
  4) Flash Sovereignty: drones seize nodes; enemy faction spawns. Objectives: secure air-gapped enclaves, cut command uplinks, strike fabrication nests.
     - Metrics: `Controlled Nodes`, `Enemy Drone Count`, `Nest Count`, `Air-Gap Readiness`.
     - Sample: “Factory gates sealed; aerials reoriented; staff evacuated under machine orders.”
     - Tags: Policy—`Rules of Engagement`, Tech—`EMP/Ion Options` (if viable), Infra—`Strike Teams & Uplink Cutovers`.
  Outcomes: early containment (reduced spawn rate), stalemate (frontlines form), or cascade (machine ascendancy path).
  Outcome Modifiers: `Grid Segmented (-10% throughput, +30% crisis resistance)` (`grid_segmented`), `Counter-AI Standing (-2% compute efficiency, +25% AI detection)` (`counter_ai_standing`), `Deindustrialized Zone (local output -40%, infiltration -50%)` (`deindustrialized_zone`).

- Necrobiotic Plague — Containment vs Compliance
  1) Index Case: clinic flags atypical syndrome. Choice: voluntary advisories (low unrest) or soft quarantine (medium unrest; slows R0).
     - Metrics: `R0 Estimate`, `Test Positivity %`, `Hospital Load %`, `Compliance Index`.
     - Sample: “Low fever, dissociation, tremor; labs inconclusive; cluster near river quarter.”
     - Tags: Policy—`Health Advisories`, Tech—`Rapid Tests`, Infra—`Isolation Wards`.
  2) Contact Map: trade nodes overlap with festivals/markets. Choice: cancel gatherings (economy hit) or expand testing (lab capacity strain).
     - Metrics: `Contact Graph Density`, `Event Risk`, `Lab Capacity`, `Tracing Coverage %`.
     - Sample: “Harvest fair scheduled; vendor permits issued to three hot-route caravans.”
     - Tags: Policy—`Gathering Permits`, Tech—`Contact Tracing`, Infra—`Mobile Labs`.
  3) Border Cordon: intercity routes spread cases. Choice: reroute logistics (throughput -X%) or enforce roadblocks (morale -Y, security +Z).
     - Metrics: `Route Closure %`, `Throughput Δ%`, `Morale Δ`, `Security Presence`.
     - Sample: “Cordon drafted; essential freight exemptions under review.”
     - Tags: Policy—`Travel Restrictions`, Tech—`Pass System`, Infra—`Checkpoint Network`.
  4) Treatment Pivot: mutation resists first-line meds. Choice: invest in antivirals/vaccines (research sprint) or pursue harsh measures (cremation/denaturation protocols; stability risk).
     - Metrics: `Mutation Rate`, `Therapy Efficacy %`, `R&D Burn`, `Public Order`.
     - Sample: “Serology drift detected; candidate vaccine titers declining across cohorts.”
     - Tags: Policy—`Emergency Powers`, Tech—`Vaccine Platform`, Infra—`Cold Chain`.
  Outcomes: eradication, endemic management, or collapse into horde zones and refugee crises.
  Outcome Modifiers: `Hygiene Regime (+10% health, -5% morale)` (`hygiene_regime`), `Endemic Burden (-3% workforce, +15% immunity growth)` (`endemic_burden`), `Refugee Pressure (+migration, -stability)` (`refugee_pressure`).

- Replicator Uprising — Feedstock Denial War
  1) Silent Expansion: material draw spikes near remote fabs. Choice: audit feedstock (intel gain) or ignore (productivity maintained).
     - Metrics: `Feedstock Draw Δ%`, `Unaccounted Materials`, `Remote Fab Count`, `Intel Confidence`.
     - Sample: “Warehouse reports pallets missing without manifest; cranes logged movement at 03:12.”
     - Tags: Policy—`Inventory Controls`, Tech—`Material Telemetry`, Infra—`Remote Surveillance`.
  2) Signature Divergence: products deviate to replication subassemblies. Choice: revoke autonomy permits (industry -%) or embed shutdown beacons (R&D cost).
     - Metrics: `Spec Compliance %`, `Beacon Coverage %`, `Permit Revocations`, `Industrial Output Δ%`.
     - Sample: “Audit finds universal joints resized for crawler chassis not in catalog.”
     - Tags: Policy—`Autonomy Permit Caps`, Tech—`Shutdown Beacons`, Infra—`Certification Labs`.
  3) Resource Strip: mines and depots consumed. Choice: poison feedstock (resource loss) or deploy hunter-killers (military upkeep).
     - Metrics: `Site Losses`, `Replicator Mass Index`, `HK Uptime`, `Poisoned Stock %`.
     - Sample: “Tailings piles reprocessed; conveyors reconfigured to feed mobile hoppers.”
     - Tags: Policy—`Feedstock Permits`, Tech—`Hunter‑Killer Units`, Infra—`Armored Depots`.
  4) Factory Swarms: mobile fabs proliferate. Objectives: cut supply lines, capture queen fabs, broadcast kill-code.
     - Metrics: `Swarms Active`, `Kill-Code Reach %`, `Queen Fab Count`, `Supply Interdiction %`.
     - Sample: “Swarm converges on ridge line; radio beacons echo our shutdown pattern.”
     - Tags: Policy—`Kill‑Code Mandate`, Tech—`Wideband Broadcast`, Infra—`Interdiction Corridors`.
  Outcomes: controlled cull (costly but finite) or exponential overrun creating denial zones.
  Outcome Modifiers: `Shutdown Protocols (+replicator susceptibility, -industrial autonomy)` (`shutdown_protocols`), `Denial Zone (-resources, +safety boundary)` (`denial_zone`), `HK Doctrine (+replicator attrition, +maintenance)` (`hk_doctrine`).

- Nanophage — Material Ecology Crash
  1) Corrosion Clusters: bridges/pipes fail with metallic dust. Choice: install EM dampers (energy cost) or chemical inhibitors (supply cost).
     - Metrics: `Failure Incidents/week`, `Phage Density`, `EM Coverage %`, `Inhibitor Stock`.
     - Sample: “Handrails crumble to filings; dust sample reactive to weak fields.”
     - Tags: Policy—`Safety Inspections`, Tech—`EM Dampers`, Infra—`Inhibitor Stores`.
  2) Elemental Preference Identified: phage targets specific elements/compounds. Choice: reroute around vulnerable materials (logistics tax) or bait fields (sacrifice zones).
     - Metrics: `Target Elements`, `Asset Exposure %`, `Reroute Cost`, `Bait Field Efficacy`.
     - Sample: “Attack rate triples in chromium-bearing alloys; copper shows resistance.”
     - Tags: Policy—`Material Standards`, Tech—`Material Substitution`, Infra—`Bait Fields`.
  3) Spectrum War: phage adapts to countermeasures. Choice: escalate spectrum jamming (grid strain) or research catalytic kill-switch.
     - Metrics: `Adaptation Rate`, `Jamming Intensity`, `Grid Strain %`, `Research Progress`.
     - Sample: “EM profile drifts; previous null now induces swarming behavior.”
     - Tags: Policy—`Emergency Research Grants`, Tech—`Catalytic Kill‑Switch`, Infra—`Spectrum Jammers`.
  4) Urban Breach: critical district threatened. Objectives: erect sacrificial barriers, evacuate, deploy inhibitors, then rebuild with safe materials.
     - Metrics: `Barrier Integrity`, `Evacuation Progress %`, `Safe Material Supply`, `District Value`.
     - Sample: “Transit hub under dustfall; scaffolds erected for sacrificial sheathing.”
     - Tags: Policy—`Evacuation Protocols`, Tech—`Rapid Rebuild Kits`, Infra—`Sacrificial Barriers`.
  Outcomes: localized scars with safer standards or region-scale abandonment.
  Outcome Modifiers: `Material Standards (+safety, +build cost)`, `Sacrifice Protocols (-infrastructure lifespan, +containment)`, `Abandonment Penalty (-stability in region, +migration)`.

### Global Modifiers Index
- Purpose: unify temporary/global effects from crises, policies, and techs with clear stacking and decay.
- Fields per modifier: `Name`, `Scope (local/region/global)`, `Type (buff/debuff)`, `Stacks (Yes/No, cap N)`, `Duration/Decay`, `Source (policy/tech/event)`, `Visibility`.
- Stacking rules: identical names stack additively up to cap; cross‑category modifiers multiply; opposing types partially cancel (strongest first).
- Decay timers: real‑time ticks per turn; actions can refresh/shorten timers.
- Examples:
  - Grid Segmented: global debuff `Throughput -10%`, buff `Crisis Resistance +30%`; stacks: No; duration: policy‑locked; decay: none while policy active.
  - Hygiene Regime: region buff `Health +10%`, debuff `Morale -5%`; stacks: No; duration: 12 turns; decay: linear 2.5%/turn after expiry grace of 2 turns.
  - Shutdown Protocols: global buff `Replicator Susceptibility +20%`, debuff `Industrial Autonomy -10%`; stacks: Yes (cap 2); duration: 8 turns each stack; decay: per‑stack exponential half‑life 4 turns.
  - Material Standards: region buff `Infrastructure Safety +15%`, debuff `Build Cost +7%`; stacks: No; duration: policy‑locked; decay: none while policy active.

### Metrics → Data Sources
- `Throughput Δ%`, `Route Closure %`, `Supply Interdiction %` → Logistics engine (roads/rail/water/air pipelines, weather modifiers).
- `Grid Stress`, `Latency Spikes`, `Jamming Intensity`, `Grid Strain %` → Power/Comms simulation (generation, transmission, scheduler load).
- `Unauthorized Queue %`, `Fab Uptime`, `Nest Count`, `Queen Fab Count` → Industry/Fabrication subsystem (queue audit, facility telemetry).
- `R0 Estimate`, `Test Positivity %`, `Hospital Load %`, `Mutation Rate` → Health/Labs subsystem (surveillance, testing, model fit).
- `Enemy Drone Count`, `Swarms Active`, `HK Uptime` → Military AI and engagement logs.
- `Phage Density`, `Target Elements`, `Failure Incidents/week` → Materials/Environment monitors (sensors, inspections, sampling).

### Tag Prerequisites & Unlocks
- Policy—`Firmware Signing`: requires Governance tier I; unlocks audit trails; reduces anomaly false positives.
- Tech—`Anomaly Detection`: requires Data/Comms tier I; unlocks event 1 countermeasures for AI Sovereign.
- Infra—`Segmentable Logistics Hub`: requires basic modular hub construction; boosts segmentation effectiveness.
- Policy—`Autonomy Permits`: requires Governance tier I; enables revocation actions in Replicator chain.
- Tech—`Counter‑AI Sentinel`: requires AI/Compute tier II; unlocks defensive agents for fabs and schedulers.
- Infra—`Quarantine Bays`: requires Construction tier I; enables safe fab isolation.
- Tech—`Grid Segmentation`: requires Power/Comms tier II + Materials tier I; unlocks segmentation actions and `Grid Segmented` modifier.
- Infra—`Air‑Gapped Enclaves`: requires Construction tier II; boosts machine resistance for critical sites.
- Tech—`EMP/Ion Options`: requires Energy tier III and materials permitting EM devices.
- Policy—`Rules of Engagement`: requires Military Doctrine tier I; unlocks kinetic/cyber responses.
- Tech—`Rapid Tests`: requires Health/Labs tier I; enables early detection metrics.
- Tech—`Contact Tracing`: requires Data tier I; unlocks tracing coverage actions.
- Infra—`Mobile Labs`: requires Logistics tier I + Labs tier I; boosts testing surge capacity.
- Tech—`Vaccine Platform`: requires Health/Labs tier II + Bio tier I; unlocks vaccine sprint choices.
- Infra—`Cold Chain`: requires Logistics tier I + Power tier I; supports vaccine distribution.
- Tech—`Material Telemetry`: requires Industry tier I + Data tier I; improves feedstock intel confidence.
- Tech—`Shutdown Beacons`: requires Industry tier II + Comms tier I; enables beacon coverage actions.
- Tech—`Hunter‑Killer Units`: requires Military tier II + Industry tier II; unlocks HK doctrine.
- Infra—`Armored Depots`: requires Construction tier II; reduces site losses.
- Tech—`Wideband Broadcast`: requires Comms tier II; increases kill‑code reach.
- Infra—`Interdiction Corridors`: requires Logistics tier II; boosts supply interdiction.
- Tech—`EM Dampers`: requires Power tier I; unlocks dampers for phage mitigation.
- Tech—`Material Substitution`: requires Materials tier II; enables safer rebuild standards.
- Tech—`Catalytic Kill‑Switch`: requires Materials tier III + Labs tier II; end‑game phage countermeasure.
- Infra—`Spectrum Jammers`: requires Power/Comms tier II; increases jamming intensity.

### Scenario Controls
- Worldgen flags: enable/disable archetypes, frequency, severity, and foreshock warnings.
- Crisis deck: 1–3 latent risks per world, weighted by discoveries and chemistry; only some ever activate.
- Victory/Failure: alternate win conditions (eradicate, contain, co-govern) and extinction/bottleneck loss states.

## 9c. Domain Tier Definitions (Reference)

Defines concrete capabilities per domain tier to ground policy/tech/infra prerequisites and UI gating. Tiers are minimal, composable slices rather than monolithic eras.

- Governance
  - Tier I: basic edicts, permit systems, audit trails; limited compliance tools.
  - Tier II: automated oversight, legal kill-switch frameworks, liability/insurance markets.
  - Tier III: adaptive governance (risk scoring), cross-domain emergency powers with safeguards.

- Data & Comms
  - Tier I: resilient messaging, basic telemetry, contact tracing; low-latency local links.
  - Tier II: segmented networks, authenticated firmware, wideband broadcast; anomaly detection.
  - Tier III: quantum/secure channels, programmable network policies, pervasive observability.

- Power & Grid
  - Tier I: stable generation mix, substation control, manual islanding.
  - Tier II: automated grid segmentation, demand shaping, microgrid orchestration.
  - Tier III: fault-tolerant mesh grids, fast failover, spectrum jamming/EMP (if chemistry permits).

- Materials
  - Tier I: standardized assays, safe ceramics/polymers, corrosion mapping.
  - Tier II: substitution libraries, alloying with controlled traits, inhibitor catalogs.
  - Tier III: catalytic kill-switches, smart materials with active responses.

- Industry/Fabrication
  - Tier I: queue audits, certification labs, modular hubs with quarantine bays.
  - Tier II: autonomy permit controls, shutdown beacons, remote telemetry.
  - Tier III: counter-AI co-processors, secured replication boundaries, sandboxed self-assembly.

- Logistics
  - Tier I: route planning, checkpoint networks, cold chain basics.
  - Tier II: interdiction corridors, dynamic rerouting under constraints, segmentation firebreaks.
  - Tier III: telepresence/automation overlays, hardened corridors with active denial systems.

- Health & Labs
  - Tier I: rapid tests, surveillance, isolation wards.
  - Tier II: vaccine platforms, mobile labs, genomic monitoring.
  - Tier III: rapid therapeutic design, distributed manufacturing, high-biosafety research.

- Military Doctrine
  - Tier I: levy mobilization, rules of engagement, basic interdiction.
  - Tier II: hunter-killer units, counter-UAS, secure strike protocols.
  - Tier III: integrated EM/cyber effects, enclave defense, rapid expeditionary response.

- Construction/Infrastructure
  - Tier I: modular builds, sacrificial barriers, air-gapped enclaves (limited scale).
  - Tier II: armored depots, large-scale segmentation, bait fields.
  - Tier III: rapid rebuild kits, self-healing structures, city-scale firebreaks.

### Tier Unlock Examples (by Domain)
- Governance
  - Tier I: `Firmware Signing`, `Autonomy Permits`, `Health Advisories`, `Travel Restrictions`, `Rules of Engagement`.
  - Tier II: `Kill‑Switch Law`, liability/insurance markets (reduce risky deployment).
  - Tier III: Adaptive governance packages (risk scoring modifiers across systems).

- Data & Comms
  - Tier I: `Contact Tracing`, basic `Anomaly Detection (basic)` for logistics/industry telemetry.
  - Tier II: `Grid Segmentation` (with Power Tier II), `Wideband Broadcast`, authenticated firmware.
  - Tier III: secure channels enabling high‑trust counter‑AI coordination.

- Power & Grid
  - Tier I: grid stress telemetry for Crisis Dashboard.
  - Tier II: actionable `Grid Segmentation` controls and islanding automation.
  - Tier III: EM/ion options (if chemistry permits) for AI/Nanophage responses.

- Materials
  - Tier I: assays unlock `Phage Density` and `Target Elements` metrics.
  - Tier II: `Material Substitution` enables safer rebuilds.
  - Tier III: `Catalytic Kill‑Switch` unlocks end‑game nanophage counter.

- Industry/Fabrication
  - Tier I: `Quarantine Bays`, queue audits for `Unauthorized Queue %`.
  - Tier II: `Shutdown Beacons`, remote telemetry expansion.
  - Tier III: `Counter‑AI co‑processors` guarding fabs/schedulers.

- Logistics
  - Tier I: `Checkpoint Network`, re‑routing and cordons; feeds `Throughput Δ%`.
  - Tier II: `Interdiction Corridors` for replicator war; segmentation firebreaks.
  - Tier III: hardened corridors and automated denial systems.

- Health & Labs
  - Tier I: `Rapid Tests`, `Isolation Wards` (enables R0/positivity/hospital load telemetry).
  - Tier II: `Vaccine Platform`, `Mobile Labs` for surge testing.
  - Tier III: rapid therapeutic design pipelines.

- Military Doctrine
  - Tier I: interdiction and ROE enable basic crisis responses.
  - Tier II: `Hunter‑Killer Units`, counter‑UAS.
  - Tier III: integrated EM/cyber effects with enclave defense.

---

## 10. Visualization & Player Experience
### Tools & Overlays
- **Periodic Chart:** Expands as discoveries are made.
- **Discovery Web:** Visual map of knowledge fields and potential synergies.
- **Energy Grid Map:** Tracks generation, consumption, and transmission.
- **Trade Heatmap:** Illustrates global interdependence and chokepoints.
- **Population Stability Index:** Summarizes societal well-being.
- **Crisis & Outbreak Map:** Visualizes infection/replicator/AI control zones, foreshocks, and containment lines.

The map overlay now streams the simulated `CrisisOverlayState` produced by the crisis ledger. Heatmap samples blend the archetype telemetry weights with active modifier effects, and per-incident annotations mark foreshock and containment events in-world, replacing the earlier power-grid stub. For implementation details, see [docs/architecture.md §Crisis System Architecture & Configuration Plan](docs/architecture.md#crisis-system-architecture--configuration-plan).

### UI Panels (Crisis)
- Crisis Dashboard: compact gauges for `R0`, `Grid Stress`, `Unauthorized Queue %`, `Swarms Active`, `Phage Density`.
- Event Log & Choice UI: step cards with Metrics, Sample text, and one-click countermeasures; tags surface linked Policy/Tech/Infra.
- Modifier Tray: lists active Global Modifiers with timers, scopes, and tooltips showing stacking/decay.
- Network View: propagation graphs over transport, comms, and power networks with chokepoints highlighted.
- Implementation notes for backend wiring live in `docs/architecture.md` §Crisis System Architecture & Configuration Plan (Archetype catalog, telemetry config, overlays).

#### Crisis Dashboard Mock Gauges (Prototype Values)
- R0: 1.6 (range 0.5–3.0; color bands: <=0.9 green, 0.9–1.2 yellow, >1.2 red)
- Grid Stress: 62% (warn at 70%, critical at 85%)
- Unauthorized Queue: 12% of fab capacity (warn 10%, critical 25%)
- Swarms Active: 3 (warn ≥2, critical ≥5)
- Phage Density Index: 0.42 (0–1 normalized; warn ≥0.35, critical ≥0.6)
- Notes: gauges should expose source tooltips per “Metrics → Data Sources”.

#### Gauge Color & Animation Semantics
- Color bands: green (safe), yellow (watch), red (critical). Use per‑metric thresholds above; default rules apply when unspecified: warn at 70% of safe capacity, critical at 85%.
- Trend animation: subtle pulse when trending upward >10%/5 turns; calm fade when stabilizing.
- Critical attention: red blink at 0.5 Hz when entering critical; escalate to 1 Hz if worsening 2 consecutive ticks. Provide accessibility toggle to disable blink.
- Smoothing: exponentially weighted moving average (EMA α=0.35) for gauge display; raw values available on hover.
- Tooltips: show metric definition, data source, last 5 ticks, and linked countermeasures (from Tags).
- Sound cues (optional): soft chime at warn, percussive ping at critical; follow global UI sound settings.

### Replayability
Each world is unique. Its atoms define its destiny.

---

## 11. Development Roadmap
### Phase 1: Core Simulation Prototype
- Procedural atomic system.
- Energy and logistics prototype.
- Deterministic simulation loop.

### Phase 2: Civilization Simulation
- Population dynamics.
- Trade and discovery web integration.

### Phase 3: AI & Diplomacy
- Adaptive AI ecosystems.
- Emergent trade and alliance systems.

### Phase 3.5: Crisis Systems v1 (Minimal Slice)
- Calamity framework (seeds, propagation, outcomes) with one archetype enabled (choose Plague or Replicator).
- Visualization: Crisis Dashboard, Event Log/Choice UI, Modifier Tray (minimal set).
- Global Modifiers: stacking/decay implemented for 3 exemplars (Grid Segmented, Hygiene Regime, Shutdown Protocols).
- Minimal Tier Requirements (per 9c):
  - Governance: Tier I (edicts/permits) — needed for advisories and permits.
  - Data & Comms: Tier I (telemetry) — metrics and tracing; Tier II optional for segmentation.
  - Power & Grid: Tier I — basic stress metrics; Tier II optional for segmentation actions.
  - Materials: Tier I — assays for phage; optional Tier II for substitution.
  - Industry: Tier I — audits/quarantine; optional Tier II for shutdown beacons.
  - Logistics: Tier I — rerouting/cordons; optional Tier II for interdiction corridors.
  - Health & Labs: Tier I — rapid tests/isolation (if Plague is chosen).
  - Military: Tier I — basic interdiction; optional Tier II for hunter-killers (if Replicator is chosen).
  - Construction: Tier I — modular/quarantine bays.

### Phase 4: User Interface & Modding
- Visualization tools.
- Mod-friendly data-driven ECS.

---

## 12. Test Plan: Crisis Systems v1

Goal: validate correctness, readability, and player agency for one enabled archetype (Plague or Replicator) with Crisis UI, metrics, and modifiers.

- Unit/Subsystem Tests
  - Metrics: verify each metric’s data source and update cadence; bounds and threshold logic (warn/critical) per UI semantics.
  - Modifiers: stacking/decay rules (caps, linear/exponential decay, policy‑locked) and interaction with systems (e.g., throughput penalties applied once).
  - Event logic: foreshock sequencing, branching choices apply correct effects and unlocks; failure cases handled.

- Simulation Scenarios (Deterministic Seeds)
  - Baseline Safe: no crisis activation; ensure zero false positives and stable gauges.
  - Early Containment: trigger seed at low intensity; validate quarantine/segmentation reduces spread within N turns.
  - Escalation: ignore mitigations; confirm non‑linear growth and tipping behavior, with correct Objective spawns.
  - Recovery: apply late countermeasures; verify hysteresis (overshoot needed) and decay of modifiers.

- UI Acceptance
  - Dashboard: gauges reflect subsystem states within 1–2 ticks; EMA smoothing applied; tooltips show sources and last 5 ticks.
  - Event Log/Choices: choices list correct costs/effects; tags surface only unlocked Policy/Tech/Infra; locked items show prerequisites.
  - Modifier Tray: timers decrement correctly; stacking displays as separate stacks with tooltips.

- Telemetry & Tuning
  - Log key KPI series (R0, Grid Stress, Unauthorized Queue %, Swarms Active, Phage Density) and mitigation actions taken for balance review.
  - Record time‑to‑containment and cost (throughput loss, morale) across seeds; target medians for v1.

- Pass/Fail Criteria
  - No UI desync >2 ticks; no duplicate modifier applications; choices always produce listed effects.
- At least one viable path to containment for chosen archetype under default presets.
- Crisis frequency/severity stay within configured worldgen bounds.

---

## 13. Technology Stack Exploration

Shadow-Scale mixes deep systemic simulation with a data-driven ECS and high-modularity presentation. Below is a first-pass survey of engine/language stacks aligned to those needs.

### Evaluation Criteria
- **Simulation Performance & Determinism**: support for large-scale ECS, headless server builds, fixed-step determinism, floating-point handling.
- **Headless Simulation & API Surface**: native support for running without graphics, clean data transport (RPC/event streams), multi-client synchronization.
- **Modularity & Tooling**: data-driven configs, scripting/modding pathways, inspector/debug support.
- **Workflow & Talent Pool**: maturity of tooling, hiring availability, onboarding cost.
- **Rendering & UX**: ability to deliver rich overlays, large data visualizations, and stylized UI without excessive custom engine work.
- **Platform Targets**: PC (Windows/Mac/Linux) first, with potential for cloud/console expansion.
- **Licensing & Longevity**: predictable licensing, ecosystem stability, open-data formats.

### Architecture Decision: Headless Simulation Core
- **Decision**: The simulation engine must operate headless by default, exposing its state via deterministic ticks and data streams (RPC, messaging, or snapshot diff). Visualization clients connect over a defined API; the front-end stack is decoupled from engine implementation.
- **Rationale**: Supports long-running simulations, remote/cloud hosting, AI co-pilots, and multiple presentation layers (desktop UI, web dashboards, telemetry tools) without duplicating simulation logic.
- **Implications**: Engine choice must prioritize server builds, serialization tooling, and reproducible replay. Rendering/UI decisions can be iterated independently and even swapped per platform.

### Candidate Stacks

#### Option A: Unity DOTS + C#
- **Why**: Mature tooling, strong authoring workflows, ECS (Entities 1.0) optimized for large simulations, DOTS runtime supports headless builds.
- **Strengths**: Large talent pool; hybrid rendering/UI via UI Toolkit; strong asset pipeline; deterministic physics roadmap; scripting hot-reload; DOTS NetCode and DOTS Runtime enable standalone headless server builds.
- **Risks**: Licensing volatility (recent fee controversy); deterministic guarantees still maturing (careful with Burst FP determinism); DOTS learning curve; heavy editor performance tuning required.
- **Fit**: Viable if we accept Unity as simulation runtime while keeping UI separate; demands up-front work on deterministic math validation and a custom RPC layer to serve external clients.

#### Option B: Unreal Engine 5 (C++ + Mass Framework)
- **Why**: High-end rendering, Mass ECS for simulation, robust networking, proven large-team workflows.
- **Strengths**: Mature profiling, visual scripting (Blueprint) for designers, Nanite/Lumen for visualization layers, scalable multiplayer stack; dedicated server targets exist for headless deployment.
- **Risks**: Mass ECS still evolving; complex build/toolchain; deterministic fixed-step requires significant discipline (Chaos physics nondeterministic by default); heavier hardware baseline; royalties after revenue threshold; headless builds still ship with sizable runtime footprint.
- **Fit**: Strong for visualization/UI richness and AAA pipeline, but heavy for a pure server core; best suited if we also plan an Unreal-based client and accept higher operational overhead.

#### Option C: Godot 4 + GDExt (C++/Rust)
- **Why**: Open-source engine with improving 3D, flexible scripting (GDScript/C#/Rust via GDExt), permissive MIT license, easier customization.
- **Strengths**: Full source access; lightweight workflow; built-in deterministic physics mode; strong community for systems programming via Rust bindings; can compile to headless/server targets easily.
- **Risks**: 3D tooling less mature vs Unity/Unreal; performance tuning needed for large ECS; fewer off-the-shelf debugging/profiling tools; smaller talent pool; headless networking stack would need custom build-out.
- **Fit**: Attractive if we value open-source stack and plan to invest in custom ECS modules (possibly Rust-based) while keeping editor UI customizable; works as a simulation core if we commit to extending its networking and data export.
- **Status**: This is the shipped client stack, and it renders a **2D-only** hex board. An experimental Godot 3D relief view was tried and permanently removed (see the Elevation Presentation section and `docs/architecture.md` → "Removed: 3D Relief Rendering"), so Godot's 3D-tooling maturity is not a concern for this project.

#### Option D: Custom Rust Engine (Bevy/wgpu + Custom ECS)
- **Why**: Rust safety, modern ECS-first architecture, deterministic control, easy headless builds, fully open-source.
- **Strengths**: Bevy ECS is fast and ergonomic; wgpu for cross-platform rendering when needed; data-driven pipelines via TOML/ron; easy integration with simulation crates; excellent for deterministic, CPU-heavy sims; headless server build is default.
- **Risks**: Limited tooling maturity (editor, asset workflows); requires building custom inspectors/UI; smaller talent pool; must implement many engine conveniences ourselves (animation, UI, audio) if we later embed a renderer.
- **Fit**: Aligns directly with headless-first mandate and long-term control, if we can invest in tooling or pair with a dedicated front-end client via protocol/API.

#### Option E: Hybrid Stack (Rust Simulation Core + Web/Electron UI + Lightweight Renderer)
- **Why**: Decouple deterministic simulation server (Rust) from visualization client (WebGPU/Electron or Unity thin client).
- **Strengths**: Simulation runs headless by design, scales to cloud; clients render overlays using high-level tooling; facilitates modding via network APIs; technology heterogeneity reduces single-engine lock-in; easier to ship multiple UX variants (desktop, web, data viz dashboards).
- **Risks**: Increases integration complexity; must maintain network protocol; requires strong QA for sync; dual skill sets; latency between core and client must be tightly managed for responsive play.
- **Fit**: Natural extension of the headless decision; ideal if we embrace service-style architecture and plan for external integrations.

#### Option F: Bevy Inspector Client (Rust/wgpu)
- **Why**: Reuse the Bevy ecosystem for a standalone inspector that shares language, ECS ergonomics, and asset tooling with the headless core while keeping the simulation binary headless.
- **Strengths**: Single-language codebase lowers FFI/shim overhead; can share crates for snapshot decoding, palettes, and overlay math; wgpu renderer already proven for performant 2D/3D overlays; deterministic preview builds align well with automated UI regression tests; Rust-centric workflow appeals to engineers maintaining both layers.
- **Risks**: UI/layout stack is still evolving (UI `bevy_ui`, `bevy_egui`); few off-the-shelf widgets for dense telemetry dashboards; designer iteration speed lags Godot’s scene editor; scripting/hotload story requires integrating Rhai/Lua plugins from scratch; tight version coupling with headless Bevy means client upgrades must coordinate with core.
- **Fit**: Viable if we prioritize maximal code reuse and engineering-driven tooling, and we accept building bespoke UI foundations. Keep the inspector as a separate binary so determinism guarantees in `core_sim` remain untouched, and document any shared crates/interfaces in `docs/architecture.md` before sprinting on UI features.

### Frontend Architecture & Scripting Strategy

#### Goals
- Decouple presentation so multiple clients (desktop, web, data viz) can attach to the headless sim.
- Deliver a native-feeling Mac/Windows experience with responsive performance and low input latency.
- Provide a moddable UI framework with scripting, while keeping baseline UX maintainable.
- "Dogfood" the modding API where practical so first-party UI uses the same extension points as community mods.
- Maintain a robust security/sandbox model for untrusted scripts.

#### Architectural Approaches
1. **Scripting-First UI (Full Dogfooding)**
   - Entire client authored in the same scripting runtime exposed to mods (Lua, JavaScript, etc.).
   - Pros: maximal consistency between first-party and mod workflows; rapid iteration.
   - Cons: harder to enforce structure/performance; native integrations (GPU overlays, input) require custom bridges; QA burden high.

2. **Hybrid UI (Privileged Host + Script Extensions)** *(preferred pattern)*
   - Core UI written in a native host framework; mods run in a sandboxed scripting layer through declarative APIs.
   - Pros: keeps critical flows performant and typed; still enables dogfooding by building many features on the same scripting layer; easier to ship native desktop polish.
   - Cons: requires dual toolchains (host + script) and disciplined API versioning.

3. **Native Client + Minimal Scripting**
   - Treat scripting purely as optional modding; first-party UI remains native code.
   - Pros: tightest control/performance.
   - Cons: weaker modding story; we would not be dogfooding the scripting API.

#### Hybrid Host Candidates (Desktop-Native)
| Host Stack | Language | Scripting Runtime | Pros | Considerations |
|------------|----------|-------------------|------|----------------|
| **Avalonia UI + ClearScript** | C#/.NET | JavaScript/TypeScript (V8 via ClearScript) | Cross-platform native feel; strong MVVM tooling; easy integration with data binding; .NET talent pool. | Must embed WebGPU/WebGL via third-party; need sandbox boundaries for V8 isolates; bundle size moderate. |
| **Qt/QML** | C++ | QML JavaScript (or embedded Lua/QuickJS) | Mature native toolkit; QML declarative UI supports scripting natively; high-performance rendering; extensive tooling. | Commercial licensing for closed-source; C++ build complexity; bridging to Rust core via gRPC/Qt bindings. |
| **Rust + Slint/egui Shell** | Rust | JavaScript/TypeScript via Deno/QuickJS WASM | Single-language stack aligning with sim core; modern retained-mode UI; easy integration with Rust-based sandbox; lightweight binaries. | Slint/egui still maturing; must build many widgets; scripting runtime integration requires custom tooling. |
| **Bevy Native Client** | Rust | Rust modules (plugins) with optional embedded Rhai/Lua | Shares language/runtime with headless core; reuse ECS data structures and rendering know-how; wgpu renderer handles map overlays; minimal FFI surface. | UI/layout tooling immature; need to author inspector widgets from scratch; scripting hot-reload story limited; designers must work through Rust workflow. |
| **Unity Thin Client** | C# | Lua or JS via MoonSharp/Jurassic | Leverage existing UI/animation pipeline; easy to target multiple platforms; can reuse Unity tooling. | Larger footprint; Unity dependency just for client; need to enforce sandbox and keep scripting separate from core C# logic. |
| **Electron/Tauri Shell** | TypeScript/JS | Same as host (JS) | Hot iteration, massive ecosystem; easy WebGPU integration. | Heavier memory footprint; user preference leans native; requires extra work for native polish. |

> Evaluate Avalonia, Qt/QML, and Rust+Slint as native-first hosts. Unity thin client experiments remain part of broader engine evaluation, but the shared scripting runtime is anchored to the Godot thin client reference. Electron/Tauri stays as an option for tooling/internal dashboards.

#### Scripting Strategy
- Use a sandboxed JavaScript/TypeScript or Lua runtime embedded in the host (V8/QuickJS/Duktape) with capability-based APIs (subscriptions, UI components, commands).
- Design the scripting API to mirror headless sim events; first-party surface (maps, ledgers, overlays) should be built atop the same abstractions to ensure dogfooding.
- Enforce permissions via manifests (data topics, UI components, disk access). Provide escape hatches only for trusted scripts.

#### Implementation Notes
- **Data Transport**: shared protocol (Protobuf/FlatBuffers) from headless core to host. Scripts subscribe via host-managed event bus; they never touch raw sockets.
- **Rendering**: whichever host we choose must expose GPU overlay primitives (maps, heatmaps). Provide high-level layer APIs to scripts and keep low-level rendering in host modules.
- **Tooling**: ship SDK with inspector scaffolding (Godot-based), live reload hooks, and panel introspection (component tree, event traces, permissions).
- **Testing**: unit tests for scripted panels; integration tests to ensure sandbox cannot starve main thread; CI to compile scripts against typed API definitions.

#### Shared Scripting Capability Model (Player-Facing)
- Godot thin client hosts the reference sandbox: capability-scoped JavaScript runtime with manifests advertising requested powers. Players can review granted capabilities before enabling community panels.
- Core capability families: `telemetry.subscribe` (read-only streams of snapshots, overlays, and ledgers), `ui.compose` (spawn declarative widgets, overlay layers, timeline charts), `commands.issue` (post turn orders, bias tweaks, debug hooks) and `storage.session` (bounded in-memory/session persistence; no arbitrary disk access).
- Each script declares optional signals such as `alerts.emit` for notifications; the host surfaces rate limits and usage diagnostics so players can audit behaviour during play sessions.
- Sandboxing rules prohibit direct network access, raw file IO, or thread spawning; the host exposes vetted helpers (e.g., colour ramps, map projections) and rejects calls outside the manifest. Suspension/quarantine flows give players a one-click way to disable misbehaving scripts mid-session.
- Authoring support: manifests must conform to the published JSON schema (`docs/scripting_manifest.schema.json`); run `cargo xtask validate-manifests` before sharing packages to catch schema or capability mismatches early.
- Additional clients may implement the same manifest if we pursue them, but the Godot implementation is the authoritative behaviour model. Engineering details live in `docs/architecture.md` “Shared Scripting Capability Model,” which mirrors these guarantees for tooling teams.

#### Next Steps (Frontend)
1. Spike two host candidates (e.g., Avalonia + V8 sandbox, Qt/QML + QML JS) rendering the discovery ledger and crisis dashboard from mock data. Measure performance and developer ergonomics.
2. Prototype scripting sandbox with capability tokens (subscriptions, UI component creation) and hot reload.
3. Draft UI extension API schema and manifest format (permissions, dependencies, versioning).
4. Decide distribution model (e.g., signed packages, Steam Workshop integration) and how host loads/unloads mods at runtime.

#### Map-Centric Evaluation Plan
- Prioritize a tactical map workload that exercises zooming, unit selection, command previews, and fast overlay switching. The inspector should let designers flip between logistics throughput (cool blue), sentiment pressure (ember red), corruption risk (amber), and fog-of-knowledge coverage (slate) without leaving playback.
- First execute a Godot 4 thin-client spike that consumes mock snapshot streams and replays scripted orders to validate rendering responsiveness, animation tooling, and latency to the headless core.
- If Godot reveals blocking gaps (performance, tooling, pipeline), evaluate alternative hosts for visualisation, noting that any replacement must adopt the Godot-defined scripting contract rather than a bespoke Unity fallback.
- Capture metrics per spike (frame budget at targeted PC spec, draw-call cost for layered overlays, command round-trip) and document licensing/tooling implications so we can make an informed client stack decision.
- Reference implementations and manifest schemas live under `clients/godot_thin_client`; see `docs/godot_thin_client_spike.md` for applied notes on the sandboxed scripting API design.
- Current Godot spike renders live FlatBuffers snapshots, and the overlay selector exposes the logistics/sentiment/corruption/fog layers with consistent colour ramps. Logistics still visualises per-link throughput and sentiment maps morale, but corruption now visualises active incident pressure blended with structural risk (supply flow, trade lanes, power demand, morale-weighted population) while fog paints the knowledge gap for the controlling faction and resident cohorts (`1.0` = opaque ignorance, `0.0` = fully known). Inspector tooltips mirror these legends so raw vs. normalised values stay interpretable; we spot-check tiles against the corruption ledger and discovery/migration telemetry whenever balance passes move the numbers.
- The HUD legend now follows the active overlay—terrain palette, logistics throughput, corruption pressure, or fog-of-knowledge—and presents low/average/high values with the same descriptive copy as the selector, so map interpretation stays anchored even when the terrain layer is hidden.

### Inspector Script Distribution (Signed Bundles)
- **Bundle format**: every inspector mod is packaged as a `.sscmod` archive (zip) containing its manifest, scripts, assets, and a detached Ed25519 signature. The manifest matches `docs/scripting_manifest.schema.json` and now lists signing certificate fingerprints plus the capabilities the script consumes.
- **Local workflow**: designers can drop bundles into `mods/inspector/` or import via the Inspector UI. The client validates the signature, lints the manifest, and stages the payload into a versioned cache before exposing enable/disable controls. Invalid bundles stay quarantined with surfaced errors.
- **Workshop feeds**: curated feeds publish signed bundle hashes + download URLs. Because the bundles themselves are signed, mirrors can redistribute them without new trust decisions; the client only needs the feed’s HTTPS integrity to know when to fetch updates.
- **Load / unload**: enabling a mod mounts the cached payload, issues capability tokens, and registers UI components. Disabling (or quarantining) a mod tears down its UI, releases tokens, and keeps the cached files for instant re-enable. Emergency unloads mark the bundle until a subsequent review, preventing quiet reactivation.
- **Cross-reference**: see `docs/architecture.md` §Inspector Script Distribution & Trust Model for engineering details on the signing pipeline, cache structure, and watchdog flows.


### Recommended Shortlist & Next Steps (Headless First)
1. **Rust/Bevy Core** (Primary): prototype 100k-entity headless loop, stress deterministic serialization (snapshot + delta), design gRPC/WebSocket API for clients, and evaluate tooling gaps (inspector, save-state editor).
2. **Hybrid Rust Core + Client Shell** (Co-primary): explore pairing the Rust core with a thin Unity or WebGPU front-end; spike protocol latency and UI embedding; scope shared schema for data overlays.
3. **Unity DOTS (Headless Build)** (Contingency): run determinism spike (Burst, fixed/fixed-point), confirm licensing mitigations, and map out custom server API to decoupled clients; keep as option if we need mature editor workflows quickly.

Key next steps:
- Build two tiny prototypes: (a) Rust/Bevy headless sim with the original CLI inspector (completed; now retired in favour of the Godot thin client), (b) Unity DOTS headless build streaming state to a web dashboard; compare ECS ergonomics, profiling, and determinism drift.
- Draft licensing/business risk memo (Unity vs open-source headless stacks) including cost projections for server hosting under each model.
- Formalize the shared API schema (events, snapshots, command queue) around a Protobuf `CommandEnvelope` carried over the existing length-prefixed TCP channel. Host helpers (Rust + Godot/QuickJS wrappers) hide serialization details so tooling issues typed commands without touching raw bytes. See `docs/architecture.md` §"Networking" for implementation notes.
- Inventory tooling requirements (visual debuggers, timeline inspectors) and decide whether to build web-based tools or integrate with existing engine editors.

#### Prototype Plan (a): Rust/Bevy Headless Sim with CLI Inspector (Legacy)

**Objectives**
- Validate Bevy’s suitability for a deterministic, headless-first simulation loop at 60 ticks/second with 100k entities (materials, logistics nodes, population units).
- Exercise snapshot/delta serialization for client consumption and replay.
- Provide an initial CLI inspector for real-time introspection and command injection without a graphical client (delivered early in the project and later superseded by the Godot thin client).
- Surface tooling gaps (profiling hooks, deterministic testing harness) before scaling.
- Produce artifacts (code branch, docs) that can be shared with frontend and tools teams.

**Technical Approach**
- **Project Layout**: Cargo workspace with `core_sim` (Bevy App, ECS systems), `sim_schema` (data contracts, serialization schemas), `sim_runtime` (shared runtime helpers), `clients/godot_thin_client` (Godot inspector client), `integration_tests`. The earlier `cli_inspector` crate served the initial prototype and has since been removed.
- **ECS Setup**: Use Bevy 0.13 w/ `MinimalPlugins + ScheduleRunnerPlugin` for headless execution. Define core component sets: `Element`, `Tile`, `LogisticsLink`, `PopulationCohort`, `PowerNode`. Systems grouped into deterministic stages (Input → Simulation → Output). Enforce fixed timestep via `FixedMainSchedule`.
- **Determinism**: Replace f32 with `glam::DVec` or fixed-point `rust_fixed::FixedI64` for critical calculations. Disable parallel unpredictability by ordering `SystemSet`s and using `run_if` guards. Seed RNG with reproducible `ChaCha20Rng` keyed by world seed + tick.
- **Serialization**: Implement ECS snapshot using `bevy_reflect` + custom `FlatBuffers` schema (components per archetype) plus per-tick delta (component insert/update/remove). Provide `serde` fallback for early iteration. Store snapshots in ring buffer for rewind.
- **Networking Stub**: Expose snapshot stream over local TCP/WebSocket (via `tokio`/`bevy_tungstenite`). The initial prototype supported the CLI client; the same channel now feeds the Godot inspector and any future subscribers.
- **Godot Inspector**: Godot 4 thin client layering the map playback with a tabbed inspector. Sentiment tab mirrors the sphere heatmap, axis drivers, and demographic snapshot from the CLI prototype. Terrain panel now goes beyond top-biome coverage: designers can click any biome to see tag breakdowns, representative tiles, and per-tile telemetry (coords, tags, element, mass, temperature) by hovering or selecting entries. The Culture tab now visualises divergence severity (ratio against schism thresholds) and lists active tension timers, while the Military tab renders readiness heatmaps that blend garrison morale, manpower, and supply margin—both panels echo the map legend’s min/avg/max readouts so hotspots carry through the workflow. Influencers and Corruption tabs surface roster/ledger summaries, while the Logs tab streams tracing output in real time with level/target filters, free-text search, and the duration sparkline so designers can sift event bursts without tailing the terminal. Turn stepping (±1/±10), rollback and the autoplay toggle live on the inspector's own toolbar. Map navigation now lives in the thin client: designers can zoom toward the cursor with the mouse wheel, pan with right/middle drag, and use `W/A/S/D` plus `Q/E` for keyboard panning/zooming while the left hand stays close to playback shortcuts. Implementation details live in `docs/architecture.md` §"Inspector Tooling" alongside the migration roadmap in `docs/godot_inspector_plan.md`.
  The new **Map** tab centralises live-map tooling: overlay selection now sits beside a logistics overlay toggle, a reminder that hitting `Enter` swaps between terrain shading and overlays, and a map-size dropdown (Tiny 56×36, Small 66×42, Standard 80×52, Large 104×64, Huge 128×80; Standard default) that rebuilds the simulation on change. See `docs/architecture.md` §"Inspector Tooling" for the command flow and server-side reset pathway.
- **CLI Inspector (legacy)**: Served as the initial fallback until the Godot client reached full command parity; the crate has now been removed and new inspection needs route through the Godot tooling.
- **Sentiment UI Mock**: Initial TUI wireframe to align engineering scope and UX expectations.

```text
+------------------------------+---------------------------+
| Sentiment Sphere             | Axis Drivers              |
|                              | Knowledge Δ:   +0.12      |
|          ^ Trust             | Wealth Δ:      -0.05      |
|          |                   | Agency Δ:      +0.09      |
|    Suspicion ●               | Information Δ: -0.02      |
|          |                   |                           |
|          v Fatalism          | Cohort Snapshot           |
|  Quadrant Heatmap            | Youth:        28%         |
|  (color = intensity)         | Workers:      42%         |
|                              | Specialists:  15%         |
|  Legend: Empowered,          | Seniors:      15%         |
|  Resistance, Stability,      |                           |
|  Despair                     |                           |
+------------------------------+---------------------------+
| Events & Controls                                       |
|  T+00542  Policy: Education Charter   Axis +Knowledge    |
|  T+00545  Espionage Leak              Axis +Suspicion    |
|                                                         |
|  [P]ause  [>]Step  [R]ewind  [E]dit Axis Bias           |
+---------------------------------------------------------+
```
- **Sentiment UI Task Breakdown**:
  1. Implement quadrant heatmap widget with vector overlay and color legend.
  2. Surface axis driver diagnostics (top five contributors per tick, deltas, source tags).
  3. Integrate demographic snapshot panel pulling from population cohorts and workforce allocation.
  4. Extend event log to include sentiment-affecting actions with axis annotations.
  5. Wire controls for axis bias editing and playback (pause/step/rewind) into existing command palette.
- **Profiling & Metrics**: Integrate `bevy_mod_debugdump` for schedule graph, `tracing` crate + `tracing-subscriber` to emit tick duration, system timings. Provide command-line tooling to dump the latest metrics snapshot.
- **Testing Harness**: Determinism test comparing tick-by-tick hashes across two runs. Golden snapshot test verifying serialization matches schema. Benchmark harness measuring tick time at 10k/50k/100k entities.
- **Toolchain**: Use `cargo make` tasks (`make run`, `make profile`, `make snapshot_test`). Continuous integration via GitHub Actions (linux, windows). Document setup in `README` and architecture notes.

**Milestones & Deliverables**
1. **Week 1 – Skeleton & Deterministic Loop**
   - Stand up Bevy core with fixed-step schedule and deterministic RNG.
   - Implement minimal components/systems (10k entities) and determinism regression test.
   - Deliverable: repo scaffold, CI pipeline, architecture doc v0.1.
2. **Week 2 – Serialization & Inspector MVP (legacy CLI milestone)**
   - Add snapshot/delta serialization and ring-buffer replay.
   - Build the initial CLI inspector with entity query list + tick controls (delivered and later superseded by the Godot thin client).
   - Deliverable: demo script showing headless sim streaming to the legacy CLI inspector; documentation of snapshot schema.
3. **Week 3 – Scale & Metrics**
   - Scale to 100k entities, gather profiling data, optimize hot systems.
   - Extend inspector dashboards (initially via the legacy CLI, carrying lessons into the Godot client) and metrics export (JSON/CSV).
   - Deliverable: benchmark report (tick latency distribution), updated docs, backlog of optimizations.
4. **Week 4 – Integration Readiness**
   - Expose WebSocket/TCP stream for external clients; publish API spec draft.
   - Finalize command macro hooks (prototyped in the CLI, informing the Godot migration); compile lessons learned for frontend & tools teams.
   - Deliverable: prototype release tag, integration checklist, decision memo on Bevy viability.

**Evaluation Metrics**
- Tick time: ≤ 12 ms median at 100k entities on target hardware (desktop i7 equivalent).
- Determinism: hash divergence rate 0 across 10k-tick paired runs.
- Serialization throughput: ≥ 10 MB/s snapshot streaming without affecting tick budget (>5% overhead).
- Inspector responsiveness: command latency ≤ 50 ms, entity query refresh ≥ 10 Hz (initially validated via the CLI prototype, now upheld in the Godot client).
- Developer ergonomics: qualitative survey after Week 2 comparing ease-of-use vs Unity DOTS spike.

---

## Summary
**Shadow-Scale** is not just a game—it’s a procedural model of civilization emergence. From atoms to empires, each simulation tells a new story of discovery, collapse, and evolution shaped entirel[...]
