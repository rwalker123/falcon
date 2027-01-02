class_name HudEventLogVocab
extends RefCounted

## **All events: its words and measures.** `EventLogModel` words with it; `EventLogView` draws with it.

const TITLE := "All events"
const SHOW := "Show"
const ALL_WARDS := "All wards"
const ALL_BANDS := "All bands"
const ON_MAP := "Lines on the map"
const SHOW_ON_MAP := "Show on the map"

# ---- one line for a turn's events of a kind -----------------------------------------------------------
const BORN := "born"
const DIED := "died"
const CAME := "came"
const LEFT := "left"
const CAME_OF_AGE := "came_of_age"
const AGED := "aged"
## The order people are said and charted in.
const PEOPLE_ORDER: Array[String] = [LEFT, CAME, BORN, DIED, CAME_OF_AGE, AGED]
## The chart's heading, by what it counts.
const CHART_TITLES := {
	BORN: "Born, turn by turn", DIED: "Died, turn by turn", LEFT: "Left, turn by turn",
	CAME: "Came, turn by turn", CAME_OF_AGE: "Came of age, turn by turn", AGED: "Joined the elders, turn by turn",
}
## One band's share, beside its name.
const SHARE_WORDS := {
	BORN: "%s born", DIED: "%s died", LEFT: "%s left", CAME: "%s came", CAME_OF_AGE: "%s came of age",
	AGED: "%s grew old",
}
const SHARE_JOIN := ", "
## Who died, by `bracket=`; the working-age are said as the count alone.
const WHO_WORDS := {"child": "children", "elder": "elders"}
const WHO_WORDS_ONE := {"child": "child", "elder": "elder"}
const OF_CAUSE := "%s of %s"
const GONE_BAND := "Band %d"
const BAND_ONE := "1 band"
const WARD_ONE := "1 ward"
## Over the chosen turn's bar, what the other lines of that turn add.
const MORE_FORMAT := "+%s more"
const BORN_SUM := "%s born"
const DIED_SUM := "%s died"
const DIED_OF_SUM := "%s died of %s"
const CAUSE_WORDS := {"hunger": "hunger", "cold": "cold", "heat": "heat", "age": "old age"}
const CAME_OF_AGE_SUM := "%s came of age"
const AGED_SUM := "%s joined the elders"
const LEFT_SUM := "%s left %s"
const CAME_SUM := "%s came to %s"
const WARDS_COUNT := "%d wards"
const BANDS_COUNT := "%d bands"
const SUM_JOIN := ", "

## One line's words for many events of a turn that say the same sort of thing. Events share a line only when they
## share these words, so two kinds never do.
const FOLD_WORDS := {
	"scout": "%d scouting orders", "follow_herd": "%d orders to follow a herd", "campaign_founded": "%d campaigns begun",
	"campaign_milestone": "%d milestones", "campaign_victory": "%d victories", "forage": "%d gathering orders",
	"hunt": "%d hunting orders", "tame": "%d taming orders", "cultivate": "%d tending orders", "sow": "%d sowing orders",
	"corral": "%d penning orders", "road": "%d road orders", "extraction": "%d digging orders",
	"craft": "%d crafting orders", "kit_life": "%d kits wearing out", "material_shortfall": "%d materials running short",
	"bench_material_short": "%d benches short of material", "hunt_danger": "%d dangerous hunts",
	"hunt_report": "%d hunts came home", "battle_started": "%d battles begun", "battle_round": "%d rounds fought",
	"battle_group_broke": "%d groups broke", "battle_ended": "%d battles over", "militia_short": "%d militias short",
	"cancel_order": "%d orders cancelled", "site_discovered": "%d places found", "gathering_held": "%d gatherings",
	"expedition_sent": "%d parties set out", "expedition_arrived": "%d parties arrived",
	"expedition_recalled": "%d parties called back", "expedition_returned": "%d parties came home",
	"trade_delivered": "%d deliveries", "band_founded": "%d new bands", "narrative_beat": "%d tales told",
	"narrative_fork": "%d questions asked", "herd_under_herded": "%d herds short of hands", "born": "%d births",
	"died": "%d deaths", "came_of_age": "%d came of age", "aged": "%d joined the elders", "migrated": "%d moves",
	"band_changed_hands": "%d bands changed hands", "party_defected": "%d parties went over",
	"starting_loadout": "%d outfits chosen", "band_broke_away": "%d bands broke away",
	"lost_touch": "%d bands out of touch", "culture_pull": "%d pulls from other ways", "dealing": "%d dealings",
	"treaty": "%d treaty changes", "tribe_formed": "%d tribes formed", "tribe_band_joined": "%d bands joined a tribe",
	"tribe_band_left": "%d bands left a tribe", "tribe_dissolved": "%d tribes broke up",
	"settlement_stage_reached": "%d settlements grew", "city_fell": "%d cities fell", "ward_joined": "%d wards joined",
	"ward_left": "%d wards left", "camp_raided": "%d camps raided", "camp_razed": "%d camps razed",
	"camp_conquered": "%d camps conquered", "camp_withdrawn": "%d camps withdrawn from",
	"army_sighted": "%d armies sighted", "army_closing": "%d armies closing in",
	"army_at_gates": "%d armies at the gates", "scouts_sighted": "%d scouting parties sighted",
	"predator_sighted": "%d packs sighted", "predator_closing": "%d packs closing in",
	"battle_witnessed": "%d battles seen", "leader_rose": "%d leaders rose", "leader_posted": "%d leaders given posts",
	"leader_died": "%d leaders died", "headquarters_overrun": "%d headquarters overrun",
	"leader_old": "%d leaders grown old", "hostility": "%d quarrels", "source_scattered": "%d work parties sent home",
	"source_hold_ended": "%d places soldiers left", "source_razed": "%d places razed",
	"source_taken": "%d places taken", "army_got_away": "%d armies got away", "system": "%d messages",
}
## A kind the table does not name, by its own.
const FOLD_OTHER := "%%d %s"
## Leaders who emerge, by what emerged (`kind=`) and whether it heads a ward.
const EMERGED_KIND := "leader_emerged"
const EMERGED_WORDS := {"chief": "%d chiefs chosen", "elder_council": "%d elders' councils form"}
const EMERGED_WARD_WORDS := {"chief": "%d aldermen chosen", "elder_council": "%d ward councils form"}
## War news of a camp, by which side of it the player was on (`side=`).
const SIDE_WORDS := {
	"camp_raided": {"gained": "%d camps you raided", "lost": "%d of your camps raided"},
	"camp_razed": {"gained": "%d camps you razed", "lost": "%d of your camps razed"},
	"camp_conquered": {"gained": "%d camps you conquered", "lost": "%d of your camps conquered"},
}
## A `status=` line's words, which name the job where the kind is one.
const STATUS_WORDS := {
	"status=trimmed": "%%d %s jobs cut", "status=pruned": "%%d %s jobs dropped",
	"status=lapsed": "%%d %s jobs ended", "status=feral": "%d places gone wild", "status=stalled": "%d benches stalled",
	"status=slipping": "%d places slipping",
}
const JOB_NOUNS := {"forage": "gathering", "hunt": "hunting", "craft": "crafting", "extraction": "digging",
	"road": "road", "scout": "scouting", "tame": "taming", "cultivate": "tending", "sow": "sowing", "corral": "penning"}
const FAILED_WORDS := "%d orders failed"
## A slipping line of these kinds is a field's.
const FIELD_KINDS: Array[String] = ["sow", "cultivate"]
const FIELDS_SLIPPING := "%d fields slipping"
const SLIPPING_TOKEN := "status=slipping"

# ---- measures, canvas px ------------------------------------------------------------------------------
const CONTROLS_Y := 74.0
const CONTROLS_GAP := 28
const CONTROLS_ROW := 48.0
const UNDER_CONTROLS := 12.0
const LIST_SHARE := 0.46
const COLUMN_GAP := 40.0
const TURN_HEIGHT := 40.0
const LINE_HEIGHT := 44.0
const LINE_MORE := 24.0
## The theme's gap between a label's wrapped lines.
const LINE_SPACING := 3.0
const LINE_PAD := 8.0
const FOOT_HEIGHT := 52.0
const PAINTING_SHARE := 0.24
const PAINTING_LEAST := 90.0
const CHART_HEIGHT := 128.0
const CHART_BAR_GAP := 4.0
const CHART_BAR_INK := Color(0.953, 0.91, 0.824, 0.55)
const SHARE_ROW := 30.0
const SHARE_GAP := 24.0
const EVENT_GAP := 12.0
const NO_PLACE := Vector2i(-1, -1)
