extends RefCounted

## **One thing that needs the player**, as data: who it is (`key` holds across turns), where it stands,
## what it says and what can be done about it. `NeedsReads` makes them; `NeedsModel` orders them.

const V = preload("res://src/scripts/ui/hud/hud_needs_vocab.gd")


## One chief's, tribe's or city's offer on a band: what `Approve` and `Not now` send.
class Offer:
	var entity := -1
	var band_id := HudConst.NO_BAND_ID
	var faction := HudConst.PLAYER_FACTION_ID
	var band_name := ""
	var is_ward := false
	## Free hands and working hands of the band; -1 where the offer does not say.
	var free := -1
	var hands := -1
	## The sim's short name for what is proposed, and its whole sentence.
	var title := ""
	var text := ""
	## What folds alike offers together: verb and rung, never the sentence.
	var like := ""
	var gain := 0.0
	var build_key := ""
	var tribe := false
	## A city's offer to join: one button, no `Not now`.
	var join := false
	## Advice only: it can be put away, not approved.
	var advice := false
	## The people we promised the place to, `""` for none.
	var promised := ""
	var road := false
	var tile := Vector2i(-1, -1)

	## What one answer a turn is counted by: a band's chief and its tribe's leader are asked apart.
	func sent_key() -> Vector2i:
		return Vector2i(band_id, int(tribe))


	## The payload of one of its buttons, as the chief-proposal command reads it.
	func payload(action: String) -> Dictionary:
		return {
			HudAttentionVocab.PROPOSAL_ACTION_KEY: action,
			HudAttentionVocab.PROPOSAL_BAND_ID: band_id,
			HudAttentionVocab.PROPOSAL_FACTION: faction,
			HudAttentionVocab.PROPOSAL_BUILD_KEY: build_key,
			HudTribeVocab.ORB_PROPOSAL_TRIBE_FLAG: tribe,
			HudTribeVocab.ORB_JOIN_FLAG: join,
		}


var key := ""
var kind := ""
var group: V.Group = V.Group.WHEN_YOU_LIKE
## Said in red.
var danger := false
var title := ""
var detail := ""
## What the row names in full, for the hover.
var tip := ""
var at := Vector2i(-1, -1)
var subject := 0
## The band it belongs to (entity), -1 for none.
var owner := -1
var herd_id := ""
## The word of the link that opens it, `""` where nothing opens.
var open_word := ""
## Opens the owning band's page, then the place.
var to_owner := false
var offers: Array[Offer] = []
## The band ids and names it speaks of, for a folded one.
var members: Array = []
## A supply need's buttons and goods, as `SupplyController` built them.
var supply: Dictionary = {}
## Answered: the choice made, whether it reopens something put away, and a second link.
var reopens := false
var link_word := ""
var link_tip := ""


func locates() -> bool:
	return at.x >= 0 and at.y >= 0
