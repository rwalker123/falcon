# Plan: Heritage and Influence — two ladders, and the victories they feed

Status: **design, manual-first.** Manual entries: §"Organic Settlement" (Heritage and the settlement
ladder) and §"Victory Conditions" (the victory list). Supersedes the Cultural Diffusion wording in
[`docs/plan_roaming_bands.md`](plan_roaming_bands.md) §The mobility score.

## Why this doc exists

The game has two 0–100 scores per people, and neither has a job:

- **The Sedentarization score** (on screen: the Settling block's stage row, `Nomadic 10/100`). Its
  only readers are the Telling: the 40 and 70 crossings post a message and a fork, and they move the
  narrator's voice from oral to painted to written. Nothing about play reads it.
- **The Mobility score** (#800). Its only planned reader was the Cultural Diffusion (Nomadic) victory
  (#234), which is not built.

Beside them sits a third ladder that ignores both: a band's settlement stage (Nomadic band → Seasonal
camp → Village, `settlement_stage_config.json`) is decided by head count alone. The faction page
therefore said "Nomadic" twice with two meanings, and showed two meters a player could not act on.

What was decided in the #800 review: the two scores get era-neutral names, each climbs a ladder of
rungs that pays a bonus, and the scores feed the victories. On screen, the victories lead and the
scores are their details.

## Decided

### The two scores: Heritage and Influence

| Score | Was | What it measures | Inputs today | Inputs later |
|---|---|---|---|---|
| **Heritage** | Sedentarization | how deeply a people holds the land it stands on | tamed herds and sown or tended plants, food to spare, the land's richness, head count, belief underfoot (the dead) | gatherings (#698), a monument (#692), granaries, fields, buildings, walls |
| **Influence** | Mobility | how far a people's world reaches beyond where it stands | the roaming skills (herd lore, travois, drives), steps walked with a followed herd | roads and route rungs, ties held, shipments, treaties (#233), later ships and flight |

- **Neither name belongs to an era.** A city has deep Heritage; a trading empire has wide Influence.
  "Nomadic", "Settling" and "Mobility" all describe the early game and go.
- **They are not opposites.** Early on they pull against each other (a band cannot camp on its dead
  and follow the horses at once); late on a people can hold both.
- **The formulas are the shipped ones**, renamed: `sedentarization_tick` becomes Heritage's, and
  `mobility_tick` becomes Influence's. Their inputs grow by adding terms, never by a second score.
- **"From the dead" is not a row.** It is one Heritage input and is shown in Heritage's breakdown
  with the others.

### Two ladders, each rung paying a bonus

A band's rung on each ladder is earned by its Heritage or Influence score **and**, on the Heritage
ladder, its head count. Each rung's bonus is a multiplier or offset on a number the game already
has, so a bonus is one term at an existing seam, not a new system.

**The rule that keeps neither path better:** a bonus pays only while the band plays the way that
earned it. Settled bonuses are worth nothing to a band that keeps moving; roaming bonuses are worth
nothing to a band that stays. Both scores are smoothed, so switching paths costs the turns it takes
to rebuild.

| Rung | Heritage ladder (the settlement stages) | Earned by | Bonus | Seam |
|---|---|---|---|---|
| 0 | **Nomadic band** | — | — | — |
| 1 | **Seasonal camp** | `min_size` 50 and Heritage ≥ 40 | the larder keeps longer | `spoilage::band_shelf_life` |
| 2 | **Village** | `min_size` 100 and Heritage ≥ 70 | works land one hex further out | `band_work_range`, read per band |
| 3 | later | later | improvements cost less to keep | standing upkeep (`docs/plan_standing_upkeep.md`) |

| Rung | Influence ladder | Earned by | Bonus | Seam |
|---|---|---|---|---|
| 0 | (none) | — | — | — |
| 1 | **Trail band** | Influence ≥ 40 | sees one hex further | effective sight range per source (`visibility_systems`) |
| 2 | **Herd people** | Influence ≥ 70 | ties with peoples it meets form faster | `gain_per_contact` at `record_contact`, for this observer band |
| 3 | later | later | long moves shed less; walking away from the dead costs no morale | `carry::move_ferry_reach_tiles`; the culture term's `away_drag` |

- **The Heritage ladder is the settlement stage ladder** — the same three rungs, the same names, the
  same `settlement_stage_config.json`, with a Heritage criterion beside `min_size`. It is not a
  second ladder. The score's own stage words (`Nomadic` / `Seasonal base` / `Ready to settle`) retire.
- **Every threshold and bonus is a config lever** with an opening value, settled by playtest. The 40
  and 70 above reuse the score's existing thresholds.
- Rung names on the Influence ladder are provisional.

### The Horde: roaming has a top of its own

Settling climbs to town, city and nation. The Influence ladder stopped at Herd people, so roaming led
nowhere and every people would have had to settle in the end. Decided:

- **Roaming can win the game.** It is not a phase every people must leave.
- **The roaming equal of a city is the Horde** (working name, #1175): many roaming bands under one
  leader, moving across a region with their herds. It is as hard to reach as a city and counts the
  same for Peopling the world. One people can hold cities and Hordes at once.
- **It grows out of a roaming tribe** (#1177), as a city grows out of a tribe. Roaming bands can already
  form one, at a gathering place on their round (`docs/plan_labor_at_scale.md` §How a chief emerges),
  but everything a tribe then does is about a place.
- **Above it sits a roaming nation** (#1176). Today's design needs at least one city to form a nation
  (#879), which a people that only roams can never meet.

How each forms, how big it is, how it moves and what it gives are open, in those three issues.

### The victories: specialists and one balanced win

| Victory | Kind | What it measures |
|---|---|---|
| **Cultural** | specialist | most of the world's other people live your way: your Influence outweighs their Heritage (below) |
| **Diplomatic** | shared | a league of peoples, joined by choice, that holds most of the world; every member wins, ranked by what it did for the league (below) |
| **Dominion** | specialist | power over other peoples: most of the world's other people, and half its claimed land, answer to you |
| **Economic** | specialist | GDP: the biggest economy, and the richest for each person in it (below) |
| **Ascension** | specialist | building a ship with other peoples, then being the first to live on a new world (below) |
| **Peopling the world** | specialist | holding a set share of the world's harsh land as heartland or held land |
| **Legacy** | balanced | being the most well-rounded: the weakest of culture, diplomacy, military, economy and knowledge |

- **Hegemony retires.** Neither its "hold all opposing capitals" clause nor its share of population and
  production is a victory of its own.
- **Dominion is power over other peoples** (#1170), beaten or giving in because they know they would
  lose. It replaces "hold all opposing capitals": a roaming people has no clear capital, and that rule
  ends every war in a hunt for the last seat. It is won by holding both of these for a number of
  turns; the numbers are opening guesses:
  - **People:** two-thirds of the world's people who did not start as yours answer to you, as
    conquered bands or as subject peoples. Your own growth counts on neither side.
  - **Land:** half of all the claimed land in the world belongs to you or your subject peoples.
- **A subject people answers to another and still runs itself** (#1178). It keeps its bands, leaders,
  land and claims. Conquering a city ends its claim, which must be made again; a subject people's
  claims count at once, at the risk of it breaking away.
- **Dominion and Diplomatic are a pair:** both unite the world, one through power, the other by choice,
  in a league (below).
- **Legacy is the well-rounded win** (#1169). A people can win it without being the best at anything.
  The weakest area is the score, so a huge army never hides having no culture. It is won by holding
  every area above a set share of the world for a number of turns. "Lead across the board", the
  earlier wording, could only be won by a runaway leader.
  - **Each area is one plain number.** Culture is Heritage and Influence together; diplomacy, how much
    other peoples trust your word; military, the strength of your army; economy, GDP; knowledge, how
    much your people know.
  - **They are not the specialist victories' own measures**, which no longer give each people a number:
    a league wins as a group, Dominion counts people and land, and Ascension is won on another planet.
  - **It cannot be won before money arrives**, because GDP has nothing to read until then. That also
    stops a well-rounded people from winning in the early game.
- **Peopling the world is mastery of the harshest land** (#1173). Living on fertile land is no
  challenge, so only harsh land counts. It is won by holding 25% (an opening value) of all the
  world's harsh land, added together across kinds, and more of it than any other people, for a number
  of turns.
  - **And not all from one kind:** at least 10% (an opening value) of the harsh land outside the map's
    most common harsh kind, which is often tundra. It is measured against the land that is there, so
    it can be met on any map; "no more than half from one kind" cannot on small ones.
  - **Holding means heartland or held land**, the two stronger states of a claim
    ([`docs/plan_borders.md`](plan_borders.md)); frontier does not count. Only a city claims, so a
    city stands behind all of it. A Horde (above) counts the same. Land stops counting when they
    leave it.
  - **The city need not feed itself there.** Living on food carried in is the challenge, and a rival
    can win by cutting the supply line.
  - **Which land is harsh:** every hex already has a living rating (Hospitable, Fair, Harsh, Hostile)
    from its terrain and temperature. The kinds that count are those whose terrain alone always rates
    Harsh or worse, leaving out the one-off oddities (`BiomeNiche::Anomaly`: sinkholes, craters, cave
    mouths). Land harsh only where it is very cold or hot does not count.
- **Stewardship and Survival stay as the manual has them** until the crisis arc is designed; they are
  about the world's crises, not about a people.

### The Diplomatic victory is won by a league

Peoples join a **league** by choice and stay their own people (#836; the league itself is #1089).
Merging into one confederation, the earlier idea, gave a rival no reason to say yes.

- **Every member wins, ranked.** It is the only shared victory. The member with the most **league
  points** is the overall winner. A win for the leader alone would send every other member out of
  the door at the end; a shared one gives them a reason to stay.
- **It is won by holding all of these for a number of turns:**
  - one league has at least three members, so that in a two-people game one alliance does not end it;
  - leaving out its biggest member, the league holds two-thirds (an opening value) of everyone else in
    the world, so a giant with two tiny friends does not win;
  - no member is at war with another.
- **Subject peoples do not count** (#1178): they did not choose to join.
- **Points are for what a people does for its league**, not for its size, wealth or army: bringing in
  members, being backed as leader, helping a member under attack, trading with members. Not helping
  loses them.
- **Joining later must not mean always catching up.** Proposed: points fade, as goodwill and a
  people's word do, so recent deeds count most; and a deed is weighed against what that people could
  do, so a small people's help counts as much as a big one's.
- **Joining** takes a treaty with the inviter, goodwill and a trusted word. The invitation spends
  Influence, more for a big or distant people.
- **Members get** open roads and trade with every member, their claims respected, and help when
  attacked. **They owe** no wars between members, and help for any member that is attacked.
- **The leader is the most trusted.** Each people backs one other member, the one whose word it trusts
  most. Every people counts once, whatever its size, and a tie keeps the current leader. Gifts move
  goodwill and never the word, so the lead cannot be bought.
- **Leaving is allowed and costs trust.** It breaks a promise to every member at once, takes a few
  turns, and everyone is warned when a league starts its winning turns.
- **Leagues compete.** An outsider can join, break the league up by attacking or winning over its
  members, or form a league of its own, as NATO and the Warsaw Pact faced each other. Proposed:
  a people is in one league at a time.
- **An attack on one member puts its whole league at war**, with the attacker and the attacker's
  league. That is what makes joining a decision: a member takes on every other member's enemies.

### The Economic victory is measured in GDP

A people's **GDP** is the value of everything it makes in a turn (#1198). A share of trade, the earlier
measure, would miss a people whose economy is mostly its own making and use, as the United States'
is.

- **It is won by holding both of these for a number of turns** (#1171); the numbers are opening
  guesses:
  - **Biggest economy:** its GDP is more than the next two peoples' combined.
  - **Richest people:** its GDP per person is at least twice the average for the rest of the world.
    So size alone does not win, and conquest is a poor shortcut: taking in a poorer people lowers the
    average until they are built up.
- **GDP is counted by production, as value added.** Each step counts only what it adds, so hide made
  into leather and then boots is not counted three times, and the player can see which work it comes
  from.
- **Goods are valued at market prices**, set by supply and demand. The work a thing takes by hand
  cannot be the measure, because some things cannot be made by hand. A pile nobody wants drives its
  own price down, so stockpiling adds little.
- **Peoples are compared at one shared set of world prices**, so minting more coins raises nobody's
  GDP.
- **It waits for money** (#857), which gives goods their prices. A people sees its GDP from the day it
  starts using money, and the victory opens then. Money and banking are a design of their own.

### The Ascension victory starts the game over

The knowledge victory (#1172) ends where the game began: a small band on land it does not know. "Earth
is the cradle of humanity, but one cannot live in the cradle forever" (Tsiolkovsky). The usual science
victory is a race run alone that ends in clicking through turns; this one needs partners, and its last
stretch is the game's own survival play.

1. **Build the ship together** (#1199). It needs more materials, power and discoveries than any one
   people is likely to have.
   - **It is a deal, not a league.** Partners owe each other no defence, and enemies can be partners,
     as the US and Russia were in building a space station.
   - **A partner can stall, pull out, or hold its part back** for a better deal.
2. **Land, and start over** (#1200). Each partner lands a band of its own on a world nobody has seen,
   where the plants, animals and dangers are new.
   - **What a partner put in decides what it lands with:** people, tools, seeds and animals. That is
     its whole reward, so there are no points to keep.
   - **The first whose band stands on its own wins:** it feeds itself and has grown to a set size.
     Partners cooperate to get there and compete once landed, where a league wins as one.
   - **The partnership ends at the landing.** It binds nobody afterwards: from there it is a race, and
     partners need not stay allied.
   - **Earth keeps going**, so a people left behind can still win there first.

Surviving a crisis, the earlier last step, is dropped: the new world is the test.

### The Cultural victory is a contest, not a race

A people's Influence pushes against another people's Heritage, and wins that people over when it
outweighs it (#234).

- **It is won by most, not all:** for a number of turns, the peoples won over hold two-thirds (an
  opening value) of the world's people who are not yours, the finish line Dominion and the league
  share. "Every other people", the earlier rule, let one stubborn, far-off people block it for ever.
- **Being won over shows.** That people starts to live your way: telling your stories, using your
  crafts, keeping your holy days. It stays its own people with its own leaders, so it is not a
  subject people.
- **A rival fights back** by building up its Heritage, cutting its ties with you, or pushing its own
  ways back at your people.
- **Heritage is both a bonus ladder and a defence.** A deeply rooted people is hard to win over.
  Influence wins games; Heritage keeps you from losing them.
- **Influence over a people travels on ties.** Contact is band to band and culture is already a rider
  on a connection (`docs/plan_contact_and_logistics.md`), so "Influence over people B" is read off the
  ties A's bands hold with B's bands, not off A's score alone.

### A victory never counts a capped score

Both scores are 0–100 against fixed reference values, so every people can reach 100. "First to 100"
would end every long game in a tie. A victory measures something relative instead: a share of the
world total, points banked over turns, or (Cultural) one people against another.

### The faction page leads with the victories

The faction page lists the **enabled victories** with each one's progress. What feeds a victory —
Heritage, Influence, their inputs, the rung each band holds — is its **detail**, on hover or a
popover, in the game's own words: what it does for you and what raises it. A band's own rungs show
on its page. A score with no reader is not shown: nothing appears on the page that the player cannot
use.

## As built today

- `victory.rs` knows `Hegemony`, `Ascension`, `Economic`, `Diplomatic`, `Stewardship` and `Survival`;
  `victory_config.json` enables Hegemony only. Hegemony's progress is
  `0.45 × population + 0.25 × morale + 0.2 × grid relief + 0.1 × surplus`, an absolute measure.
  Diplomatic's is a placeholder (morale plus a turn ramp). There is no Cultural, Dominion,
  Legacy or Peopling the world kind.
- `SedentarizationScore` and `MobilityScore` are per people (faction); the settlement stage is per
  band.

## Open

- **Per-band scores.** Proposed: Heritage and Influence become per band, so the ladders (per band)
  read a band's own score and a people can hold a village and a roaming hunting band at once. The
  skills part of Influence stays per people, since it is knowledge; the people's value is the
  population-weighted mean. Not yet confirmed.
- **Losing a rung.** Proposed: a band drops a rung when its score falls below the rung's threshold,
  so a band cannot earn rungs standing still and then wander off with them.
- **The victory measures** — the share or points rule for each victory, the Cultural contest's
  per-tie arithmetic, and the thresholds. Workbench levers once built.
- **The league's terms** (#836, #1089): the turns; what each deed is worth and how fast points fade;
  what counts as helping; how a war between two leagues ends; whether minor peoples (#808) can join;
  and how much a rival people values a shared win against winning alone.
- **Legacy's terms** (#1169): the share and the turns; how trust, which can be below zero, becomes a
  share of the world; how Heritage and Influence combine, since a people that only settles or only
  roams is strong in one; whether later knowledge counts for more; whether the militia counts; and
  whether the most well-rounded people takes a game that reaches a final turn with no winner.
- **The Economic victory's terms** (#1171, #1198, #857): the turns; how the shared world prices are worked
  out; what work that is never sold adds, such as roads and soldiers; whether other peoples trading in
  your coin counts towards the win; and everything about money and banking.
- **The Ascension victory's terms** (#1172, #1199, #1200): what standing on its own means; what the ship
  needs, and whether one people can build it slowly alone, since in a two-people game the only
  partner could refuse; how long the last act runs (some 30 to 50 turns is proposed); and how a second
  world runs beside the first, since the sim holds one map today.
- **The Cultural victory's terms** (#234): the turns; what taking up your ways does for each side; and
  whether a people can be won back, or two win each other over at once.
- **Dominion's terms** (#1170): the turns; how people who did not start as yours are told apart once
  bands merge and split; and whether bands that came over by choice count.
- **Subject peoples** (#1178): what they owe, why they give in, and when they break away.
- **Peopling the world's terms** (#1173): the turns; whether the 25% follows the number of rivals;
  and how a Horde claims land.
- **The roaming tribe, the Horde and the roaming nation** (#1177, #1175, #1176): all of their design
  beyond §The Horde.
- **Which victories a default game enables.**

## Slices

The scores and ladders are filed under #831, the victories under #226.

1. **Rename the scores to Heritage and Influence** (#832) — the sim's resources, wire fields, config files
   and client vocabulary; the faction page rows retitled; "From the dead" folded into Heritage's
   breakdown.
2. **Per-band Heritage and Influence** (#833) — the open item above, settled first because both
   ladders read it.
3. **The Heritage ladder** (#834) — the settlement stages gain a Heritage criterion; rungs 1 and 2
   bonuses.
4. **The Influence ladder** (#835) — the rungs, their names, rungs 1 and 2 bonuses. Then the
   roaming tribe (#1177), the Horde (#1175) and the roaming nation (#1176).
5. **Victory list rework** — retire Hegemony; the shared win detection and the relative measures
   (#228), then a slice per victory: Dominion (#1170,
   on subject peoples, #1178), Economic (#1171, on GDP, #1198, and money, #857), Ascension (#1172, on the
   shared ship, #1199, and the new world, #1200),
   Peopling the world (#1173) and, once GDP exists, Legacy (#1169).
6. **The Cultural contest** — Influence over a people read off ties, against that people's Heritage
   (#234, rescoped).
7. **The Diplomatic victory** (#836) — on the league (#1089), which stands on treaties, goodwill and a
   people's word, and spends Influence.
8. **The faction page leads with victories** (#230) — progress per enabled victory, feeders as details.

## See Also

- [`docs/plan_roaming_bands.md`](plan_roaming_bands.md) — the roaming skills and the mobility score.
- [`docs/plan_settlement_population.md`](plan_settlement_population.md) — the settlement stages and
  the sedentarization tether.
- [`docs/plan_contact_and_logistics.md`](plan_contact_and_logistics.md) — ties, and culture as a
  rider on them.
- [`docs/plan_early_diplomacy.md`](plan_early_diplomacy.md) — goodwill and treaties.
