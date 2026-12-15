class_name HudVitalsVocab

## **THE VITALS ROWS' ISSUE VOCABULARY** (#1008) -- the words, the tones and the sizes behind the small
## severity mark a vitals row wears after its label and the issue card its popover opens with.
## Consts only (the tones' colours are `HudStyle` statics, resolved at call time by `VitalsIssues`).
## **A card holds titles, figures and short labels -- never a sentence.**

# ---- tones ----------------------------------------------------------------------------------------
const TONE_INFO := "info"
const TONE_WARN := "warn"
const TONE_DANGER := "danger"
## Worse tones rank higher; a row wears the worst of its issues.
const TONE_RANK := {TONE_INFO: 0, TONE_WARN: 1, TONE_DANGER: 2}

# ---- the issue dictionary's keys ----------------------------------------------------------------
const KEY_TONE := "tone"
const KEY_TITLE := "title"
const KEY_FIGURE := "figure"
const KEY_COUNT := "count"
const KEY_BAR := "bar"
const KEY_FACTORS := "factors"
const KEY_PIPS := "pips"
const KEY_CHIPS := "chips"
const KEY_ACTIONS := "actions"
## A bar segment / factor / pip / chip / action's own keys.
const KEY_SHARE := "share"
const KEY_COLOR := "color"
const KEY_LABEL := "label"
const KEY_HATCH := "hatch"
const KEY_VALUE_TEXT := "value_text"
const KEY_FILLED := "filled"
const KEY_OVER := "over"
const KEY_TOTAL := "total"
const KEY_TEXT := "text"
const KEY_ACTION := "action"
const KEY_PRIMARY := "primary"
## A row's mark (`DetailFormat.Context.row_marks[row]`).
const MARK_TONE := "tone"
const MARK_COUNT := "count"
const MARK_SHOW_COUNT := "show_count"

# ---- the action ids an issue card's button emits ------------------------------------------------
const ACTION_WORK_TAB := &"work_tab"
const ACTION_WORK_TAB_GROUNDWORK := &"work_tab_groundwork"
const ACTION_MOVE := &"move"
const ACTION_SPLIT := &"split"
const ACTION_KNOWLEDGE := &"knowledge"

# ---- the words -------------------------------------------------------------------------------------
const TITLE_WENT_HUNGRY := "Went hungry"
const FIGURE_SHORT_FORMAT := "short %s"
const LEGEND_EATEN := "Eaten"
const LEGEND_SHORT := "Short"
const TITLE_RUNNING_LOW := "Running low"
const TITLE_SPOILING := "Spoiling"
const FIGURE_PER_TURN_FORMAT := "%s a turn"
const LEGEND_KEPT := "Kept"
const LEGEND_ROTS := "Rots"
const CHIP_BEING_BUILT_FORMAT := "%s being built"
const CHIP_NEEDS_STORAGE := "needs Storage"
const CHIP_KEEPING_FORMAT := "%s %s"
const ACTION_SAVES_FORMAT := "%s · saves %s ›"
const ACTION_MORE_HANDS := "More hands on food ›"
const ACTION_FEWER_ON_FOOD := "Fewer on food ›"
const ACTION_LOWER_FOOD_TARGET := "Lower food target ›"
const TITLE_LOSING_COUNT := "Losing count"
const FIGURE_GOES_MISSING_FORMAT := "%d%% goes missing"
const PIPS_BOOKS_FORMAT := "%d kept · room for %d"
const ACTION_LEARN_WRITING := "Learn Writing ›"
const FIGURE_MORALE_FORMAT := "−%.1f%% a turn"
const ACTION_MOVE_LABEL := "Move ›"
const ACTION_SPLIT_LABEL := "Split ›"
const TITLE_PULLED_FORMAT := "Pulled by %s"
const TITLE_WANTS_FORMAT := "Wants to join %s"
const TITLE_FORCED_FORMAT := "Will be forced to join %s"
const FIGURE_FACTOR_FORMAT := "×%.1f"
const PIPS_ASKS_FORMAT := "asks to join in %s"
const PIPS_FORCED_FORMAT := "forced in %s"
const CHIP_TOO_DIFFERENT := "too different to join"
const CHIP_TOO_WEAK := "too weak to ask yet"
const TITLE_BIRTHS_HELD := "Births held back"
const TITLE_BIRTHS_STOPPED := "Births stopped"
const FIGURE_PERCENT_FORMAT := "%d%%"
const FACTOR_VALUE_FORMAT := "×%.2f"
## The faction page's mark always shows the band count.
const FACTION_MARK_SHOW_COUNT := true
## A fraction as a percentage.
const PERCENT_SCALE := 100.0

# ---- sizes and shares ----------------------------------------------------------------------------
## The count digit beside a mark, in px (smaller than the 12-13px row text).
const MARK_COUNT_FONT_SIZE := 9
## The card's title and body text sizes, px.
const CARD_TITLE_FONT_SIZE := 13
const CARD_BODY_FONT_SIZE := 11
const CARD_ICON_PX := 14
const CARD_SPACING := 6
const CARDS_SPACING := 8
## The popover's content width once it carries cards (`DisclosureController`).
const CARD_WIDTH := 340.0
const BAR_HEIGHT := 10.0
const BAR_SEGMENT_GAP := 2.0
const BAR_HATCH_SPACING := 4.0
const BAR_HATCH_WIDTH := 1.0
const BAR_CORNER := 2.0
const GAUGE_HEIGHT := 6.0
const GAUGE_LABEL_WIDTH := 110.0
const GAUGE_VALUE_WIDTH := 44.0
const GAUGE_TRACK_ALPHA := 0.25
const LEGEND_SWATCH_PX := 8.0
const PIP_PX := 8.0
const PIP_GAP := 2.0
## Pips drawn at most (a big books count must not run the card off the popover).
const PIP_MAX_DRAWN := 24
## An over-room pip is drawn at least this many times whenever any are over, however the row is scaled.
const PIP_MIN_OVER_DRAWN := 1
## How many marks one issue stands for when it does not say (a card is one issue).
const ISSUE_DEFAULT_COUNT := 1
const CHIP_DOT_PX := 6.0
const CHIP_RADIUS := 9
## A muted green for the "eaten" share: the HEALTHY ink darkened by this much.
const MUTED_GREEN_DARKEN := 0.35
## The hatched segment's wash alpha beneath its lines.
const HATCH_WASH_ALPHA := 0.25
## The gap between a row's mark run and the value cell after it, in non-breaking spaces (a count digit
## must never read as the first digit of the value).
const MARK_TRAILING_GAP_SPACES := 3
