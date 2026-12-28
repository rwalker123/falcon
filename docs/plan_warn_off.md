# Warn off — a demand, a scattered crew, and the hostility after

Issue **#844** (arc #695). One people tells another to leave a source. Settled with Ray on
2026-12-23. The dealings it rides on are `docs/plan_early_diplomacy.md`'s; the claims that later
use it are `docs/plan_borders.md`'s ("Enforcement", "Pay to stay").

## The shape

| Step | What happens |
|---|---|
| **Demand** | "Take your workers off this source", addressed to the people working it |
| **Answer** | **Leave**, **pay to stay**, or **refuse**. Silence is a refusal |
| **Scatter** | After a refusal the demander may send soldiers. The crew runs home; nobody is hurt |
| **Hold** | The soldiers stand on the source. They may **raze** it, or **take** it for their own people |
| **Hostility** | Any attack makes the two peoples hostile until peace |

## 1. The source, and who may be told

- **A source is a tile or a herd.** A tile demand covers every row a people works on that hex
  (gathering, digging, a tile improvement) and what it has built there. A herd is followed where it
  walks. Roads are not a source.
- **You must see them there.** The demander's map has the tile in sight now, and the other people
  has staffed hands or an improvement on it. The refusal never says more than *you see nobody of
  theirs working there*.
- **Only a people with a tribe may talk about a place.** A demand and an unasked pay-to-stay offer need
  the sender's people to hold a tribe (a city counts as one), and to work the
  source too: "your people don't work there". A people with no tribe cannot say a word about a place;
  it can still **answer** a demand in full (leave, pay to stay, refuse, counter a stay offer), and it
  can fight for a place it works (section 3).
- **One open demand per source** between two peoples. No demand is made of one's own people.
- **It travels as a treaty proposal does**: over a standing link the turn it is made, else with an
  envoy.

## 2. The answers

**Leave.** The people's rows on the source end, its declared build there is dropped and its party
walks home. Its ownership of what stands there is released, so the improvement goes unkept and
decays unless someone else takes it up. The people that left thinks less of the demander
(`goodwill.complied_demand`).

**Leaving is a promise with no end date.** Working that source again breaks it: the breaker's word
drops as for a treaty (`word.broken_treaty`), and the demand reads as refused. **Only a player's own
order can break it.** The sim's automatic staffing, a chief and a tribe leader all skip a promised
source. A promise ends when the source is gone, when either people is, or when the two become hostile.

**Pay to stay is a contract: *I pay X to stay Y turns*.**
- X is a list of goods, Y a number of turns. Y opens at `stay.default_turns` and is part of the deal.
- Either side may counter X or Y. A people may also offer a contract unasked, which is how one is
  renewed.
- Once agreed, the payer's party carries the goods over. **The turns count from the turn they
  arrive.**
- If the goods cannot be sent or never arrive there is no contract, and the payer's word drops
  (`word.unpaid_trade`).
- From the agreement to the last turn the crew is under the demander's promise. The demander cannot
  demand that source again, and scattering that crew breaks its word as a treaty does.

**Refuse**, or silence. The refusal stands while the refusing people still works the source.

## 3. Scatter

- **Soldiers are sent at the source**: a unit, or a band's war party.
- **It needs a reason that stands**: a refused demand on that source, a broken promise to leave it,
  or the two peoples already being hostile. A crew under a contract may also be scattered; that is
  the breach above. **A people with no tribe has a fourth reason, asked last: it works the source
  too.** It cannot ask, so it fights for the place it shares. A tribe with no refusal, hostility or
  contract is still refused. A tribeless people that does not work the place reads "your people
  don't work there". The scatter makes the two peoples hostile as any other does.
- **On arrival every crew of that people there runs home.** Nobody is hurt and no battle opens. The
  turn's take is lost, the rows end and the declared build is dropped. What is built stays standing.
- **Soldiers hold the source** until they are recalled or run out of food. While they stand there
  that people cannot put anyone back on it. Once they go, it can. Both peoples are told when they
  leave, whatever the reason.
- **The answer is soldiers.** A holding unit can be attacked, and meets another people's units, as
  any army in the field does. A beaten one goes home. One that gets home before the attacker
  reaches it was not fought: the attacker is told that turn, in the battle's result panel.
- A source on a camp's own hex is not a scatter target: march on the camp.
  A herd that wanders onto one while soldiers are after it is waited for, beside the camp, while
  their food lasts.

**A holding unit's orders:**

| Order | What it does |
|---|---|
| **Hold** (default) | Stand there |
| **Raze** | Destroy everything built on the source: a patch or working drops to wild ground, a tile improvement is gone, a penned or tamed herd is loose and unowned |
| **Take** | What is built becomes the soldiers' people's, rung and build progress as they stand. A named band of theirs opens a row there and staffs it with its own workers |

## 4. Hostility

- **One state per pair of peoples.** It begins with an attack: a scattered crew, an attack on a
  camp, or a battle in the open. It records the turn, who started it, and **the leader who did**.
- **The attacker** in a field battle is the side marching on the other people's camp or source; when
  neither is, the side that was chasing.
- **A scatter or a camp attack costs the attacker goodwill** with the people attacked
  (`goodwill.attack`), once for each. How other peoples react is #954's.
- **When it begins:** a treaty between them ends as the attacker's breach, open dealings between
  them are withdrawn, and promises and contracts lapse.
- **While it lasts:** no offer, trade proposal or treaty between them. A gift is still allowed.
- **The treaty and peace forms** ask neither who sends nor how many: the sender is the one shared answer (a band with a
  road, else the nearest that knows them and has a free hand), peace goods set the party size, and the hover says who goes.
- **Peace** is a dealing either side sends, by road or envoy. An envoy may carry goods, handed over
  when peace is accepted. Accepted, the hostility and every refusal between the two end.
- **Time.** Hostility cools by itself after `hostility.cool_turns` without an attack, but only once
  the leader who started it is gone. A people with no leader has no one to outlive, so it cools from
  the last attack. No leader dies yet; ageing and succession are #956, which this asks through one
  function.
- War, truce and what envoys and stationed parties do in them are #1073's.

## 5. Levers (`diplomacy_config.json`, opening values)

| Key | Opening | Meaning |
|---|---|---|
| `goodwill.complied_demand` | **0.1** | what a people that leaves thinks less of the demander |
| `goodwill.attack` | **0.4** | what each scatter or camp attack costs the attacker with the attacked |
| `stay.default_turns` | **20** | the turns a pay-to-stay offer opens at |
| `hostility.cool_turns` | **20** | turns without an attack before a leaderless hostility cools |

## 6. The AI

Levers in `ai_profiles.json` (`dealings`). Strength is read as `War` reads it (`targeting.rs`).

- **Stronger.** Their force is the warriors of their visible bands (`ceil(size / war_people_per_warrior)`
  each) plus the armies of theirs in sight (not scouts). Ours is what our bands can field. They are
  stronger when theirs is over ours. A people with nothing in view is never stronger: the AI does not
  give way to a people it cannot see. A **friend** is a people whose goodwill reaches
  `dealings.treaty_goodwill`.
- **Answering a demand.** `share` is the part of the working band's steady food (its rows' `realized_yield`, never one turn's take) the source gives.
  - Under `demand_minor_share` (**0.15**): leave if the demander is stronger or a friend, else refuse.
  - Otherwise, if the demander is not stronger: refuse.
  - Otherwise: pay to stay when it holds goods to spare worth `stay_price_share` (**0.25**) of the
    source's food over the turns; if not, leave. The turns are the demand's, else `stay.default_turns`.
- **Answering a pay-to-stay offer.** Accept when the goods' worth to it, times its trade factor, is
  at least `stay_price_share` of the source's sustained food over the turns (a source with no food
  reading prices at nothing). A counter to its own offer is accepted when its surplus covers it.
- **No tribe, no demand.** A rival with none of its bands in a tribe skips the demand and scatters a
  wanted source it works at once, under every other condition the scatter has (will raid, a weaker
  target, not a friend, no contract, the rest between); its reason says it has no tribe. A rival with
  a tribe asks first.
- **Making a demand.** Only a people that `will_raid`, so it never threatens what it would not do, with
  no war goal and no demand of its own out. On a source another people works and a band of its own
  works, giving at least `demand_want_share` (**0.25**) of that band's food, where the people is a
  weaker one that is not a friend or hostile, has not refused or promised it already and holds no
  contract for it. The largest share first, `demand_rest_turns` (**10**) apart.
- **After a refusal** it scatters the crew: a home Squad holding the force wanted, else a lone band's
  war party, marched at the source; hostility alone is reason enough, `demand_rest_turns` after the last
  scatter. Never beside a war goal or with a unit away. It then takes the source for the band that works
  it, once. **The unit keeps holding**: recalling it the same turn would let their crew walk back and be
  scattered again, over and over. The sim sends it home when its food runs low. It recalls it earlier
  when the plan gains a war goal, or when none of its bands works the source any more.
- **Peace.** It accepts unless it is planning an attack on that people. It offers peace when the other
  people is stronger, or it will not raid, once `peace_after_turns` (**10**) have passed since the
  last attack and since its last offer.
- It never opens a row on a source it promised to leave, or that soldiers hold against it.

## 7. On screen

- **The tile card names each other people with a place on the hex** as their name in their colour with
  a small hex mark. The name is a link, opening the **Shared sites** stage screen on that place, only where the place
  is a shared site or the people are hostile with us; elsewhere it is a plain label. A **shared site** is a place both
  peoples work (`ours_too`), or one where anything stands between them (a state other than `none`);
  `WarnOffPlaces.is_shared` decides it for the Peoples row, the screen's count and stepping, the tile
  card's link and the map's lit set (the shared sites alone; a band's own hex is lit only when a place is on it). While the two peoples are hostile their other places stay lit and
  clickable (soldiers may go to any) but are never counted.
- **The screen steps through the shared sites** of one people (`◀ Site 1 of 3 ▶`, shown only with two or more
  sites, those that wait on our answer first). A site either people has left is not shared: it leaves the screen, the
  map and the row, and comes back if both work it again. A site reads: its icon and name; `<n> hex <bearing> of <band>`; `<Their band> and <our band> both
  work here.` (`<Their band> works here. It is yours.` where ours by ownership with no crew); what stands.
  No worker counts. For a site nobody has spoken about, with a tribe or city: **Tell them to leave** (sent at once, and while its envoy walks the one button reads **Envoy on the way**, greyed, for a demand and an offer alike;
  its hover names our tribe or city and says silence is a refusal) and **Pay to stay…**, which opens the second
  step in place with a **‹ Back**: what we pay, the turns, **Offer to pay**, and a **Paid by** picker when more than one band
  could pay. The sender is never shown: a member with a standing road (no envoy), else the nearest band that knows
  them, with an envoy of one. Greyed with the true reason when nobody can go. With no tribe or city: **Send
  soldiers…** alone. Other states keep their actions (**Leave**, **Pay to stay…**, **Refuse** for an answer). Nothing on it
  is a coordinate. It opens on the nearest site that waits on our answer, else the
  nearest shared site, and the map moves to it when it is out of view.
- **While it shows, the map is shaded** except the shared sites (and, while hostile, their other places) and nothing else (a band's hex is shaded with the rest);
  answer hexes glow, our worked hexes keep a thin border in our people's colour, dimmed with the hex, and a click
  on a lit hex picks that place; a click on a shaded place of theirs picks nothing.
- **A people can offer to pay to stay with no demand made.** Where a band of ours works the same
  source, the place also offers **Pay to stay…** beside **Tell them to leave…**; a waiting offer
  reads *You offered to pay <People> to stay*.
- **An ask from another people opens as a card** in the middle of the screen (*<People> want you to leave*), with the
  place, the terms and every answer; **Refuse** is always one of them. **Not now** puts it away, but End Turn waits on
  its last turn until it is answered, and an ask has one turn. Its line in the turn orb and on the Peoples tab stays.
- **The replies to what we asked come in one panel**, **Answers**: who, what we asked, and *Left*, *Agreed*, *Refused*,
  *No answer* or why it fell through, with **Send soldiers…** on a refused demand and **Answer →** on a counter. The
  event bar shows the same lines. A record of past asks and answers is #1163.
- **An envoy is busy until it is home.** The place reads **Envoy on the way**, then **Envoy coming home** while it
  carries an answer we have not heard; a second message about that place waits until then.
- **How two peoples feel is two faces**, theirs then ours, on the Peoples row and the Shared sites card: the face is
  wary, neutral, friendly or `?` (not heard), the ring round it is trust in the other's word (gold, or broken red).
- **Shared sites wears the same hex marks as the Peoples row** beside each thing that stands.
- **A holding unit** shows **Raze**, **Take** and **Recall** in the order of battle only; the tile
  card links there. Take opens on the nearest band.
- **The Peoples tab** shows *Hostile*, who began it and **Offer peace…**, and one row per people with
  shared sites that opens the screen (`2 shared sites`; no row when there is none); contracts are read there.
- **An order that would break a promise asks first.**
