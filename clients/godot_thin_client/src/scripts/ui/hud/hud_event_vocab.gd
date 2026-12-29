class_name HudEventVocab

## Event-dock vocabulary (issue #272, `docs/event_dock_ux_proposal.html` §02/§05) — what an event
## KIND is, how loudly it says it, and how much of it the player asked to hear.
##
## Three questions, kept apart on purpose, because collapsing any two of them is what turns a
## notification system into one undifferentiated stream:
##   • CHANNEL — where it came from. `world` is the sim (a birth, a raid, a discovery); `system` is
##     the client's own plumbing (the command socket dropped, a command was rejected).
##   • RUNG — how loudly. Exactly three, and a kind sits on exactly one. The rung picks the accent
##     and the glyph, and decides which events win a slot when the bar shows fewer than it has.
##   • DETAIL FLOOR — how much. The player's preference is a FLOOR ON THE RUNG LADDER, not a second
##     taxonomy, which is what keeps it three legible options rather than a checklist of kinds.
##
## A vocabulary leaf (`hud-modules.md`) — `const` throughout **except the three THEMED style tables
## and the one function that fills them**: a themed `HudStyle` colour is a `static var`, so a `const`
## table holding one is a parse error and a static-var initializer would freeze at whatever palette
## was loaded before the theme was installed. Everything else here is still a `const`, and it reads only
## `HudStyle`, which reads nothing — so it cannot enter a class-load cycle. The RESOLUTION rules
## that consult these tables live in `EventDockPanel`; the tables live here so a new kind is one
## row in one file rather than a fresh `const` on `HudLayer`.

const HudStyle := preload("res://src/scripts/ui/HudStyle.gd")

# ---- the three importance rungs --------------------------------------------
## "Something was lost, or needs you." Holds its slot until the player has seen it.
const RUNG_ALERT := "alert"
## "The world changed in a way worth knowing." The default floor.
const RUNG_NOTABLE := "notable"
## "A receipt for a thing you asked for." Off by default — this is the retired command feed's
## entire contents.
const RUNG_ROUTINE := "routine"

## Loudest first. Used to rank a pool by importance and to order the detail-level control.
const RUNG_ORDER: Array[String] = [RUNG_ALERT, RUNG_NOTABLE, RUNG_ROUTINE]

## A kind absent from `RUNG_BY_KIND` is a receipt until someone says otherwise — the safe default,
## since an unknown kind that defaulted to Alert would interrupt for anything the sim ever adds.
const DEFAULT_RUNG := RUNG_ROUTINE

## An army event's `hex=x,y` token, and the `side=` of an overrun headquarters the reader took.
const HEX_TOKEN := "hex="
const OVERRUN_SIDE_ATTACKER := "attacker"

# ---- the three channels ----------------------------------------------------
const CHANNEL_WORLD := "world"
const CHANNEL_SYSTEM := "system"
## A battle at the player's camp: its start, each round, a side breaking, its end, and the militia
## failing to muster. Its own channel so a battle's round log can be read alone.
const CHANNEL_BATTLES := "battles"
const CHANNEL_ORDER: Array[String] = [CHANNEL_WORLD, CHANNEL_SYSTEM, CHANNEL_BATTLES]
const CHANNEL_LABELS := {
	CHANNEL_WORLD: "World",
	CHANNEL_SYSTEM: "System",
	CHANNEL_BATTLES: "Battles",
}

## The five kinds a battle writes (`.claude/rules/core_sim/battles.md`), which replaced
## `predator_raid`. Spelled once here so the rung, channel and style tables agree on the set.
const KIND_BATTLE_STARTED := "battle_started"
const KIND_BATTLE_ROUND := "battle_round"
const KIND_BATTLE_GROUP_BROKE := "battle_group_broke"
const KIND_BATTLE_ENDED := "battle_ended"
## The kinds whose detail is the engine's own numbers; rendered by `EventDockPanel.battle_detail_phrase`.
const BATTLE_KINDS := [KIND_BATTLE_STARTED, KIND_BATTLE_ROUND, KIND_BATTLE_GROUP_BROKE, KIND_BATTLE_ENDED]
## One side's losses on a battle row: "6 of yours dead, 1 wounded" (dead first; a side with no losses says nothing).
const BATTLE_YOURS_DEAD_FORMAT := "%d of yours dead"
const BATTLE_YOURS_WOUNDED_FORMAT := "%d of yours wounded"
const BATTLE_THEIRS_DEAD_FORMAT := "%d of theirs dead"
const BATTLE_THEIRS_WOUNDED_FORMAT := "%d of theirs wounded"
const BATTLE_WOUNDED_TAIL_FORMAT := ", %d wounded"
const BATTLE_WOUNDED_FORMAT := "%d wounded"
## Detail keys that count people. The sim writes them as fractional scalars
## (`wounded=0.572`); a notification owes the player whole people, so the dock
## floors the value and hides it below one rather than printing a fraction.
const DETAIL_WHOLE_PEOPLE_KEYS := {"wounded": true, "hunters_wounded": true}
const BATTLE_ROUNDS_ONE := "one round"
const BATTLE_ROUNDS_FORMAT := "%d rounds"
const KIND_MILITIA_SHORT := "militia_short"

## **WAR NEWS: what a victory order did to a camp** (`army/victory.rs`). Two rows per event, one per
## people (`side=lost|gained`), detail `band= from= to= side= captives=`.
## An enemy army entered sight (`army/sighting.rs`): a decision, not a fight. The row offers Attack / Keep going.
const KIND_ARMY_SIGHTED := "army_sighted"
## An enemy recon party entered sight (`army/sighting.rs`): the same decision as an army, worded "Recon sighted".
const KIND_SCOUTS_SIGHTED := "scouts_sighted"
## The kinds whose row offers Attack / Keep going while the sighted entry stays in sight.
const SCOUTS_SIGHTED_LABEL := "Recon sighted"
const SIGHTING_KINDS := [KIND_ARMY_SIGHTED, KIND_SCOUTS_SIGHTED]
## A sighted army closing on one of the viewer's camps, and one halted at a camp's gates (both Alert).
const KIND_ARMY_CLOSING := "army_closing"
const KIND_ARMY_AT_GATES := "army_at_gates"
## A wild predator pack entered a people's sight (Notable), and a sighted pack set off for one of its camps
## (Alert) — `predator_sighted` / `predator_closing` (`.claude/rules/core_sim/fauna.md`, Predators Phase 4).
const KIND_PREDATOR_SIGHTED := "predator_sighted"
const KIND_PREDATOR_CLOSING := "predator_closing"
## Where an army-sighted row's Attack was, once the army is no longer in sight.
const OUT_OF_SIGHT_NOTE := "Out of sight"
const ARMY_SIGHTED_LABEL_FORMAT := "%s sights the %s (%s warriors), %s"
const ARMY_SIGHTED_LABEL_FAR_FORMAT := "We sight the %s (%s warriors), %s"
const ARMY_SIGHTED_DISTANCE_ONE := "1 hex %s"
const ARMY_SIGHTED_DISTANCE_MANY := "%d hexes %s"
const ARMY_SIGHTED_ATTACK_TEXT := "Attack"
const ARMY_SIGHTED_KEEP_GOING_TEXT := "Keep going"
const ARMY_SIGHTED_ATTACK_TOOLTIP := "Open the order of battle and pick who goes after this army."
const ARMY_SIGHTED_KEEP_GOING_TOOLTIP := "Leave it be: nothing is sent."
## **An army the viewer's unit was sent at got away** (`war.rs`): one row per unit that was after it. The dock's label and the
## result panel word it through `HudAftermathVocab` (`escape_label`, `escape_model`).
const KIND_ARMY_GOT_AWAY := "army_got_away"
const KIND_CAMP_RAIDED := "camp_raided"
const KIND_CAMP_RAZED := "camp_razed"
const KIND_CAMP_CONQUERED := "camp_conquered"
const KIND_CAMP_WITHDRAWN := "camp_withdrawn"
## A battle between two other peoples that the viewer had in sight (`battle/witness.rs`): one line when it
## settles, composed by the sim. Never filed for a pack raid or to either side of the fight.
const KIND_BATTLE_WITNESSED := "battle_witnessed"
## The four victory outcomes, one `camp_*` event pair each.
const CAMP_KINDS: Array[String] = [KIND_CAMP_RAIDED, KIND_CAMP_RAZED, KIND_CAMP_CONQUERED, KIND_CAMP_WITHDRAWN]
## Kinds whose label says everything their tokens do (who, where, how far, what happened): no detail phrase is drawn.
const LABEL_ONLY_KINDS := [KIND_ARMY_GOT_AWAY, KIND_ARMY_SIGHTED, KIND_SCOUTS_SIGHTED, KIND_ARMY_CLOSING,
	KIND_ARMY_AT_GATES, KIND_PREDATOR_SIGHTED, KIND_PREDATOR_CLOSING, HudWarnVocab.KIND_HOSTILITY,
	HudWarnVocab.KIND_SOURCE_SCATTERED, HudWarnVocab.KIND_SOURCE_HOLD_ENDED, HudWarnVocab.KIND_SOURCE_RAZED,
	HudWarnVocab.KIND_SOURCE_TAKEN]
const SIDE_LOST := "lost"
const SIDE_GAINED := "gained"
## The label each row reads, composed client-side in the viewer's own words (the sim's "X was raided by Faction 1" says
## neither the viewer's people nor which side they are on). It is the SAME wording as the after-the-battle panel's headline
## (`HudAftermathVocab`); what was taken rides the detail phrase. `{camp}` is the band, `{people}` the other people.
const CAMP_LABEL_GAINED := {
	KIND_CAMP_RAIDED: "You raided {camp}",
	KIND_CAMP_RAZED: "You burned {camp}",
	KIND_CAMP_CONQUERED: "You conquered {camp}",
	KIND_CAMP_WITHDRAWN: "You withdrew from {camp}",
}
const CAMP_LABEL_LOST := {
	KIND_CAMP_RAIDED: "{people} raided {camp}",
	KIND_CAMP_RAZED: "{people} burned {camp}",
	KIND_CAMP_CONQUERED: "{people} conquered {camp}",
	KIND_CAMP_WITHDRAWN: "{people} withdrew from {camp}",
}
## The sim's own wording of the two rows, only for recovering the camp's NAME when the roster does not
## hold the band: the lost row reads "<name> was <past> by ...", the gained "<name> of <people> <past> by us".
const CAMP_SIM_LOST_SPLIT := " was "
const CAMP_SIM_GAINED_SPLIT := " of Faction "
const CAMP_SIM_WITHDRAW_LOST_SPLIT := " withdraws from "
const CAMP_SIM_WITHDRAW_GAINED_SPLIT := "We withdraw from "

## The camp-event label for one row, or "" when `kind` is not a camp event.
static func camp_event_label(kind: String, side: String, band_name: String, people_name: String) -> String:
	var table: Dictionary = CAMP_LABEL_GAINED if side == SIDE_GAINED else CAMP_LABEL_LOST
	if not table.has(kind):
		return ""
	return String(table[kind]).replace("{camp}", band_name).replace("{people}", people_name)

## **THE CAMP'S NAME FOR A CAMP-EVENT ROW**, one resolver for the dock's label and the after-the-battle panel: the roster's
## name for `band=` when it holds the band, else recovered from the sim's own sentence (`label`, unswapped).
static func camp_name_of(roster_name: String, sim_label: String, side: String, kind: String = "") -> String:
	if roster_name != "":
		return roster_name
	if kind == KIND_CAMP_WITHDRAWN:
		if side == SIDE_GAINED:
			var at := sim_label.find(CAMP_SIM_WITHDRAW_GAINED_SPLIT)
			var rest := sim_label.substr(at + CAMP_SIM_WITHDRAW_GAINED_SPLIT.length()) if at != -1 else ""
			var of_at := rest.find(CAMP_SIM_GAINED_SPLIT)
			return rest.substr(0, of_at) if of_at > 0 else rest
		var lost_at := sim_label.find(CAMP_SIM_WITHDRAW_LOST_SPLIT)
		return sim_label.substr(lost_at + CAMP_SIM_WITHDRAW_LOST_SPLIT.length()) if lost_at != -1 else ""
	var split := CAMP_SIM_GAINED_SPLIT if side == SIDE_GAINED else CAMP_SIM_LOST_SPLIT
	var split_at := sim_label.find(split)
	return sim_label.substr(0, split_at) if split_at > 0 else ""

## One `key=value` token of a detail line, "" when absent.
static func detail_token(detail: String, key: String) -> String:
	for fragment in detail.split(DETAIL_PAIR_SEPARATOR, false):
		if fragment.begins_with(key + DETAIL_KEY_VALUE_SEPARATOR):
			return fragment.substr(key.length() + 1)
	return ""

const DETAIL_PAIR_SEPARATOR := " "
const DETAIL_KEY_VALUE_SEPARATOR := "="

## Whether a row's `detail` carries the whole `key=` fragment (a token, never a substring of another).
static func detail_has_key(detail: String, key: String) -> bool:
	for fragment in detail.split(DETAIL_PAIR_SEPARATOR, false):
		if fragment.begins_with(key + DETAIL_KEY_VALUE_SEPARATOR):
			return true
	return false

const DEFAULT_CHANNEL := CHANNEL_WORLD

## The client's OWN kind — socket state, a rejected command, a rollback, and the HUD's own refusals
## ("Quick-hunt · No idle workers to assign"). It is one of two kinds no snapshot ever carries; the
## Inspector's console chatter is routed in under it, because a dropped command socket is something a
## player must be told rather than something to bury in a debug log.
const KIND_SYSTEM := "system"

## The client's SECOND own kind: a receipt for a command the player just issued through the UI —
## "Advance 1 turn.", "Answered the question.", "Stop improving (12, 8).". It restates an action the
## player has this instant taken, so on a notification bar it is pure plumbing, and it is in
## `IGNORED_KINDS` for that reason.
##
## **THE SPLIT FROM `KIND_SYSTEM` IS WHAT MAKES THAT FILTERABLE AT ALL.** Both used to ride
## `system`, so the channel carried an acknowledgement and a FAULT under one name and no kind-level
## rule could separate them. **The boundary is: a command accepted for sending is an echo;
## everything else is a fault.** A rejected or failed send, a lost socket, a resync forced by an
## unapplicable delta and every HUD-side refusal stay `system` — those are exactly when the player
## needs to hear from this channel.
const KIND_COMMAND_ECHO := "command_echo"

## **THE TRANSPORT FAILURE, WORDED AS ONE** — `Not connected to the server — "assign_labor 0 1
## builders 1" was not sent.`
##
## **IT IS NEVER A SIM REFUSAL, AND THE OLD WORDING SAID IT WAS.** The line read
## `Command failed (assign_labor 0 1 builders 1): can't connect`, which reported from play sent a
## player looking for a rules problem that does not exist. A command the sim REFUSES has already been
## written to the socket, and its refusal arrives later on the server's own event stream.
##
##
## **SO THIS CONST NARROWED RATHER THAN WIDENED.** It fires for `ERR_CANT_ACQUIRE_RESOURCE` alone —
## there is no bridge, nothing was attempted — and `COMMAND_REFUSED_FORMAT` below carries the case
## where the bridge answered with a reason. Widening this one to cover both would have traded a wrong
## message for a vague one.
##
## **The underlying error code is NOT quoted**, because it carries nothing a player can act on and
## this site now has exactly one code; `CommandClient` `push_warning`s the bridge's own message for a
## developer, and the Logs console keeps this line verbatim.
const COMMAND_NOT_SENT_FORMAT := "Not connected to the server — \"%s\" was not sent."

## **THE BRIDGE ANSWERED, AND IT SAID NO** — the third outcome the comment above denied for a slice.
##
## **IT NAMES THE SIDE, WHICH IS THE WHOLE CORRECTION.** *"before it left the client"* is true of
## every failure `CommandClient` reports as `ERR_CANT_CONNECT`: a line the bridge could not PARSE, a
## dispatch that never reached the worker, a write the worker could not make, and a wait that timed
## out. None of them is the server refusing anything, and none of them is a dead network — which is
## what the player was being told.
##
## **AND IT CARRIES THE BRIDGE'S OWN REASON, because that reason names the token.** A parse error
## reads `unexpected token "builders"`, which is the one string in this whole path that says what is
## actually wrong; collapsing it to a category is what made the Builders defect unreadable. It is
## quoted verbatim rather than re-worded — a second phrasing of the parser's own answer could only
## drift from it.
const COMMAND_REFUSED_FORMAT := "Refused before it left the client — \"%s\": %s"

## What stands in when the bridge refused without saying why. It should be unreachable — the code
## that selects this message is the one `CommandClient` sets its reason alongside — so the wording
## admits the gap rather than inventing a cause, which is the mistake the whole pair is a repair for.
const COMMAND_REFUSED_UNKNOWN_REASON := "no reason given"

# ---- kinds the DOCK ignores ------------------------------------------------
## Kinds the dock drops at INGEST, in both inlets (`ingest_events` and `note_system`), never storing
## them. **Not a detail floor, not a channel toggle and not a render-time skip**: an ignored kind
## cannot appear at any detail level — `Everything` included — on either channel, in the bar or in
## the expanded log, and it occupies neither a `seq` de-duplication slot nor a retention row.
##
## **AN IGNORED KIND IS NOT A RETIRED KIND.** The event still exists and is still emitted: the sim
## goes on writing it, `Inspector`'s debug console goes on printing every command echo in full, and a
## mod may well want to read it. This table is a DISPLAY FILTER ON ONE SURFACE — the player's
## notification bar — and nothing here removes an event from the client.
const IGNORED_KINDS := {
	KIND_COMMAND_ECHO: true,
}

# ---- kind → rung -----------------------------------------------------------
## Straight from §02 of the proposal. Two entries are worth reading twice:
##   • **`died` SPLITS ON THE BRACKET, and the entry here is the ELDER half plus the fallback.**
##     `DETAIL_STATUS_STYLE` below claims `bracket=working` and `bracket=child` for `RUNG_ALERT`;
##     `bracket=elder` is deliberately absent and lands here, on Notable.
##
##     **The elder half is unchanged and its reasoning still holds:** bands lose elders to cold as a
##     matter of course, and a rung that interrupts for every one of them trains the player to stop
##     reading the bar — the precise failure the three-rung ladder exists to prevent. It stays Notable
##     until an elder means something mechanically.
##
##     ⛔ **THE OTHER HALF WAS WRONG, AND ITS ESCAPE HATCH IS WHAT FAILED.** This entry used to justify
##     Notable for the WHOLE kind on the elder argument alone — which was never an argument about
##     workers or children at all — and then leant on *"a death that MATTERS (a band starving out)
##     announces itself through the starvation and morale channels that already exist"*. Issue #614 is
##     the case that disproves it: temperature mortality is FOOD-INDEPENDENT and leaves morale clamped
##     at 100 %, so a band freezing to death announces itself through NEITHER channel — the player
##     watched the count fall with nothing on the bar but a Notable line they had every reason to
##     skim. Nor is there an elder-style argument to be made for the other two brackets: a worker
##     dying is labour lost whatever killed them, and a child is the band's next worker.
##   • **The demographic kinds split on HEAD-COUNT, and that one line settles all five of them.**
##     `born` / `died` / `migrated` change how many people the band HAS, so they are Notable.
##     `came_of_age` and `aged` move one person between brackets and leave the total untouched, so
##     they are Routine.
##
##     Both halves were learned the hard way, in opposite directions. `born` shipped ROUTINE, i.e.
##     below `DEFAULT_DETAIL_LEVEL`, so a birth never appeared unless the player chose "Everything" —
##     a population counter ticking up while the bar said nothing. `came_of_age` shipped NOTABLE and
##     was reported from a playthrough as **too much noise**: it fires constantly and the population
##     never moves, so it filled the default floor with rows that answered no question.
##
##     Two retired framings, both describing something real on the wrong axis. "A birth is a mouth, a
##     coming-of-age is a pair of hands" measured how much a turn's LABOUR changed; "anything that
##     touches the working-age population" measured which BRACKET moved. Neither is what a rung is
##     for. The rung asks whether the world changed in a way worth knowing, and a settlement gaining
##     or losing a person is the plainest such change there is — while a person having a birthday is
##     not, however consequential the bracket it moves them into.
const RUNG_BY_KIND := {
	HudLeaderVocab.EVENT_DIED: RUNG_ALERT,
	HudLeaderVocab.EVENT_OVERRUN: RUNG_ALERT,
	# Alert — violence, an investment lost, and the client's own faults.
	KIND_BATTLE_STARTED: RUNG_ALERT,
	KIND_BATTLE_GROUP_BROKE: RUNG_ALERT,
	KIND_BATTLE_ENDED: RUNG_ALERT,
	# **WAR NEWS.** A raid or a raze is Notable on both sides: the camp is hurt, not lost, and the player's
	# own raiders coming home with captives is the news they sent them for. A CONQUEST is Alert on both,
	# `band_changed_hands`' argument: a band changes people, which is irreversible. The rung is per KIND
	# (the only per-row override matches a `key=value` fragment on ANY kind), so `side=lost` raids cannot be
	# louder than `side=gained` ones.
	KIND_CAMP_RAIDED: RUNG_NOTABLE,
	# **WARN OFF A SOURCE** (#844): these two are Notable receipts, and an Alert only when the line is bad news for the
	# viewer (a crew of OURS scattered, hostility someone else opened): `HudWarnVocab.is_bad_news`, read by the dock's
	# `_resolve_rung`. A scatter WE did to them is not bad news. A hold ending, a raze and a take are Notable.
	HudWarnVocab.KIND_HOSTILITY: RUNG_NOTABLE,
	HudWarnVocab.KIND_SOURCE_SCATTERED: RUNG_NOTABLE,
	HudWarnVocab.KIND_SOURCE_HOLD_ENDED: RUNG_NOTABLE,
	HudWarnVocab.KIND_SOURCE_RAZED: RUNG_NOTABLE,
	HudWarnVocab.KIND_SOURCE_TAKEN: RUNG_NOTABLE,
	KIND_ARMY_GOT_AWAY: RUNG_NOTABLE,
	KIND_ARMY_SIGHTED: RUNG_NOTABLE,
	KIND_SCOUTS_SIGHTED: RUNG_NOTABLE,
	KIND_ARMY_CLOSING: RUNG_ALERT,
	KIND_ARMY_AT_GATES: RUNG_ALERT,
	KIND_PREDATOR_SIGHTED: RUNG_NOTABLE,
	KIND_PREDATOR_CLOSING: RUNG_ALERT,
	KIND_CAMP_RAZED: RUNG_NOTABLE,
	KIND_CAMP_WITHDRAWN: RUNG_NOTABLE,
	# Other peoples' fight: news, not a threat to the viewer.
	KIND_BATTLE_WITNESSED: RUNG_ROUTINE,
	KIND_CAMP_CONQUERED: RUNG_ALERT,
	# A round and a short muster are the battle's running account, not a new danger.
	KIND_BATTLE_ROUND: RUNG_NOTABLE,
	KIND_MILITIA_SHORT: RUNG_NOTABLE,
	"hunt_danger": RUNG_ALERT,
	KIND_SYSTEM: RUNG_ALERT,
	# **A FOUNDING IS AN ALERT, AND `expedition_arrived` SITTING AT NOTABLE TWO LINES DOWN IS WHY THIS
	# NEEDS SAYING.** The Notable rung is for things that happen to a band as a matter of course — a
	# death, a migration, a party reaching its objective. A founding is the opposite on every count:
	# rare, player-initiated, and the first act in the band economy that cannot be undone
	# (`docs/plan_band_fission.md` §Q6, issue #510). The same kind carries the command's REFUSALS, and
	# a refused irreversible order is exactly as loud as a taken one.
	"band_founded": RUNG_ALERT,
	# **`band_founded`'s TWIN, ONE STEP OUT** — rare, irreversible, and it changes the roster by a
	# whole band. What separates it from a founding is that it is NOT player-initiated: a band walks
	# off to another people (or arrives from one) on the sim's own turn, so the dock is the only place
	# the player can learn of it at all. Notable is for what happens to a band as a matter of course —
	# a death, a migration, a party reaching its objective — and losing or gaining an entire band is
	# not that. This kind was reported from play precisely because it fell to `DEFAULT_RUNG` and so
	# sat below `DEFAULT_DETAIL_LEVEL`: the roster changed and nothing said so.
	#
	# **ONE HANDOVER IS TWO ROWS, one per faction** (`core_sim` `systems::population::
	# push_band_changed_hands_events`), filtered per viewer, so each side sees exactly its own —
	# `side=lost|gained` names which. It takes the Alert rung on BOTH sides: a band arriving is as
	# irreversible as a band leaving, and the gaining player has no other surface that reports it.
	"band_changed_hands": RUNG_ALERT,
	# **A WHOLE PARTY WALKING OFF TO ANOTHER PEOPLE** (issue #512, `docs/plan_band_fission.md`
	# §Defection) — `band_changed_hands`' twin one scale down, and Alert on the same argument: it is
	# irreversible, not player-initiated, and the dock is the only surface that reports it. Also one
	# event as two rows, `side=lost|gained`.
	#
	# **BOTH SIDES ARE ALERT, and the gained side would have been Notable if it could be.** The only
	# per-row override this vocabulary has is `DETAIL_STATUS_STYLE`, which matches a `key=value`
	# fragment on ANY kind — so a `side=gained` row there would demote `band_changed_hands`' gained
	# half too. One rung per kind, and the louder one is right for the side that lost people.
	#
	# The lost row names NO place by design (*"Your scouting party has left your control."*, detail
	# `side=lost expedition=<bits>`): no `band=` and no coordinate, so it renders no jump and an empty
	# detail phrase — the party is out of contact and the notice says only that it is gone.
	"party_defected": RUNG_ALERT,
	# **A CUT-OFF BAND BECOMING ITS OWN PEOPLE** (issue #284, `docs/plan_band_fission.md`
	# §Independence) — `band_changed_hands`' sibling with no second faction behind it: the band's
	# grievance crossed the threshold while it was out of touch, and it now leads itself. Two rows,
	# `side=lost|gained` (`band= from= to=`). Alert on BOTH sides for `party_defected`'s reason: the
	# only per-row override is a `key=value` fragment matched on ANY kind, so a `side=gained` demotion
	# would reach the other two handover kinds too.
	"band_broke_away": RUNG_ALERT,
	# **A BAND LOSING TOUCH WITH ITS PEOPLE'S HEART** (issue #284) — the warning one step before
	# `band_broke_away`, detail `band=`. Notable: nothing is lost yet, a visit restores contact, and
	# the band panel's Bond readout carries the rest of the story.
	"lost_touch": RUNG_NOTABLE,
	# **ANOTHER PEOPLE'S CULTURE BEGINNING TO PULL ONE OF THE VIEWER'S BANDS** (#820, detail
	# `band=<id> faction=<pulling people id>`). Notable: nothing is lost, joining does not exist yet,
	# and the band's Beliefs row carries the standing reading. Both ids are named on screen
	# (`BAND_ID_TOKEN_LABELS`, `PEOPLE_ID_TOKEN_KEYS`).
	"culture_pull": RUNG_NOTABLE,
	# **A BAND ACCEPTING A LEADER** (#859, detail `kind=chief|elder_council name=<name>`). Notable: it
	# is a one-time change in who speaks for a band, nothing is lost, and the label ("Orrin is chief" /
	# "The elders' council forms; Orrin speaks for it") already names the person and the form, so
	# `kind` (hidden below) and `name` add nothing as raw tokens.
	"leader_emerged": RUNG_NOTABLE,
	# **A LEADER JOINING THE POOL OR TAKING A POST** (#956): who speaks for whom changed, nothing is lost.
	# Their `leader=` details are ids and repeats of the label, so `EventDockPanel.detail_phrase` shows none.
	HudLeaderVocab.EVENT_ROSE: RUNG_NOTABLE,
	HudLeaderVocab.EVENT_POSTED: RUNG_NOTABLE,
	# A leader grown old: there is still time to choose who follows.
	HudLeaderVocab.EVENT_OLD: RUNG_NOTABLE,
	# **A TRIBE FORMING, A BAND JOINING OR LEAVING ONE, A TRIBE BREAKING UP** (#861, detail `tribe=<id>`,
	# plus `kind=` / `leader=` on a forming). Notable, `leader_emerged`'s rung: the people's organisation
	# changed and nothing is lost. Left unlisted they took `DEFAULT_RUNG` and a tribe formed silently.
	"tribe_formed": RUNG_NOTABLE,
	"tribe_band_joined": RUNG_NOTABLE,
	"tribe_band_left": RUNG_NOTABLE,
	"tribe_dissolved": RUNG_NOTABLE,
	# **A CITY FALLING, A BAND BECOMING A WARD OF ONE OR CUT OFF FROM IT** (#865, labels built in the sim). A fallen city
	# is an investment lost, the Alert rung's own description; a ward joining or leaving is the tribe lines' Notable.
	"city_fell": RUNG_ALERT,
	"ward_joined": RUNG_NOTABLE,
	"ward_left": RUNG_NOTABLE,
	# **A MATERIAL THE STANDING BILLS EAT FASTER THAN IT ARRIVES** (`docs/plan_standing_upkeep.md`
	# §4.9 item 12). Alert, and it NAMES THE BAND — this line is what replaced the faction `Gear`
	# row's `⚠ 1 band` → *which band* drill-down, and a faction-level warning that says something is
	# wrong and not where is exactly what that path existed to avoid. An investment is about to start
	# coming apart for want of a good, which is the Alert rung's own description
	# (*violence, an investment lost, the client's own faults*).
	#
	# **THE SIM EDGE-GATES IT**, so this rung never means "every turn": one line per band per material
	# on the crossing, not a level test.
	"material_shortfall": RUNG_ALERT,
	# **A BENCH THAT WILL RUN SHORT OF A RAW MATERIAL IS NOTABLE, NOT ALERT** — nothing is lost yet: the
	# bench stalls and recovers when stock arrives. Contrast `material_shortfall`'s Alert above, where an
	# investment is falling down. Edge-gated sim-side like it.
	"bench_material_short": RUNG_NOTABLE,
	# **A KIT CROSSING A `life_readout` SEAM** — and its RUNG is the seam, not the kind, so this entry
	# is the FALLBACK for a line carrying no `severity=` token at all. `DETAIL_STATUS_STYLE` below
	# claims `severity=warn` (Notable) and `severity=danger` (Alert); the quieter of the two is the
	# honest default for an unlabelled one, because a kit wearing out is a thing to know about and
	# only the inner seam is a thing to stop for.
	"kit_life": RUNG_NOTABLE,
	# Notable — the world changed in a way worth knowing.
	# **THE ELDER HALF OF `died`, and the fallback for a line carrying no `bracket=` token.**
	# `DETAIL_STATUS_STYLE` claims `bracket=working` / `bracket=child` for Alert; see the split's
	# reasoning above the table. Same shape as `kit_life`, whose rung is its `severity=` token.
	"died": RUNG_NOTABLE,
	"migrated": RUNG_NOTABLE,
	"site_discovered": RUNG_NOTABLE,
	# **A GATHERING IS NOTABLE, NOT AN ALERT** (#698) -- two peoples met and the faction's belief shared;
	# announced the way a discovery is (this line plus a turn-orb row), and good news, not a danger.
	"gathering_held": RUNG_NOTABLE,
	# A settlement reaching a new stage (#176): the world changed in a way worth knowing, not a danger.
	"settlement_stage_reached": RUNG_NOTABLE,
	"campaign_milestone": RUNG_NOTABLE,
	"campaign_victory": RUNG_NOTABLE,
	"expedition_arrived": RUNG_NOTABLE,
	"expedition_returned": RUNG_NOTABLE,
	"tame": RUNG_NOTABLE,
	"born": RUNG_NOTABLE,
	# **A SHIPMENT LANDING IS NOTABLE, NOT AN ALERT** (arc #527). It is the one expedition event that
	# happens where OTHER PEOPLE live, which is what earns it a kind of its own — but the ladder asks
	# how loudly, not how novel, and the Notable rung is for a change in the world worth knowing
	# about. It sits exactly beside `expedition_arrived`: a party reached where it was going and did
	# the thing it was sent to do. Alert is for violence, an investment lost and an irreversible
	# player-initiated act (`band_founded`), and a delivery the player asked for turns ago is none of
	# those. A REFUSED shipment is not this kind at all — a rejected command rides `system`, which is
	# already Alert.
	"trade_delivered": RUNG_NOTABLE,
	# **DEALINGS AND TREATIES ARE RECEIPTS UNTIL AN ANSWER IS AT STAKE** (early diplomacy, #233). Both
	# kinds ride Routine -- a post, a withdrawal, a counter, a treaty formed or amended are things the
	# player asked for or already saw on the Trade tab -- and the moments that are not receipts are lifted
	# by the detail, not the kind: a dealing line whose `status=` is `offered` (addressed TO YOU, whose
	# window is one turn), `accepted`, `refused`, `declined`, `expired` or `failed` (how it ended:
	# `DEALING_NOTABLE_STATUS_TOKENS`), a treaty proposal `status=offered`, and a treaty broken by the
	# OTHER people (`breach_against_us`). Stated rather than left to `DEFAULT_RUNG`, so the choice is on the
	# page.
	"dealing": RUNG_ROUTINE,
	"treaty": RUNG_ROUTINE,
	# Routine — bracket transitions, and receipts for things the player asked for.
	"came_of_age": RUNG_ROUTINE,
	"aged": RUNG_ROUTINE,
	"forage": RUNG_ROUTINE,
	"hunt": RUNG_ROUTINE,
	"sow": RUNG_ROUTINE,
	"cultivate": RUNG_ROUTINE,
	"corral": RUNG_ROUTINE,
	"scout": RUNG_ROUTINE,
	"cancel_order": RUNG_ROUTINE,
	"expedition_sent": RUNG_ROUTINE,
}

# ---- kind → channel --------------------------------------------------------
## Only the client's own kinds are not world events, so this table names the exceptions and every
## other kind takes `DEFAULT_CHANNEL`. Listing all twenty world kinds here would be a second place
## to forget a row.
##
## `KIND_COMMAND_ECHO` is listed even though `IGNORED_KINDS` means the dock never reaches this lookup
## for it: the channel a kind belongs to is a fact about the kind, independent of one surface's
## decision to hide it. Left out, dropping it from `IGNORED_KINDS` would silently file command
## receipts on the WORLD channel beside the births and the raids.
const CHANNEL_BY_KIND := {
	KIND_SYSTEM: CHANNEL_SYSTEM,
	KIND_COMMAND_ECHO: CHANNEL_SYSTEM,
	KIND_BATTLE_STARTED: CHANNEL_BATTLES,
	KIND_BATTLE_ROUND: CHANNEL_BATTLES,
	KIND_BATTLE_GROUP_BROKE: CHANNEL_BATTLES,
	KIND_BATTLE_ENDED: CHANNEL_BATTLES,
	KIND_MILITIA_SHORT: CHANNEL_BATTLES,
	# War news is the WORLD's news, not the running account of a fight, so it stays off the Battles channel.
	KIND_CAMP_RAIDED: DEFAULT_CHANNEL,
	KIND_ARMY_GOT_AWAY: CHANNEL_BATTLES,
	KIND_ARMY_SIGHTED: CHANNEL_BATTLES,
	KIND_SCOUTS_SIGHTED: CHANNEL_BATTLES,
	KIND_ARMY_CLOSING: CHANNEL_BATTLES,
	KIND_ARMY_AT_GATES: CHANNEL_BATTLES,
	KIND_CAMP_RAZED: DEFAULT_CHANNEL,
	KIND_CAMP_WITHDRAWN: DEFAULT_CHANNEL,
	KIND_BATTLE_WITNESSED: DEFAULT_CHANNEL,
	KIND_CAMP_CONQUERED: DEFAULT_CHANNEL,
	# **A KIT WEARING OUT AND A GOOD RUNNING OUT ARE WORLD EVENTS**, on the channel that carries the
	# births and the raids — they happen to a BAND, in the world, on the sim's own turn, exactly as a
	# rung going feral does. They are stated rather than left to `DEFAULT_CHANNEL` for the reason the
	# comment above gives about `KIND_COMMAND_ECHO`: a channel is a fact about the kind, and these
	# two are the ones most easily mistaken for client chatter, since the remedy for both is
	# something the PLAYER does.
	"kit_life": DEFAULT_CHANNEL,
	"material_shortfall": DEFAULT_CHANNEL,
	"bench_material_short": DEFAULT_CHANNEL,
}

# ---- rung → glyph + accent -------------------------------------------------
## The accent a row wears when no kind- or detail-specific style claims it. `HudStyle` is the
## palette authority — there are no hexes here.
## **BUILT IN `apply_palette` BELOW, NOT HERE** — every entry carries a themed `HudStyle` colour, which
## is a `static var`, so a `const` table is a parse error and a static-var initializer would freeze at
## whatever palette was loaded before the theme was installed. Same for the two tables under it.
static var RUNG_STYLE := {}

## THREAT / CASUALTY kinds carry the SAME danger hue as the map overlay that draws them, so the bar
## accent and the map wash speak one danger language. Absorbed verbatim from the retired
## `CommandFeedController.KIND_STYLE` (Predators Phase 3). Consulted only for the kinds it names;
## every other kind takes its rung's style above.
static var KIND_STYLE := {}

## **AN INVESTMENT LOST, ON A CHANNEL THAT OTHERWISE CARRIES GOOD NEWS** (issue #442). A rung going
## feral, and an assignment dropped because the band ran out of people, ride their VERB's own kind
## (`cultivate` / `sow` / `forage` / `hunt`) — deliberately, so a rung's whole life reads on one
## channel — which means the loss is the same KIND as the completion that preceded it. `KIND_STYLE`
## cannot separate them; the sim's own `status=` token can.
##
## **MATCHED AS A WHOLE SPACE-DELIMITED `key=value` FRAGMENT, NEVER A BARE SUBSTRING** — the sim
## writes `"status=feral reason=untended …"`, and a substring test on `feral` would also fire on a
## species key or a tile label containing the word. WARN amber rather than the raid crimson: this is
## a loss the player caused by looking away and can still reverse, not an attack.
##
## **A ROW THIS TABLE CLAIMS TAKES ITS `rung` FROM HERE, WHATEVER ITS KIND SAYS** — that is the whole
## point of it, and it is the only override above `RUNG_BY_KIND`. The rung rides in the STYLE entry
## rather than in a second table beside it, deliberately: two tables would be two memberships, and a
## token added to one and forgotten in the other is a row that wears the loss accent at the kind's own
## rung — i.e. looks perfectly right in a frame and is invisible at the player's floor.
##
## **THE FIVE TOKENS SPLIT ACROSS TWO RUNGS, and the ladder's own words decide which:**
##   • ALERT — `feral` and `lapsed`, both listed under Alert in §02. An investment is GONE: a rung has
##     reverted, or a labor row has been destroyed outright and taken its queued build with it.
##   • NOTABLE — `trimmed`, `pruned` and `stalled`, where the player has less than they set and
##     nothing is destroyed.
##     Routine is *"bracket transitions, and receipts for things the player asked for"*, and a crew
##     cut is the opposite of a receipt: the player asked for six and got three. Notable is *"the
##     world changed in a way worth knowing"*, which is exactly what a shrunken crew is. **Not
##     Alert** — this ladder's own calibration puts a DEATH at Notable (see `RUNG_BY_KIND`), and a
##     shed crew is a consequence of one.
##
## ⛔ **`stalled` IS THE THIRD NOTABLE TOKEN, AND NEITHER OF THE OTHER TWO WOULD HAVE BEEN TRUE**
## (`systems::labor::announce_shed_bench`). A short band thins the crafting BENCH, and on the last
## hand the job stops: `trimmed` says *the crew is smaller and the source is still worked*, and a
## bench at zero is not worked; `lapsed` says *the row is GONE and its investment with it*, and the
## bench keeps its recipe, its progress, its finished count and the materials it had already drawn —
## re-staffing resumes rather than restarts. So `lapsed` would be false AND would shout, on a state
## one command undoes.
##
## **A BENCH THAT STILL HAS HANDS ON IT IS A `trimmed`**, in that token's own terms, and reuses it —
## `kind=bench` rather than a fourth token. This one exists only for the state neither describes.
##
## **AND IT NEEDED A ROW HERE AT ALL BECAUSE `craft` IS NOT IN `RUNG_BY_KIND`**, so it takes
## `DEFAULT_RUNG` (`RUNG_ROUTINE`) — under the dock's own default floor. Without this entry a craft
## crew disappearing would announce itself to nobody, which is the exact defect the `trimmed` /
## `pruned` split was added to close, one web over.
##
## **AND THE TWO RUNGS ARE DRAWN APART** — `STATUS_SHED_GLYPH` against `STATUS_REDUCED_GLYPH`, below.
## For a release they were not, which left this split filter-only and unreadable on the line.
##
## **WITHOUT THE SPLIT BOTH NEW TOKENS WERE SILENT.** `trimmed` and `pruned` ride their VERB's kind
## (`forage` / `hunt` / `cultivate` / `corral`), every one of which is `RUNG_ROUTINE`, and the dock's
## `DEFAULT_DETAIL_LEVEL` is `RUNG_NOTABLE` — so a band going 6 → 3 announced itself to nobody on
## default settings, which is the exact defect the sim-side announcement was added to close.
##
## ⛔ **THE GLYPH TRACKS THE RUNG, AND THAT IS A RULE RATHER THAN A COINCIDENCE.** All four tokens wore
## `⚠` for a release, so the split above did real work in FILTERING and was invisible on the line — and
## a player reading two identically-drawn rows at two different rungs concludes the ladder is
## arbitrary. Reported from play as *"losing hunts and scouts is an alert but foragers are notable"*,
## which is not the rule at all: the rule is trimmed-vs-lapsed, and it only LOOKS like a kind split
## because a scout usually stands one or two hands and lapses on the first shed, where a forage row
## trims several times first.
##
## So the mark is the RUNG's, not the status's:
##   • `STATUS_SHED_GLYPH` (`⚠`) on the ALERT pair, and nowhere else in this table. It means *something
##     is wrong* everywhere else in this HUD, and it means that here too: the row is gone.
##   • `STATUS_REDUCED_GLYPH` (`▾`) on the NOTABLE set. A downward mark says *less than you set* —
##     fewer hands on the row, a narrower take from it, or a bench standing idle — which is exactly
##     what those three tokens report, and it is the difference the `⚠` was swallowing.
##
## **THE COLOUR DOES NOT MOVE.** Both pairs stay `HudStyle.WARN`: a trim is still unwelcome and still
## the player's to reverse, so demoting the amber would trade an over-loud row for an invisible one.
## The glyph is what carries the rung; the amber carries *this is not good news*.
##
## **NOTHING ELSE MOVES EITHER** — no rung, no `RUNG_ORDER`, no detail-level floor, no filtering. This
## is a render fix for a ladder that was already correct and could not be seen.
##
## **A FUTURE STATUS ADDED AT `RUNG_NOTABLE` WEARING `⚠` IS VISIBLY WRONG**, and that is the whole
## reason this is written down beside the table rather than left to be inferred from it — the two
## consts are named for their RUNGS, so the wrong pairing does not even read as a sentence.
##
## **THE TABLE IS NOT `status=`-ONLY, AND THE TWO `severity=` ROWS ARE WHY IT SAYS `key=value`**
## (`docs/plan_standing_upkeep.md` §4.9 item 12). A `kit_life` line's rung is the `life_readout` SEAM
## it crossed, which the sim writes as `severity=warn|danger` — resolved by
## `snapshot::crafting::life_severity` off `equipment.json`'s own `warn_fraction` 0.34 /
## `danger_fraction` 0.10, so ⛔ **no threshold is invented on this side.** The mechanism this table
## already is — a rung overridden by a whole space-delimited fragment — is exactly the job, so the
## split rides it rather than a parallel table beside it.
##
## **THE GLYPH TRACKS THE RUNG THERE TOO**: `⚠` on `severity=danger`, `▾` on `severity=warn`. A kit at
## a tenth of its life is an investment about to be lost; one at a third is *less than you had*, which
## is precisely what the reduced mark means everywhere else here.
##
## **`status=outrunning` AGREES WITH ITS KIND RATHER THAN OVERRIDING IT** — `material_shortfall` is
## already Alert. It is listed for the two things only a member of this table gets: the `⚠` its rung
## names, and eligibility for `DETAIL_STATUS_WORK_LINK`'s band jump, which `_detail_status_key`
## returns no token for otherwise. **Warn amber, not the raid crimson**, exactly as `feral` and
## `lapsed`: a loss the player can still head off by crafting or by holding less, not an attack.
##
## **BUILT IN `apply_palette` BELOW, NOT HERE** — every entry carries a themed `HudStyle` colour,
## which is a `static var`, so a `const` table is a parse error. The `rung` beside the colour is NOT
## themed and does not change with the palette; it rides in the same entry because a row's rung and
## its accent are one membership.
static var DETAIL_STATUS_STYLE := {}

## **A TREATY BROKEN BY THE OTHER PEOPLE** (early diplomacy, #233) -- the one line the status table cannot
## claim, because it is told to BOTH sides with the same `status=ended` and the difference is a comparison:
## `with=<the other people> breaker=<who broke it>`. The viewer's own breach reads `breaker` as itself and
## `with` as the partner, so the two differ; a breach against the viewer has the partner as the breaker,
## so they match. `breaker=0` with a partner that is not people 0 is a lapse (that people is no more),
## which is neither. Matched on whole `key=value` fragments like every other detail test here.
const BREACH_STATUS_TOKEN := "status=ended"
const BREACH_WITH_KEY := "with"
const BREACH_BREAKER_KEY := "breaker"
const KIND_TREATY := "treaty"
const KIND_DEALING := "dealing"
const OFFERED_STATUS_TOKEN := "status=offered"

## **THE MOMENTS OF A DEALING THE PLAYER CANNOT AFFORD TO MISS** (early diplomacy, #233): an offer, proposal
## or REPLY ADDRESSED TO YOU (`offered`, written to the RECEIVER alone, whose window is one turn: silence
## refuses it), and how a dealing ENDED (`accepted`, `refused`, `declined`, `expired`, `failed`), because
## each says goods moved or a bargain fell through. `posted`, `withdrawn` and `countered` are receipts of
## the player's own act and stay Routine.
const DEALING_NOTABLE_STATUS_TOKENS: Array[String] = [
	"status=offered", "status=accepted", "status=refused", "status=declined", "status=expired",
	"status=failed",
]

## The stay-offer and promise lines that matter as much: a payment made or lost, a promise broken (#844). The one
## `left` that does is the other people's, and `HudReplyVocab.parse` reads that.
const PROMISE_NOTABLE_STATUS_TOKENS: Array[String] = [
	"status=promise_broken", "status=paid", "status=payment_failed", "status=payment_lost",
]

## Is this line one of those moments? A treaty line is Notable only when it is `status=offered` to us (a
## treaty ending is `is_treaty_end`'s). It is decided here rather than in `DETAIL_STATUS_STYLE` because
## that table's glyph is the rung's WARNING mark (`▾` on Notable, "less than you had") and an answer is
## not a loss: the row takes the Notable rung's own `✦` and ink.
static func is_notable_dealing_line(kind: String, detail: String) -> bool:
	var tokens := detail.split(" ", false)
	if kind == KIND_TREATY or kind == KIND_DEALING:
		# An answer to what WE asked, told to the sender (`HudReplyVocab`), and the promises kept or broken (#844).
		if not HudReplyVocab.parse({"kind": kind, "faction": HudConst.PLAYER_FACTION_ID, "detail": detail},
				HudConst.PLAYER_FACTION_ID).is_empty():
			return true
		for promise_token in PROMISE_NOTABLE_STATUS_TOKENS:
			if tokens.has(promise_token):
				return true
	if kind == KIND_TREATY:
		return tokens.has(OFFERED_STATUS_TOKEN)
	if kind != KIND_DEALING:
		return false
	for token in DEALING_NOTABLE_STATUS_TOKENS:
		if tokens.has(token):
			return true
	return false

## Is this line a treaty ending (either side's)? Its rung is then decided by `breach_against_us` ALONE --
## the status table's `reason=hospitality_closed` row would otherwise lift the breaker's own receipt.
static func is_treaty_end(kind: String, detail: String) -> bool:
	return kind == KIND_TREATY and detail.split(" ", false).has(BREACH_STATUS_TOKEN)

static func breach_against_us(kind: String, detail: String) -> bool:
	if kind != KIND_TREATY or detail == "":
		return false
	var ended := false
	var with_id := ""
	var breaker_id := ""
	for token in detail.split(" ", false):
		if token == BREACH_STATUS_TOKEN:
			ended = true
		elif token.begins_with(BREACH_WITH_KEY + "="):
			with_id = token.substr(BREACH_WITH_KEY.length() + 1)
		elif token.begins_with(BREACH_BREAKER_KEY + "="):
			breaker_id = token.substr(BREACH_BREAKER_KEY.length() + 1)
	return ended and with_id != "" and with_id == breaker_id

## The mark a breach against the viewer wears: the reduced-and-unwelcome amber the table above uses for
## "less than you had", built in `apply_palette` for the same reason the others are.
static var BREACH_STYLE := {}

## **THE ALERT PAIR'S MARK** — `feral` and `lapsed`, an investment GONE. The same `⚠` the ladder's own
## `RUNG_ALERT` style wears and the same one every hazard in this HUD wears, which is exactly why it
## is worth keeping exclusive: a mark that also appears on a routine crew cut means nothing anywhere.
const STATUS_SHED_GLYPH := "⚠"

## **THE NOTABLE PAIR'S MARK** — `trimmed` and `pruned`, the source still worked and by less than the
## player set. `▾` rather than a second hazard: it points DOWN, which is the whole content of both
## tokens, and it reads as a quantity changing rather than as a fault.
##
## **IT IS ONE MARK FOR ALL THREE, BECAUSE THEY ARE ONE CLASS.** A trim cuts the hands, a prune
## narrows what the hands still standing there take, and a stall leaves a bench with none — three
## mechanisms, one sentence to the player (*you asked for more than you are getting*), one rung, and
## therefore one mark. A per-status pictogram would put the glyph back to tracking the MECHANISM,
## which is the thing this rule exists to stop, and `stalled` is the first token added since the rule
## was written — it takes the mark its RUNG names and nothing else is decided about it.
const STATUS_REDUCED_GLYPH := "▾"

## Install the current `HudStyle` palette into the three style tables above and the turn stamp's ink.
## Called by `HudPalette.apply()` after `HudStyle.apply_palette`; takes no palette of its own, because
## every value here is a HUD colour this module only re-states in an event's vocabulary.
static func apply_palette() -> void:
	RUNG_STYLE = {
		RUNG_ALERT: {"glyph": "⚠", "color": HudStyle.DANGER},
		RUNG_NOTABLE: {"glyph": "✦", "color": HudStyle.SIGNAL},
		RUNG_ROUTINE: {"glyph": "◦", "color": HudStyle.INK_FAINT},
	}
	KIND_STYLE = {
		HudLeaderVocab.EVENT_ROSE: {"glyph": "★", "color": HudStyle.SIGNAL},
		HudLeaderVocab.EVENT_POSTED: {"glyph": "★", "color": HudStyle.SIGNAL},
		KIND_BATTLE_STARTED: {"glyph": "⚔", "color": HudStyle.THREAT_ACCENT},
		KIND_BATTLE_ROUND: {"glyph": "⚔", "color": HudStyle.THREAT_ACCENT},
		KIND_BATTLE_GROUP_BROKE: {"glyph": "⚔", "color": HudStyle.THREAT_ACCENT},
		KIND_BATTLE_ENDED: {"glyph": "⚔", "color": HudStyle.THREAT_ACCENT},
		KIND_MILITIA_SHORT: {"glyph": "⚠", "color": HudStyle.HUNT_DANGER_ACCENT},
		KIND_CAMP_RAIDED: {"glyph": "⚔", "color": HudStyle.THREAT_ACCENT},
		HudWarnVocab.KIND_HOSTILITY: {"glyph": "⚔", "color": HudStyle.THREAT_ACCENT},
		HudWarnVocab.KIND_SOURCE_SCATTERED: {"glyph": "⚔", "color": HudStyle.THREAT_ACCENT},
		HudWarnVocab.KIND_SOURCE_HOLD_ENDED: {"glyph": "⚔", "color": HudStyle.WARN},
		HudWarnVocab.KIND_SOURCE_RAZED: {"glyph": "⚔", "color": HudStyle.THREAT_ACCENT},
		HudWarnVocab.KIND_SOURCE_TAKEN: {"glyph": "⚔", "color": HudStyle.THREAT_ACCENT},
		KIND_ARMY_GOT_AWAY: {"glyph": "⚔", "color": HudStyle.WARN},
		KIND_ARMY_SIGHTED: {"glyph": "⚔", "color": HudStyle.WARN},
		KIND_SCOUTS_SIGHTED: {"glyph": "⚔", "color": HudStyle.WARN},
		KIND_ARMY_CLOSING: {"glyph": "⚔", "color": HudStyle.WARN},
		KIND_ARMY_AT_GATES: {"glyph": "⚔", "color": HudStyle.THREAT_ACCENT},
		KIND_PREDATOR_SIGHTED: {"glyph": "⚠", "color": HudStyle.HUNT_DANGER_ACCENT},
		KIND_PREDATOR_CLOSING: {"glyph": "⚠", "color": HudStyle.THREAT_ACCENT},
		KIND_CAMP_RAZED: {"glyph": "⚔", "color": HudStyle.THREAT_ACCENT},
		KIND_CAMP_WITHDRAWN: {"glyph": "⚔", "color": HudStyle.THREAT_ACCENT},
		KIND_BATTLE_WITNESSED: {"glyph": "⚔", "color": HudStyle.INK_DIM},
		KIND_CAMP_CONQUERED: {"glyph": "⚔", "color": HudStyle.THREAT_ACCENT},
		"hunt_danger": {"glyph": "⚠", "color": HudStyle.HUNT_DANGER_ACCENT},
	}
	DETAIL_STATUS_STYLE = {
		"status=feral": {"glyph": STATUS_SHED_GLYPH, "color": HudStyle.WARN, "rung": RUNG_ALERT},
		"status=lapsed": {"glyph": STATUS_SHED_GLYPH, "color": HudStyle.WARN, "rung": RUNG_ALERT},
		"status=trimmed": {"glyph": STATUS_REDUCED_GLYPH, "color": HudStyle.WARN, "rung": RUNG_NOTABLE},
		"status=pruned": {"glyph": STATUS_REDUCED_GLYPH, "color": HudStyle.WARN, "rung": RUNG_NOTABLE},
		"status=stalled": {"glyph": STATUS_REDUCED_GLYPH, "color": HudStyle.WARN, "rung": RUNG_NOTABLE},
		# **A RUNG SLIPPING IS ROUTINE, its loss is the Alert.** The sim's `announce_rung_decay` writes
		# one Info line per slip (`Field at (44, 24) is slipping — 94%`) and one `status=feral` line
		# per loss. The slip is a meter moving, still reversible by staffing the keeping, so it takes
		# the reduced mark in warn amber and stays below the default floor.
		"status=slipping": {"glyph": STATUS_REDUCED_GLYPH, "color": HudStyle.WARN,
			"rung": RUNG_ROUTINE},
		"severity=warn": {"glyph": STATUS_REDUCED_GLYPH, "color": HudStyle.WARN,
			"rung": RUNG_NOTABLE},
		# **A POST THAT ENDS WITHOUT THE PLAYER ASKING IS NOTABLE** (issue #774): hospitality withdrawn from the
		# party or the host gone. The player's own recall
		# (`reason=recalled`) is a receipt for something asked for and stays on the kind's Routine rung.
		"reason=hospitality_closed": {"glyph": STATUS_REDUCED_GLYPH, "color": HudStyle.WARN,
			"rung": RUNG_NOTABLE},
		"reason=host_gone": {"glyph": STATUS_REDUCED_GLYPH, "color": HudStyle.WARN,
			"rung": RUNG_NOTABLE},
		# The party's HOME band is gone: nobody is left to feed or hear them, so the post ends.
		"reason=home_gone": {"glyph": STATUS_REDUCED_GLYPH, "color": HudStyle.WARN,
			"rung": RUNG_NOTABLE},
		# **NO WAY THROUGH** — a party turns home, or a band stops or keeps trying, without the player asking. A line
		# that also carries `status=lapsed` matches that token first and keeps the Alert rung.
		"reason=no_way_through": {"glyph": STATUS_REDUCED_GLYPH, "color": HudStyle.WARN,
			"rung": RUNG_NOTABLE},
		# **ARRIVING AT THE REMEMBERED PLACE AND FINDING NOBODY** — the host (station) or the receiving
		# band (trade) was not where the tie last saw them. Same rung as `host_gone`: a post or a
		# delivery ended without the player asking. `destination=<id>` / `host=<id>` carry the band.
		"reason=host_not_found": {"glyph": STATUS_REDUCED_GLYPH, "color": HudStyle.WARN,
			"rung": RUNG_NOTABLE},
		"reason=destination_not_found": {"glyph": STATUS_REDUCED_GLYPH, "color": HudStyle.WARN,
			"rung": RUNG_NOTABLE},
		"severity=danger": {"glyph": STATUS_SHED_GLYPH, "color": HudStyle.WARN,
			"rung": RUNG_ALERT},

		"status=outrunning": {"glyph": STATUS_SHED_GLYPH, "color": HudStyle.WARN,
			"rung": RUNG_ALERT},
		# The bench forecast: less than you asked for, nothing lost — the reduced mark of its rung.
		"status=bench_short": {"glyph": STATUS_REDUCED_GLYPH, "color": HudStyle.WARN,
			"rung": RUNG_NOTABLE},

		# **A DEATH'S RUNG IS ITS BRACKET** (issue #614). `bracket=elder` is deliberately NOT here:
		# it falls through to `died`'s own `RUNG_NOTABLE`, which is the half of the old rule that
		# survived. These two are the half that did not — see the split above `RUNG_BY_KIND`.
		#
		# **DANGER, not the WARN every other row in this table wears.** The amber ones are an
		# investment lost or a crew cut, which the player can still reverse; a person is dead. This is
		# the ladder's own `RUNG_ALERT` ink, and the glyph tracks the rung exactly as it does above.
		"bracket=working": {"glyph": STATUS_SHED_GLYPH, "color": HudStyle.DANGER,
			"rung": RUNG_ALERT},
		"bracket=child": {"glyph": STATUS_SHED_GLYPH, "color": HudStyle.DANGER,
			"rung": RUNG_ALERT},
	}
	BREACH_STYLE = {"glyph": STATUS_REDUCED_GLYPH, "color": HudStyle.WARN}
	TURN_STAMP_COLOR = HudStyle.INK_DIM

## **THE STATUS TOKENS WHOSE ROW OFFERS THE WORK TAB** — a labor row the sim changed without being
## asked, so the player is owed a way to go and look at what is left of it. `EventDockPanel` renders
## `WORK_TAB_LINK_TEXT` on such a row and emits `band_work_tab_requested`.
##
## **A SUBSET OF `DETAIL_STATUS_STYLE`, NOT A COPY OF IT.** `feral` is a SOURCE reverting — nothing on
## the band's work board changed, so the Work tab answers nothing there. The four here are the ones
## where a crew is smaller or gone than the player left it: `trimmed` cut it, `lapsed` destroyed the
## row, `pruned` narrowed what the crew still standing there takes, and `stalled` took the last hand
## off the crafting bench.
##
## **`stalled` EARNS ITS ROW ON THE SAME TEST THE OTHER THREE PASS**: the sim changed a labor row
## without being asked, so the player is owed a way to go and look at what is left of it — and the
## bench's crew is staffed from the Work tab like any other. `announce_shed_bench` writes `band=`, so
## the link has the one token it needs.
##
## ⛔ **THE LINK ONLY APPEARS WHERE THE DETAIL CARRIES A `band=` TOKEN** (`DETAIL_BAND_KEY`), because
## a jump has to name a band and the client will not recover one by reading the label's prose.
## `systems::labor::announce_shed_crew`, the three lapse sites beside it and the server's own
## `status=pruned` line all write it, as the band's **durable `BandId`** — the handle this panel
## joins the roster on, and deliberately not the ECS entity, which is the same `u64` and is what
## `command_guard` exists because someone once sent instead.
##
## **A cohort carrying no durable id still emits its line and simply renders linkless**, which is the
## demographic feed's own rule rather than a fabricated `band=0`.
const DETAIL_STATUS_WORK_LINK := {
	"status=trimmed": true,
	"status=lapsed": true,
	"status=pruned": true,
	"status=stalled": true,
	# **`status=slipping` — the keeping is staffed from the Work tab**, so a rung slipping is a row
	# the player can go and fix there. Like every entry here it links only where the detail carries
	# `band=`.
	"status=slipping": true,
	# **`status=outrunning` IS HOW THE MATERIAL ALERT NAMES ITS BAND**
	# (`docs/plan_standing_upkeep.md` §4.9 item 12), and without it the line names none. The sim's
	# label is *"Hurdles is running out"* — no band in it — so `SIM_BAND_LABEL_FORMAT` has nothing to
	# rewrite, and `band` sits in `DETAIL_KEY_HIDDEN` on the premise that the label already said it.
	# The link is what closes that gap, and closing it is the whole reason this kind exists: it
	# replaces the faction `Gear` row's `⚠ 1 band` → *which band* drill-down, which was a jump.
	#
	# **AND THE WORK TAB IS THE RIGHT DESTINATION, not merely an available one.** The bill is what
	# this band's improvements demand, and what the player can DO about it is on that tab: staff the
	# bench that makes the good, or stop holding a rung. `announce_material_shortfall` writes `band=`
	# as the durable `BandId`, so the link has the one token it needs.
	"status=outrunning": true,
	# **`status=bench_short`'s remedy is a crew gathering the material** — sent from the Work tab. The
	# sim writes `band=<BandId>` on it, the one token the link needs.
	"status=bench_short": true,
}

## The link's own words. Deliberately the same string as `HudComposeVocab.WORK_TAB_LINK_TEXT` and
## deliberately a SEPARATE const: the compose sheet's copy is a word inside a sentence, this one is a
## control at the end of a row, and this file is a cycle-free leaf that reads only `HudStyle`.
const WORK_TAB_LINK_TEXT := "Work tab"

# ---- the detail floor ------------------------------------------------------
## A floor admits its own rung and everything LOUDER. Three settings, no more: the preference is a
## floor on one ladder rather than a per-kind checklist, which is what keeps it legible.
const DETAIL_FLOOR := {
	RUNG_ALERT: [RUNG_ALERT],
	RUNG_NOTABLE: [RUNG_ALERT, RUNG_NOTABLE],
	RUNG_ROUTINE: [RUNG_ALERT, RUNG_NOTABLE, RUNG_ROUTINE],
}
const DETAIL_FLOOR_LABELS := {
	RUNG_ALERT: "Alerts only",
	RUNG_NOTABLE: "Notable",
	RUNG_ROUTINE: "Everything",
}
## Alerts alone are too quiet to feel like a living world; everything is the retired feed.
const DEFAULT_DETAIL_LEVEL := RUNG_NOTABLE

# ---- the detail tokens the dock itself reads -------------------------------
## The band a demographic event happened to. An event LABEL is composed sim-side, where no roster is
## in reach, so it spells the band out from its durable `BandId` and repeats that id here — which is
## what lets the client re-label the row with whatever IT calls that band. The cohort's own `name`
## (`HudFormat.band_name`) and the sim's `Band <id>` are different renderings by construction, and
## this token is the only thing that can join them.
const DETAIL_BAND_KEY := "band"
## **The exact string the sim writes when it names a band** (`core_sim` `systems::population::
## band_label`) — a durable ID spelled out, NOT a row number, and deliberately not a fourth naming
## rule. The client substitutes its own name by replacing this rendering of the `band=` id, so it must
## stay byte-identical to the sim or the substitution silently turns into a no-op rather than an
## error. Substituted only at a digit boundary, or `Band 3` would also rewrite the `Band 3` inside
## `Band 30`, and never with an EMPTY name (see `EventDockPanel._swap_band_label`).
const SIM_BAND_LABEL_FORMAT := "Band %d"

## **THE SECOND TOKEN THAT NAMES A BAND** (arc #527): the band a SHIPMENT was sent to or landed at,
## repeated as `destination=<id>` beside a label that names it through the sim's own fallback
## spelling. Its own key because it is a different ROLE in the sentence — a line can name the sending
## band as `band=` and the receiving one as `destination=` at once — and one of the two would be
## rewritten with the other's name if they shared a key.
const DETAIL_DESTINATION_KEY := "destination"

## **THE THIRD ROLE** (issue #774): the band a STATIONED party is posted with, repeated as `host=<id>`
## on its launch, arrival and end lines beside a label that names it through
## `ExpeditionMission::host_display` — the name when the mission carries one, else the same
## lower-case `band <id>` spelling `SIM_DESTINATION_LABEL_FORMAT` pins. Its own key because a line can
## name the home band as `band=` and the host as `host=` at once.
const DETAIL_HOST_KEY := "host"

## **THE FOURTH ROLE** (early diplomacy): the band that SENT a dealing to this people, repeated as
## `sender=<id>` beside a label that names it through the sim's lower-case `band <id>`. Its own key for
## the reason the others are: one line names the sender as `sender=` and the receiving band as `band=`.
const DETAIL_SENDER_KEY := "sender"

## **THE SIM'S OWN SPELLING FOR THE DESTINATION, and it is LOWER-CASE** —
## `ExpeditionMission::destination_display`'s last-resort tier, `format!("band {}", id)` — reached
## when the party's destination is outside the viewer's roster, so no name can be resolved for it. Byte-identical to the sim or the substitution is a
## silent no-op, exactly as `SIM_BAND_LABEL_FORMAT` warns; it is a SEPARATE const rather than a reuse
## precisely because the two producers differ in case, and sharing one would have made the swap look
## correct while never firing.
const SIM_DESTINATION_LABEL_FORMAT := "band %d"

## **EVERY `detail` TOKEN THAT NAMES A BAND, and the sim's rendering of each.** `EventDockPanel` walks
## this rather than carrying one hand-written swap per producer — the sim spells a band out from its
## id and the client says its name, so every place the sim writes a band into a sentence needs the
## same join, and a table is what stops the next producer growing a fifth copy of it.
## **THE TOKENS THAT NAME A PEOPLE, and the sim's spelling of one** (`core_sim`
## `systems::population::faction_label`, output `Faction N` — byte-identical or the swap silently no-ops). `from=` / `to=`
## on `migrated`, `band_changed_hands` and `party_defected` are FACTION ids; `EventDockPanel` swaps the
## sim's `Faction <id>` for the faction's published name (`FactionMark.faction_name`).
const PEOPLE_ID_TOKEN_KEYS: Array[String] = ["from", "to", "with", "breaker", "faction", "by", "started_by", "against"]
const SIM_FACTION_LABEL_FORMAT := "Faction %d"

const BAND_ID_TOKEN_LABELS := {
	DETAIL_BAND_KEY: SIM_BAND_LABEL_FORMAT,
	DETAIL_DESTINATION_KEY: SIM_DESTINATION_LABEL_FORMAT,
	DETAIL_HOST_KEY: SIM_DESTINATION_LABEL_FORMAT,
	# A dealing's sender band (early diplomacy): the sim spells it `band <id>` like a destination.
	DETAIL_SENDER_KEY: SIM_DESTINATION_LABEL_FORMAT,
}

# ---- rendering a detail as PROSE -------------------------------------------
## **THE `key=value` TOKENS ARE A MACHINE CONTRACT, NEVER A STRING TO SHOW.** The dock used to print
## the sim's wire detail verbatim, so a row read `category=settle_site at (64,36)` — an internal
## identifier on a player-facing surface. The tokens exist for the client to PARSE (the `band=` join,
## the `status=` alert promotion); what the player sees is rendered from them.
##
## `EventDockPanel.detail_phrase` walks these three tables in order; the tables live here because
## they are vocabulary, the walk lives there beside the other detail parsing.

## Keys the LABEL already carries, dropped rather than said twice: `band` is substituted INTO the
## label, `count` is why the label reads "Two children…" / "Four left…", and an `expedition` entity
## id was never for reading.
const DETAIL_KEY_HIDDEN := {
	# The warn-off lines (#844) say the unit, the place and the people in their LABEL; these are the join keys.
	"unit": true,
	"source": true,
	"against": true,
	"bands": true,
	"opened": true,
	"band": true,
	"count": true,
	"expedition": true,
	# A stationed party's host is NAMED in the label (swapped through `BAND_ID_TOKEN_LABELS`); the id
	# beside it is the join key and never a thing to print.
	"host": true,
	# …and a shipment's destination, on the same test: named in the label, the id is the join key.
	"destination": true,
	# `killed` is the LABEL's own number — the sim writes "The aurochs hunt cost the party three
	# lives" and then `killed=3.000` beside it, so showing both says one thing twice in two
	# different notations. `wounded` deliberately stays: it is the half the label never carries.
	"killed": true,
	# A battle in the open names the units in it by id (`units=5,900`): ids are join keys, and the label
	# already says "marching forces". Its `field=<x>,<y>` is the hex, which `DETAIL_FIELD_FORMAT` words.
	"units": true,
	# **`band_changed_hands`' THREE REMAINING TOKENS, and all three are said by its label.** The sim
	# writes `band=3 from=0 to=1 side=lost` beside *"Band 3 left us for People 1"* / *"Band 3 joined
	# us from People 0"*: `band` is substituted INTO the label like every other kind's, and the other
	# two peoples are already named in the prose, so rendering them would print `From 0 · To 1` — a
	# pair of RAW FACTION IDS on a player-facing bar, which is the defect `detail_phrase` exists to
	# make impossible. The LABEL carries the people by name instead: `EventDockPanel` joins these two
	# tokens to `FactionMark.faction_name` and swaps it for the sim's `Faction <id>` spelling
	# (`PEOPLE_ID_TOKEN_KEYS`), the way `band=` swaps `Band <id>`.
	#
	# `side` is hidden on the same test rather than given `DETAIL_VALUE_LABELS` rows: *left us* and
	# *joined us* is the whole of what `lost` / `gained` mean, and the label says it in English. It
	# stays a MACHINE CONTRACT — it is how the two halves of one handover are matched up — which is
	# exactly the kind of token this table drops. `direction=out|in` on `migrated` is not the
	# counter-example it looks like: that label counts PEOPLE and never says which way they went.
	"from": true,
	"to": true,
	"side": true,
	# `camp_raided` / `camp_razed`'s `captives=` is said by the composed label ("... and took 2 captives.");
	# a bare `Captives 2` beside it would say it twice.
	"captives": true,
	# **DEALINGS AND TREATIES** (early diplomacy): the dealing id and the sender's band are join keys, the
	# kind is said by the label ("A party from band 3 offers ..."), and the treaty's `with` / `breaker`
	# are people the label names (swapped through `PEOPLE_ID_TOKEN_KEYS`). `carrier` and `reported` say
	# how word travelled -- the label's own story -- and never read as content.
	"dealing": true,
	"sender": true,
	"kind": true,
	"with": true,
	"breaker": true,
	# The promise-book lines' `by=` (who left, broke its word or failed to pay) and a hostility's `started_by=` are people the
	# label names ("You left ...", "Faction N has attacked you"), swapped through `PEOPLE_ID_TOKEN_KEYS`.
	"by": true,
	"started_by": true,
	"carrier": true,
	"reported": true,
	# `culture_pull`'s `faction=` is the pulling people, named in the label the same way as `from=`/`to=`.
	"faction": true,
	# `leader_emerged`'s `name=` is the leader, already in the label.
	"name": true,
	# The tribe lines' `tribe=` is a machine handle and `leader=` the person the label already names.
	"tribe": true,
	"leader": true,
}

## **KEYS HIDDEN ONLY ON LINES CARRYING ONE `status=` TOKEN** — the rung-decay pair
## (`announce_rung_decay`). Their label already says the place and the percent in words (`Field at
## (44, 24) is slipping — 94%`), so `rung` / `progress` / `x` / `y` / `reason` would say it again
## as raw tokens. Scoped rather than added to `DETAIL_KEY_HIDDEN`, because `x` / `y` are the only
## place a forage `trimmed` line names its tile.
const DETAIL_KEY_HIDDEN_BY_STATUS := {
	# A treaty's end carries `reason=ended` (the player's own command) or `hospitality_closed`: the label says
	# who ended it and why in English, so the token would repeat it.
	"status=ended": {"reason": true},
	"status=slipping": {"rung": true, "progress": true, "x": true, "y": true, "reason": true},
	"status=feral": {"rung": true, "progress": true, "x": true, "y": true, "reason": true},
	# A pen reaching a size tier (`status=tier action=extend_pen tier=ranch herd=... radius=2`): the tier
	# and the ring count read as the line's detail, and the three machine tokens stay out of it.
	"status=tier": {"status": true, "action": true, "herd": true},
}

## **WHOLE `key=value` FRAGMENTS THE LABEL ALREADY SAYS, hidden by exact match** (issue #702). Not
## `DETAIL_KEY_HIDDEN`: that drops a KEY on every kind, and `cause` is real content on `died`
## (`cause=cold` / `heat` / `age` are rows the label does not restate). `band_broke_away`'s
## `cause=culture` is the opposite case — the label reads "grew too far from our ways", so the token
## would print a bare `Culture` beside a sentence that already gave the reason. The grievance
## break-away carries no `cause` at all, so nothing else on that kind is affected.
const DETAIL_FRAGMENT_HIDDEN := {
	"cause=culture": true,
}

## Bare words that are grammar, not content. The ` · ` join supplies the separation `at` was doing.
const DETAIL_FILLER_WORDS := {
	"at": true,
}

## The ENUMERATED values, in English. Entries are used VERBATIM — several are deliberately lowercase
## (`cold`, `elder`, `feral`), because they read as a phrase continuing the label rather than as a
## heading, and only the generic fallback capitalises.
const DETAIL_VALUE_LABELS := {
	"settle_site": "Settle site",
	"wondrous": "Wondrous site",
	"landmark": "Landmark",
	"out": "departed",
	"in": "arrived",
	"hunger": "hunger",
	"cold": "cold",
	# **THE TEMPERATURE TERM HAS TWO TAILS**, so a death on hot ground reports `cause=heat` and the
	# row has to say so — reporting it as `cold` would print "died of cold" over a desert. Lower-case
	# beside `cold` and for the same reason: the phrase CONTINUES the label ("3 workers died of heat
	# in Band 1" · "heat"), it does not head a column. Without this entry the generic fallback
	# capitalises it to `Heat` in the middle of a sentence.
	"heat": "heat",
	# `age` is the death every fed band in fair weather actually experiences. Its label is TWO words
	# where the token is one — the wire spells it `age` because a token is a contract, the row says
	# "old age" because the row is prose. Without this entry the generic fallback would render it as
	# `Age`, which is legible but not English in the sentence it lands in.
	"age": "old age",
	"child": "child",
	"working": "worker",
	"elder": "elder",
	"feral": "feral",
	"lapsed": "lapsed",
	# Lower-case with their neighbours, and for their reason: the phrase continues the label
	# ("foragers at (60, 0) cut to 3 — too few workers" · "trimmed"), it does not head a column.
	"trimmed": "trimmed",
	"pruned": "pruned",
	"untended": "untended",
	"slipping": "slipping",
	# A stationed party's post ending of its own accord (issue #774): the phrase continues the label
	# ("Party lost Rushford — returning home" · "hospitality withdrawn"), so lower-case like its neighbours.
	"hospitality_closed": "hospitality withdrawn",
	"host_gone": "host not found",
	"home_gone": "their home band is gone",
	"host_not_found": "no sign of them where last seen",
	"destination_not_found": "no sign of them where last seen",
	# A dealing's stage and the reason one ended without an answer, said as phrases that continue the label.
	"link_broken": "the road was broken",
	"launch_failed": "the party could not set out",
	"receiver_short": "they no longer held the return",
	"offered": "waiting on your answer",
	"posted": "waiting on their answer",
	"expired": "lapsed unanswered",
	"countered": "countered",
	"settled": "settled",
	# How a dealing (an offer, a proposal, or the reply to one) ended. `declined` is a reply the sender
	# walked home from; `refused` is a no from the receiver; `withdrawn` is the namer taking a return back.
	"accepted": "accepted",
	"refused": "refused",
	"declined": "turned down",
	"withdrawn": "withdrawn",
	"failed": "failed",
}

## Fragment separator. A middot rather than a comma: the fragments are peers, not a list.
const DETAIL_PHRASE_SEPARATOR := " · "
## A coordinate arrives from the sim as `(64,36)` and is re-spaced to `(64, 36)`. Ray asked for the
## hex coordinates to stay; only their typography changes.
const DETAIL_COORDINATE_FORMAT := "(%d, %d)"
## A battle in the open carries no band: `field=<x>,<y>` is where, and reads "In the open (x, y)", never a camp.
const DETAIL_FIELD_KEY := "field"
const DETAIL_FIELD_FORMAT := "In the open %s"
## `Warriors 3` — a NUMERIC value is meaningless without its key, where an enumerated one is
## meaningless with it (`Category Settle site`). That split is what makes the generic fallback
## readable for tokens no table names. The number itself goes through
## `EventDockPanel._trimmed_number` first, so the wire's `{:.3}` never reaches the row as `3.000`.
const DETAIL_NUMERIC_FORMAT := "%s %s"

# ---- row chrome ------------------------------------------------------------
## The `T47` stamp on every row. `INK_DIM` rather than a bespoke blue: the turn is METADATA beside
## the label, and a colour of its own would be a fourth accent competing with the three rungs.
static var TURN_STAMP_COLOR: Color = Color()   # DERIVED in `apply_palette`
const TURN_STAMP_FORMAT := "T%d"
## A client-side note has no sim turn behind it, so it wears the turn the client last saw — and
## before the first snapshot there is none. That case prints this instead of a fabricated `T0`.
const TURN_STAMP_UNKNOWN := "T—"
## What the bar says when the floor admits nothing.
const EMPTY_TEXT := "Nothing to report."
## The one-line title the bar becomes while the log is open. THE BAR IS THE COLLAPSED STATE: keeping
## the recent rows while the log is open prints the log's own newest turn-group a second time,
## directly beneath it, which is what the four-row prototype made unmissable.
const EXPANDED_TITLE_FORMAT := "All events — turns %d–%d"
const LOG_TURN_HEAD_FORMAT := "Turn %d"
const LOG_RETENTION_FORMAT := "showing %d of %d retained turns · the sim keeps %d"
const EARLIER_TURNS_TEXT := "Earlier turns"
const EARLIER_TURNS_EXHAUSTED_TEXT := "No earlier turns"
const CHANNELS_LABEL := "Channels"
const DETAIL_LABEL := "Detail"
const ROWS_LABEL := "Rows"
const DOCK_LABEL := "Dock"
const MORE_TEXT := "more"
const CLOSE_TEXT := "close"
## Caret glyphs for the expander. It always points AWAY from the docked edge — i.e. at the map the
## log will open into — so the control reads as a direction rather than as decoration.
const CARET_UP := "▴"
const CARET_DOWN := "▾"
const DOCK_TOP_GLYPH := "▲"
const DOCK_BOTTOM_GLYPH := "▼"

## One side's losses as a battle row words them, `""` when the side lost nobody: "6 of yours dead, 1 wounded" (dead and
## wounded apart), "1 of yours wounded" when nobody died. `dead_format` / `wounded_format` name the side.
static func battle_side_phrase(dead_format: String, wounded_format: String, dead: int, wounded: int) -> String:
	if dead > 0:
		return (dead_format % dead) + ((BATTLE_WOUNDED_TAIL_FORMAT % wounded) if wounded > 0 else "")
	return wounded_format % wounded if wounded > 0 else ""
