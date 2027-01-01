---
paths:
  -
    "clients/godot_thin_client/src/scripts/ui/hud/{WarnOffState,WarnOffPlaces,WarnHexMark,WarnPlacesPanel,WarnPlacesController,WarnOffController,hud_warn_vocab,WarnPlaceHeader,RegardFace,hud_ask_vocab,DealingAskCard,DealingAskController,hud_reply_vocab,DealingRepliesPanel,DealingReplyController}.gd"
  - "clients/godot_thin_client/src/scripts/ui/PlacesLayer.gd"
  - "clients/godot_thin_client/assets/overlay/places_shade.gdshader"
  - "clients/godot_thin_client/tools/ui_preview/chapters/{warn_off,dealing_asks}.gd"
  - "clients/godot_thin_client/native/src/dict/dealings.rs"
---

# Warning another people off a source (#844)

`docs/plan_warn_off.md` is the design and `.claude/rules/core_sim/warn-off.md` is the sim. This file states
how the client holds it. The client reads the `warn_off` section and the appended `DealingState`,
`UnitState` and goodwill fields; it composes no sim number and guesses no missing field.

## The section and its model

`dict/dealings.rs` decodes `WarnOffSection` (`warn_off_to_dict`) on the snapshot path and the delta path.
It is a whole-section replace, and a delta that omits it leaves the model as it was. A herd id is a
**string** on the wire (`WarnSourceState.herdId`), so every source comparison is `WarnOffState.same_source`
and never an int compare. `WarnOffState` is held by `HudBandLaborState` beside the dealings and is reset
with them. It answers who works a source, who holds it, what was refused, promised or contracted, and
which hostility stands; the section's own `stay_default_turns` is what the Pay to stay sheet opens on.

## Shared sites: one screen, one model

`WarnOffPlaces` (all-`static`) is the model. `places_for(people)` collects every place a people has on a hex
or a herd from `foreign_workings`, the holds, the contracts and the dealings, nearest first;
`state` is the first match of `answer` (a demand or stay offer waits on us), `held_ours`, `held_theirs`,
`paying`, `waiting` (our demand or offer waits on them, or an envoy of ours is still walking out with it: a
`warn_off.on_the_way` row for the source), `refused`, `none`. **A promise to leave is not a state and makes no
place.** While it stands its maker neither works nor owns the source (the sim's `apply_leave`), and working it
again ends the promise, so a left site is never shared: it leaves the screen, the map and the Peoples row by
itself, and an old refusal does not keep it (`_describe` skips `refused` while we have promised to leave). Its
`LOOKS` table is the one look of each state (fill, alpha, edge, glow), shared by the Peoples row's swatches,
the Shared sites card's mark and the map. A place with no hex on the wire (a herd out of sight) is `NO_HEX`: it counts and is stepped to, draws
nothing on the map and reads `Out of sight` for its nearest band. No coordinate is shown anywhere.

`WarnPlacesPanel` is a stage work screen (`HudStageVocab.ID_WARN_PLACES`, tab `Shared sites`), an
`AutoSizingPanel` that hugs the left of the stage region: `PANEL_WIDTH` wide, narrower when the stage is,
its height the content's up to a cap with a scrolling body (with the pay step open, only its goods scroll: "The
form is the panel's own"), and only the card takes clicks. It holds a
header (eyebrow and the panel's own ✕, the people's name in their colour, a `n / m` stepper between peoples), the site
stepper `◀ Site 1 of 3 ▶` (`_site_stepper`: shown with `HudWarnVocab.SITE_STEP_MIN` (2) or more shared sites, or with one
while none is picked; with none picked it reads `3 shared sites`), the picked place with chips when several places
share a hex, and below it a header of the place itself: a 32 px icon (the species art of a herd, else the mark of
the farm, tended patch, patch, deposit or land; the built step is `SourceForecast.standing_improvement`, and an unbuilt
deposit under wild plants reads as land because the section never says which they work) left of the name alone (their
band's name is in the sentence below, never a second line). Under it: `<n> hex <bearing> of <band>` (`Out of sight` when
the hex is unknown), then `<Their band> and <our band> both work here.` (their people's name when the band's name is unknown;
`<Their band> works here. It is yours.` for a site ours by ownership with no crew, where `our_band` is -1; no
line where we do
not work it). **No worker count is on the screen.** A box states what stands (`none` has no box), then the actions,
pictures on one row.
`WarnPlacesController` owns it: `open_for(people, source)`, `open_dealing`, `pick_hex`, the
stepper, the chips, and `view_now()`, which is the map's whole input (`active`, `us`, `people`, `places`,
`picked`, `worked`). `open_for` publishes again after its first pick, or a cold open would leave the map with no
picked outline.

**Which places count: `WarnOffPlaces.is_shared`.** A place is a shared site when `ours_too`, or when anything stands there
(`state` is not `none`); `shared_sites`, `counts`, `stepping_order` (those waiting on our answer, then the rest, each
nearest first: what the site stepper walks and what the screen opens on) and `peoples_with_places` (the peoples the stepper and the
Peoples row visit) all ask it, and `peoples_on_hex` says per hex whether the name is a link (`{people, link}`: shared, or
hostile). `reachable(places, hostile)` is what the screen lists, lights and picks: the shared sites, plus every
other place of a
people we are hostile with (soldiers may go to any), which are never counted. The controller's `_places()` is that list, so a
click on a shaded place picks nothing. While hostile, a `none` place shows the hostile line and **Send
soldiers…** only, because the sim refuses a demand
while hostile.

**The pictures.** Every button on a warn-off card, panel or form is a picture in its own colours, drawn by
`HudWidgets.draw_as_picture` (28 px, the words the first line of the hover) from one mark per act (`HudWarnVocab.MARK_*`),
so the same act looks the same everywhere: scroll (tell them, or answer theirs), goods sack (pay, or counter), spears
(send soldiers), footprints (leave), handshake (accept), raised palm (refuse), chart (order of battle), map (show on
map), turn-back arrow (the pay form's Cancel), and for soldiers holding a source a burning hut (raze), a planted flag
(take) and the horn (recall). A button's words are never drawn beside it. What is NOT a button stays in words: what
stands at a site, and the rows of the Peoples and Trade tabs with their inline links. Confirm boxes and the order of
battle's own `Send` keep words too. The spears stand greyed until
they refuse (`TIP_ASK_FIRST`), because `scatter_reason` lets a people with a tribe drive a crew out only after a refusal,
under a contract or while hostile. State `none`, not hostile, with a tribe or city: **Tell them to leave** (`ACT_TELL`, primary) sends
at once through `BandPanelController.send_demand_now`, and **Pay to stay…** (`ACT_STAY`, ghost; only where a
band of ours works
the site, `our_band >= 0`) opens the pay step in place. `demand_plan` picks the sender through
`_sender_for_people` (a member with a standing road: no envoy; else the nearest band that knows them: an envoy of one,
`HudWarnVocab.ENVOY_PARTY`) and answers the true reason nobody can go, which is the button's greyed hover; its
hover otherwise
names the tribe or city as its page titles it (`<name> sends someone to tell them.` / `sends word by road.`,
then `Silence is a
refusal.`). With no tribe or city: `Send soldiers…` alone. The treaty and peace sheets ask the same of the player as the panel's forms:
no From, Send to or Envoy row and no route sentence. The send's hover says who goes (`<tribe or city> sends word by
road.` / `sends someone to ask them.`, then `They may accept or refuse.`; with no tribe, the band's name).

**Envoy on the way.** While a demand or a stay offer is still walking to them (`warn_off.on_the_way`, decoded in
`dict/dealings.rs`, one row per envoy with `from`, `to`, `kind`, `source`, `party`, present only while it
walks out and gone on delivery and on recall), the place is `waiting` with no buttons, and the stands box says what
was asked (the row's own `kind`: there is no dealing yet) over `Envoy on the way` (`HudWarnVocab.STANDS_ON_THE_WAY`,
hover `TIP_ON_THE_WAY`). The party itself is walked on the map by the living land
(`living-land.md`).

**The form is the panel's own.** Pay to stay and Counter compose in a SECOND
`BandPanelController` (the "warn form host", `become_warn_form_host`) with its own `ComposeState`, so a
half-filled draft here never meets the band dock's. It emits `warn_form_changed` to redraw the panel and
`warn_form_sent` to close it, and its commands leave through the same `diplomacy_command_requested` relay,
so the sent lines are exactly the old ones (`command_guard`). The form is one text size throughout and shows the turns,
the goods and one send; **`Paid by`** (the band whose stores pay, which is the sending band of an `offer_stay`) is the only
picker and only when more than one band of ours could pay; it defaults to the band that works the site when it knows
them. No pack meter is shown (the goods walk only once the offer is taken); what the band could carry still caps each
good and greys its `+` with the reason. There is no From, To or Envoy row and no "an envoy walks to" line.
Answering a demand with `Pay to stay…` is the same form without `Paid by`: the answer goes to the dealing's own
receiving band. The
prose is on hovers; a greyed send keeps its visible reason. The form REPLACES the buttons (the two of a shared site, or an
answer's) and `Cancel`, on the send's own row, returns to them.

`build_warn_form` returns the form in three parts (`WarnPlacesPanel.FORM_HEAD` / `FORM_GOODS` / `FORM_FOOT`), so that only
the goods scroll: the site's details (`_details`) and the form's questions are fixed under the top, and the greyed reason,
`Cancel` and the send are fixed below. A room that cannot give the goods `FORM_GOODS_MIN_HEIGHT` beside all that (a
bottom-docked band panel on a short window) moves the details into the scroll with the goods (`_seat_details`, decided
in `_fit_now`); the foot never scrolls. A redraw keeps the list's scroll position.

Opening the form for a site with `_sheet == ""` redraws call `demand_plan`, which resets the
host's draft, so only the buttons state calls it.

**An open form belongs to the dealing it was opened on** (`_sheet_dealing`, 0 for an unasked offer). When the
place's dealing id no longer matches, `_settle_sheet` closes it, so Send can never answer a dealing that is
gone or offer over a demand that has just arrived. A snapshot with the same dealing keeps the form and its draft.

**The card fits its content on every render.** `refit` places the card at once and sizes its height one frame on, when
the layout has run: a wrapped label that has not been laid out is a pixel wide and wants a line per word, so a
height measured
in the frame the content was built was the room's ceiling (a card 915 px tall around 380 px of content, for the frames
before the second fit). `content_height()` includes the card frame's margins, and the harness asserts the height
against it one
frame after a press and after going from a tall state to a short one.

**Whose goods a counter names.** Countering a `demand` is us paying from our stores: the pack meter and the held
limit apply, and the wire line is unchanged. Countering a `stay_offer` keeps the payer the sim kept, which is THEM
(`counter_stay` clones the old offer): the form reads `They pay`, opens on the turns and goods they offered, lets
the player name any tradeable good and amount (the leg editor, named not drawn), has no pack meter, and sends as
`Ask for this`. The seed is `_warn_their_leg`.

**Where it is entered.** Every other people with a place on a hex is named, in its colour, on the bottom
panel's heading line (`LandPanelController._people_word` / `_people_quiet`). The name is a link only where
`peoples_on` says so (a shared site or a hostile people), and pressing it (`SelectionCardController.press_people`,
`people_mark_pressed`) opens the panel on that place. that place. The Peoples tab's row for a people with places is one button (`WarnPlacesRow_<faction>`:
mark, `2 shared sites`, a swatch and count per open state, `→`; no row at zero shared sites; the hover is two
lines, `You both work these places.` then `Open to ask them to leave.`, or `Open to send soldiers.` with no
tribe). A waiting `demand` or `stay_offer` of THEIRS is one line on
the waiting list (`Answer →`); our own outgoing demands and stay offers are not on it and not in its count (only
what waits on us is), while outgoing treaty and peace proposals stay. The people's row counts only `answer`,
`waiting`, `refused`, `paying`, `held_ours` and `held_theirs` (`WarnOffPlaces.ROW_STATES`) and the orb's row for
it opens the panel on that place; a band with exactly one
such dealing opens it from the dock's flag. Peace and treaty rows are unchanged.

## The map in places view

The map is brought to the area the PLAYER CAN SEE, not the viewport: the stage region right of the card
(`WarnPlacesPanel.clear_rect`, in HUD canvas units, read by `WarnPlacesController.clear_area` a frame after the
screen opens, once the stage has laid itself out). It travels with the request (`place_tile_requested(x, y, clear)`,
relayed by `Hud` and connected by `Main`) and `MapView._clear_local` converts
it through `canvas_to_local`, so the interface scale and the dock insets count. A hex is in view only when the whole
hex lies in that area (a hex behind the card is not); a move centres the hex in the area (`focus_on_tile`'s focus
point), and a clear area narrower than a hex still centres it there. The screen opens
(and steps to another people) with a site picked: the nearest that waits on our answer, else the nearest shared site
(`_pick_first`). Whatever it opens on, a place a caller named included, is shown on the map a frame later
(`_reveal_pick`); a step or a pick moves to that place and selects its hex, and a hex already in the area leaves
the map alone. Near a
pole the map's own pan clamp stops a hex reaching the centre. The work bar rides its own canvas layer (100)
above the shade, so the shade never dims it.

`StageController.is_showing(ID_WARN_PLACES)` decides the view: it is on only while the screen SHOWS, off while
it is held behind another tab and while the stage is suspended for a map pick (`suspended_changed`).
`WarnPlacesController.places_view_changed(view)` -> `Hud.places_view_changed` -> `Main` ->
`MapView.set_places_view`; the pick travels back the same way (`MapView.place_pick_requested` ->
`Main` -> `Hud.pick_place_hex`), and a click on a place hex picks it while the normal selection also happens.

`PlacesLayer` is a child of `MapView`, synced at the end of `_draw`. A `ColorRect` carries
`places_shade.gdshader`, which finds the odd-r hex under each fragment, reads a one-pixel-per-hex R8 mask of
lit hexes (the places, and nothing else: a band standing on a place is lit because the place is), wraps the column
modulo the grid width and shades every unlit hex, so a band's own hex is shaded, its token and name dimmed with it:
one quad, no seams, correct at far zoom and across wrap images. Over it, `PlacesMarks` draws each place in
its state's look, a glow ring on `answer` hexes that runs on the layer's own process and only while one
exists (the map is not redrawn for it), a thin border in OUR people's colour (`MapView.faction_color` of the
`us` id, never a constant) round each group of touching hexes our bands work (`HexRegionBorder`), shaded with a
hex the view shades
(`PlacesLayer.worked_color`), and a thick white outline on the picked hex. Other
peoples' outlines are switched off while the view is on (`BandOverlayRenderer.outlines_off`).

## The sheets and the answers

**Pay to stay**, **Counter** and peace share one compose mission (`COMPOSE_MISSION_WARN`). None asks who sends, where
to or how many (`_sender_for_people`, `_send_route`, below). Pay to stay and Counter are one sheet: the turns stepper opens on
the dealing's turns, or the published default, over the goods picker, and sends `counter turns=<n> pay ...`. The
treaty and peace sheets have no heading above their title (`build_verb_form`): the heading names a sending band, and
these are the whole people's.
The kinds `demand`, `stay_offer`, `peace` are `HudWarnVocab.NON_TRADE_KINDS`, join `treaty_proposal` on the
Peoples tab and its badge, and never reach the Trade tab. A demand's **Leave** confirms first.

## Soldiers, holding and the order of battle

**Send soldiers…** with a Squad opens the order of battle in the site send mode (`MODE_SITE`, titled
`Send soldiers · <place name as Shared sites words it>`) with no map pick: the soldiers standing at our band nearest
the place start ticked (`WarnOffController._our_band_nearest`), the bar's button is `Send`, and the view closes on
Send, ✕ and Esc so Shared sites is back; with none it opens the War party form of the lone band
(`BandPanelController.open_war_party_at_source`, `war_party ... tile|herd`). It is greyed with its reason on hover when no band of theirs is known or no band can send
(`WarnOffController.send_block`). `March on…`'s map pick also takes a click
on a tile or a herd another people works, tried after an army and a camp. **Under a contract both ask first**, through
the one `WarnOffController.before_sending`: before the chart opens for the button, on the map click for `March on…`,
where No keeps the ticks. The button is offered while they pay us, because breaking the deal is a legal move. A holding unit's Raze (only when
`can_raze`, confirming), Take… (only when `can_take`, `take_band` preselected, greyed with no band of ours) and
Recall are in `ArmyDetailColumn` and nowhere else. A herd is named by its species (`WarnSourceNames`, filled from
the world herds); a tile reads `land at (x, y)`. The held-against orb row covers herds and jumps to the herd's
hex while it is in view.

## Breaking a promise

`PromiseGate` stands where the player's own commands leave `Main` (labor, build and deposit verbs, tribe
works, a chief or tribe proposal). Its classifiers mirror the sim's `SourceRef::of_target`
(forage, extract and tile rows; any hunt row, a need-row that follows the herd included, since it musters by
itself), `of_build`
(no road), the tribe work's tile and an approved proposal's tile (read from the band's
`chief_proposals` row, or the `@x,y` of a tribe `build_key`). Any count asks, `No max` included; stopping a row,
a road, a scout, a band-wide role and a deferral never ask. The HUD's optimistic write is held while the question
is open; `Cancel` rolls it back as a refused send does. A tile-less chief proposal for a herd cannot be gated:
the herd id is not on the wire.

## The map outline

`warn_off.foreign_workings` also feeds the map: `Main` hands the rows to `MapView.set_foreign_workings` beside
`update_warn_off`, and the hexes another people works wear a border in that people's colour (border only:
no ring, plate or badge). The other peoples' fields and pens the living land draws go into the same set. The
rules are in `overlay-channels.md` -> "Worked-source marks".

## Feed

`source_scattered` and `hostility` are Notable receipts and an Alert only when bad news for the viewer
(`HudWarnVocab.is_bad_news`: a crew of ours scattered, hostility someone else opened). A line with a `source=`
token wears a `Go there` link (`EventDockPanel.source_place_requested`, relayed by `Main` to
`HudLayer.show_source_place`); hostility lines carry no place and no link. `source_hold_ended` carries `source=`, so a line
saying soldiers left a site links to it, for their soldiers and ours.

## Who may warn off, and where

- **`HudBandLaborState.has_tribe()` is the one question**: any player band with a `tribe_id` or a `city_id` (a
  lone band can found a city with no tribe). Demands, unasked pay-to-stay and treaties are a tribe's; a people
  with none can only send soldiers at a place it works too. The sim states `ours_too` on each
  `foreign_workings` row and `treaty_peoples` on the treaty section; the client decodes both and never derives
  either (a band's own crew on the hex does not make a place `ours_too`).
- **The panel's two cases** (`WarnPlacesController._fill_place`): tribe -> the two buttons; no tribe ->
  `Send soldiers...` alone, its hover saying it makes the two peoples enemies (no confirm: the only confirm is the
  contract breach). A place we do not work with nothing standing is not a shared site: it is not listed, lit or
  picked unless we are hostile. Everything that already stands (waiting, refused, paying, held, left, an answer
  owed) keeps its actions: a demand or
  offer made TO us is answered in full with or without a tribe.
- **The Peoples tab moved.** `PeoplesDiplomacy` draws the block in three modes: `MODE_FULL` (the tribe and
  city pages: every line, the places row, the whole strip), `MODE_READ_ONLY` (a band of a people with a tribe:
  name, words, hostile line, a treaty line only when one is in force) and `MODE_NO_TRIBE` (read-only plus the
  band's own waiting answers and the strip without `Propose a treaty`: `Offer peace...` under a hostile
  people, `End treaty` where one outlived the tribe, and `Welcome`; that people has no other page to press
  them on). `Propose a treaty` is greyed, never hidden, for a people not in `treaty_peoples`; the hover is the
  true reason (`HudBandLaborState.in_touch_with`: no live tie -> *None of your bands is in touch with them
  now.*, else *They have no tribe yet. Only tribes make treaties.*).
- **Answers route to where they are taken** (`BandPanelController.focus_dealings`): a treaty or warn-off
  answer for a people with a tribe opens the tribe's or city's page on its Peoples tab (a lone band: the
  nearest tribe's); with no tribe, the band's own tab.
- **Sheets opened from a tribe page** seat their sending band on the map selection without leaving the page
  (`_seat_sheet_band`, `SelectionCardController.select_unlisted_band` when the hex's roster lacks it). The map
  answers that jump as a click on an unselected hex, which selects whoever stands first there, so `_seating_sheet`
  holds the page and the sheet until it has answered. They carry
  the `Paid by` picker (`_build_paid_by_row`, peace and the panel's forms only, and only with more than one band
  that could pay), are sent by ONE sender rule for demand, treaty and peace (`_sender_for_people`: a member with a
  standing road, else the nearest member that knows them and has a free hand, else the nearest that knows them,
  which yields only the true greyed reason), go to the road's other end else the known band of theirs nearest the
  sender (`_send_route`), and survive the page's re-render (`_peoples_sheet_is_for`) without the sender changing.
- **The peace sheet's goods** come from ONE band's stores and ride only with an envoy (the sim refuses goods by
  road): no goods and a road go by road, any goods go with an envoy. The party is never asked, it is
  `peace_party_for`: the fewest people who can carry the goods, at least one, at most the band's free hands. Each
  good's `+` stops at what those free hands carry together (`_trade_carry_cap` on `SHEET_PEACE`). The sim's gate
  (`check_cargo`) refuses a shipment heavier than `workers x carry_per_worker`; the walk's rations are drawn
  apart from the pack afterwards, so they are not in the sum. A payer with a road and no free hand greys the goods
  with the reason and the empty offer still goes. Changing `Paid by` keeps the goods drafted.

## Asks and answers

**An ask from another people opens on the stage and holds End Turn.** `DealingAskController` shows one
`DealingAskCard` per dealing whose receiver is the player and whose sender is another people
(`HudAskVocab.is_ask`), as the stage question `ask:<id>`. A second ask waits behind the first; `Not now`
parks the card but its orb row (`ask_answer`, blocking) still holds the turn. Each dealing is asked once
while it stands (`_asked`; the id leaves with its dealing). Buttons come from `HudAskVocab.buttons` per
kind; a place-naming ask also has the map button beside its place (opens Shared sites on that place), and `Pay to stay...`
and a stay offer's `Counter` open the Shared sites form. The orb lists at most `ATTENTION_MAX_ROWS` asks and
one overflow row (`N more want your answer`) that blocks when any ask it stands for does.
**`Open` on an ask row always puts that ask's card in front** (`bring_forward`), whether it was parked,
queued, already showing or the Peoples tab is open. `AttentionController.build_dealing_attention` skips
asks; what is left is our own bands' items.

**Replies to ours.** `DealingReplyController` reads the sender-side `command_events` through
`HudReplyVocab.parse` (a line needs kind dealing/treaty, our faction, no `from=`, an int `with=`) and lists
this turn's replies (tick is the turn or the one before) in one `Answers` panel, de-duplicated by `seq` for
the life of the world and deferred one frame so asks take the stage first. A refused demand offers
`Send soldiers...`; a counter offers `Answer`, which brings that people's ask forward. A closed panel leaves
an orb way back; a new turn drops it. The event bar lifts the same replies and the promise lines to Notable.
A row's place opens Shared sites while the place is listed. Once it is not (they left), the link selects and
centres the hex on the map (`hex_requested`), and a herd out of view has a plain name with no link.

**The Answers list is sized from its laid-out rows** (`DealingRepliesPanel._fit_list`: the first
`ROWS_MAX_VISIBLE` rows' measured heights plus the gaps, re-measured two frames on), never from a row-height
guess; up to six rows never scroll, past it the list scrolls and ends on a whole row, and a `SCROLLBAR_GAP`
keeps the bar off the answer word. A place's name sits left beside its icon in body type and stays a link.
**A good's art comes from `HudSprites.for_good`** (`provisions` is the `food`
mark; a good with no art draws `HudWidgets.good_mark`'s dot, never a hole).

**Marks on the card.** The Shared sites card leads with the `WarnHexMark` the Peoples row draws: the stands
box with the state's mark (dashed while an envoy walks), the people's
name with `WarnHexMark.outline_of`, all at `CARD_MARK_SIZE`, vertically centred. The replies panel uses the
outline before the name and the refused mark on a refused demand's place.

**The envoy walking home.** A `warn_off.on_the_way` row carries `returning`. A place with such a row stays
`waiting` (same dashed mark and count) and wins over `refused` until the envoy is home; its box reads
`Envoy coming home` (`STANDS_COMING_HOME`, hover `TIP_COMING_HOME`). The key is read as-is.

**Regard faces.** `RegardFace` is one 20 px control: a disc in the colour of the people whose feeling it is,
dark ink features, the goodwill word as the expression (wary: half-closed lids and a frown; neutral: flat
mouth; friendly: smile), a ring a little outside for that people's trust in the other's word (trusted: full
gold; doubted: broken in DANGER; untested: none, the room is still reserved so faces align). Not heard is an
outlined disc with `?`. The Peoples row ends its name line with their face then ours, and the Shared sites
card puts the same pair beside the people's name, both from `RegardFace.specs`, so one people gives one spec
everywhere. THEIR face carries the `known` row (what they think of our word), OURS the `own` row. No `own`
row means total zero, read as neutral through the published cuts; no `known` row is not heard; cuts never
published draw nothing. The hover is one fact per line: the feeling, the reasons, then the word line only when
not untested.

## Hostility and the Peoples tab

A hostile people's row carries the danger line `Hostile since turn N · <who> attacked first`, offers
**Offer peace…** in place of **Propose a treaty**, and greys the dealings the sim refuses while hostile with
`HudWarnVocab.HOSTILE_REFUSAL`. A gift stays open. Contracts are read in the Shared sites
panel, not on the row.

## Harness

`command_guard` drives every new verb and form through the real parser, with the destination BandId and
entity stated for `demand_leave`, `offer_stay` and `propose_peace`, and the reply `counter_stay` for the
paying counter. `ui_preview`'s `warn_off` chapter renders every panel state, the name marks, the waiting line
and orb entry, the form's isolation, the view
following the stage, the sheets, the Peoples row and danger line, a narrow stage, and a real map at 38 places,
far zoom and a real 3840x1050 frame (the harness asserts the image's size; the window is borderless for it, since
the desktop clamps a bordered window's height), each with asserted claims: the form's layout and text size, the
`Cancel` round trip, a goods list taller than the card and a short room (`warn_places_pay_*`), each kind of
place (Farm, tended patch, patch, deposit, land, herd by species) with its name and
icon, the `2 / 3` stepper, the site stepper and its wrap, a site leaving the screen when either people
leaves it, the reveal on open, the picked hex wholly in the clear area and clear of the card (at 1920x1080,
3840x1050 and interface scale 1.15). The chapter's `warn_places_on_the_way_*` frames render the greyed button for a demand and an offer and the
place returning to its actions when the row is gone; the places view lights only the places, which
`map_preview` asserts for a band's own hex. `map_preview`'s places
states assert the shade, each state's
lit hex, the wrap seam, far zoom and the worked outline's colour for a player who is not faction 0.

## Key scripts

| Script | Purpose |
|--------|---------|
| `ui/hud/hud_warn_vocab.gd` (`HudWarnVocab`) | Every word, key and command const of the arc; static funcs only for source wording |
| `ui/hud/WarnOffState.gd` | The section's model, with the source-matching and who-works queries |
| `ui/hud/WarnOffPlaces.gd` | The places model and the look table of each state, shared by panel, mark and map |
| `ui/hud/WarnHexMark.gd` | The small hex swatch control, and the shared hex-edge polyline (solid or dashed) |
| `ui/hud/WarnPlacesPanel.gd` | The Shared sites card: header, site stepper, picked place, stands box, actions |
| `ui/hud/WarnPlacesController.gd` | Owns the panel and the places view: open, step, pick, actions, `view_now()` |
| `ui/PlacesLayer.gd` · `assets/overlay/places_shade.gdshader` | The map's shade, place marks, glow, worked and picked outlines |
| `ui/HexRegionBorder.gd` | The one outer border of a group of touching hexes, shared by the map's people borders and `PlacesLayer` |
| `ui/hud/WarnPlaceHeader.gd` | The place heading (icon, name, nearest words) shared by Shared sites and the ask card |
| `ui/hud/RegardFace.gd` (`RegardFace`) | The regard face control and `specs(band_labor, faction)`; used by the Peoples row and the Shared sites card |
| `ui/hud/hud_ask_vocab.gd` (`HudAskVocab`) | What counts as an ask, its sentence, buttons per kind and the orb row consts |
| `ui/hud/DealingAskCard.gd` · `DealingAskController.gd` | The ask card, and the stage question per ask with the orb rows and `bring_forward` |
| `ui/hud/hud_reply_vocab.gd` (`HudReplyVocab`) | Parses a sender-side command event into a reply row; the word table and timing rule |
| `ui/hud/DealingRepliesPanel.gd` · `DealingReplyController.gd` | The `Answers` panel and its controller: de-dup, deferral, orb way back |
| `ui/hud/PromiseGate.gd` | The break-your-word question and its classifiers |
| `ui/hud/WarnSourceNames.gd` | Herd id to species label for source sentences |
| `ui/hud/WarnOffController.gd` | The soldiers send and its block, the map pick on a source |
