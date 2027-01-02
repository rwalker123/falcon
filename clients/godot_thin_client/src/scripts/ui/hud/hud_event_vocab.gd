class_name HudEventVocab

## Event-dock vocabulary (issue #272, `docs/event_dock_ux_proposal.html` §02/§05) — what an event
## KIND is, how loudly it says it, and how much of it the player asked to hear.
##
## Three questions, kept apart on purpose, because collapsing any two of them is what turns a
## notification system into one undifferentiated stream:
##   • CHANNEL — where it came from. `world` is the sim (a birth, a raid, a discovery); `system` is
##     the client's own plumbing (the command socket dropped, a command was rejected).
##   • RUNG — how loudly. Exactly three, and a kind sits on exactly one. The rung picks a row's ink
##     and decides which events win a slot when fewer rows show than there are events.
##   • DETAIL FLOOR — how much. The player's preference is a FLOOR ON THE RUNG LADDER, not a second
##     taxonomy, which is what keeps it three legible options rather than a checklist of kinds.
##
## A vocabulary leaf (`hud-modules.md`), `const` throughout. The RESOLUTION rules that consult these
## tables live in `EventDockPanel`; the tables live here so a new kind is one row in one file rather
## than a fresh `const` on `HudLayer`.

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
const SPECIES_TOKEN := "species="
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
## The kinds whose detail is the engine's own numbers; rendered by `EventWords.battle_detail_phrase`.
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
##     `DETAIL_STATUS_RUNG` below claims `bracket=working` and `bracket=child` for `RUNG_ALERT`;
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
	HudAttentionVocab.ATTENTION_KIND_KNOWLEDGE_LEARNED: RUNG_NOTABLE,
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
	# per-row override this vocabulary has is `DETAIL_STATUS_RUNG`, which matches a `key=value`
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
	# Their `leader=` details are ids and repeats of the label, so `EventWords.detail_phrase` shows none.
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
	# is the FALLBACK for a line carrying no `severity=` token at all. `DETAIL_STATUS_RUNG` below
	# claims `severity=warn` (Notable) and `severity=danger` (Alert); the quieter of the two is the
	# honest default for an unlabelled one, because a kit wearing out is a thing to know about and
	# only the inner seam is a thing to stop for.
	"kit_life": RUNG_NOTABLE,
	# Notable — the world changed in a way worth knowing.
	# **THE ELDER HALF OF `died`, and the fallback for a line carrying no `bracket=` token.**
	# `DETAIL_STATUS_RUNG` claims `bracket=working` / `bracket=child` for Alert; see the split's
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
	"follow_herd": RUNG_ROUTINE,
	"campaign_founded": RUNG_ROUTINE,
	"road": RUNG_ROUTINE,
	"extraction": RUNG_ROUTINE,
	"craft": RUNG_ROUTINE,
	"hunt_report": RUNG_ROUTINE,
	"expedition_recalled": RUNG_ROUTINE,
	# A herd short of hands is a loss under way.
	"herd_under_herded": RUNG_ALERT,
	"starting_loadout": RUNG_ROUTINE,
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

# ---- the status override ----------------------------------------------------
## **A LOSS ON A CHANNEL THAT OTHERWISE CARRIES GOOD NEWS** (issue #442). A rung going feral, or an
## assignment dropped because the band ran out of people, rides its VERB's own kind (`cultivate` /
## `sow` / `forage` / `hunt`), so the loss is the same KIND as the completion before it. Only the sim's
## own `status=` / `severity=` / `reason=` / `bracket=` token separates them, and a row carrying one of
## these takes its rung from here, whatever its kind says.
##
## **MATCHED AS A WHOLE SPACE-DELIMITED `key=value` FRAGMENT, NEVER A BARE SUBSTRING**, which would
## also fire on a species key or a tile label containing the word.
##
##   • ALERT — something is GONE: a rung reverted (`feral`), a labor row destroyed with its queued
##     build (`lapsed`), a kit at its danger seam (`severity=danger`), a material running out
##     (`outrunning`), a worker or a child dead (`bracket=`).
##   • NOTABLE — the player has less than they set and nothing is destroyed: a crew cut (`trimmed`), a
##     take narrowed (`pruned`), a bench left idle (`stalled`), a kit at its warn seam, a post or a
##     delivery ended without being asked.
##   • ROUTINE — `slipping`, a meter still reversible by staffing the keeping.
##
## `trimmed`, `pruned` and `stalled` ride kinds that are Routine, under the default detail floor, so
## without a row here a crew going 6 -> 3 is told to nobody. `craft` is not in `RUNG_BY_KIND` at all.
##
## `bracket=elder` is deliberately absent: it falls through to `died`'s own Notable.
const DETAIL_STATUS_RUNG := {
	"status=feral": RUNG_ALERT,
	"status=lapsed": RUNG_ALERT,
	"status=trimmed": RUNG_NOTABLE,
	"status=pruned": RUNG_NOTABLE,
	"status=stalled": RUNG_NOTABLE,
	"status=slipping": RUNG_ROUTINE,
	"severity=warn": RUNG_NOTABLE,
	# Hospitality withdrawn or the host gone. The player's own recall (`reason=recalled`) is a receipt.
	"reason=hospitality_closed": RUNG_NOTABLE,
	"reason=host_gone": RUNG_NOTABLE,
	# The party's HOME band is gone, so the post ends.
	"reason=home_gone": RUNG_NOTABLE,
	# A line that also carries `status=lapsed` matches that token first and keeps the Alert rung.
	"reason=no_way_through": RUNG_NOTABLE,
	# The host or the receiving band was not where the tie last saw them.
	"reason=host_not_found": RUNG_NOTABLE,
	"reason=destination_not_found": RUNG_NOTABLE,
	"severity=danger": RUNG_ALERT,
	"status=outrunning": RUNG_ALERT,
	"status=bench_short": RUNG_NOTABLE,
	"bracket=working": RUNG_ALERT,
	"bracket=child": RUNG_ALERT,
}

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
## treaty ending is `is_treaty_end`'s). It is decided here rather than in `DETAIL_STATUS_RUNG` because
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

## **THE STATUS TOKENS WHOSE ROW OFFERS THE WORK TAB** — a labor row the sim changed without being
## asked, so the player is owed a way to go and look at what is left of it. `EventDockPanel` renders
## `WORK_TAB_LINK_TEXT` on such a row and emits `band_work_tab_requested`.
##
## **A SUBSET OF `DETAIL_STATUS_RUNG`, NOT A COPY OF IT.** `feral` is a SOURCE reverting — nothing on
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

## Notices about a good, said by every band short of it. The event lines say one such line a turn; All events
## keeps a row per band.
const ONE_LINE_KINDS: Array[String] = ["bench_material_short", "material_shortfall"]

## The link's own words. Deliberately the same string as `HudComposeVocab.WORK_TAB_LINK_TEXT` and
## deliberately a SEPARATE const: the compose sheet's copy is a word inside a sentence, this one is a
## control at the end of a row.
const WORK_TAB_LINK_TEXT := "Work"
const KNOWLEDGE_LINK_TEXT := "Knowledge"

# ---- the detail floor ------------------------------------------------------
## A floor admits its own rung and everything LOUDER. Three settings, no more: the preference is a
## floor on one ladder rather than a per-kind checklist, which is what keeps it legible.
const DETAIL_FLOOR := {
	RUNG_ALERT: [RUNG_ALERT],
	RUNG_NOTABLE: [RUNG_ALERT, RUNG_NOTABLE],
	RUNG_ROUTINE: [RUNG_ALERT, RUNG_NOTABLE, RUNG_ROUTINE],
}
const DETAIL_FLOOR_LABELS := {
	RUNG_ALERT: "Trouble",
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
## `EventWords.detail_phrase` walks these three tables in order; the tables live here because
## they are vocabulary, the walk lives there beside the other detail parsing.

## Keys the LABEL already carries, dropped rather than said twice: `band` is substituted INTO the
## label, `count` is why the label reads "Two children…" / "Four left…", and an `expedition` entity
## id was never for reading.
const DETAIL_KEY_HIDDEN := {
	# Coordinates mean nothing to a player, and `acting=1` is said by its line ("takes over in 5 turns").
	"x": true, "y": true, "at": true, "acting": true,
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
	# already says "marching forces". Its `field=<x>,<y>` is the hex, which `DETAIL_FIELD_WORDS` words.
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
	# Ids of a herd, a city, a camp and a band's parent: join keys, never words.
	"herd": true,
	"city": true,
	"camp": true,
	"parent": true,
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

## A party home again: the label says only that it is back, so the line under it says what it brought.
const DETAIL_RETURNED_STATUS := "status=returned"
const DETAIL_RETURNED_KEY := "materials"
const DETAIL_RETURNED_FORMAT := "brought home %s goods"

## **LINES WHOSE LABEL IS THE WHOLE STORY**: the sim's own sentence says it, and the tokens beside it are its
## figures, ids and machine states. No detail is drawn for a line carrying one of these; the dock still reads them.
const DETAIL_SILENT_STATUSES := {
	"status=under_herded": true, "status=outrunning": true, "status=bench_short": true,
	"status=wearing": true, "status=store_lost": true, "status=starving": true, "status=escaped": true,
	"status=left_behind": true, "status=split": true, "status=finished": true,
	"status=applied": true, "status=queued": true, "status=declared": true, "status=committing": true,
	"status=committed": true, "status=complete": true, "status=extending": true, "status=extended": true,
	"status=cancelled": true,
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
## A battle in the open carries no band: `field=<x>,<y>` is where, and reads "In the open", never a camp.
const DETAIL_FIELD_KEY := "field"
const DETAIL_FIELD_WORDS := "In the open"
## `Warriors 3` — a NUMERIC value is meaningless without its key, where an enumerated one is
## meaningless with it (`Category Settle site`). That split is what makes the generic fallback
## readable for tokens no table names. The number itself goes through
## `EventWords._trimmed_number` first, so the wire's `{:.3}` never reaches the row as `3.000`.
const DETAIL_NUMERIC_FORMAT := "%s %s"

# ---- row words -------------------------------------------------------------
const TURN_STAMP_FORMAT := "T%d"
## The events' own turn tag, on rows older than this turn.
const ROW_TURN_FORMAT := "turn %d"
## A headline of this many words or more is a sentence, and needs no detail after it on the bar.
const SENTENCE_WORDS := 4
## How the sim ends the headline of an order it refused (`command_failure_summary`).
const FAILED_SUFFIX := " failed"
const KIND_SITE_DISCOVERED := "site_discovered"
const DETAIL_CATEGORY_KEY := "category"
const CATEGORY_SETTLE_SITE := "settle_site"
const SETTLE_SITE_LABEL := "Good place to settle: %s"
## A client-side note has no sim turn behind it, so it wears the turn the client last saw — and
## before the first snapshot there is none. That case prints this instead of a fabricated `T0`.
const TURN_STAMP_UNKNOWN := "T—"
## What All events says when the floor admits nothing.
const EMPTY_TEXT := "Nothing to report."
const LOG_TURN_HEAD_FORMAT := "Turn %d"
## The link that opens the log, the one that shuts it, and the quiet count of events it holds beyond
## the rows.
const ALL_EVENTS_TEXT := "All events"
const MORE_FORMAT := "%d more"

## One side's losses as a battle row words them, `""` when the side lost nobody: "6 of yours dead, 1 wounded" (dead and
## wounded apart), "1 of yours wounded" when nobody died. `dead_format` / `wounded_format` name the side.
static func battle_side_phrase(dead_format: String, wounded_format: String, dead: int, wounded: int) -> String:
	if dead > 0:
		return (dead_format % dead) + ((BATTLE_WOUNDED_TAIL_FORMAT % wounded) if wounded > 0 else "")
	return wounded_format % wounded if wounded > 0 else ""

# ---- the sim's sentences in the player's words ---------------------------------------------------------
## `[pattern, replacement]`, in order: coordinates go (a semicolon that followed one becomes a comma), and the
## words the game does not say.
const PLAIN_WORDS := [
	["^\\(\\d+, ?\\d+\\)", "That hex"],
	["reached \\(\\d+, ?\\d+\\)", "arrived"],
	["\\btile \\(\\d+, ?\\d+\\)", "the hex"],
	[" (?:(?:at|from|->) )?\\(\\d+, ?\\d+\\);", ","],
	[" (?:(?:at|from|->) )?\\(\\d+, ?\\d+\\)", ""],
	["\\bworkers\\b", "hands"],
	["\\bWorkers\\b", "Hands"],
	["\\bworker\\b", "hand"],
	["\\btile\\b", "hex"],
]
const COORDINATES_PATTERN := "\\(\\d+, ?\\d+\\)"
## A hunt's report the sim names without a verb (`The Wild Boar hunt`) is said from its own figures.
const KIND_HUNT_REPORT := "hunt_report"
const HUNT_BARE_LABEL_PATTERN := "^The .+ hunt(?=$|\\.)"
const HUNT_KILLED_ONE_FORMAT := "Hunters killed 1 %s"
const HUNT_KILLED_FORMAT := "Hunters killed %d %s"
const HUNT_GOT_AWAY_FORMAT := "The %s got away from the hunters"
const HUNT_NOTHING_FORMAT := "Hunters found no %s"
## The working-age dead are people, not hands (`bracket=working`).
const BRACKET_WORKING := "working"
const KIND_PEOPLE_DIED := "died"
const PLAIN_DEATH_WORDS := [["\\bworkers\\b", "people"], ["\\bworker\\b", "person"]]
