class_name EventWords
extends RefCounted

## **What an event says**: its rung, its headline in the client's own names, its detail as prose and which
## choices it still offers. The event lines and All events read the same answers. No nodes.

## `band_id` (as a String) → the name the CLIENT gives that band. Pushed from `Hud` each snapshot
## via `Main` (`band_labels_changed`), and it covers detached PARTIES as well as resident bands. An
## event label is composed sim-side by durable `BandId`; the display name lives on the cohort — so a
## demographic event's label is re-written at RENDER time from the `band=` token rather than stamped
## at ingest, which also means a roster change relabels the rows already held.
var band_labels: Dictionary = {}
## The armies of other peoples the viewer's people has in sight now (`ArmySection.sighted`), by unit id, and the
## army-sighted rows whose buttons the player dismissed with `Keep going`, by `seq`. A row offers `Attack` /
## `Keep going` only while its army is still in `sighted_units` and its seq is not in `attack_dismissed`.
var sighted_units: Dictionary = {}
var attack_dismissed: Dictionary = {}

## **THE SIM'S DETAIL, RENDERED AS PROSE.** `category=settle_site at (64,36)` becomes
## `Settle site`; `band=3 count=4 direction=out` becomes `departed`.
##
## The wire tokens are a MACHINE CONTRACT — they exist so the client can join a `band=` id to its
## roster name and promote a `status=` row to Alert — and printing them was the defect: an internal
## identifier reached a player-facing bar. **The RAW string stays the input to `detail_status_key`**,
## which matches whole `key=value` fragments and must never start matching prose.
##
## The walk, and why each branch exists:
##   • A token with `=` opens a fragment. Its KEY is dropped when `DETAIL_KEY_HIDDEN` names it (the
##     label already said it), otherwise the VALUE is rendered and the key kept only when the value
##     is NUMERIC — `Warriors 3` needs its key, `Category Settle site` is worse for having one.
##   • A `(x,y)` token, and the `x` / `y` / `at` keys, are coordinates: dropped.
##   • A bare word is either grammar (`at`, dropped — the ` · ` join does that work) or the
##     CONTINUATION of the previous value. That second case is load-bearing and not hypothetical:
##     the sim writes `species=Grey Wolf`, so a naive space-split loses the `Wolf`.
##
## **THE GENERIC FALLBACK IS THE POINT.** A kind or a token can be added server-side with no schema
## change, so a value with no table row is the COMMON case over time — underscores become spaces and
## the first letter is capitalised, which makes a raw identifier on screen impossible by
## construction rather than by anyone remembering to add a row.
##
## It takes no `kind`: no rule that survived the spec keys on one. The single candidate — hiding
## `bracket`/`cause` on `died`, whose label already says "An elder died of cold in Band 1" — is
## contradicted by `DETAIL_VALUE_LABELS`, which names exactly those values, so the trailing column
## restates them compactly on purpose. Add the parameter when a rule needs it, not before.
## A battle row's detail in plain words ("6 of yours dead, 1 wounded · 4 of theirs dead"), never the engine's own fields
## (`wounded=0.597`, `hidden_killed=`, `index=`, `outcome=CampTaken`): numbers are whole people, a side that lost
## nobody says nothing, and the group / index / outcome tokens are join keys the label already speaks for.
static func battle_detail_phrase(kind: String, detail: String) -> String:
	var values: Dictionary = {}
	for token in detail.split(" ", false):
		var split := token.find("=")
		if split > 0:
			values[token.substr(0, split)] = token.substr(split + 1)
	var parts: Array[String] = []
	if kind == HudEventVocab.KIND_BATTLE_ROUND:
		# The sim's tokens are whole people from the RECEIVING people's point of view: `killed` / `wounded` are the
		# receiving people's, `theirs_*` the other side's. The same integers the battle panel's cost lines show.
		var yours := HudEventVocab.battle_side_phrase(HudEventVocab.BATTLE_YOURS_DEAD_FORMAT,
			HudEventVocab.BATTLE_YOURS_WOUNDED_FORMAT, roundi(float(values.get("killed", "0"))),
			roundi(float(values.get("wounded", "0"))))
		var theirs := HudEventVocab.battle_side_phrase(HudEventVocab.BATTLE_THEIRS_DEAD_FORMAT,
			HudEventVocab.BATTLE_THEIRS_WOUNDED_FORMAT, roundi(float(values.get("theirs_killed", "0"))),
			roundi(float(values.get("theirs_wounded", "0"))))
		if yours != "":
			parts.append(yours)
		if theirs != "":
			parts.append(theirs)
	elif kind == HudEventVocab.KIND_BATTLE_ENDED:
		var rounds := int(String(values.get("rounds", "0")))
		if rounds > 0:
			parts.append((HudEventVocab.BATTLE_ROUNDS_ONE if rounds == 1 else HudEventVocab.BATTLE_ROUNDS_FORMAT % rounds))
	return HudEventVocab.DETAIL_PHRASE_SEPARATOR.join(parts)

static func detail_phrase(detail: String, kind: String = "") -> String:
	return plain_words(_detail_words(detail, kind))


static func _detail_words(detail: String, kind: String) -> String:
	if detail == "":
		return ""
	# A leader line's label says it all; a refused assignment (no `leader=`) keeps its sentence.
	if (kind == HudLeaderVocab.EVENT_ROSE or kind == HudLeaderVocab.EVENT_POSTED) \
			and detail.contains(HudLeaderVocab.EVENT_LEADER_TOKEN):
		return ""
	# A death's or an old age's label names the leader and their post; an overrun adds where.
	if kind == HudLeaderVocab.EVENT_DIED or kind == HudLeaderVocab.EVENT_OLD:
		return ""
	if kind == HudLeaderVocab.EVENT_OVERRUN:
		return ""
	if HudEventVocab.BATTLE_KINDS.has(kind):
		return battle_detail_phrase(kind, detail)
	if HudEventVocab.CAMP_KINDS.has(kind):
		return HudAftermathVocab.summary(kind, detail)
	if _is_prose_detail(detail):
		return detail
	var fragments: Array[String] = []
	# Parallel to `fragments`: the raw value of the `key=value` each entry came from, or `""` for a
	# coordinate / bare word. A continuation appends to the last entry that HAS one.
	var open_key: String = ""
	var open_value: String = ""
	var open_index := -1
	# True while the last fragment opened was a HIDDEN key: its value's continuation words ("Orrin II"
	# after `name=`) are the hidden value's own and must not surface as bare words.
	var in_hidden_value := false
	var tokens := detail.split(" ", false)
	# The status-scoped hidden keys, if this line carries one of their `status=` tokens.
	var status_hidden: Dictionary = {}
	if tokens.has(HudEventVocab.DETAIL_RETURNED_STATUS):
		return _brought_home(tokens)
	for token in tokens:
		if HudEventVocab.DETAIL_SILENT_STATUSES.has(token):
			return ""
		if HudEventVocab.DETAIL_KEY_HIDDEN_BY_STATUS.has(token):
			status_hidden = HudEventVocab.DETAIL_KEY_HIDDEN_BY_STATUS[token]
			break
	for token in tokens:
		if _is_coordinate(token):
			open_index = -1
			in_hidden_value = false
			continue
		if HudEventVocab.DETAIL_FRAGMENT_HIDDEN.has(token):
			open_index = -1
			in_hidden_value = false
			continue
		var split := token.find("=")
		if split > 0:
			open_key = token.substr(0, split)
			open_value = token.substr(split + 1)
			if HudEventVocab.DETAIL_KEY_HIDDEN.has(open_key) or status_hidden.has(open_key):
				open_index = -1
				in_hidden_value = true
				continue
			in_hidden_value = false
			if open_key == HudEventVocab.DETAIL_FIELD_KEY:
				fragments.append(HudEventVocab.DETAIL_FIELD_WORDS)
				open_index = -1
				continue
			if HudEventVocab.DETAIL_WHOLE_PEOPLE_KEYS.has(open_key) and open_value.is_valid_float():
				# People are counted whole: floor, never round a fraction up into a person, hide below one.
				open_index = -1
				var people := int(floorf(open_value.to_float()))
				if people >= 1:
					fragments.append(HudEventVocab.BATTLE_WOUNDED_FORMAT % people)
				continue
			fragments.append(_key_value_phrase(open_key, open_value))
			open_index = fragments.size() - 1
			continue
		if HudEventVocab.DETAIL_FILLER_WORDS.has(token) or in_hidden_value:
			continue
		if open_index >= 0:
			# A continuation of the previous value — `species=Grey` then `Wolf`.
			open_value += " " + token
			fragments[open_index] = _key_value_phrase(open_key, open_value)
			continue
		fragments.append(_english(token))
	return HudEventVocab.DETAIL_PHRASE_SEPARATOR.join(fragments)

## **A DETAIL THE SIM WROTE AS A SENTENCE, WHICH IS SHOWN VERBATIM.** Every COMMAND REFUSAL takes
## this path — `emit_command_failure` puts the sim's own explanation in the `detail` slot ("Ashfoot
## cannot split — a new band starts with 4 workers and this one would have 2.") — and the token walk below
## would split it on spaces and rejoin the words with ` · `, turning one sentence into a column of
## capitalised words.
##
## **A SINGLE BARE TOKEN IS NOT PROSE**, which is why the word count is half the test: `herd_gone` is
## an identifier and must keep going through `_english` to reach the screen as `Herd gone`. Nor is a
## detail carrying a `key=value` fragment or a `(x,y)` coordinate anywhere in it — those are the
## machine contract, and one token of it makes the whole string one.
static func _is_prose_detail(detail: String) -> bool:
	var words := 0
	for token in detail.split(" ", false):
		if token.find("=") > 0 or _is_coordinate(token):
			return false
		words += 1
	return words > 1

## What a party home again brought with it, or `""` where it brought nothing.
static func _brought_home(tokens: PackedStringArray) -> String:
	for token in tokens:
		if token.begins_with(HudEventVocab.DETAIL_RETURNED_KEY + "="):
			var amount := token.get_slice("=", 1)
			if amount.to_float() > 0.0:
				return HudEventVocab.DETAIL_RETURNED_FORMAT % _trimmed_number(amount)
	return ""

## One `key=value` as prose. A numeric value keeps its key (`Warriors 3`); an enumerated one is the
## whole phrase (`Settle site`), because the key restates what the value already says.
static func _key_value_phrase(key: String, value: String) -> String:
	if value.is_valid_float():
		return HudEventVocab.DETAIL_NUMERIC_FORMAT % [_english(key), _trimmed_number(value)]
	if HudEventVocab.DETAIL_VALUE_LABELS.has(value):
		return String(HudEventVocab.DETAIL_VALUE_LABELS[value])
	return _english(value)

## Whether the token is `(x,y)`, which is never shown.
static func _is_coordinate(token: String) -> bool:
	if not token.begins_with("(") or not token.ends_with(")"):
		return false
	var parts := token.substr(1, token.length() - 2).split(",", false)
	return parts.size() == 2 and parts[0].is_valid_int() and parts[1].is_valid_int()

## A wire number as a READ number. The sim writes casualties with `{:.3}` — that precision is honest
## on the wire, where a `Scalar` really can be fractional, and it is DEBUG OUTPUT on a notification
## bar: `Killed 2.000` is a float where the player is owed a count. Trailing zeros and a bare decimal
## point come off, so `2.000` → `2` while a genuinely fractional `1.750` → `1.75`.
##
## It TRIMS rather than rounds, deliberately — rounding here would state a precision the sim did not,
## and a casualty count that reads `2` when the sim said `1.5` is a lie the player cannot detect.
static func _trimmed_number(value: String) -> String:
	# THE EARLY RETURN IS LOAD-BEARING, not a fast path: `rstrip("0")` on a bare `100` would strip
	# the value's own trailing zeros and yield `1`. Only a number carrying a decimal point has
	# trailing zeros that mean nothing.
	if not value.contains("."):
		return value
	return value.rstrip("0").rstrip(".")

## The generic fallback: an identifier as English. `herd_gone` → `Herd gone`.
static func _english(raw: String) -> String:
	var words := raw.replace("_", " ").strip_edges()
	if words == "":
		return ""
	return words.substr(0, 1).to_upper() + words.substr(1)

## The `status=` fragment this detail carries, or `""`. Matched on the WHOLE space-delimited
## `key=value` fragment against the detail the sim writes (`"status=feral reason=untended …"`), so a
## token can only match the field it names — a bare substring test on `feral` would also fire on a
## species key or a tile label that happened to contain the word.
static func detail_status_key(detail: String) -> String:
	if detail == "":
		return ""
	for token in detail.split(" ", false):
		if HudEventVocab.DETAIL_STATUS_RUNG.has(token):
			return String(token)
	return ""

## The species a detail names, whole: its words run to the next `key=value` (`species=Grey Wolf`).
static func species_of(detail: String) -> String:
	var out := PackedStringArray()
	for token in detail.split(" ", false):
		if token.begins_with(HudEventVocab.SPECIES_TOKEN):
			out.append(token.trim_prefix(HudEventVocab.SPECIES_TOKEN))
		elif not out.is_empty():
			if token.contains("=") or _is_coordinate(token):
				break
			out.append(token)
	return " ".join(out)


## The `(x,y)` token of a detail, `(-1, -1)` with none.
static func detail_hex(detail: String) -> Vector2i:
	var token := coordinates_of(detail).replace(" ", "")
	if not _is_coordinate(token):
		return Vector2i(-1, -1)
	var parts := token.substr(1, token.length() - 2).split(",", false)
	return Vector2i(int(parts[0]), int(parts[1]))


## The `hex=x,y` of an army event, `(-1, -1)` with none.
static func army_event_hex(detail: String) -> Vector2i:
	for token in detail.split(" ", false):
		if token.begins_with(HudEventVocab.HEX_TOKEN):
			var parts := token.trim_prefix(HudEventVocab.HEX_TOKEN).split(",")
			if parts.size() == 2 and parts[0].is_valid_int() and parts[1].is_valid_int():
				return Vector2i(int(parts[0]), int(parts[1]))
	return Vector2i(-1, -1)

## A leader grew old, or died of old age or suddenly: the lines whose `Show` is the place led.
static func is_life_line(event: Dictionary) -> bool:
	var kind := String(event.get("kind", ""))
	if kind == HudLeaderVocab.EVENT_OLD:
		return true
	var cause := detail_token(String(event["detail"]), HudLeaderVocab.EVENT_CAUSE_KEY)
	return kind == HudLeaderVocab.EVENT_DIED \
		and (cause == HudLeaderVocab.EVENT_CAUSE_AGE or cause == HudLeaderVocab.EVENT_CAUSE_SUDDEN)

## A death that is Notable rather than an Alert: of old age, or of somebody in the pool.
static func is_notable_death(kind: String, detail: String) -> bool:
	return kind == HudLeaderVocab.EVENT_DIED \
		and (detail_token(detail, HudLeaderVocab.EVENT_CAUSE_KEY) == HudLeaderVocab.EVENT_CAUSE_AGE
			or detail_token(detail, HudLeaderVocab.EVENT_POST_KEY) == HudLeaderVocab.EVENT_POST_POOL)

## The rung a kind sits on, OVERRIDDEN by a `status=` token when the sim's detail says a source or a
## crew changed without the player asking. The token test is what separates a rung going feral from
## the completion that preceded it on the same kind, and a crew cut to three from the forage receipt
## it rides beside — both pairs share a KIND, and only the token can tell them apart.
##
## **THE OVERRIDE IS A LOOKUP, NOT A PROMOTION TO ALERT.** It returned `RUNG_ALERT` outright while the
## table held only `feral` and `lapsed`, which are both Alert; `trimmed` and `pruned` are Notable, so
## the rung now comes off the matched entry. See `HudEventVocab.DETAIL_STATUS_STYLE` for why each
## token sits where it does.
static func rung_of(kind: String, detail: String) -> String:
	# The attacker is told of the headquarters it overran; only its owner is alarmed.
	if kind == HudLeaderVocab.EVENT_OVERRUN and detail_token(detail, "side") == HudEventVocab.OVERRUN_SIDE_ATTACKER:
		return HudEventVocab.RUNG_NOTABLE
	# A death of old age was told of beforehand, and a pool leader's leaves no post empty.
	if is_notable_death(kind, detail):
		return HudEventVocab.RUNG_NOTABLE
	# A treaty the OTHER people broke is Notable whatever its kind says (`breach_against_us`): the
	# status table cannot tell the two `status=ended` lines apart, because the difference is a comparison.
	if HudEventVocab.is_treaty_end(kind, detail):
		return HudEventVocab.RUNG_NOTABLE if HudEventVocab.breach_against_us(kind, detail) \
			else HudEventVocab.RUNG_ROUTINE
	if HudEventVocab.is_notable_dealing_line(kind, detail):
		return HudEventVocab.RUNG_NOTABLE
	if HudWarnVocab.is_bad_news(kind, detail, HudConst.PLAYER_FACTION_ID):
		return HudEventVocab.RUNG_ALERT
	var token := detail_status_key(detail)
	if token != "":
		return String(HudEventVocab.DETAIL_STATUS_RUNG[token])
	return String(HudEventVocab.RUNG_BY_KIND.get(kind, HudEventVocab.DEFAULT_RUNG))

## The band whose Work tab this row offers, or `HudConst.NO_BAND_ID`.
##
## The wire's own absent-band sentinel is reused rather than a fresh `-1`: `NO_BAND_ID` is the value a
## real band never takes, so a malformed `band=0` and a missing token answer alike, and no reader has
## to learn a second spelling of "no band".
##
## **TWO CONDITIONS, BOTH READ OFF THE SIM'S MACHINE TOKENS AND NEITHER OFF THE LABEL'S PROSE**: the
## `status=` fragment is one `HudEventVocab.DETAIL_STATUS_WORK_LINK` names — a labor row the sim cut,
## dropped or narrowed — and the detail carries a `band=` id to jump to.
##
## ⛔ **A ROW THAT NAMES NO BAND GETS NO LINK, and that is the point of the second condition.**
## Recovering a band by reading the rendered sentence is exactly the drift the `key=value` contract
## exists to prevent, and a link that jumped to whatever band the panel happened to be showing would
## be worse than no link at all. The labor system's lines carry the band's **durable id** beside the
## source now, so the condition holds where a cohort has one and withholds the link where it does not
## — see `HudEventVocab.DETAIL_STATUS_WORK_LINK`.
static func work_tab_link_band(event: Dictionary) -> int:
	var detail := String(event["detail"])
	if not HudEventVocab.DETAIL_STATUS_WORK_LINK.has(detail_status_key(detail)):
		return HudConst.NO_BAND_ID
	var raw_id := detail_token(detail, HudEventVocab.DETAIL_BAND_KEY)
	if not raw_id.is_valid_int():
		return HudConst.NO_BAND_ID
	return int(raw_id)

## Whether an army-sighted row still offers its two choices: its army is in sight now and the player has
## not answered `Keep going`.
func offers_attack(event: Dictionary) -> bool:
	if not HudEventVocab.SIGHTING_KINDS.has(String(event.get("kind", ""))):
		return false
	var enemy := detail_token(String(event["detail"]), "unit")
	return enemy.is_valid_int() and bool((sighted_units.get(int(enemy), {}) as Dictionary).get("in_sight", false)) \
		and not attack_dismissed.has(int(event.get("seq", 0)))

## Whether an army-sighted row's army can no longer be attacked (a last-seen entry, or gone from the list) and the
## player has not answered: the row says so in place of the buttons, since the server refuses `unit_attack` on it.
func shows_out_of_sight(event: Dictionary) -> bool:
	return HudEventVocab.SIGHTING_KINDS.has(String(event.get("kind", ""))) and not offers_attack(event) \
		and not attack_dismissed.has(int(event.get("seq", 0)))

static func is_sentence(headline: String) -> bool:
	return headline.split(" ", false).size() >= HudEventVocab.SENTENCE_WORDS

static func is_settle_site(event: Dictionary) -> bool:
	return String(event.get("kind", "")) == HudEventVocab.KIND_SITE_DISCOVERED \
		and detail_token(String(event.get("detail", "")), HudEventVocab.DETAIL_CATEGORY_KEY) \
			== HudEventVocab.CATEGORY_SETTLE_SITE

## The row's label with the sim's id-spelled band name swapped for the CLIENT's, when the event
## carries a `band=` token naming a band the roster knows. Resolved here rather than at ingest so a
## roster change relabels rows already held, and so a row that arrives before the first
## `set_band_labels` is not stuck with the fallback forever.
##
## **The swap is bounded at a DIGIT boundary**, or the sim's `Band 3` would also rewrite the `Band 3`
## inside `Band 30`. A plain `String.replace` is exactly that bug.
## **EVERY TOKEN THAT NAMES A BAND IS SWAPPED, not just `band=`** (arc #527). A shipment's landing
## line names the band it landed at through the sim's own fallback spelling (`band <id>`, from
## `ExpeditionMission::destination_display`) and repeats the id as `destination=<id>` — so without a
## second entry in `HudEventVocab.BAND_ID_TOKEN_LABELS` the feed would print one band's raw id beside
## the `Bound for Band 2` the parties strip prints for the same party. Two surfaces naming one band
## differently is the defect the `band=` swap exists to remove; a table is what stops it regrowing
## once per producer.
func row_label(event: Dictionary) -> String:
	return plain_words(_headline(event), event)


## **The sim's sentence in the player's words**: a hex's coordinates mean nothing to them, and it is `hands`
## and `hex`, never `workers` and `tile`. The working-age dead are `people`.
static func plain_words(text: String, event: Dictionary = {}) -> String:
	var out := text
	if String(event.get("kind", "")) == HudEventVocab.KIND_PEOPLE_DIED \
			and detail_token(String(event.get("detail", "")), "bracket") == HudEventVocab.BRACKET_WORKING:
		for swap: Array in HudEventVocab.PLAIN_DEATH_WORDS:
			out = _swapped(out, swap[0], swap[1])
	for swap: Array in HudEventVocab.PLAIN_WORDS:
		out = _swapped(out, swap[0], swap[1])
	return out


## The first `(x, y)` the sim's sentence names, `""` for none.
static func coordinates_of(text: String) -> String:
	var found := _pattern(HudEventVocab.COORDINATES_PATTERN).search(text)
	return found.get_string() if found != null else ""


static var _patterns: Dictionary = {}


static func _pattern(pattern: String) -> RegEx:
	var regex: RegEx = _patterns.get(pattern)
	if regex == null:
		regex = RegEx.create_from_string(pattern)
		_patterns[pattern] = regex
	return regex


static func _swapped(text: String, pattern: String, with: String) -> String:
	return _pattern(pattern).sub(text, with, true)


func _headline(event: Dictionary) -> String:
	var label := String(event["label"])
	var raw_label := label
	var detail := String(event["detail"])
	if is_settle_site(event):
		return HudEventVocab.SETTLE_SITE_LABEL % label
	if String(event.get("kind", "")) == HudEventVocab.KIND_HUNT_REPORT:
		return _hunt_label(label, detail)
	# "<name>, a Civic Leader, has risen in <place>" reads here as "... has risen in <place> and joined the pool".
	if String(event.get("kind", "")) == HudLeaderVocab.EVENT_ROSE:
		for article: String in HudLeaderVocab.EVENT_ROSE_ARTICLES:
			label = label.replace(article, HudLeaderVocab.EVENT_ROSE_ARTICLE_SHORT)
		label += HudLeaderVocab.EVENT_ROSE_TAIL
	for token_key in HudEventVocab.BAND_ID_TOKEN_LABELS:
		label = _swap_band_label(label, detail, String(token_key),
			String(HudEventVocab.BAND_ID_TOKEN_LABELS[token_key]))
	for token_key in HudEventVocab.PEOPLE_ID_TOKEN_KEYS:
		label = _swap_people_label(label, detail, String(token_key))
	# The camp events compose from the sim's UNSWAPPED sentence: the people swap above would otherwise
	# rewrite the " of Faction N" span the camp's name is recovered from.
	var camp_label := _camp_event_label(String(event.get("kind", "")), raw_label, detail)
	if String(event.get("kind", "")) == HudEventVocab.KIND_ARMY_GOT_AWAY:
		return HudAftermathVocab.escape_label(detail)
	if String(event.get("kind", "")) == HudEventVocab.KIND_ARMY_SIGHTED:
		return _army_sighted_label(raw_label, detail)
	if String(event.get("kind", "")) == HudEventVocab.KIND_SCOUTS_SIGHTED:
		return HudEventVocab.SCOUTS_SIGHTED_LABEL
	return camp_label if camp_label != raw_label else label

## The hunt's report with a verb: what was killed, or that nothing was. A label that already says what
## happened, or a row without the figures, keeps the sim's.
static func _hunt_label(label: String, detail: String) -> String:
	var found := _pattern(HudEventVocab.HUNT_BARE_LABEL_PATTERN).search(label)
	var at := detail.find("species=")
	var killed := detail_token(detail, "killed")
	if found == null or at < 0 or not killed.is_valid_int():
		return label
	var species := detail.substr(at + "species=".length()).strip_edges()
	var said := HudEventVocab.HUNT_NOTHING_FORMAT % species
	if int(killed) == 1:
		said = HudEventVocab.HUNT_KILLED_ONE_FORMAT % species
	elif int(killed) > 1:
		said = HudEventVocab.HUNT_KILLED_FORMAT % [int(killed), species]
	elif detail_token(detail, "fled").to_float() > 0.0:
		said = HudEventVocab.HUNT_GOT_AWAY_FORMAT % species
	return said + label.substr(found.get_end())


## **AN ARMY-SIGHTED LABEL IS COMPOSED HERE**, in on-screen words ("2nd Squad sights the Riverfolk Spears
## (12 warriors), 3 hexes east"), off the detail tokens `unit= size_low= size_high= near_name= distance= direction=`. The
## army's name is the sighted section's while it is in sight, else recovered from the sim's own sentence
## (`<people>: <unit> sighted at (x, y), ...`). A row missing the tokens keeps the sim's label.
func _army_sighted_label(raw_label: String, detail: String) -> String:
	var unit_token := detail_token(detail, "unit")
	var low_token := detail_token(detail, "size_low")
	var high_token := detail_token(detail, "size_high")
	var distance_token := detail_token(detail, "distance")
	var direction := detail_token(detail, "direction")
	if detail_token(detail, "status") == HudArmyVocab.STATUS_ASSEMBLING:
		return _assembling_label(raw_label, detail, unit_token)
	if not unit_token.is_valid_int() or not low_token.is_valid_int() or not high_token.is_valid_int() or not distance_token.is_valid_int():
		return raw_label
	var army_name := String((sighted_units.get(int(unit_token), {}) as Dictionary).get(
		HudArmyVocab.SIGHTED_NAME_KEY, ""))
	if army_name == "":
		var head := raw_label.split(" sighted at ", false)
		army_name = head[0].substr(head[0].find(": ") + 2) if head.size() > 0 and head[0].find(": ") != -1 else ""
	if army_name == "":
		return raw_label
	var count_text := HudArmyVocab.range_text(int(low_token), int(high_token))
	var distance := int(distance_token)
	var where: String = (HudEventVocab.ARMY_SIGHTED_DISTANCE_ONE % direction) if distance == 1 \
		else (HudEventVocab.ARMY_SIGHTED_DISTANCE_MANY % [distance, direction])
	var near_name := _detail_text_between(detail, "near_name=", " distance=")
	if near_name == "":
		return HudEventVocab.ARMY_SIGHTED_LABEL_FAR_FORMAT % [army_name, count_text, where]
	return HudEventVocab.ARMY_SIGHTED_LABEL_FORMAT % [near_name, army_name, count_text, where]

## An army sighted while it is still assembling reads "<People> are raising an army at <camp>": the sighted
## entry's people and camp name while it is in sight, else the sim's own sentence's people and the detail's hex.
func _assembling_label(raw_label: String, detail: String, unit_token: String) -> String:
	var army: Dictionary = (sighted_units.get(int(unit_token), {}) as Dictionary).duplicate() \
		if unit_token.is_valid_int() else {}
	if String(army.get(HudArmyVocab.SIGHTED_PEOPLE_KEY, "")) == "":
		var colon := raw_label.find(": ")
		army[HudArmyVocab.SIGHTED_PEOPLE_KEY] = raw_label.substr(0, colon) if colon != -1 else ""
	if not army.has("x"):
		army["x"] = int(detail_token(detail, "x"))
		army["y"] = int(detail_token(detail, "y"))
	return HudArmyVocab.raising_line(army)

## The text of `detail` after `start` up to `stop` (a name that may hold spaces), or "".
static func _detail_text_between(detail: String, start: String, stop: String) -> String:
	var from := detail.find(start)
	if from == -1:
		return ""
	from += start.length()
	var to := detail.find(stop, from)
	return detail.substr(from, to - from if to != -1 else -1).strip_edges()

## **A CAMP EVENT'S LABEL IS COMPOSED HERE**, in the viewer's own words and the SAME wording as the after-the-battle
## panel's headline ("You raided X" / "X was raided"), joined on the detail tokens exactly as `band_changed_hands` is: the
## band by `band=` (the roster's name, else the camp's name recovered from the sim's own sentence,
## `HudEventVocab.camp_name_of`, the resolver the panel reads too), the other people by `to=` on a lost row. Any other
## kind, and a row missing the tokens, keeps the label it was handed.
func _camp_event_label(kind: String, label: String, detail: String) -> String:
	if not HudEventVocab.CAMP_KINDS.has(kind):
		return label
	var side := detail_token(detail, "side")
	var band_name := HudEventVocab.camp_name_of(String(band_labels.get(detail_token(detail, "band"), "")), label, side, kind)
	var other := detail_token(detail, "to") if side == HudEventVocab.SIDE_LOST else ""
	var people := FactionMark.faction_name(int(other)) if other.is_valid_int() else ""
	var composed := HudEventVocab.camp_event_label(kind, side, band_name, people)
	return composed if composed != "" and band_name != "" else label

## **A PEOPLE NAMED BY A `from=` / `to=` TOKEN reads with its published name** — the sim-minted
## `faction_names` row, through `FactionMark.faction_name` (the ONE resolver; the viewer's own people
## included). Joined on the TOKEN exactly as `band=` is: the sim spells the people `Faction <id>` from
## the same id, and the prose is only searched for that span, never parsed for a number. A label that
## does not carry the span (a `band_changed_hands` line's `from=` is the viewer, said as "us") is
## left untouched.
func _swap_people_label(label: String, detail: String, token_key: String) -> String:
	var raw_id := detail_token(detail, token_key)
	if not raw_id.is_valid_int():
		return label
	var faction := int(raw_id)
	return _swap_span(label, HudEventVocab.SIM_FACTION_LABEL_FORMAT % faction,
		FactionMark.faction_name(faction))

## One token's swap: replace the SIM's rendering of the band named by `token_key` with the client's
## own name for it. `label` unchanged when the token is absent, the roster does not know the id, or
## the two names already agree.
##
## **The swap is bounded at a DIGIT boundary**, or the sim's `Band 3` would also rewrite the `Band 3`
## inside `Band 30`. A plain `String.replace` is exactly that bug.
func _swap_band_label(label: String, detail: String, token_key: String,
		sim_format: String) -> String:
	var raw_id := detail_token(detail, token_key)
	if raw_id == "" or not band_labels.has(raw_id):
		return label
	var client_name := String(band_labels[raw_id])
	# **AN EMPTY NAME NEVER SUBSTITUTES.** `HudBandLaborState.band_label_for_id` answers `""` for a
	# band the roster does not hold, and a fixture can publish one directly; swapping that in would
	# delete the band from the sentence and leave `… has grown` with no subject. The sim's own
	# `Band <id>` is a worse name than the roster's, and a strictly better one than nothing.
	if client_name == "":
		return label
	return _swap_span(label, sim_format % int(raw_id), client_name)

## Replace the first occurrence of `sim_name` in `label` with `client_name`, bounded at a DIGIT
## boundary so `Band 3` never rewrites the head of `Band 30` (nor `Faction 1` of `Faction 12`). Shared by
## the band and the people joins, so the boundary rule is written once.
func _swap_span(label: String, sim_name: String, client_name: String) -> String:
	if client_name == "" or client_name == sim_name:
		return label
	var at := label.find(sim_name)
	while at >= 0:
		var after := at + sim_name.length()
		if after >= label.length() or not label.substr(after, 1).is_valid_int():
			return label.substr(0, at) + client_name + label.substr(after)
		at = label.find(sim_name, at + 1)
	return label

## The value of one space-delimited `key=value` token in a detail string, or `""`. The same whole-
## fragment discipline `detail_status_key` uses, for the same reason.
static func detail_token(detail: String, key: String) -> String:
	if detail == "":
		return ""
	var prefix := key + "="
	for token in detail.split(" ", false):
		if token.begins_with(prefix):
			return token.substr(prefix.length())
	return ""

func tooltip(event: Dictionary) -> String:
	var parts: Array[String] = [row_label(event)]
	var detail := detail_phrase(String(event["detail"]), String(event.get("kind", "")))
	if detail != "":
		parts.append(detail)
	parts.append("%s · %s" % [String(event["kind"]), String(event["rung"])])
	return "\n".join(parts)

## Whether the headline is a failed order's, whose reason is its point.
func is_failed(event: Dictionary) -> bool:
	return row_label(event).ends_with(HudEventVocab.FAILED_SUFFIX)
