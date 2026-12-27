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
const KIND_TRADE := "trade"
## `highlight kind` of "nothing is highlighted".
const KIND_NONE := ""

const KIND_LABELS := {
	KIND_FOOD: "Food",
	KIND_CRAFT: "Craft",
	KIND_BUILD: "Build",
	KIND_ROADS: "Roads",
	KIND_SCOUT: "Scouting",
	KIND_IDLE: "Idle",
	KIND_TRADE: "Trade",
}

# ---- the chip -------------------------------------------------------------------------------------
## The hands, as a number.
const CHIP_HANDS_FORMAT := "%d"
## Build's rate slot states how many builds are going, in the singular where there is one.
const CHIP_BUILDS_ONE := "1 build"
const CHIP_BUILDS_FORMAT := "%d builds"
## `+0.98 food` — one account's per-turn figure, signed.
const CHIP_RATE_FORMAT := "+%s %s"
## The food chip's figure is the larder's NET a turn, signed with a real minus when it falls: `−0.72 food`.
const CHIP_RATE_NEGATIVE_FORMAT := "−%s %s"
## The band's total hands, on the bar's left.
const BAR_HANDS_FORMAT := "%d hands"
const BAR_HANDS_ONE := "1 hand"

## The chip's hover sentence: `Food · 276 of 302 hands · +98 food, +9 fodder a turn · 26 more wanted`.
const TOOLTIP_SEPARATOR := " · "
const TOOLTIP_HANDS_OF_FORMAT := "%d of %d hands"
const TOOLTIP_HANDS_FORMAT := "%d hands"
const TOOLTIP_HANDS_ONE := "1 hand"
const TOOLTIP_RATES_FORMAT := "%s a turn"
## The food chip's two halves, stated plainly: what the hands bring in, and what the band eats.
const TOOLTIP_BRINGS_EATS_FORMAT := "Brings in %s %s a turn · eats %s"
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

# ---- trade (docs/plan_work_trails.md "Trade") ----------------------------------------------------------
## The Trade chip has no hands while only camps are exchanging locally (a delivery's carriers are the Supply sheet's, not this chip's hands); the glyph stands where the
## hands figure would be, the same `⇄` the ledger's rows lead with.
const TRADE_NO_HANDS_GLYPH := "⇄"
## One good's signed figure: `+1.2 food`, `−3 stone`. The minus is the typographic one.
const TRADE_SIGN_IN := "+"
const TRADE_SIGN_OUT := "−"
const TRADE_GOOD_FORMAT := "%s%s %s"
const TRADE_GOOD_JOIN := ", "
## The chip's rate always leads with the trade glyph, so `⇄ −3 stone` never reads as a stone job.
const TRADE_RATE_FORMAT := "%s %s"
## `⇄ Local exchange: +1.2 food, −3 stone a turn` and `⇄ Trade route: party of 3 carrying 20 stone to Ashford`.
const TRADE_LOCAL_FORMAT := "%s: %s a turn"
const TRADE_ROUTE_FORMAT := "%s: %s"
const TRADE_ROUTE_JOIN := "; "
const TRADE_PARTY_OUT_FORMAT := "party of %d carrying %s to %s"
const TRADE_PARTY_OUT_UNNAMED_FORMAT := "party of %d carrying %s"
const TRADE_PARTY_HOME_FORMAT := "party of %d bringing %s home"
const TRADE_PARTY_EMPTY_FORMAT := "party of %d"
## A cargo entry: `20 stone`.
const TRADE_CARGO_FORMAT := "%s %s"
const TRADE_CARGO_JOIN := ", "
## A shipment this turn's ledger names with no party on the map: `+20 stone this turn`.
const TRADE_SHIPMENT_FORMAT := "%s this turn"
## An amount with no fraction reads whole (`20`), otherwise to one decimal (`1.2`).
const TRADE_AMOUNT_WHOLE_FORMAT := "%d"
const TRADE_AMOUNT_FORMAT := "%.1f"
## The hex card's rows.
const TRADE_CARD_PARTY_NAME := "Trade party"
