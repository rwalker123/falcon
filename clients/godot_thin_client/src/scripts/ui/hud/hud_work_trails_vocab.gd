class_name HudWorkTrailsVocab

## Copy for the selected band's WORK OVERLAY — the work bar's chips and tooltips, the attention mark's
## sentences and the eye button (`docs/plan_work_trails.md`). The overlay's geometry and tuning live with
## the scripts that draw it (`WorkOverlayModel`, `WorkTrailsLayer`, `BandOverlayRenderer`, `WorkBar`).

# ---- the kinds of work (the token ring's segments and the bar's chips) ----------------------------
## Ids of the kinds that are not a material. A material's kind id IS the material's own id, so a config
## that ships a new material gets a ring segment and a chip with no edit here.
const KIND_FOOD := "food"
const KIND_CRAFT := "craft"
const KIND_BUILD := "build"
const KIND_ROADS := "roads"
const KIND_SCOUT := "scout"
const KIND_IDLE := "idle"
## `highlight kind` of "nothing is highlighted".
const KIND_NONE := ""

const KIND_LABELS := {
	KIND_FOOD: "Food",
	KIND_CRAFT: "Craft",
	KIND_BUILD: "Build",
	KIND_ROADS: "Roads",
	KIND_SCOUT: "Scouting",
	KIND_IDLE: "Idle",
}

# ---- the chip -------------------------------------------------------------------------------------
## The hands, as a number.
const CHIP_HANDS_FORMAT := "%d"
## Build's rate slot states how many builds are going, in the singular where there is one.
const CHIP_BUILDS_ONE := "1 build"
const CHIP_BUILDS_FORMAT := "%d builds"
## `+0.98 food` — one account's per-turn figure, signed.
const CHIP_RATE_FORMAT := "+%s %s"
## The band's total hands, on the bar's left.
const BAR_HANDS_FORMAT := "%d hands"
const BAR_HANDS_ONE := "1 hand"

## The chip's hover sentence: `Food · 276 of 302 hands · +98 food, +9 fodder a turn · 26 more wanted`.
const TOOLTIP_SEPARATOR := " · "
const TOOLTIP_HANDS_OF_FORMAT := "%d of %d hands"
const TOOLTIP_HANDS_FORMAT := "%d hands"
const TOOLTIP_HANDS_ONE := "1 hand"
const TOOLTIP_RATES_FORMAT := "%s a turn"
const TOOLTIP_RATE_JOIN := ", "
const TOOLTIP_WANTED_FORMAT := "%d more wanted"
const TOOLTIP_BUILDS_FORMAT := "%d building"

## The accounts a source pays besides a material: the two food accounts' names.
const ACCOUNT_FOOD := "food"
const ACCOUNT_FODDER := "fodder"

# ---- the attention mark's sentences ---------------------------------------------------------------
const MARK_STALLED_FORMAT := "Build stalled · %s"
const MARK_STALLED_BARE := "Build stalled"
const MARK_READY_FORMAT := "Ready to %s"
const MARK_READY_BARE := "Ready for the next step"

# ---- the eye ---------------------------------------------------------------------------------------
const EYE_TOOLTIP := "Hold to see the map without the work overlay"
const EYE_GLYPH := "◉"
