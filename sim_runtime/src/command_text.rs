use std::num::{ParseFloatError, ParseIntError};

use thiserror::Error;

use crate::commands::{
    BandOrderAction, BandOrderRow, BenchMoveTarget, CityOrderAction, HeadquartersTarget,
    LeaderPostTarget, SupplyStoreSource, TribeOrderAction, UnitOrderAction,
};

/// Describes a runtime command verb, its aliases, and usage hint.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CommandVerbHelp {
    pub verb: &'static str,
    pub aliases: &'static [&'static str],
    pub summary: &'static str,
    pub usage: &'static str,
}

/// Canonical list of supported runtime command verbs.
pub const COMMAND_VERBS: &[CommandVerbHelp] = &[
    CommandVerbHelp {
        verb: "turn",
        aliases: &[],
        summary: "Advance the simulation by one or more turns (default 1).",
        usage: "turn [steps]",
    },
    CommandVerbHelp {
        verb: "map_size",
        aliases: &[],
        summary: "Resize the active map grid and emit a fresh snapshot.",
        usage: "map_size <width> <height>",
    },
    CommandVerbHelp {
        verb: "new_game",
        aliases: &[],
        summary: "Generate a world on demand (the server boots idle). seed 0 randomizes.",
        usage: "new_game <preset_id> <width> <height> <seed> <profile_id> [<archetype_id>=<count> ...]",
    },
    CommandVerbHelp {
        verb: "load_scenario",
        aliases: &[],
        summary: "DEV: build a world from a scenario file (core_sim/scenarios/*.json). A refused file builds nothing and lists every refusal; the previous world stays.",
        usage: "load_scenario <path>",
    },
    CommandVerbHelp {
        verb: "list_scenarios",
        aliases: &[],
        summary: "DEV: list the scenario files (core_sim/scenarios/*.json, then the export directory's) and the scenario file's JSON Schema.",
        usage: "list_scenarios",
    },
    CommandVerbHelp {
        verb: "read_scenario",
        aliases: &[],
        summary: "DEV: read one scenario file from core_sim/scenarios or the export directory. (write_scenario has no text form: it carries a whole file.)",
        usage: "read_scenario <path>",
    },
    CommandVerbHelp {
        verb: "export_scenario",
        aliases: &[],
        summary: "DEV: write the live world out as a scenario file. A relative path resolves under SIM_SCENARIO_DIR (default ./scenarios); an absolute one is used as it is. Changes no world; what the file cannot say is listed as notes.",
        usage: "export_scenario <path>",
    },
    CommandVerbHelp {
        verb: "order",
        aliases: &[],
        summary: "Submit orders for a faction (currently only 'ready').",
        usage: "order <faction_id> [ready]",
    },
    CommandVerbHelp {
        verb: "rollback",
        aliases: &[],
        summary: "Rollback the simulation to a specific tick.",
        usage: "rollback <tick>",
    },
    CommandVerbHelp {
        verb: "counterintel_policy",
        aliases: &[],
        summary: "Set the counter-intelligence policy for a faction.",
        usage: "counterintel_policy <faction_id> <lenient|standard|hardened|crisis>",
    },
    CommandVerbHelp {
        verb: "set_hospitality",
        aliases: &[],
        summary: "Open or close a faction's hospitality: while open, another people's unhappy leavers (and defecting parties) may join its bands; while closed, none may. Every faction starts open. Its own bands never ask. Name another people to set it toward that people alone (an override of the general setting; a hospitality treaty term still beats it, and closing to a people you hold that term with ends the treaty).",
        usage: "set_hospitality <faction_id> <open|closed> [<other_faction_id>]",
    },
    CommandVerbHelp {
        verb: "set_accept_own_gifts",
        aliases: &[],
        summary: "Set a faction's standing answer to a gift from its own people: on (the default), \
                  such a shipment lands on arrival; off, it waits to be answered like any other \
                  dealing.",
        usage: "set_accept_own_gifts <faction_id> <on|off>",
    },
    CommandVerbHelp {
        verb: "answer_dealing",
        aliases: &[],
        summary: "Answer a pending dealing addressed to your people. An offer: accept it — the \
                  cargo lands in the receiving band and the goods you name are paid back from its \
                  holdings (none is allowed) — or refuse it, and the party goes home with its \
                  cargo. A proposal or counter: accept it as written (the sender's party sets out), \
                  refuse it, or counter with different legs, stated from the sender's point of \
                  view. Silence is a refusal after the wait. Fails closed on goods the band does \
                  not hold.",
        usage: "answer_dealing <faction_id> <dealing_id> accept [food <amount>] [fodder <amount>] \
                [material <material_id> <amount>]... | answer_dealing <faction_id> <dealing_id> \
                refuse | answer_dealing <faction_id> <dealing_id> counter give [food <amount>] \
                [fodder <amount>] [material <material_id> <amount>]... ask [food <amount>] \
                [fodder <amount>] [material <material_id> <amount>]... | answer_dealing \
                <faction_id> <dealing_id> counter [road_rights] [hospitality] [bundle give \
                [goods]... ask [goods]...]... (a treaty proposal: the full terms asked for) | \
                answer_dealing <faction_id> <dealing_id> counter turns=<n> pay [goods]... (a \
                demand or a stay offer: pay to stay)",
    },
    CommandVerbHelp {
        verb: "propose_treaty",
        aliases: &[],
        summary: "Propose a treaty over a standing link: road rights (each people's built roads \
                  count fully for the other's walks), hospitality (each takes in the other's \
                  leavers and parties) and/or agreed-trade bundles (a shipment between you is \
                  paid by the bundle on arrival). The proposal replaces any treaty already in \
                  force when accepted. Fails closed with no standing link, no live tie, your own \
                  people, or no term.",
        usage: "propose_treaty <faction_id> <band_id> <destination_band_id> [road_rights] \
                [hospitality] [bundle give [food <amount>] [fodder <amount>] [material \
                <material_id> <amount>]... ask [food <amount>] [fodder <amount>] [material \
                <material_id> <amount>]...]...",
    },
    CommandVerbHelp {
        verb: "send_envoy",
        aliases: &[],
        summary: "Send an envoy: a party with no cargo walks to the destination band and posts a \
                  treaty proposal on arrival. For a people you have no road to. You learn the \
                  answer when the envoy walks home.",
        usage: "send_envoy <faction_id> <band_id> <party_workers> <destination_band_id> \
                [road_rights] [hospitality] [bundle give [goods]... ask [goods]...]...",
    },
    CommandVerbHelp {
        verb: "demand_leave",
        aliases: &[],
        summary: "Tell another people to leave a source (a tile, or a herd): over a standing link \
                  the turn it is made, or with an envoy that walks there. You must see them \
                  working it now. They may leave, offer to pay to stay, or refuse; silence is a \
                  refusal.",
        usage: "demand_leave <faction_id> <band_id> <destination_band_id> tile <x> <y> | herd \
                <herd_id> [envoy=<workers>]",
    },
    CommandVerbHelp {
        verb: "offer_stay",
        aliases: &[],
        summary: "Offer another people goods to leave your people alone on a source for a number \
                  of turns. Your people is the payer. The turns count from the turn the goods \
                  arrive. Over a standing link, or with an envoy.",
        usage: "offer_stay <faction_id> <band_id> <destination_band_id> tile <x> <y> | herd \
                <herd_id> turns=<n> pay [food <amount>] [fodder <amount>] [material <material_id> \
                <amount>]... [envoy=<workers>]",
    },
    CommandVerbHelp {
        verb: "propose_peace",
        aliases: &[],
        summary: "Offer peace to a people hostile to yours, over a standing link or with an envoy. \
                  An envoy may carry goods, handed over when peace is accepted.",
        usage: "propose_peace <faction_id> <band_id> <destination_band_id> [envoy=<workers>] [give \
                [food <amount>] [fodder <amount>] [material <material_id> <amount>]...]",
    },
    CommandVerbHelp {
        verb: "end_treaty",
        aliases: &[],
        summary: "End a treaty at once. It is a breach: the other people's goodwill toward yours \
                  takes a drop.",
        usage: "end_treaty <faction_id> <other_faction_id>",
    },
    CommandVerbHelp {
        verb: "propose_trade",
        aliases: &[],
        summary: "Haggle over a standing link — a kept road on every tile between two bands. Name \
                  both legs before any party walks: what this band sends (give) and what it asks \
                  back (ask). The proposal reaches the destination's people the turn it is made; \
                  they accept, refuse or counter. Fails closed with no standing link, no live tie, \
                  or goods the band does not hold.",
        usage: "propose_trade <faction_id> <band_id> <party_workers> <destination_band_id> give \
                [food <amount>] [fodder <amount>] [material <material_id> <amount>]... ask \
                [food <amount>] [fodder <amount>] [material <material_id> <amount>]...",
    },
    CommandVerbHelp {
        verb: "counterintel_budget",
        aliases: &[],
        summary: "Adjust or set the counter-intel reserve for a faction.",
        usage: "counterintel_budget <faction_id> [reserve <value>|delta <value>|<value>]",
    },
    CommandVerbHelp {
        verb: "queue_espionage_mission",
        aliases: &["queue_mission"],
        summary: "Queue an espionage mission with owner/target metadata.",
        usage: "queue_espionage_mission <mission_id> owner <id> target <id> discovery <id> agent <handle> [tier <value>] [tick <value>]",
    },
    CommandVerbHelp {
        verb: "reload_config",
        aliases: &["reload_sim_config"],
        summary: "Reload simulation or pipeline configuration from disk.",
        usage: "reload_config [simulation|turn_pipeline|crisis_archetypes|crisis_modifiers|crisis_telemetry|snapshot_overlays] [path]",
    },
    CommandVerbHelp {
        verb: "crisis_autoseed",
        aliases: &["crisis_auto_seed"],
        summary: "Toggle automatic crisis seeding on or off.",
        usage: "crisis_autoseed [on|off]",
    },
    CommandVerbHelp {
        verb: "set_fog",
        aliases: &["fog"],
        summary: "Toggle fog of war on or off; off reveals every herd and the whole map.",
        usage: "set_fog [on|off]",
    },
    CommandVerbHelp {
        verb: "spawn_crisis",
        aliases: &[],
        summary: "Spawn a crisis by archetype for the specified faction (default 0).",
        usage: "spawn_crisis <archetype_id> [faction_id]",
    },
    CommandVerbHelp {
        verb: "start_profile",
        aliases: &["scenario"],
        summary: "Select the active start profile/scenario id.",
        usage: "start_profile <profile_id>",
    },
    CommandVerbHelp {
        verb: "scout",
        aliases: &[],
        summary: "Queue a scouting order targeting the specified tile.",
        usage: "scout <faction_id> <x> <y> [band_id]",
    },
    CommandVerbHelp {
        verb: "follow_herd",
        aliases: &[],
        summary: "Order a band to hunt a herd continuously, auto-hunting per policy each turn.",
        usage: "follow_herd <faction_id> <herd_id> [policy] [band_id]",
    },
    CommandVerbHelp {
        verb: "forage",
        aliases: &[],
        summary: "Harvest food from a tile using the specified module key.",
        usage: "forage <faction_id> <x> <y> <module_key> [band_id]",
    },
    CommandVerbHelp {
        verb: "build",
        aliases: &[],
        summary: "DECLARE A BUILD - the one verb for every rung of the intensification ladder. `<verb>` is the ladder's own word for the rung (`tame`, `cultivate`, `sow`, `corral`, `grade`, `pave`, `fell`, `coppice`, `quarry`, ... - whatever the loaded ladder defines; an unknown verb is refused). The declaration is added to every band working the source, and the sim staffs it from the band's idle hands (builds run in parallel, each up to the rung's builder cap, ranked by the site's own priority) - so this names no workers. Withdraw the declaration with `unqueue` and put the whole source down with `abandon`. WHAT THE SOURCE LOOKS LIKE FOLLOWS THE VERB: two numbers name a TILE (a patch); one token names a HERD; `<x> <y> <material>` names a WORKING (one hex can hold two). A road has no work row for its keeper to be read off, so a verb on a road names the BAND that will keep it - `build grade <faction> <band> <x> <y>` - and ONE KEEPER PER TILE, never a share; a band is refused on a verb whose source already has keepers. A verb on a BAND improvement (a drying rack) names the band alone - `build rack <faction> <band>` - because the improvement is the band's own and moves with it. A trailing `branch=<id>` names the ladder branch when a verb is ambiguous.",
        usage: "build <verb> <faction_id> <x> <y> | build <verb> <faction_id> <herd_id> | build <verb> <faction_id> <x> <y> <material> | build <verb> <faction_id> <band_id> <x> <y> [branch=<id>]",
    },
    CommandVerbHelp {
        verb: "abandon",
        aliases: &[],
        summary: "PUT A SOURCE DOWN: drop your bands' holding of it - the labor row AND its declared build - on every band of the faction working it. THE METERS ARE UNTOUCHED: the ground keeps whatever is on it and, with nobody holding it, rots back down at the rung's own rate over the following turns exactly as an unkept improvement does. It exists because a meter is billed to the keeping pool from the first work banked, so a half-built patch you have lost interest in otherwise draws keepers forever. ONE BIT PER SOURCE, never a number - this is disposal, not a smaller share. Nothing is destroyed on the spot, so it needs no confirmation. Two integer tokens name a TILE; one token names a HERD id. A BARE TILE IS A PLACE: it may carry a road as well as a patch, and this puts down both - the road stops being your band's job, its declared build goes with it, and with nobody keeping it the roadbed rots back down at the rung's own rate. `<branch> <x> <y>` (e.g. `route <x> <y>`) puts down that branch's source on the tile alone - the ROAD - and leaves the patch; that is the per-road choice the band-wide `roadwork` pool needs - the pool covers every road the band keeps, so 'pay for this one and not that one' is said here. `<x> <y> <material>` puts down one WORKING and nothing else on the hex - it is `abandon_working` exactly. `<band_id> branch=<id>` (e.g. `3 branch=camp_stores`) puts down a BAND's improvement - a drying rack: the band's crew row and its declared build go, and the rack is left to decay.",
        usage: "abandon <faction_id> <x> <y> | abandon <faction_id> <herd_id> | abandon <faction_id> <x> <y> <material> | abandon <faction_id> <branch> <x> <y> | abandon <faction_id> <band_id> branch=<id>",
    },
    CommandVerbHelp {
        verb: "unqueue",
        aliases: &[],
        summary: "WITHDRAW A DECLARATION: drop a source's declared build only, on every band of the faction working it. The row, its take crew, its kit and the meter are all left exactly as they are - this is the undo for `build`/`extend_pen`, and with the working and branch forms for the deposit and road verbs. Use `abandon` instead to put down a source with work already banked on it. Two integer tokens name a TILE's patch; one token names a HERD id; `<x> <y> <material>` names a WORKING (one hex can hold two); `<branch> <x> <y>` (e.g. `route <x> <y>`) names the tile's ROAD, whose keeper stays its keeper; `<band_id> branch=<id>` names a BAND's improvement (a drying rack).",
        usage: "unqueue <faction_id> <x> <y> | unqueue <faction_id> <herd_id> | unqueue <faction_id> <x> <y> <material> | unqueue <faction_id> <branch> <x> <y> | unqueue <faction_id> <band_id> branch=<id>",
    },
    CommandVerbHelp {
        verb: "work_priority",
        aliases: &[],
        summary: "MARK ONE WORKED ROW WITH YOUR OWN RANK, on one band: 'high', 'normal' (the default) or 'low'. THE BAND'S SCARCITY HANDLERS READ IT FIRST. When the band loses a worker, the shedding walk still picks the step it would have picked - a spare scout before a spare builder, an unimproved source before an improved one - and then takes the hand off the LOWEST-RANKED candidate in that step, so a rank orders candidates and never moves a row between steps. When the band cannot feed every pen it keeps, a short FODDER store serves 'high' pens in full, then 'normal', then 'low', and pens on the same rank split what is left in proportion to what they asked for. THERE IS NO SECOND STORE BEHIND IT - the larder is what the PEOPLE eat, never feed, so a pen the hay does not reach is simply short and starves for it. With every row at 'normal' nothing changes at all. It is a value on the row, NOT a place in a list: it survives editing the row's crew. Two integer tokens name a TILE; one token names a HERD id; `<x> <y> <material>` names a WORKING's extract row (one hex can hold two); the trailing token is the level. A ROAD has no crew and so no row to rank - `<branch> <x> <y>` (a road) is refused here; a road has no row of its own to mark. `branch=<id>` alone names the band's own improvement (a drying rack), whose crew row is the band's.",
        usage: "work_priority <faction_id> <band_id> <x> <y> high|normal|low | work_priority <faction_id> <band_id> <herd_id> high|normal|low | work_priority <faction_id> <band_id> <x> <y> <material> high|normal|low | work_priority <faction_id> <band_id> branch=<id> high|normal|low",
    },
    CommandVerbHelp {
        verb: "stop_labor",
        aliases: &[],
        summary: "STOP A STAFFED ROW: remove the band's row for one source. The sim staffs every forage, hunt, extraction, tile-improvement and Roadwork row from your floor, kit and priority, so the count on `assign_labor` for those kinds is your MAX (0 = no max) and no longer ends the row - this does. Two integer tokens name a TILE's forage patch; one token names a HERD id; `<x> <y> <material>` names a WORKING; `<branch> <x> <y>` names a tile improvement; the lone token `roadwork` names the band's Roadwork pool.",
        usage: "stop_labor <faction_id> <band_id> <x> <y> | stop_labor <faction_id> <band_id> <herd_id> | stop_labor <faction_id> <band_id> <x> <y> <material> | stop_labor <faction_id> <band_id> <branch> <x> <y> | stop_labor <faction_id> <band_id> roadwork",
    },
    CommandVerbHelp {
        verb: "tribe_work",
        aliases: &[],
        summary: "A TRIBE'S WORK, ordered through one of its member bands (the band names its tribe; refused `band_not_in_tribe` otherwise): add or update a tile improvement or a ROAD tile the tribe keeps and, with a target rung (`<branch>:<rung>`), builds - the tribe levies its bands for it. A tile improvement goes on the nearest member's list as a levy row and, while that band's crew falls short, on the next nearest (overflow); a member's own row on the site is adopted, another people's improvement on the site is refused, and with no rung an empty site gets the branch's root. A road work (`route`) is one road tile, REQUIRES its rung (`route:dirt_road` to grade, `route:paved_road` to pave; refused `road_needs_rung` otherwise, and `road_kept_by_another_tribe` where another tribe's band keeps the tile), is carried by ONE band (the band that keeps the tile, else the nearest member) and has no overflow. Patch, herd, deposit and band branches are refused `not_a_tribe_work`. `stop` removes the work and drops its levy rows (a road's declared build goes, the road and its keeper stay).",
        usage: "tribe_work <faction_id> <band_id> <branch> <x> <y> [<branch>:<rung>] [high|normal|low] | tribe_work <faction_id> <band_id> stop <branch> <x> <y>",
    },
    CommandVerbHelp {
        verb: "tribe_levy",
        aliases: &[],
        summary: "HOW MUCH OF ITS BANDS' FREE HANDS A TRIBE MAY LEVY, ordered through one of its member bands: none, low, normal or high. The levy is taken from what a band has left after its own keep-up work; an unknown level is refused by name.",
        usage: "tribe_levy <faction_id> <band_id> none|low|normal|high",
    },
    CommandVerbHelp {
        verb: "tribe_scout",
        aliases: &[],
        summary: "A TRIBE'S ONE SCOUTING RANGE, in tiles past the local range, ordered through one of its member bands (clamped as `assign_labor scout` is). Every member scouts its own stretch of the tribe's edge; a member's own `assign_labor scout` is refused `scouting_set_by_tribe` when it names a different range (the kit is still the band's to pick).",
        usage: "tribe_scout <faction_id> <band_id> <range>",
    },
    CommandVerbHelp {
        verb: "tribe_rename",
        aliases: &[],
        summary: "NAME A TRIBE AND ITS CITY, ordered through one of its member bands or wards: everything after the band is the bare name (a trailing `tribe` or `City` is dropped), and the tribe and city take it together. A lone band's city is renamed the same way. Refused `empty_name`, `name_too_long` (`leadership_config.tribe_name_max_chars`), `name_taken` (another tribe or city), `name_is_a_band` (one of your bands), `no_such_band` and `band_not_in_tribe` (in neither a tribe nor a city).",
        usage: "tribe_rename <faction_id> <band_id> <name>",
    },
    CommandVerbHelp {
        verb: "tribe_proposal",
        aliases: &[],
        summary: "ANSWER THE TRIBE LEADER'S PROPOSAL, ordered through one of its member bands: `approve` adds the proposed works to the tribe's list (a monument or a storage pit is one work, a road is one road tile work per tile still below grade) at the default priority, exactly as `tribe_work` would; `defer` puts the proposal off for `labor_config.band_orders.proposal_not_now_turns` turns (\"Not now\"). The key is the one the frame's `tribeProposal` carries (`monument@x,y`, `storage:<rung>@x,y`, `road:<bandA>-<bandB>`); a key that is no longer the tribe's proposal is refused `no_such_proposal`.",
        usage: "tribe_proposal <faction_id> <band_id> approve <key> | tribe_proposal <faction_id> <band_id> defer <key>",
    },
    CommandVerbHelp {
        verb: "city_focus",
        aliases: &[],
        summary: "WHAT A WARD'S SPARE WORKERS GO TOWARD, set by its city: `food` (the ward's chief keeps more food on hand, so more sources are crewed for the city's stores), `crafts` (auto-craft keeps the ward's bench queued up to its crafter cap), `learning` (the spare hands teach the lessons the city's people practise) or `belief` (the spare hands add belief at the gathering place); `none` clears it. Addressed by the ward; refused `band_not_a_ward` for a band that is not one and `unknown_focus` for an unknown word.",
        usage: "city_focus <faction_id> <band_id> none|food|crafts|learning|belief",
    },
    CommandVerbHelp {
        verb: "city_join",
        aliases: &[],
        summary: "JOIN A BAND TO THE CITY IT IS OFFERED (\"Join now\"): a band of the city's people that is linked to it and has stayed put is offered the join after `city_join_offer_turns` and joins on its own after `city_join_auto_turns` more; moving, losing the link or following a herd resets it. Refused `no_join_offer` for a band with no offer open.",
        usage: "city_join <faction_id> <band_id>",
    },
    CommandVerbHelp {
        verb: "band_order",
        aliases: &[],
        summary: "A BAND'S ORDER FOR ONE KIND: once a band has a leader, the leader keeps an ordered kind (stone today) on hand. `set` states how much to hold and how urgently - the sim picks the dig site, staffs the digging from the shortfall and stops when the store reaches the target; a target of 0 is refused (there is no 'none'). 'high', 'normal' or 'low' ranks the work against the band's other work. `release` is Crew it yourself: the player takes the kind, the leader's rows stay where they are with their crew as the Max, and the kind is crewed by hand exactly as a leaderless band crews it. `claim` is Hand it to the chief: the leader takes the kind back at its current target. `release` / `claim` may name ONE row (a patch's or a stand's `<x> <y>`, or a hunt row's `<herd_id>`): only that row changes hands and the kind stays the leader's. Refused for a band with no leader yet and for a kind that takes no order. The leader's rows are the ones he lists: `assign_labor extract`, `stop_labor` and `work_priority` on a row he lists are refused and name him, and on any other row (a stand the player crews) they work.",
        usage: "band_order <faction_id> <band_id> <kind> set <target> high|normal|low | band_order <faction_id> <band_id> <kind> release [<x> <y> | <herd_id>] | band_order <faction_id> <band_id> <kind> claim [<x> <y> | <herd_id>]",
    },
    CommandVerbHelp {
        verb: "supply_move",
        aliases: &[],
        summary: "MOVE GOODS BETWEEN TWO OF YOUR BANDS IN REACH (#1075), OR FETCH THEM FROM AN OPEN STORE (#1077): with `store <x> <y> <branch>` in place of `<from_band>` the goods come out of that store (one nobody with rights is near, or a tribe's you belong to) and the receiver carries them, up to what the store holds and its pack allows. Between bands, it queues `<amount>` units of `<good>` (`provisions`, `fodder`, a material id or an equipment item id) from one band to the other for this turn's logistics pass, carried by the sender's porters. From a band with no leader: up to its stock. From a band with a leader: up to what its rule lets it give (it keeps its goal, a kit its hands, and what it will burn through the look-ahead). Refused for a band that is not yours, bands not in reach of each other, or a good the sender has none to give of.",
        usage: "supply_move <faction_id> <from_band> <to_band> <good> <amount> | supply_move <faction_id> store <x> <y> <branch> <to_band> <good> <amount>",
    },
    CommandVerbHelp {
        verb: "supply_fill",
        aliases: &[],
        summary: "COVER A BAND'S SHORT GOODS (#1075): plans and queues moves from your bands in reach, closest first, each up to what it would give at the asker's urgency - for every good the band is short of, or only `<good>`. Refused for a named good the band is not short of.",
        usage: "supply_fill <faction_id> <to_band> [<good>]",
    },
    CommandVerbHelp {
        verb: "supply_not_now",
        aliases: &[],
        summary: "NOT NOW on a chief's open ask (#1075): hides it for the Workbench lever `logistics.not_now_turns` turns; it shows again if its urgency worsens or its shortfall grows.",
        usage: "supply_not_now <faction_id> <asker_band> <good>",
    },
    CommandVerbHelp {
        verb: "band_goal",
        aliases: &[],
        summary: "SET A LEADER BAND'S GOAL for one good (#1075): turns of use for `provisions` and `fodder`, units for a material or an equipment item. A good with a band order sets the order's target. Refused for a band with no leader.",
        usage: "band_goal <faction_id> <band_id> <good> <value>",
    },
    CommandVerbHelp {
        verb: "store_goal",
        aliases: &[],
        summary: "SET A TRIBE STORE'S GOAL for one good (#1077): the most of `<good>` (`provisions` or a material or equipment id; units) the store takes from its members; `clear` removes it, back to as much as members can spare. Refused for a store that is not a tribe's, a good the store does not hold, or a tribe with no leader.",
        usage: "store_goal <faction_id> <x> <y> <branch> <good> <n|clear>",
    },
    CommandVerbHelp {
        verb: "approve_proposal",
        aliases: &[],
        summary: "APPROVE THE CHIEF'S BUILD PROPOSAL for a band: when a band with a leader has idle hands the chief proposes one build (the band's published `chiefProposals` row). Approving re-checks it, declares the build exactly as `build <verb>` would and raises the keep order for any material it is short of, in one step. Refused for a band with no proposal or one that is no longer possible.",
        usage: "approve_proposal <faction_id> <band_id>",
    },
    CommandVerbHelp {
        verb: "defer_proposal",
        aliases: &[],
        summary: "NOT NOW: hide one proposed build from the band's proposals for the Workbench lever `band_orders.proposal_not_now_turns` turns, after which it may be proposed again. `<build_key>` is the proposal's `buildKey`.",
        usage: "defer_proposal <faction_id> <band_id> <build_key>",
    },
    CommandVerbHelp {
        verb: "upkeep_mode",
        aliases: &[],
        summary: "Say how one band splits its ROADWORK POOL when it cannot cover every road it keeps. Road-keeping is a band-level standing role (`assign_labor <faction> <band> roadwork <n>`), and the band's demand is the SUM over every road it keeps; a patch, herd or working is kept by its own crew instead, which keeps it first and collects with the rest. When the pool falls short, 'spread' funds every road in proportion to its demand so EVERYTHING degrades a little, and 'priority' funds roads COMPLETELY until the pool runs out, MOST-INVESTED FIRST, so the biggest investments stay whole and the marginal ones rot. Defaults to spread. An unknown mode is refused by name.",
        usage: "upkeep_mode <faction_id> <band_id> spread|priority",
    },
    CommandVerbHelp {
        verb: "bench_enqueue",
        aliases: &[],
        summary: "Add an order - a recipe and a count - to the back of a band's crafting bench queue. EVERY WORKABLE ORDER IS WORKED AT ONCE and THE SIM STAFFS THE BENCH: each order has its own priority (bench_priority) and its crew is dealt in the same passes as the work rows, capped at the recipe's crafters per item times the items it can work. An item's inputs are set aside the turn a crafter starts it, all or nothing; removing an order returns them. Every order has a count (at least 1). An unknown recipe, one whose crafts the faction has not learned, or a count of 0 is refused with a reason.",
        usage: "bench_enqueue <faction_id> <band_id> recipe <recipe_id> count <n>",
    },
    CommandVerbHelp {
        verb: "bench_order_count",
        aliases: &[],
        summary: "Set the count of one order on a band's bench queue. 'order' is its place in the queue, 0 being the head. Refused for a count of 0, or a count at or below what the order has already made - that would finish it; use 'bench_remove' to stop an order. Refused on an order the band's chief or its Auto switch queued - they size it; queue one of your own to make more.",
        usage: "bench_order_count <faction_id> <band_id> order <index> count <n>",
    },
    CommandVerbHelp {
        verb: "bench_remove",
        aliases: &[],
        summary: "Take one order off a band's bench queue ('order' 0 is the head). Removing the head is what clearing the bench always was: materials already drawn for its pass in flight are spent - they were cut for the thing you stopped making - and the crew stays at the bench for the next order. Refused on an order the band's chief queued.",
        usage: "bench_remove <faction_id> <band_id> order <index>",
    },
    CommandVerbHelp {
        verb: "bench_raise",
        aliases: &[],
        summary: "Move one order up one place in rank order: above the order ahead of it in its priority group or, if first in its group, to the end of the next priority up (High, Normal, Low). Refused when it is already first in High, and on a kit part (raise the whole kit). The order it passes keeps its progress and any materials it already drew, and resumes when it is the head again.",
        usage: "bench_raise <faction_id> <band_id> order <index>",
    },
    CommandVerbHelp {
        verb: "bench_enqueue_kit",
        aliases: &[],
        summary: "ORDER A WHOLE KIT: build 'kits' kits of one `equipment.json` kit as ONE grouped order at the back of a band's bench queue. One kit is one unit of each item the kit uses, so every item is queued 'kits' times; the order is a count you choose and is never netted against who already has a kit. Name one 'recipe <id>' per item of the kit; the parts stay together on the queue. Refused WHOLE (nothing is queued) when the kit is unknown or 'none', kits is below 1, a recipe is unknown or unlearned (as 'bench_enqueue' refuses it), a recipe makes an item the kit does not use, two recipes make the same item, or an item of the kit has no recipe. The crew is left exactly as it is.",
        usage: "bench_enqueue_kit <faction_id> <band_id> kit <kit_id> kits <n> recipe <recipe_id> [recipe <recipe_id> ...]",
    },
    CommandVerbHelp {
        verb: "bench_remove_kit",
        aliases: &[],
        summary: "Take a whole kit order off a band's bench queue - every part at once. Materials already drawn for a part in flight are spent, as 'bench_remove' spends them; items already made stay in the store. 'kit_order' is the id the bench state publishes.",
        usage: "bench_remove_kit <faction_id> <band_id> kit_order <id>",
    },
    CommandVerbHelp {
        verb: "bench_raise_kit",
        aliases: &[],
        summary: "Move a whole kit order up the bench queue, one place in rank order, as 'bench_raise' does: over the unit ahead of it in its priority group or, if first in its group, into the next priority up. Refused when it is already first in High. Every part keeps its progress and any materials it drew.",
        usage: "bench_raise_kit <faction_id> <band_id> kit_order <id>",
    },
    CommandVerbHelp {
        verb: "bench_kit_count",
        aliases: &[],
        summary: "Change a whole kit order's count: 'count' kits, and every part follows it. A part on the queue that has made at least 'count' is finished and leaves the queue (the materials it set aside go back to the store, its made stays on the kit); a part that finished earlier with fewer goes back on the queue inside the kit. Refused for an unknown kit order, a count below 1, or a count at or below the whole kits already made (the lowest made across the parts) - that would finish the order; use 'bench_remove_kit' to stop it. A single part's count cannot be set ('bench_order_count' refuses it).",
        usage: "bench_kit_count <faction_id> <band_id> kit_order <id> count <n>",
    },
    CommandVerbHelp {
        verb: "bench_move",
        aliases: &[],
        summary: "Move one unit of a band's bench - a single order ('order <index>') or a whole kit order ('kit_order <id>') - to a priority group and a place in it. The unit takes that priority and becomes the 'place'-th unit (0 is first) of the group in rank order (High, Normal, Low, each in queue order), counted with the moved unit taken out first; a place past the end is the end. A kit order stays whole. Items in flight, set-aside piles and made are untouched. Refused for an unknown order or kit order, an 'order' that is a kit part (move the kit), or an unknown level. Moving a unit to where it already is changes nothing.",
        usage: "bench_move <faction_id> <band_id> order <index>|kit_order <id> priority high|normal|low place <k>",
    },
    CommandVerbHelp {
        verb: "set_starting_loadout",
        aliases: &[],
        summary: "OUTFIT ONE BAND, the ONE source of gear and material - a spawning band owns nothing at all. EVERY BAND GETS A WINDOW, not just the one that spawned: a band that splits hands its splinter one, pre-filled with the proportional share the split already gives its people and food. A window stays open until the turn advances, and an order REPLACES the last one rather than adding to it. WHAT A PICK COSTS DEPENDS ON THE BAND'S WINDOW. A grant window MINTS: one KIT per working-age hand (derived from the band, never configured) and the start profile's material points, one point per unit. A window a split opened on a parent with no grant left MOVES: the gear comes out of the parent's own ledger and the cap is what the parent can supply. Every item a named kit uses lands 'count' times, so two kits sharing an item ADD. Anything unspent when the turn advances is forfeited. It fails CLOSED and WHOLE: a closed window, an unknown kit, a kit that carries nothing, a material the profile does not offer, a repeated line, a budget overspent, a pick the home band cannot cover, or a revision that would strand a take a further split already moved rejects the entire order and changes nothing.",
        usage: "set_starting_loadout <faction_id> <band_id> [kit <kit_id> <count>]... [material <material_id> <units>]...",
    },
    CommandVerbHelp {
        verb: "bench_priority",
        aliases: &[],
        summary: "RANK ONE BENCH ORDER: 'high', 'normal' (the default) or 'low'. A higher order is crewed first - it takes the bench tool and spare hands ahead of lower orders and even ahead of a lower-priority work row's reach crew - but every workable order still gets its first crafter. A kit order's parts share one rank, so ranking any part ranks the whole kit. Refused when no order stands at that index or the level is unknown.",
        usage: "bench_priority <faction_id> <band_id> order <i> high|normal|low",
    },
    CommandVerbHelp {
        verb: "bench_auto",
        aliases: &[],
        summary: "TURN A BAND'S BENCH AUTO-CRAFT ON OR OFF. While on, whenever the bench's queue is EMPTY it queues the top craft suggestion at its whole count, marked auto; it never picks the crew and never queues anything while you have an order waiting. A queued auto order short of materials just waits - only `bench_auto_skip` moves on. Turning it off forgets what you skipped and leaves existing orders alone.",
        usage: "bench_auto <faction_id> <band_id> on|off",
    },
    CommandVerbHelp {
        verb: "warrior_settings",
        aliases: &[],
        summary: "SET A BAND'S WARRIOR CARD for the next battle at its camp. `defence=<0..1>` is the share of the ARMY set to defence (the rest attacks); `militia=<n>` is how many of the band's workers are called to the camp when a battle opens (a count, clamped to the working-age workers in camp; the militia is always on defence and arms from the weapons the army leaves); `pursue=on|off` sends the army after a broken foe it outpaces; `front=strike_hard|wear_down` ranks the fighters for the places at the front (strike_hard: the most damage this round goes first; wear_down: the most damage before they fall goes first). Name at least one; a setting left out stays as it was. A battle already under way keeps the groups it opened with - use `battle_order` on it.",
        usage: "warrior_settings <faction_id> <band_id> [defence=<0..1>] [militia=<n>] [pursue=on|off] [front=strike_hard|wear_down]",
    },
    CommandVerbHelp {
        verb: "unit_new",
        aliases: &[],
        summary: "MAKE AN EMPTY UNIT one size below `<parent_unit_id>`, inside its guard, named `<ordinal> <word>`. Refused above what the guard's people has learned, past the guard's cap, below Squad size, outside a guard and on a war party. Resize its Squads with `unit_resize`.",
        usage: "unit_new <faction_id> <parent_unit_id>",
    },
    CommandVerbHelp {
        verb: "war_party",
        aliases: &[],
        summary: "RAISE A WAR PARTY: `<count>` people from a band's militia (its workers, not its levied soldiers) are sent at a rival band's camp or a sighted enemy army with `food=<turns>` of food (default: the walk there and back, the turn assembling, plus a margin). The party is a temporary unit under your people's box; it is removed when it folds home and the survivors go back to work. The target must be a band your people has met, of another people, or an army your people has sighted (`unit=<enemy_unit_id>`, the same sighting as `unit_attack`). `tile <x> <y>` or `herd <id>` after the band sends it at that source of the band's people, as `unit_march` does.",
        usage: "war_party <faction_id> <band_id> <count> <target_band_id [tile <x> <y> | herd <herd_id>] | unit=<enemy_unit_id>> [food=<turns>]",
    },
    CommandVerbHelp {
        verb: "unit_resize",
        aliases: &[],
        summary: "SET A SQUAD'S WANT: the soldiers your tribe's or city's levy is asked for it. The levy deals soldiers from the band the Squad lives at, so what the Squad holds may be fewer. Refused on anything bigger than a Squad and on a Squad that is away.",
        usage: "unit_resize <faction_id> <squad_id> <soldiers>",
    },
    CommandVerbHelp {
        verb: "unit_disband",
        aliases: &[],
        summary: "DISBAND A UNIT of a guard: it and everything under it go, and their want with them. Refused on a guard, on a unit that is its parent's only child, and when any Squad under it is away.",
        usage: "unit_disband <faction_id> <unit_id>",
    },
    CommandVerbHelp {
        verb: "unit_rename",
        aliases: &[],
        summary: "NAME A UNIT (everything after the id is the name); a bare id clears it back to the derived name. The home guard keeps its name.",
        usage: "unit_rename <faction_id> <unit_id> [<name>]",
    },
    CommandVerbHelp {
        verb: "unit_orders",
        aliases: &[],
        summary: "GIVE A UNIT ITS OWN ORDERS, or take them back. Any of `defence=<0..1>`, `front=strike_hard|wear_down`, `pursue=on|off` gives the unit its own whole set (starting from the one it follows now); `follow` drops it so the unit follows its leader's orders again. A unit with no orders of its own follows its leader, up to the army's levers.",
        usage: "unit_orders <faction_id> <unit_id> follow | [defence=<0..1>] [front=strike_hard|wear_down] [pursue=on|off]",
    },
    CommandVerbHelp {
        verb: "unit_request",
        aliases: &[],
        summary: "ASK FOR A WEAPON FOR A UNIT: `<count>` of `<item>`, or `default` to clear the override back to the stance's best weapon. A home guard or a drafted unit only; the item must be one warriors can wield.",
        usage: "unit_request <faction_id> <unit_id> <item> <count>|default",
    },
    CommandVerbHelp {
        verb: "unit_move",
        aliases: &[],
        summary: "MOVE A UNIT under another unit one size up in the same guard. Never under itself or its own sub-unit.",
        usage: "unit_move <faction_id> <unit_id> <new_parent_unit_id>",
    },
    CommandVerbHelp {
        verb: "assign_leader",
        aliases: &[],
        summary: "PUT A LEADER IN A POST: a band's, a tribe's or a unit's. The post's holder goes to the pool. `pool` takes a unit's leader out of its post. A unit left is left without a leader unless `fill=` is given. A band the chosen leader leaves takes `fill=<leader_id>` (a leader in the pool, the one just displaced included), else the pool's most experienced leader, else a new untried one. A tribe whose leader leaves is led by a stand-in again. Refused for a band that has never earned a leader.",
        usage: "assign_leader <faction_id> <leader_id> band=<band_id>|tribe=<tribe_id>|unit=<unit_id>|pool [fill=<leader_id>]",
    },
    CommandVerbHelp {
        verb: "unit_station",
        aliases: &[],
        summary: "STATION A UNIT at a band of its guard's tribe: every Squad at or under the unit walks to that band's camp and defends it, while the band it was raised from keeps paying and feeding it. Choosing the band it stood at before the walk cancels the walk.",
        usage: "unit_station <faction_id> <unit_id> <band_id>",
    },
    CommandVerbHelp {
        verb: "unit_headquarters",
        aliases: &[],
        summary: "SEND A UNIT'S HEADQUARTERS to a hex, to a member band's camp (it follows the camp) or with a soldier unit under it (it follows the unit). Only a unit above Squad size has one. Refused during a battle where it stands, and for a water or off-map hex.",
        usage: "unit_headquarters <faction_id> <unit_id> at=<x>,<y>|band=<band_id>|with=<unit_id>",
    },
    CommandVerbHelp {
        verb: "unit_march",
        aliases: &[],
        summary: "SEND A SQUAD (or a war party) AT A RIVAL BAND'S CAMP. The Squad's soldiers leave their band with its requested weapons and `food=<turns>` of food (default: the walk there and back plus a margin) and walks to the target band's camp, where it fights the camp's defence. The target must be a band your people has met, of another people. Naming `tile <x> <y>` or `herd <id>` after the band sends the unit at that SOURCE of the band's people instead: it scatters their crew on arrival and holds the source (needs a refused demand, a broken promise, hostility or their pay-to-stay contract with you).",
        usage: "unit_march <faction_id> <unit_id> <target_band_id> [tile <x> <y> | herd <herd_id>] [food=<turns>] [muster=<x>,<y>]",
    },
    CommandVerbHelp {
        verb: "unit_attack",
        aliases: &[],
        summary: "SEND A UNIT AT ANOTHER PEOPLE'S ARMY your people has sighted. A drafted unit at home (or a home guard, whose warriors march out as a new unit) leaves its band as a party; a unit already away turns on it. The unit walks to the army's current tile each turn and fights it in the open on contact. Refused unless the army is in your people's sighted set now and belongs to another people.",
        usage: "unit_attack <faction_id> <unit_id> <enemy_unit_id> [muster=<x>,<y>]",
    },
    CommandVerbHelp {
        verb: "muster_add",
        aliases: &[],
        summary: "ADD A MUSTER POINT: a hex your people names, to gather several units at before they march together (`muster=<x>,<y>` on `unit_march` / `unit_attack`). The name is the rest of the line. Refused off the map, for a blank or over-long name, and past the cap on points.",
        usage: "muster_add <faction_id> <x> <y> <name...>",
    },
    CommandVerbHelp {
        verb: "muster_rename",
        aliases: &[],
        summary: "RENAME A MUSTER POINT. Orders already given keep their hex.",
        usage: "muster_rename <faction_id> <point_id> <name...>",
    },
    CommandVerbHelp {
        verb: "muster_remove",
        aliases: &[],
        summary: "REMOVE A MUSTER POINT; removing the default clears the default. Orders already given keep their hex.",
        usage: "muster_remove <faction_id> <point_id>",
    },
    CommandVerbHelp {
        verb: "muster_default",
        aliases: &[],
        summary: "SET THE DEFAULT MUSTER POINT the send bar starts on, or `none` for no default.",
        usage: "muster_default <faction_id> <point_id|none>",
    },
    CommandVerbHelp {
        verb: "unit_recall",
        aliases: &[],
        summary: "TURN A MARCHING UNIT HOME. Refused while the unit is in a battle (order it to retreat instead).",
        usage: "unit_recall <faction_id> <unit_id>",
    },
    CommandVerbHelp {
        verb: "unit_victory",
        aliases: &[],
        summary: "ORDER A UNIT THAT TOOK A CAMP: `raid` takes goods and captives within its pack, `raze` raids then burns the stores and wrecks what is built, `conquer` takes the band over to your people with unrest, `withdraw` goes home. With no order the unit raids after a wait.",
        usage: "unit_victory <faction_id> <unit_id> raid|raze|conquer|withdraw",
    },
    CommandVerbHelp {
        verb: "unit_source",
        aliases: &[],
        summary: "ORDER A UNIT HOLDING A SOURCE it scattered a crew from: `raze` wrecks what the scattered people built there (a patch or working goes to wild ground, a tile improvement is removed, a penned or tamed herd is set loose); `take` makes what is built there your people's and opens a row on it for the named band (default: your band nearest the source). The unit keeps holding after either. Giving neither order just holds.",
        usage: "unit_source <faction_id> <unit_id> raze | take [band=<band_id>]",
    },
    CommandVerbHelp {
        verb: "battle_order",
        aliases: &[],
        summary: "ORDER ONE GROUP OF THE BATTLE AT A BAND'S CAMP, effective from the next round. `hold` fights on, `regroup` pulls back to recover (it deals and takes a fraction of the blows), `retreat` quits the field - an army that retreats gives up the camp; the militia cannot retreat. `pursue=on|off` sets whether the group chases a broken foe; `front=strike_hard|wear_down` sets how it ranks its fighters for the places at the front. Refused when no battle is under way at the camp.",
        usage: "battle_order <faction_id> <band_id> army|militia|unit=<unit_id> hold|regroup|retreat [pursue=on|off] [front=strike_hard|wear_down]",
    },
    CommandVerbHelp {
        verb: "bench_auto_skip",
        aliases: &[],
        summary: "SKIP THE AUTO ORDER THE BENCH IS WAITING ON: its item is set aside (it returns when the queue is next empty and the item can be drawn) and the next suggestion is queued. Refused unless the bench has no workable order and the head order is an auto order; refused on the chief's order, which he would queue again.",
        usage: "bench_auto_skip <faction_id> <band_id>",
    },
    CommandVerbHelp {
        verb: "abandon_working",
        aliases: &[],
        summary: "PUT A WORKING DOWN: drop your bands' holding of the deposit at a tile - the `extract` row AND its declared build - on every band of the faction working it. THE WORKING'S METER IS UNTOUCHED: the face keeps whatever rung it stands on and, with nobody holding it, slides back down at the rung's own rate over the following turns exactly as an unkept working does. Nothing is destroyed on the spot, so it needs no confirmation. IT NAMES A MATERIAL as well as a tile, exactly as `fell`/`coppice`/`quarry` do: one hex can hold two workings, so a line naming only the tile names neither of them. `abandon <faction> <x> <y> <material>` is this verb exactly; a bare-tile `abandon <faction> <x> <y>` names a PLACE - its forage row and its road - and never reaches a working. WHY YOU NEED IT: a working raised above its free floor is a HOLDING, so `assign_labor <f> <b> extract <x> <y> <material> 0` means 'stop cutting' and keeps the row and its declared build, unkept, for the hundred-odd turns the meter takes to slide back to the free floor. This is how you put down a face you have walked away from.",
        usage: "abandon_working <faction_id> <x> <y> <material>",
    },
    CommandVerbHelp {
        verb: "extend_pen",
        aliases: &[],
        summary: "Grow the fenced footprint of your built pen at a tile by one ring. A ring rides the same animal:pen rung as the pen it widens, so it is declared and staffed exactly like every other build - this names no workers. Needs Penning, an owned penned herd, a band already keeping it, and room below the pen-radius max.",
        usage: "extend_pen <faction_id> <x> <y>",
    },
    CommandVerbHelp {
        verb: "set_herd_output",
        aliases: &[],
        summary: "Commit a fraction of one KEPT herd to standing output - milk, eggs and wool - instead of meat. The meat take becomes the existing take x (1 - fraction); the herd pays its species' per-head standing rates for the share it keeps, in full behind a fence and at husbandry.pastoral_standing_fraction on the range. It costs work like every other build: declared on every band keeping the herd and staffed by the sim like every other build, so it names no workers. EVERY commitment costs, including the first and including going back. Names the HERD rather than a tile, because the two pastoral-only species this exists for roam. Needs an owned tamed or penned herd, a band keeping it, a fraction in 0..1, and no commitment already in flight.",
        usage: "set_herd_output <faction_id> <herd_id> <fraction>",
    },
    CommandVerbHelp {
        verb: "answer_fork",
        aliases: &[],
        summary: "Answer a pending narrative fork (The Telling) with one of its choices; every fork offers an explicit defer.",
        usage: "answer_fork <faction_id> <beat_id> <choice_id>",
    },
    CommandVerbHelp {
        verb: "cancel_order",
        aliases: &[],
        summary: "Clear a band's labor assignments: scope 'work' unassigns worked sources (forage/hunt), 'roles' clears standing roles (scout/warrior), 'all' clears both and stops movement. Defaults to 'all'; the narrow scopes leave travel running. The two trailing tokens are optional and may be given in either order, but each may appear at most once — a repeated or extra token is rejected rather than guessed at.",
        usage: "cancel_order <faction_id> [band_id] [all|work|roles]",
    },
    CommandVerbHelp {
        verb: "assign_labor",
        aliases: &[],
        summary: "Set the worker count for one labor target on a band (0 unassigns; clamps to idle). A worked source's crew (forage/hunt/extract/tile/band) KEEPS ITS SITE FIRST and collects with what is left: a tended patch, Field, tamed herd, pen or raised working owes work every turn, the crew pays it before it takes, and a crew short of it keeps what it can and collects nothing. A site with 0 crew is not kept at all. 'roadwork' is the one keeping POOL: it keeps every road the band keeps, measured against their SUM, and short of the sum the split follows the band's upkeep_mode; zero stops keeping roads. A `kit` token may sit anywhere after the role, and it is REFUSED on 'roadwork', 'tile' and 'band' — a pool (or a tile or band improvement's crew) is HOW MANY hands, never what they carry: what a build and a site are worked with follows from the rung they stand on. The worked sources (forage/hunt/extract) and the two standing roles (scout/warrior) do take one, and an absent token means the job's default. 'scout' is a RANGE, not a head count: its number is how many TILES PAST THE BAND'S LOCAL RANGE you want to see, clamped to the configured maximum, and the sim staffs the scouts that reach it (wayfinding-kitted ones first, then bare); 0 stops scouting. The retired 'agriculture', 'husbandry' and 'quarrywork' pools are refused.",
        usage: "assign_labor <faction_id> <band> forage <x> <y> [floor] [species] [take:<a>,<b>] <workers> [kit <id>] | hunt <herd_id> [floor] <workers> [kit <id>] | extract <x> <y> <material> [floor] <workers> [kit <id>] | tile <branch> <x> <y> <workers> | band <branch> <workers> | scout <tiles_past_local_range> [kit <id>] | warrior <workers> | roadwork <workers>",
    },
    CommandVerbHelp {
        verb: "move_band",
        aliases: &[],
        summary: "Travel a band toward a target tile at the band move rate.",
        usage: "move_band <faction_id> <band> <x> <y>",
    },
    CommandVerbHelp {
        verb: "send_expedition",
        aliases: &[],
        summary: "Outfit a detached scouting party (workers + provisions) and send it to a \
                  target. The party feeds itself on the march — it gathers off a stand in reach \
                  before it hunts — so the kit it carries is what decides how much it can replace.",
        usage: "send_expedition <faction_id> <band_id> <party_workers> <x> <y> [kit <id>] \
                [follow <enemy_unit>] [strangers give|offer|keep] [pack [food <amount>] [fodder <amount>] \
                [material <material_id> <amount>]...]",
    },
    CommandVerbHelp {
        verb: "recall_expedition",
        aliases: &[],
        summary: "Order an in-flight expedition home (folds workers + provisions back on arrival).",
        usage: "recall_expedition <faction_id> <expedition_band_id>",
    },
    CommandVerbHelp {
        verb: "split_band",
        aliases: &[],
        summary: "Form a new band — a resident band splits in two where it stands; `workers` is the \
                  only input and everything else divides on the share it implies.",
        usage: "split_band <faction_id> <band_id> <workers>",
    },
    CommandVerbHelp {
        verb: "send_trade_expedition",
        aliases: &[],
        summary: "Outfit a party to carry a shipment to another band — needs a live connection to \
                  the destination, and fails closed on cargo the band does not hold or cannot carry.",
        usage: "send_trade_expedition <faction_id> <band_id> <party_workers> <destination_band_id> \
                [food <amount>] [fodder <amount>] [material <material_id> <amount>]... \
                [kit <id>] [offer|gift]",
    },
    CommandVerbHelp {
        verb: "station_expedition",
        aliases: &[],
        summary: "Post part of a band at another band it holds a live tie with — the party follows \
                  the host, keeps the tie alive and sends news home a runner's walk behind. The home \
                  band feeds it; a host of another people needs that people's Hospitality.",
        usage: "station_expedition <faction_id> <band_id> <party_workers> <host_band_id> [kit <id>]",
    },
    CommandVerbHelp {
        verb: "export_map",
        aliases: &["export"],
        summary: "Write the current world map (terrain + seed) to a JSON file for inspection and tests.",
        usage: "export_map [path]",
    },
    CommandVerbHelp {
        verb: "resync",
        aliases: &[],
        summary: "Republish the world as a full snapshot (delta-streaming recovery).",
        usage: "resync",
    },
    CommandVerbHelp {
        verb: "set_config_override",
        aliases: &[],
        summary: "Stage a sparse config patch, validated now and applied at the next new_game.",
        usage: "set_config_override <simulation|labor|demographics|expedition|combat|materials|recipes|wellbeing|fauna|mobility|leadership|turn_pipeline|supply_network|connections|intensification_ladder|settlement_stage|control|diplomacy|logistics|command|movement> <json>",
    },
    CommandVerbHelp {
        verb: "clear_config_overrides",
        aliases: &[],
        summary: "Drop every staged config override; the next new_game uses the shipped configs.",
        usage: "clear_config_overrides",
    },
];

use crate::{
    ArchetypeCount, CancelScope, CommandPayload, ConfigOverrideKind, DealingReply, OrdersDirective,
    ReloadConfigKind, SecurityPolicyKind,
};

#[derive(Debug, Error)]
pub enum CommandParseError {
    #[error("empty command")]
    Empty,
    #[error("unknown command: {0}")]
    UnknownCommand(String),
    #[error("missing argument: {0}")]
    MissingArgument(&'static str),
    #[error("invalid integer '{value}' for {context}: {source}")]
    InvalidInteger {
        value: String,
        context: &'static str,
        source: ParseIntError,
    },
    #[error("invalid float '{value}' for {context}: {source}")]
    InvalidFloat {
        value: String,
        context: &'static str,
        source: ParseFloatError,
    },
    #[error("invalid boolean '{value}' for {context}")]
    InvalidBoolean {
        value: String,
        context: &'static str,
    },
    #[error(
        "'{0}' is a retired harvest stance — assign_labor takes an escapement floor now, a \
         fraction of carrying capacity in 0.0..=1.0 (0.5 is the sustainable peak, 0.0 takes \
         everything)"
    )]
    RetiredStanceToken(String),
    /// **A trailing token on a verb whose grammar is closed.** `split_band` is one: the worker
    /// count is its only input, so a fourth token is a misunderstanding of the verb rather than a
    /// value to ignore.
    #[error("unexpected argument: {0}")]
    UnexpectedArgument(String),
    /// **An answer the verb does not take.** `answer_dealing` accepts, refuses or counters
    /// (`docs/plan_early_diplomacy.md` §1); any other word is refused with this reason rather than
    /// parsed into an accept or dropped.
    #[error("unsupported answer '{0}': answer_dealing takes accept [goods...], refuse, or counter give [goods...] ask [goods...]")]
    UnsupportedAnswer(String),
    #[error("invalid orders directive '{0}'")]
    InvalidDirective(String),
    #[error("invalid security policy '{0}'")]
    InvalidSecurityPolicy(String),
    #[error("invalid config override kind '{0}'")]
    InvalidConfigOverrideKind(String),
    #[error("unexpected token '{0}'")]
    UnexpectedToken(String),
}

/// The `unit_orders` word that drops a unit's own orders.
/// The word that names an open store as a `supply_move`'s source: `supply_move <faction> store <x> <y>
/// <branch> <to_band> <good> <amount>`.
const SUPPLY_MOVE_STORE_TOKEN: &str = "store";

/// The `store_goal` value word that removes a goal.
const STORE_GOAL_CLEAR_TOKEN: &str = "clear";

const UNIT_WORD_FOLLOW: &str = "follow";
/// The `unit_request` word that clears a request override.
const UNIT_WORD_DEFAULT: &str = "default";
/// The key naming a march's food turns.
const UNIT_KEY_FOOD: &str = "food";
/// The key naming the hex a march gathers at first: `muster=<x>,<y>`.
const UNIT_KEY_MUSTER: &str = "muster";
/// The `muster_default` word that clears the default point.
const MUSTER_WORD_NONE: &str = "none";
/// `war_party ... unit=<enemy_unit_id>`: aim the party at a sighted army instead of a band.
const UNIT_KEY_UNIT: &str = "unit";
/// The orders a unit that took a camp may be given.
const UNIT_VICTORY_WORDS: [&str; 4] = ["raid", "raze", "conquer", "withdraw"];
/// The two orders a unit holding a source takes (`unit_source`).
const UNIT_SOURCE_WORDS: [&str; 2] = ["raze", UNIT_SOURCE_TAKE];
/// The `unit_source` order that takes what stands on the source for the unit's people.
const UNIT_SOURCE_TAKE: &str = "take";
/// The `band=<id>` key a `unit_source take` names its band with.
const UNIT_KEY_BAND: &str = "band";
/// The `warrior_settings` key naming the army's defence share.
const WARRIOR_KEY_DEFENCE: &str = "defence";
/// The `warrior_settings` key naming the militia call.
const WARRIOR_KEY_MILITIA: &str = "militia";
/// The key naming a front order, on `warrior_settings` and `battle_order`.
const BATTLE_KEY_FRONT: &str = "front";
/// The front-order words, matching `battle::FrontOrder`'s wire words.
const FRONT_ORDER_WORDS: [&str; 2] = ["strike_hard", "wear_down"];
/// The key naming a pursue switch, on `warrior_settings` and `battle_order`.
const BATTLE_KEY_PURSUE: &str = "pursue";
/// The groups a battle order may name; the pack is never orderable.
/// The group word naming an attacking unit (`unit=<id>` on the line).
const BATTLE_GROUP_UNIT: &str = "unit";
const BATTLE_ORDER_GROUPS: [&str; 3] = ["army", "militia", BATTLE_GROUP_UNIT];
/// The orders a battle order may give, matching `GroupOrder`'s wire words.
const BATTLE_ORDER_WORDS: [&str; 3] = ["hold", "regroup", "retreat"];

/// One of a closed set of words, lowercased, or the parse error naming it.
fn parse_word(
    value: &str,
    words: &[&str],
    context: &'static str,
) -> Result<String, CommandParseError> {
    let lowered = value.to_ascii_lowercase();
    if words.contains(&lowered.as_str()) {
        Ok(lowered)
    } else {
        Err(CommandParseError::UnexpectedArgument(format!(
            "{context}: '{value}' (one of {})",
            words.join("|")
        )))
    }
}

/// `pursue=on|off`'s value.
fn parse_pursue(value: &str) -> Result<bool, CommandParseError> {
    parse_bool(value, "pursue")
}

pub fn parse_command_line(input: &str) -> Result<CommandPayload, CommandParseError> {
    let trimmed = input.trim();
    if trimmed.is_empty() {
        return Err(CommandParseError::Empty);
    }

    let mut parts = trimmed.split_whitespace();
    let verb = parts
        .next()
        .map(|v| v.to_ascii_lowercase())
        .ok_or(CommandParseError::Empty)?;

    match verb.as_str() {
        "turn" => {
            let steps_str = parts.next().unwrap_or("1");
            let steps = parse_u32(steps_str, "turn steps")?;
            Ok(CommandPayload::Turn { steps })
        }
        "map_size" => {
            let width_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("width"))?;
            let height_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("height"))?;
            let width = parse_u32(width_str, "map width")?;
            let height = parse_u32(height_str, "map height")?;
            Ok(CommandPayload::ResetMap { width, height })
        }
        "new_game" => {
            let preset_id = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("preset_id"))?;
            let width_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("width"))?;
            let height_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("height"))?;
            let seed_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("seed"))?;
            let profile_id = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("profile_id"))?;
            // **The archetype counts are the OPTIONAL tail**, one `<archetype_id>=<count>` token per
            // archetype the caller picked. An archetype left off is not the same as `=0`: absent
            // leaves the server on that archetype's unattended count - its `default_count` pin,
            // else none - while `=0` is an explicit "none of these".
            let mut archetype_counts = Vec::new();
            for token in parts.by_ref() {
                let (id, count) = token
                    .split_once('=')
                    .filter(|(id, _)| !id.is_empty())
                    .ok_or_else(|| CommandParseError::UnexpectedArgument(token.to_string()))?;
                archetype_counts.push(ArchetypeCount {
                    id: id.to_string(),
                    count: parse_u32(count, "new_game archetype count")?,
                });
            }
            Ok(CommandPayload::NewGame {
                preset_id: preset_id.to_string(),
                width: parse_u32(width_str, "new_game width")?,
                height: parse_u32(height_str, "new_game height")?,
                seed: parse_u64(seed_str, "new_game seed")?,
                profile_id: profile_id.to_string(),
                archetype_counts,
            })
        }
        "load_scenario" => {
            // The path is the rest of the line, so a directory with a space in it survives the
            // `split_whitespace` this parser tokenizes with (runs of spaces collapse to one).
            let path = parts.collect::<Vec<_>>().join(" ");
            if path.is_empty() {
                return Err(CommandParseError::MissingArgument("path"));
            }
            Ok(CommandPayload::LoadScenario {
                request_id: TEXT_VERB_REQUEST_ID,
                path,
            })
        }
        "list_scenarios" => Ok(CommandPayload::ListScenarios {
            request_id: TEXT_VERB_REQUEST_ID,
        }),
        "read_scenario" => {
            let path = parts.collect::<Vec<_>>().join(" ");
            if path.is_empty() {
                return Err(CommandParseError::MissingArgument("path"));
            }
            Ok(CommandPayload::ReadScenario {
                request_id: TEXT_VERB_REQUEST_ID,
                path,
            })
        }
        "export_scenario" => {
            // The path is the rest of the line, as `load_scenario`'s is.
            let path = parts.collect::<Vec<_>>().join(" ");
            if path.is_empty() {
                return Err(CommandParseError::MissingArgument("path"));
            }
            Ok(CommandPayload::ExportScenario {
                request_id: TEXT_VERB_REQUEST_ID,
                path,
            })
        }
        "order" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction"))?;
            let directive_str = parts.next().unwrap_or("ready").to_ascii_lowercase();
            let faction = parse_u32(faction_str, "order faction")?;
            let directive = match directive_str.as_str() {
                "ready" | "end" | "commit" => OrdersDirective::Ready,
                other => {
                    return Err(CommandParseError::InvalidDirective(other.to_string()));
                }
            };
            Ok(CommandPayload::Orders {
                faction_id: faction,
                directive,
            })
        }
        "rollback" => {
            let tick_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("tick"))?;
            let tick = parse_u64(tick_str, "rollback tick")?;
            Ok(CommandPayload::Rollback { tick })
        }
        "counterintel_policy" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction"))?;
            let policy_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("policy"))?;
            let faction = parse_u32(faction_str, "counterintel policy faction")?;
            let policy = parse_security_policy(policy_str)?;
            Ok(CommandPayload::UpdateCounterIntelPolicy { faction, policy })
        }
        "set_hospitality" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction"))?;
            let state = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("open|closed"))?;
            let faction = parse_u32(faction_str, "hospitality faction")?;
            let open = match state.to_ascii_lowercase().as_str() {
                "open" => true,
                "closed" | "close" => false,
                other => parse_bool(other, "hospitality state")?,
            };
            // The one optional trailing token is the people the setting is toward; anything else is a
            // misunderstanding of the verb, not a value.
            let other_faction = match parts.next() {
                None => None,
                Some(token) => Some(
                    token
                        .parse::<u32>()
                        .map_err(|_| CommandParseError::UnexpectedArgument(token.to_string()))?,
                ),
            };
            if let Some(extra) = parts.next() {
                return Err(CommandParseError::UnexpectedArgument(extra.to_string()));
            }
            Ok(CommandPayload::SetHospitality {
                faction,
                open,
                other_faction,
            })
        }
        "set_accept_own_gifts" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction"))?;
            let state = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("on|off"))?;
            let faction = parse_u32(faction_str, "accept own gifts faction")?;
            let accept = parse_bool(state, "accept own gifts state")?;
            // Closed grammar, like `set_hospitality`.
            if let Some(extra) = parts.next() {
                return Err(CommandParseError::UnexpectedArgument(extra.to_string()));
            }
            Ok(CommandPayload::SetAcceptOwnGifts { faction, accept })
        }
        // `answer_dealing <faction> <id> accept [food <a>] [fodder <a>] [material <id> <a>]...`
        // or `... refuse`. The return list uses `send_trade_expedition`'s cargo words, and the
        // grammar is closed: a goods list on a refusal is a misunderstanding, not a value to drop.
        "answer_dealing" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let id_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("dealing_id"))?;
            let answer = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("accept|refuse|counter"))?;
            let faction = parse_u32(faction_str, "answer_dealing faction")?;
            let dealing_id = parse_u64(id_str, "answer_dealing dealing_id")?;
            let rest: Vec<&str> = parts.collect();
            let reply = match answer.to_ascii_lowercase().as_str() {
                "refuse" => {
                    if let Some(extra) = rest.first() {
                        return Err(CommandParseError::UnexpectedArgument(extra.to_string()));
                    }
                    crate::commands::DealingReply::Refuse
                }
                "accept" => crate::commands::DealingReply::Accept {
                    returned: parse_goods_lines(&rest, "answer_dealing")?,
                },
                // `counter give … ask …` is a trade counter; `counter turns=<n> pay …` a pay-to-stay
                // counter; any other tail is a treaty counter's full terms.
                "counter" => match rest.first() {
                    Some(first) if first.to_ascii_lowercase().starts_with(TURNS_PREFIX) => {
                        let turns =
                            parse_u32(&first[TURNS_PREFIX.len()..], "answer_dealing turns")?;
                        let pay = parse_pay(&rest[1..], "answer_dealing")?;
                        crate::commands::DealingReply::CounterStay { turns, pay }
                    }
                    Some(first) if !first.eq_ignore_ascii_case("give") => {
                        crate::commands::DealingReply::CounterTerms {
                            terms: parse_treaty_terms(&rest, "answer_dealing")?,
                        }
                    }
                    _ => {
                        let (give, ask) = parse_give_and_ask(&rest, "answer_dealing")?;
                        crate::commands::DealingReply::Counter { give, ask }
                    }
                },
                other => return Err(CommandParseError::UnsupportedAnswer(other.to_string())),
            };
            Ok(CommandPayload::AnswerDealing {
                faction,
                dealing_id,
                reply,
            })
        }
        // `propose_trade <faction> <band> <party_workers> <destination_band_id> give [goods...] ask
        // [goods...]` — stage 4's haggle. Both lists may be empty (a request for a gift, or a gift
        // that asks nothing); a trade naming neither is refused at the server.
        "propose_trade" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let workers_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("party_workers"))?;
            let destination_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("destination_band_id"))?;
            let rest: Vec<&str> = parts.collect();
            let (give, ask) = parse_give_and_ask(&rest, "propose_trade")?;
            Ok(CommandPayload::ProposeTrade {
                faction_id: parse_u32(faction_str, "propose_trade faction")?,
                band_id: Some(parse_u64(band_str, "propose_trade band_id")?),
                party_workers: parse_u32(workers_str, "propose_trade party_workers")?,
                destination_band_id: parse_u64(
                    destination_str,
                    "propose_trade destination_band_id",
                )?,
                give,
                ask,
            })
        }
        // `propose_treaty <faction> <band> <destination_band_id> [road_rights] [hospitality]
        // [bundle give [goods...] ask [goods...]]...` — the full terms asked for.
        "propose_treaty" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let destination_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("destination_band_id"))?;
            let rest: Vec<&str> = parts.collect();
            Ok(CommandPayload::ProposeTreaty {
                faction_id: parse_u32(faction_str, "propose_treaty faction")?,
                band_id: Some(parse_u64(band_str, "propose_treaty band_id")?),
                destination_band_id: parse_u64(
                    destination_str,
                    "propose_treaty destination_band_id",
                )?,
                terms: parse_treaty_terms(&rest, "propose_treaty")?,
            })
        }
        // `send_envoy <faction> <band> <party_workers> <destination_band_id> <terms…>` — the same
        // terms, carried by a party that walks.
        "send_envoy" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let workers_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("party_workers"))?;
            let destination_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("destination_band_id"))?;
            let rest: Vec<&str> = parts.collect();
            Ok(CommandPayload::SendEnvoy {
                faction_id: parse_u32(faction_str, "send_envoy faction")?,
                band_id: Some(parse_u64(band_str, "send_envoy band_id")?),
                party_workers: parse_u32(workers_str, "send_envoy party_workers")?,
                destination_band_id: parse_u64(destination_str, "send_envoy destination_band_id")?,
                terms: parse_treaty_terms(&rest, "send_envoy")?,
            })
        }
        // `demand_leave <faction> <band> <dest_band> tile <x> <y> | herd <id> [envoy=<workers>]`
        "demand_leave" => {
            let (faction_id, band_id, destination_band_id, mut rest) =
                parse_dealing_head(&mut parts, "demand_leave")?;
            let envoy_workers = take_envoy(&mut rest, "demand_leave")?;
            let (source, used) = parse_source(&rest, "demand_leave")?;
            if let Some(extra) = rest.get(used) {
                return Err(CommandParseError::UnexpectedArgument((*extra).to_string()));
            }
            Ok(CommandPayload::DemandLeave {
                faction_id,
                band_id,
                destination_band_id,
                source,
                envoy_workers,
            })
        }
        // `offer_stay <faction> <band> <dest_band> tile <x> <y> | herd <id> turns=<n> pay <goods...>
        // [envoy=<workers>]`
        "offer_stay" => {
            let (faction_id, band_id, destination_band_id, mut rest) =
                parse_dealing_head(&mut parts, "offer_stay")?;
            let envoy_workers = take_envoy(&mut rest, "offer_stay")?;
            let (source, used) = parse_source(&rest, "offer_stay")?;
            let turns_token = rest
                .get(used)
                .ok_or(CommandParseError::MissingArgument("turns=<n>"))?;
            if !turns_token.to_ascii_lowercase().starts_with(TURNS_PREFIX) {
                return Err(CommandParseError::UnexpectedArgument(
                    (*turns_token).to_string(),
                ));
            }
            let turns = parse_u32(&turns_token[TURNS_PREFIX.len()..], "offer_stay turns")?;
            let pay = parse_pay(&rest[used + 1..], "offer_stay")?;
            Ok(CommandPayload::OfferStay {
                faction_id,
                band_id,
                destination_band_id,
                source,
                turns,
                pay,
                envoy_workers,
            })
        }
        // `propose_peace <faction> <band> <dest_band> [envoy=<workers>] [give <goods...>]`
        "propose_peace" => {
            let (faction_id, band_id, destination_band_id, mut rest) =
                parse_dealing_head(&mut parts, "propose_peace")?;
            let envoy_workers = take_envoy(&mut rest, "propose_peace")?;
            let give = match rest.split_first() {
                None => Vec::new(),
                Some((first, goods)) if first.eq_ignore_ascii_case(GIVE_WORD) => {
                    parse_goods_lines(goods, "propose_peace")?
                }
                Some((extra, _)) => {
                    return Err(CommandParseError::UnexpectedArgument((*extra).to_string()));
                }
            };
            Ok(CommandPayload::ProposePeace {
                faction_id,
                band_id,
                destination_band_id,
                envoy_workers,
                give,
            })
        }
        "end_treaty" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let other_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("other_faction_id"))?;
            // Closed grammar.
            if let Some(extra) = parts.next() {
                return Err(CommandParseError::UnexpectedArgument(extra.to_string()));
            }
            Ok(CommandPayload::EndTreaty {
                faction: parse_u32(faction_str, "end_treaty faction")?,
                other_faction: parse_u32(other_str, "end_treaty other_faction")?,
            })
        }
        "counterintel_budget" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction"))?;
            let faction = parse_u32(faction_str, "counterintel budget faction")?;
            let token = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("value"))?;

            let mut reserve: Option<f32> = None;
            let mut delta: Option<f32> = None;
            match token.to_ascii_lowercase().as_str() {
                "reserve" | "set" => {
                    let value_str = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("reserve value"))?;
                    reserve = Some(parse_f32(value_str, "counterintel reserve")?);
                }
                "delta" | "adjust" => {
                    let value_str = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("delta value"))?;
                    delta = Some(parse_f32(value_str, "counterintel delta")?);
                }
                other => {
                    reserve = Some(parse_f32(other, "counterintel reserve")?);
                }
            }

            if reserve.is_none() && delta.is_none() {
                return Err(CommandParseError::MissingArgument("reserve or delta"));
            }

            Ok(CommandPayload::AdjustCounterIntelBudget {
                faction,
                reserve,
                delta,
            })
        }
        "queue_espionage_mission" | "queue_mission" => {
            let mission_id = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("mission_id"))?
                .to_string();

            let mut owner: Option<u32> = None;
            let mut target_owner: Option<u32> = None;
            let mut discovery_id: Option<u32> = None;
            let mut agent_handle: Option<u32> = None;
            let mut target_tier: Option<u8> = None;
            let mut scheduled_tick: Option<u64> = None;

            while let Some(token) = parts.next() {
                match token.to_ascii_lowercase().as_str() {
                    "owner" | "owner_faction" => {
                        let value = parts
                            .next()
                            .ok_or(CommandParseError::MissingArgument("owner faction"))?;
                        owner = Some(parse_u32(value, "mission owner faction")?);
                    }
                    "target" | "target_owner" | "target_faction" => {
                        let value = parts
                            .next()
                            .ok_or(CommandParseError::MissingArgument("target faction"))?;
                        target_owner = Some(parse_u32(value, "mission target faction")?);
                    }
                    "discovery" | "discovery_id" => {
                        let value = parts
                            .next()
                            .ok_or(CommandParseError::MissingArgument("discovery id"))?;
                        discovery_id = Some(parse_u32(value, "mission discovery id")?);
                    }
                    "agent" | "agent_handle" => {
                        let value = parts
                            .next()
                            .ok_or(CommandParseError::MissingArgument("agent handle"))?;
                        if value.eq_ignore_ascii_case("auto") {
                            agent_handle = Some(u32::MAX);
                        } else {
                            agent_handle = Some(parse_u32(value, "mission agent handle")?);
                        }
                    }
                    "tier" | "target_tier" => {
                        let value = parts
                            .next()
                            .ok_or(CommandParseError::MissingArgument("target tier"))?;
                        target_tier = Some(parse_u8(value, "mission target tier")?);
                    }
                    "tick" | "scheduled" | "scheduled_tick" => {
                        let value = parts
                            .next()
                            .ok_or(CommandParseError::MissingArgument("scheduled tick"))?;
                        scheduled_tick = Some(parse_u64(value, "mission scheduled tick")?);
                    }
                    other => {
                        return Err(CommandParseError::UnexpectedToken(other.to_string()));
                    }
                }
            }

            let owner_faction = owner.ok_or(CommandParseError::MissingArgument("owner faction"))?;
            let target_owner_faction =
                target_owner.ok_or(CommandParseError::MissingArgument("target faction"))?;
            let discovery_id =
                discovery_id.ok_or(CommandParseError::MissingArgument("discovery id"))?;
            let agent_handle =
                agent_handle.ok_or(CommandParseError::MissingArgument("agent handle"))?;

            Ok(CommandPayload::QueueEspionageMission {
                mission_id,
                owner_faction,
                target_owner_faction,
                discovery_id,
                agent_handle,
                target_tier,
                scheduled_tick,
            })
        }
        "reload_config" | "reload_sim_config" => {
            let mut tokens: Vec<String> = parts.map(|p| p.to_string()).collect();
            let mut kind = ReloadConfigKind::Simulation;
            if let Some(first) = tokens.first() {
                match first.to_ascii_lowercase().as_str() {
                    "sim" | "simulation" | "sim_config" => {
                        tokens.remove(0);
                        kind = ReloadConfigKind::Simulation;
                    }
                    "pipeline" | "turn" | "turn_pipeline" | "phase" => {
                        tokens.remove(0);
                        kind = ReloadConfigKind::TurnPipeline;
                    }
                    "crisis_archetypes" | "crisis_catalog" | "crisis_archetype" => {
                        tokens.remove(0);
                        kind = ReloadConfigKind::CrisisArchetypes;
                    }
                    "crisis_modifiers" | "crisis_modifier" | "crisis_mod" => {
                        tokens.remove(0);
                        kind = ReloadConfigKind::CrisisModifiers;
                    }
                    "crisis_telemetry" | "crisis_telemetry_config" | "crisis_metrics" => {
                        tokens.remove(0);
                        kind = ReloadConfigKind::CrisisTelemetry;
                    }
                    "overlay" | "overlays" | "snapshot" | "snapshot_overlays" => {
                        tokens.remove(0);
                        kind = ReloadConfigKind::SnapshotOverlays;
                    }
                    _ => {}
                }
            }
            let path = if tokens.is_empty() {
                None
            } else {
                Some(tokens.join(" "))
            };
            Ok(CommandPayload::ReloadConfig { kind, path })
        }
        "crisis_autoseed" | "crisis_auto_seed" => {
            let value_str = parts.next().unwrap_or("on");
            let enabled = parse_bool(value_str, "crisis auto-seed flag")?;
            Ok(CommandPayload::SetCrisisAutoSeed { enabled })
        }
        "set_fog" | "fog" => {
            let value_str = parts.next().unwrap_or("on");
            let enabled = parse_bool(value_str, "fog of war flag")?;
            Ok(CommandPayload::SetFogEnabled { enabled })
        }
        "spawn_crisis" => {
            let archetype_id = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("archetype_id"))?;
            let faction_str = parts.next().unwrap_or("0");
            let faction_id = parse_u32(faction_str, "crisis faction")?;
            Ok(CommandPayload::SpawnCrisis {
                faction_id,
                archetype_id: archetype_id.to_string(),
            })
        }
        "start_profile" | "scenario" => {
            let profile_id = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("profile_id"))?;
            Ok(CommandPayload::SetStartProfile {
                profile_id: profile_id.to_string(),
            })
        }
        "scout" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let x_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("target_x"))?;
            let y_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("target_y"))?;
            let band_bits = match parts.next() {
                Some(raw) => Some(parse_u64(raw, "band_id")?),
                None => None,
            };
            Ok(CommandPayload::ScoutArea {
                faction_id: parse_u32(faction_str, "scout faction")?,
                target_x: parse_u32(x_str, "scout target_x")?,
                target_y: parse_u32(y_str, "scout target_y")?,
                band_id: band_bits,
            })
        }
        "follow_herd" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let herd_id = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("herd_id"))?;
            // Optional `[policy] [band_id]`. When both trail, 3rd = policy,
            // 4th = band. A lone 3rd token that is purely numeric is taken as the
            // band id (policy omitted) so `follow_herd <f> <herd> <band>` works —
            // policy words are never numeric.
            let third = parts.next();
            let fourth = parts.next();
            let (policy, band_bits) = match (third, fourth) {
                (Some(p), Some(b)) => (
                    Some(p.to_string()),
                    Some(parse_u64(b, "follow_herd band_id")?),
                ),
                (Some(tok), None) => match tok.parse::<u64>() {
                    Ok(bits) => (None, Some(bits)),
                    Err(_) => (Some(tok.to_string()), None),
                },
                (None, _) => (None, None),
            };
            Ok(CommandPayload::FollowHerd {
                faction_id: parse_u32(faction_str, "follow_herd faction")?,
                herd_id: herd_id.to_string(),
                policy,
                band_id: band_bits,
            })
        }
        "forage" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let x_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("target_x"))?;
            let y_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("target_y"))?;
            let module_key = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("module_key"))?;
            let band_bits = parts.next();
            Ok(CommandPayload::ForageTile {
                faction_id: parse_u32(faction_str, "forage faction")?,
                target_x: parse_u32(x_str, "forage target_x")?,
                target_y: parse_u32(y_str, "forage target_y")?,
                module: module_key.to_ascii_lowercase(),
                band_id: match band_bits {
                    Some(raw) => Some(parse_u64(raw, "forage band_id")?),
                    None => None,
                },
            })
        }
        "answer_fork" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let beat_id = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("beat_id"))?;
            let choice_id = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("choice_id"))?;
            Ok(CommandPayload::AnswerFork {
                faction_id: parse_u32(faction_str, "answer_fork faction")?,
                beat_id: beat_id.to_string(),
                choice_id: choice_id.to_string(),
            })
        }
        // ⛔ **`build <verb> <faction> [band] <source...>` - THE ONE BUILD VERB** (issue #175). The
        // verb is the ladder's own word, so it is carried as text and **never checked here**:
        // `sim_runtime` is config-free, and the server resolves it against the ladder it loaded.
        // The source is read **by token shape alone** ([`parse_build_rung_tail`]).
        "build" => {
            let verb_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("verb"))?;
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let tail: Vec<&str> = parts.collect();
            let tokens = parse_build_rung_tail(&tail)?;
            Ok(CommandPayload::BuildRung {
                faction_id: parse_u32(faction_str, "build faction")?,
                band_id: tokens.band_id,
                verb: verb_str.to_ascii_lowercase(),
                target_x: tokens.target_x,
                target_y: tokens.target_y,
                herd_id: tokens.herd_id,
                material: tokens.material,
                branch: tokens.branch,
            })
        }
        // **SOURCE ADDRESSING, one grammar for every queue verb** ([`parse_site_source`]): two
        // integer tokens name a tile, one token names a herd id, `<x> <y> <material>` a working and
        // `road <x> <y>` a road. The TILE FORM IS PARSED FIRST — a herd id that is a bare number
        // would otherwise be ambiguous, and the tile form is the one with two tokens, so trying it
        // first is what makes the shapes distinguishable rather than a guess.
        "abandon" | "unqueue" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let faction_id = parse_u32(faction_str, "faction")?;
            let tail: Vec<&str> = parts.collect();
            let SiteSourceTokens {
                tile_or_herd: source,
                material,
                branch,
            } = parse_site_source(&tail)?;
            if verb == "abandon" {
                Ok(CommandPayload::Abandon {
                    faction_id,
                    target_x: source.target_x,
                    target_y: source.target_y,
                    herd_id: source.herd_id,
                    material,
                    branch,
                })
            } else {
                Ok(CommandPayload::Unqueue {
                    faction_id,
                    target_x: source.target_x,
                    target_y: source.target_y,
                    herd_id: source.herd_id,
                    material,
                    branch,
                })
            }
        }
        // **THE WORKED ROW'S RANK**, shaped exactly like `stop_labor` above — a band handle, then a
        // source, then one trailing token — because it addresses the same thing in the same words and
        // a second addressing shape for one family of verbs is how a client sends the wrong one.
        // The level is lower-cased on the way in, as `upkeep_mode`'s mode is; an unknown level is the
        // sim's to refuse **by name**, so the parser passes the token through rather than guessing.
        "work_priority" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let tail: Vec<&str> = parts.collect();
            let Some((level_str, source)) = tail.split_last() else {
                return Err(CommandParseError::MissingArgument("level"));
            };
            let SiteSourceTokens {
                tile_or_herd: source,
                material,
                branch,
            } = parse_site_source(source)?;
            Ok(CommandPayload::WorkPriority {
                faction_id: parse_u32(faction_str, "work_priority faction")?,
                band_id: parse_u64(band_str, "work_priority band")?,
                target_x: source.target_x,
                target_y: source.target_y,
                herd_id: source.herd_id,
                level: level_str.to_ascii_lowercase(),
                material,
                branch,
            })
        }
        // **A BAND ORDER** (#860): `<faction> <band> <kind> set <target> <priority>` |
        // `<faction> <band> <kind> release` | `<faction> <band> <kind> claim`. The priority is
        // lower-cased on the way in and an unknown level is the sim's to refuse by name, as
        // `work_priority`'s is.
        "band_order" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let kind = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("kind"))?;
            let action = match parts
                .next()
                .ok_or(CommandParseError::MissingArgument("action"))?
            {
                "set" => {
                    let target_str = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("target"))?;
                    let priority = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("priority"))?;
                    BandOrderAction::Set {
                        target: parse_u32(target_str, "band_order target")?,
                        priority: priority.to_ascii_lowercase(),
                    }
                }
                "release" => BandOrderAction::Release,
                "claim" => BandOrderAction::Claim,
                other => return Err(CommandParseError::UnexpectedToken(other.to_string())),
            };
            // A `release` / `claim` may name ONE row of an order: `<x> <y>` for a patch or a stand,
            // `<herd id>` for a hunt row.
            let row = if matches!(action, BandOrderAction::Set { .. }) {
                None
            } else {
                match parts.next() {
                    None => None,
                    Some(first) => match first.parse::<u32>() {
                        Ok(x) => {
                            let y_str = parts
                                .next()
                                .ok_or(CommandParseError::MissingArgument("y"))?;
                            Some(BandOrderRow::Tile {
                                x,
                                y: parse_u32(y_str, "band_order row y")?,
                            })
                        }
                        Err(_) => Some(BandOrderRow::Herd {
                            id: first.to_owned(),
                        }),
                    },
                }
            };
            Ok(CommandPayload::BandOrder {
                faction_id: parse_u32(faction_str, "band_order faction")?,
                band_id: parse_u64(band_str, "band_order band")?,
                kind: kind.to_owned(),
                action,
                row,
            })
        }
        // **A TRIBE'S ORDERS** (#862), band-addressed: `tribe_work <f> <b> <branch> <x> <y>
        // [<branch>:<rung>] [priority]`, `tribe_work <f> <b> stop <branch> <x> <y>`, `tribe_levy <f> <b>
        // <level>` and `tribe_scout <f> <b> <n>`. Levels and priorities are lower-cased on the way in
        // and an unknown one is the sim's to refuse by name.
        "tribe_work" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let first = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("branch"))?;
            let stopping = first == "stop";
            let branch = if stopping {
                parts
                    .next()
                    .ok_or(CommandParseError::MissingArgument("branch"))?
            } else {
                first
            };
            let x = parse_u32(
                parts
                    .next()
                    .ok_or(CommandParseError::MissingArgument("x"))?,
                "tribe_work x",
            )?;
            let y = parse_u32(
                parts
                    .next()
                    .ok_or(CommandParseError::MissingArgument("y"))?,
                "tribe_work y",
            )?;
            let action = if stopping {
                TribeOrderAction::StopWork {
                    branch: branch.to_owned(),
                    x,
                    y,
                }
            } else {
                let mut target_rung = None;
                let mut priority = None;
                for token in parts.by_ref() {
                    if token.contains(':') {
                        target_rung = Some(token.to_owned());
                    } else {
                        priority = Some(token.to_ascii_lowercase());
                    }
                }
                TribeOrderAction::Work {
                    branch: branch.to_owned(),
                    x,
                    y,
                    target_rung,
                    priority,
                }
            };
            Ok(CommandPayload::TribeOrder {
                faction_id: parse_u32(faction_str, "tribe_work faction")?,
                band_id: parse_u64(band_str, "tribe_work band")?,
                action,
            })
        }
        "tribe_levy" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let level = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("level"))?;
            Ok(CommandPayload::TribeOrder {
                faction_id: parse_u32(faction_str, "tribe_levy faction")?,
                band_id: parse_u64(band_str, "tribe_levy band")?,
                action: TribeOrderAction::Levy {
                    level: level.to_ascii_lowercase(),
                },
            })
        }
        "tribe_scout" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let range = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("range"))?;
            Ok(CommandPayload::TribeOrder {
                faction_id: parse_u32(faction_str, "tribe_scout faction")?,
                band_id: parse_u64(band_str, "tribe_scout band")?,
                action: TribeOrderAction::Scout {
                    range: parse_u32(range, "tribe_scout range")?,
                },
            })
        }
        // `tribe_rename <f> <b> <name...>`: everything after the band is the name; the sim
        // refuses an empty one.
        "tribe_rename" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            Ok(CommandPayload::TribeOrder {
                faction_id: parse_u32(faction_str, "tribe_rename faction")?,
                band_id: parse_u64(band_str, "tribe_rename band")?,
                action: TribeOrderAction::Rename {
                    name: parts.by_ref().collect::<Vec<_>>().join(" "),
                },
            })
        }
        // **A CITY'S ORDERS** (#865): `city_focus <f> <b> <focus>` and `city_join <f> <b>`.
        "city_focus" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let focus = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("focus"))?;
            Ok(CommandPayload::CityOrder {
                faction_id: parse_u32(faction_str, "city_focus faction")?,
                band_id: parse_u64(band_str, "city_focus band")?,
                action: CityOrderAction::Focus {
                    focus: focus.to_ascii_lowercase(),
                },
            })
        }
        "city_join" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            Ok(CommandPayload::CityOrder {
                faction_id: parse_u32(faction_str, "city_join faction")?,
                band_id: parse_u64(band_str, "city_join band")?,
                action: CityOrderAction::Join,
            })
        }
        // **ASSIGN A LEADER** (#956):
        // `assign_leader <f> <leader_id> band=<id>|tribe=<id>|unit=<id>|pool [fill=<leader_id>]`.
        "assign_leader" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let leader_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("leader_id"))?;
            let post = parts.next().ok_or(CommandParseError::MissingArgument(
                "band=<id>|tribe=<id>|unit=<id>|pool",
            ))?;
            let target = match post.split_once('=') {
                Some(("band", id)) => LeaderPostTarget::Band(parse_u64(id, "assign_leader band")?),
                Some(("unit", id)) => LeaderPostTarget::Unit(parse_u64(id, "assign_leader unit")?),
                Some(("tribe", id)) => {
                    LeaderPostTarget::Tribe(parse_u64(id, "assign_leader tribe")?)
                }
                None if post == "pool" => LeaderPostTarget::Pool,
                _ => return Err(CommandParseError::UnexpectedToken(post.to_string())),
            };
            let fill = match parts.next() {
                None => None,
                Some(token) => match token.split_once('=') {
                    Some(("fill", id)) => Some(parse_u64(id, "assign_leader fill")?),
                    _ => return Err(CommandParseError::UnexpectedToken(token.to_string())),
                },
            };
            if let Some(extra) = parts.next() {
                return Err(CommandParseError::UnexpectedToken(extra.to_string()));
            }
            Ok(CommandPayload::AssignLeader {
                faction_id: parse_u32(faction_str, "assign_leader faction")?,
                leader_id: parse_u64(leader_str, "assign_leader leader")?,
                target,
                fill,
            })
        }
        // **THE TRIBE LEADER'S PROPOSAL** (#863) - `tribe_proposal <f> <b> approve|defer <key>`.
        "tribe_proposal" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let answer = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("answer"))?;
            let key = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("key"))?
                .to_owned();
            let action = match answer.to_ascii_lowercase().as_str() {
                "approve" => TribeOrderAction::ApproveProposal { key },
                "defer" => TribeOrderAction::DeferProposal { key },
                _ => return Err(CommandParseError::UnexpectedArgument(answer.to_owned())),
            };
            Ok(CommandPayload::TribeOrder {
                faction_id: parse_u32(faction_str, "tribe_proposal faction")?,
                band_id: parse_u64(band_str, "tribe_proposal band")?,
                action,
            })
        }
        // **THE CHIEF'S BUILD PROPOSAL** - `approve_proposal <faction> <band>` and
        // `defer_proposal <faction> <band> <build_key>` ("Not now").
        "approve_proposal" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            Ok(CommandPayload::ApproveProposal {
                faction_id: parse_u32(faction_str, "approve_proposal faction")?,
                band_id: parse_u64(band_str, "approve_proposal band")?,
            })
        }
        // **LOGISTICS (#1075)**
        "supply_move" => {
            let faction = next_arg(&mut parts, "faction_id")?;
            let from = next_arg(&mut parts, "from_band")?;
            // `store <x> <y> <branch>` names an open store as the source; `from_band` then repeats `to`.
            let store = if from == SUPPLY_MOVE_STORE_TOKEN {
                let x = next_arg(&mut parts, "store_x")?;
                let y = next_arg(&mut parts, "store_y")?;
                let branch = next_arg(&mut parts, "store_branch")?;
                Some(SupplyStoreSource {
                    x: parse_u32(x, "supply_move store x")?,
                    y: parse_u32(y, "supply_move store y")?,
                    branch: branch.to_owned(),
                })
            } else {
                None
            };
            let to = next_arg(&mut parts, "to_band")?;
            let good = next_arg(&mut parts, "good")?;
            let amount = next_arg(&mut parts, "amount")?;
            let to_band = parse_u64(to, "supply_move to")?;
            Ok(CommandPayload::SupplyMove {
                faction_id: parse_u32(faction, "supply_move faction")?,
                from_band: if store.is_some() {
                    to_band
                } else {
                    parse_u64(from, "supply_move from")?
                },
                to_band,
                good: good.to_owned(),
                amount: parse_u32(amount, "supply_move amount")?,
                store,
            })
        }
        "supply_fill" => {
            let faction = next_arg(&mut parts, "faction_id")?;
            let to = next_arg(&mut parts, "to_band")?;
            Ok(CommandPayload::SupplyFill {
                faction_id: parse_u32(faction, "supply_fill faction")?,
                to_band: parse_u64(to, "supply_fill band")?,
                good: parts.next().map(str::to_owned),
            })
        }
        "supply_not_now" => {
            let faction = next_arg(&mut parts, "faction_id")?;
            let band = next_arg(&mut parts, "band_id")?;
            let good = next_arg(&mut parts, "good")?;
            Ok(CommandPayload::SupplyNotNow {
                faction_id: parse_u32(faction, "supply_not_now faction")?,
                band_id: parse_u64(band, "supply_not_now band")?,
                good: good.to_owned(),
            })
        }
        "band_goal" => {
            let faction = next_arg(&mut parts, "faction_id")?;
            let band = next_arg(&mut parts, "band_id")?;
            let good = next_arg(&mut parts, "good")?;
            let value = next_arg(&mut parts, "value")?;
            Ok(CommandPayload::BandGoal {
                faction_id: parse_u32(faction, "band_goal faction")?,
                band_id: parse_u64(band, "band_goal band")?,
                good: good.to_owned(),
                value: parse_u32(value, "band_goal value")?,
            })
        }
        "store_goal" => {
            let faction = next_arg(&mut parts, "faction_id")?;
            let x = next_arg(&mut parts, "x")?;
            let y = next_arg(&mut parts, "y")?;
            let branch = next_arg(&mut parts, "branch")?;
            let good = next_arg(&mut parts, "good")?;
            let value = next_arg(&mut parts, "value")?;
            Ok(CommandPayload::StoreGoal {
                faction_id: parse_u32(faction, "store_goal faction")?,
                x: parse_u32(x, "store_goal x")?,
                y: parse_u32(y, "store_goal y")?,
                branch: branch.to_owned(),
                good: good.to_owned(),
                value: if value == STORE_GOAL_CLEAR_TOKEN {
                    None
                } else {
                    Some(parse_u32(value, "store_goal value")?)
                },
            })
        }
        "defer_proposal" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let key = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("build_key"))?;
            Ok(CommandPayload::DeferProposal {
                faction_id: parse_u32(faction_str, "defer_proposal faction")?,
                band_id: parse_u64(band_str, "defer_proposal band")?,
                build_key: key.to_owned(),
            })
        }
        // **STOP A STAFFED ROW** (#871) - `work_priority`'s band handle and source addressing with no
        // trailing level, and the lone token `roadwork` for the Roadwork pool (a herd id is never
        // spelled that).
        "stop_labor" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let tail: Vec<&str> = parts.collect();
            let faction_id = parse_u32(faction_str, "stop_labor faction")?;
            let band_id = parse_u64(band_str, "stop_labor band")?;
            if tail.len() == 1 && tail[0].eq_ignore_ascii_case(ROADWORK_TOKEN) {
                return Ok(CommandPayload::StopLabor {
                    faction_id,
                    band_id,
                    target_x: None,
                    target_y: None,
                    herd_id: None,
                    material: None,
                    branch: None,
                    roadwork: true,
                });
            }
            if tail.is_empty() {
                return Err(CommandParseError::MissingArgument("source"));
            }
            let SiteSourceTokens {
                tile_or_herd: source,
                material,
                branch,
            } = parse_site_source(&tail)?;
            Ok(CommandPayload::StopLabor {
                faction_id,
                band_id,
                target_x: source.target_x,
                target_y: source.target_y,
                herd_id: source.herd_id,
                material,
                branch,
                roadwork: false,
            })
        }
        "upkeep_mode" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let mode = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("mode"))?
                .to_ascii_lowercase();
            if let Some(extra) = parts.next() {
                return Err(CommandParseError::UnexpectedToken(extra.to_string()));
            }
            Ok(CommandPayload::UpkeepMode {
                faction_id: parse_u32(faction_str, "upkeep_mode faction")?,
                band_id: parse_u64(band_str, "upkeep_mode band_id")?,
                mode,
            })
        }
        // **The loadout's grammar is a NAMED TAIL**, on `send_trade_expedition`'s shape and for its
        // reason: a loadout has no fixed arity, and two id namespaces (kits and materials) share one
        // token space, so a positional list could not say which a name belongs to. Any token that is
        // neither `kit` nor `material` is a misunderstanding of the verb and is refused rather than
        // dropped. An EMPTY tail is legal and is a real order — *spend nothing*: a replacement that
        // leaves the band's loadout empty.
        "set_starting_loadout" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            // **The band is POSITIONAL and REQUIRED**, on `bench_enqueue`'s shape: every band has a
            // window of its own, so there is no "the faction's band" to default to.
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let mut kits: Vec<crate::StartingKitAllocation> = Vec::new();
            let mut materials: Vec<crate::StartingMaterialAllocation> = Vec::new();
            while let Some(token) = parts.next() {
                match token.to_ascii_lowercase().as_str() {
                    "kit" => {
                        let kit_id = parts.next().ok_or(CommandParseError::MissingArgument(
                            "set_starting_loadout kit id",
                        ))?;
                        let count = parts.next().ok_or(CommandParseError::MissingArgument(
                            "set_starting_loadout kit count",
                        ))?;
                        kits.push(crate::StartingKitAllocation {
                            kit_id: kit_id.to_string(),
                            count: parse_u32(count, "set_starting_loadout kit count")?,
                        });
                    }
                    "material" => {
                        let material_id = parts.next().ok_or(
                            CommandParseError::MissingArgument("set_starting_loadout material id"),
                        )?;
                        let units = parts.next().ok_or(CommandParseError::MissingArgument(
                            "set_starting_loadout material units",
                        ))?;
                        materials.push(crate::StartingMaterialAllocation {
                            material_id: material_id.to_string(),
                            units: parse_u32(units, "set_starting_loadout material units")?,
                        });
                    }
                    _ => return Err(CommandParseError::UnexpectedArgument(token.to_string())),
                }
            }
            Ok(CommandPayload::SetStartingLoadout {
                faction_id: parse_u32(faction_str, "set_starting_loadout faction")?,
                band_id: parse_u64(band_str, "set_starting_loadout band_id")?,
                kits,
                materials,
            })
        }
        "bench_enqueue" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            // **Every token after the band is NAMED** (`recipe <id>`, `count <n>`, `workers <n>`),
            // the repo's existing shape (`queue_espionage_mission … owner 1 target 2 tier 2`).
            // Named because the crew is optional, and a trailing optional positional is exactly the
            // ambiguity `assign_labor`'s `[floor]` tails have to dodge.
            let mut tail: Vec<&str> = parts.collect();
            let recipe_id = take_named_token(&mut tail, "recipe", "bench_enqueue recipe id")?
                .ok_or(CommandParseError::MissingArgument("recipe"))?;
            let count = take_named_token(&mut tail, "count", "bench_enqueue count")?
                .ok_or(CommandParseError::MissingArgument("count"))?;
            if let Some(extra) = tail.first() {
                return Err(CommandParseError::UnexpectedToken(extra.to_string()));
            }
            Ok(CommandPayload::BenchEnqueue {
                faction_id: parse_u32(faction_str, "bench_enqueue faction")?,
                band_id: parse_u64(band_str, "bench_enqueue band_id")?,
                recipe_id,
                count: parse_u32(&count, "bench_enqueue count")?,
            })
        }
        "bench_order_count" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let mut tail: Vec<&str> = parts.collect();
            let order = take_named_token(&mut tail, "order", "bench_order_count order")?
                .ok_or(CommandParseError::MissingArgument("order"))?;
            let count = take_named_token(&mut tail, "count", "bench_order_count count")?
                .ok_or(CommandParseError::MissingArgument("count"))?;
            if let Some(extra) = tail.first() {
                return Err(CommandParseError::UnexpectedToken(extra.to_string()));
            }
            Ok(CommandPayload::BenchOrderCount {
                faction_id: parse_u32(faction_str, "bench_order_count faction")?,
                band_id: parse_u64(band_str, "bench_order_count band_id")?,
                order: parse_u32(&order, "bench_order_count order")?,
                count: parse_u32(&count, "bench_order_count count")?,
            })
        }
        // **The two single-order edits share one shape** — `<faction> <band> order <index>` — and
        // differ only in the payload they build.
        verb @ ("bench_remove" | "bench_raise") => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let mut tail: Vec<&str> = parts.collect();
            let order = take_named_token(&mut tail, "order", "bench order index")?
                .ok_or(CommandParseError::MissingArgument("order"))?;
            if let Some(extra) = tail.first() {
                return Err(CommandParseError::UnexpectedToken(extra.to_string()));
            }
            let faction_id = parse_u32(faction_str, "bench order faction")?;
            let band_id = parse_u64(band_str, "bench order band_id")?;
            let order = parse_u32(&order, "bench order index")?;
            Ok(if verb == "bench_remove" {
                CommandPayload::BenchRemoveOrder {
                    faction_id,
                    band_id,
                    order,
                }
            } else {
                CommandPayload::BenchRaiseOrder {
                    faction_id,
                    band_id,
                    order,
                }
            })
        }
        "bench_enqueue_kit" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let mut tail: Vec<&str> = parts.collect();
            let kit_id = take_named_token(&mut tail, "kit", "bench_enqueue_kit kit id")?
                .ok_or(CommandParseError::MissingArgument("kit"))?;
            let kits = take_named_token(&mut tail, "kits", "bench_enqueue_kit kits")?
                .ok_or(CommandParseError::MissingArgument("kits"))?;
            // **Every `recipe <id>` pair names one item's recipe**, in the order given: the named
            // token repeats, so the pairs are taken one by one rather than by `take_named_token`'s
            // first-match.
            let mut recipes: Vec<String> = Vec::new();
            while let Some(token) = tail.first() {
                if !token.eq_ignore_ascii_case("recipe") {
                    return Err(CommandParseError::UnexpectedToken(token.to_string()));
                }
                let recipe_id = tail
                    .get(KIT_RECIPE_VALUE)
                    .ok_or(CommandParseError::MissingArgument("recipe"))?
                    .to_string();
                recipes.push(recipe_id);
                tail.drain(..KIT_RECIPE_TOKENS);
            }
            if recipes.is_empty() {
                return Err(CommandParseError::MissingArgument("recipe"));
            }
            Ok(CommandPayload::BenchEnqueueKit {
                faction_id: parse_u32(faction_str, "bench_enqueue_kit faction")?,
                band_id: parse_u64(band_str, "bench_enqueue_kit band_id")?,
                kit_id,
                kits: parse_u32(&kits, "bench_enqueue_kit kits")?,
                recipes,
            })
        }
        "bench_move" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let mut tail: Vec<&str> = parts.collect();
            let order = take_named_token(&mut tail, "order", "bench_move order")?;
            let kit_order = take_named_token(&mut tail, "kit_order", "bench_move kit order")?;
            let target = match (order, kit_order) {
                (Some(order), None) => {
                    BenchMoveTarget::Order(parse_u32(&order, "bench_move order")?)
                }
                (None, Some(kit_order)) => {
                    BenchMoveTarget::KitOrder(parse_u32(&kit_order, "bench_move kit order")?)
                }
                (Some(_), Some(_)) => {
                    return Err(CommandParseError::UnexpectedToken("kit_order".to_string()))
                }
                (None, None) => return Err(CommandParseError::MissingArgument("order")),
            };
            let level = take_named_token(&mut tail, "priority", "bench_move priority")?
                .ok_or(CommandParseError::MissingArgument("priority"))?
                .to_ascii_lowercase();
            let place = take_named_token(&mut tail, "place", "bench_move place")?
                .ok_or(CommandParseError::MissingArgument("place"))?;
            if let Some(extra) = tail.first() {
                return Err(CommandParseError::UnexpectedToken(extra.to_string()));
            }
            Ok(CommandPayload::BenchMove {
                faction_id: parse_u32(faction_str, "bench_move faction")?,
                band_id: parse_u64(band_str, "bench_move band_id")?,
                target,
                level,
                place: parse_u32(&place, "bench_move place")?,
            })
        }
        "bench_kit_count" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let mut tail: Vec<&str> = parts.collect();
            let kit_order = take_named_token(&mut tail, "kit_order", "bench_kit_count kit order")?
                .ok_or(CommandParseError::MissingArgument("kit_order"))?;
            let count = take_named_token(&mut tail, "count", "bench_kit_count count")?
                .ok_or(CommandParseError::MissingArgument("count"))?;
            if let Some(extra) = tail.first() {
                return Err(CommandParseError::UnexpectedToken(extra.to_string()));
            }
            Ok(CommandPayload::BenchKitCount {
                faction_id: parse_u32(faction_str, "bench_kit_count faction")?,
                band_id: parse_u64(band_str, "bench_kit_count band_id")?,
                kit_order: parse_u32(&kit_order, "bench_kit_count kit order")?,
                count: parse_u32(&count, "bench_kit_count count")?,
            })
        }
        verb @ ("bench_remove_kit" | "bench_raise_kit") => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let mut tail: Vec<&str> = parts.collect();
            let kit_order = take_named_token(&mut tail, "kit_order", "bench kit order id")?
                .ok_or(CommandParseError::MissingArgument("kit_order"))?;
            if let Some(extra) = tail.first() {
                return Err(CommandParseError::UnexpectedToken(extra.to_string()));
            }
            let faction_id = parse_u32(faction_str, "bench kit faction")?;
            let band_id = parse_u64(band_str, "bench kit band_id")?;
            let kit_order = parse_u32(&kit_order, "bench kit order id")?;
            Ok(if verb == "bench_remove_kit" {
                CommandPayload::BenchRemoveKit {
                    faction_id,
                    band_id,
                    kit_order,
                }
            } else {
                CommandPayload::BenchRaiseKit {
                    faction_id,
                    band_id,
                    kit_order,
                }
            })
        }
        // **THE BENCH'S RANK**, shaped like `upkeep_mode` — a band handle, an `order <index>` and a level —
        // because it addresses a band-level thing and the bench family it joins (`bench_enqueue`,
        // the queue edits) is addressed that way too. It is deliberately NOT a
        // `work_priority` token: that grammar reads a bare single token as a HERD ID, so `bench`
        // would be ambiguous with a herd of that name.
        //
        // The level is lower-cased on the way in, as `upkeep_mode`'s mode is; an unknown level is the
        // sim's to refuse **by name**, so the parser passes the token through rather than guessing.
        "bench_priority" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let mut tail: Vec<&str> = parts.collect();
            let order = take_named_token(&mut tail, "order", "bench_priority order")?
                .ok_or(CommandParseError::MissingArgument("order"))?;
            let level = tail
                .first()
                .ok_or(CommandParseError::MissingArgument("level"))?
                .to_ascii_lowercase();
            if let Some(extra) = tail.get(1) {
                return Err(CommandParseError::UnexpectedToken(extra.to_string()));
            }
            Ok(CommandPayload::BenchPriority {
                faction_id: parse_u32(faction_str, "bench_priority faction")?,
                band_id: parse_u64(band_str, "bench_priority band_id")?,
                order: parse_u32(&order, "bench_priority order")?,
                level,
            })
        }
        "bench_auto" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let state = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("on|off"))?;
            let enabled = parse_bool(&state.to_ascii_lowercase(), "bench_auto state")?;
            if let Some(extra) = parts.next() {
                return Err(CommandParseError::UnexpectedToken(extra.to_string()));
            }
            Ok(CommandPayload::BenchAuto {
                faction_id: parse_u32(faction_str, "bench_auto faction")?,
                band_id: parse_u64(band_str, "bench_auto band_id")?,
                enabled,
            })
        }
        "warrior_settings" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let mut defence_share = None;
            let mut militia = None;
            let mut pursue = None;
            let mut front = None;
            for token in parts.by_ref() {
                let (key, value) = token
                    .split_once('=')
                    .ok_or_else(|| CommandParseError::UnexpectedToken(token.to_string()))?;
                match key.to_ascii_lowercase().as_str() {
                    WARRIOR_KEY_DEFENCE => {
                        defence_share = Some(parse_f32(value, "warrior_settings defence")?);
                    }
                    WARRIOR_KEY_MILITIA => {
                        militia = Some(parse_u32(value, "warrior_settings militia")?);
                    }
                    BATTLE_KEY_PURSUE => pursue = Some(parse_pursue(value)?),
                    BATTLE_KEY_FRONT => {
                        front = Some(parse_word(
                            value,
                            &FRONT_ORDER_WORDS,
                            "warrior_settings front",
                        )?);
                    }
                    _ => return Err(CommandParseError::UnexpectedToken(token.to_string())),
                }
            }
            if defence_share.is_none() && militia.is_none() && pursue.is_none() && front.is_none() {
                return Err(CommandParseError::MissingArgument(
                    "a setting (defence=, militia=, pursue= or front=)",
                ));
            }
            Ok(CommandPayload::WarriorSettings {
                faction_id: parse_u32(faction_str, "warrior_settings faction")?,
                band_id: parse_u64(band_str, "warrior_settings band_id")?,
                defence_share,
                militia,
                pursue,
                front,
            })
        }
        "muster_add" | "muster_rename" | "muster_remove" | "muster_default" => {
            let faction_id = parse_u32(
                parts
                    .next()
                    .ok_or(CommandParseError::MissingArgument("faction_id"))?,
                "muster faction",
            )?;
            let action = match verb.as_str() {
                "muster_add" => {
                    let x = parse_u32(
                        parts
                            .next()
                            .ok_or(CommandParseError::MissingArgument("x"))?,
                        "muster_add x",
                    )?;
                    let y = parse_u32(
                        parts
                            .next()
                            .ok_or(CommandParseError::MissingArgument("y"))?,
                        "muster_add y",
                    )?;
                    UnitOrderAction::MusterAdd {
                        x,
                        y,
                        name: parts.by_ref().collect::<Vec<_>>().join(" "),
                    }
                }
                "muster_rename" => UnitOrderAction::MusterRename {
                    id: parse_u32(
                        parts
                            .next()
                            .ok_or(CommandParseError::MissingArgument("point_id"))?,
                        "muster_rename point",
                    )?,
                    name: parts.by_ref().collect::<Vec<_>>().join(" "),
                },
                "muster_remove" => UnitOrderAction::MusterRemove {
                    id: parse_u32(
                        parts
                            .next()
                            .ok_or(CommandParseError::MissingArgument("point_id"))?,
                        "muster_remove point",
                    )?,
                },
                _ => {
                    let word = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("point_id|none"))?;
                    UnitOrderAction::MusterDefault {
                        id: if word.eq_ignore_ascii_case(MUSTER_WORD_NONE) {
                            None
                        } else {
                            Some(parse_u32(word, "muster_default point")?)
                        },
                    }
                }
            };
            if let Some(extra) = parts.next() {
                return Err(CommandParseError::UnexpectedToken(extra.to_string()));
            }
            Ok(CommandPayload::UnitOrder { faction_id, action })
        }
        "unit_new" | "war_party" | "unit_resize" | "unit_disband" | "unit_rename"
        | "unit_orders" | "unit_request" | "unit_move" | "unit_station" | "unit_march"
        | "unit_headquarters" | "unit_attack" | "unit_recall" | "unit_victory" | "unit_source" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let faction_id = parse_u32(faction_str, "unit faction")?;
            let first =
                parts
                    .next()
                    .ok_or(CommandParseError::MissingArgument(if verb == "war_party" {
                        "band_id"
                    } else {
                        "unit_id"
                    }))?;
            let first_id = parse_u64(first, "unit id")?;
            let action = match verb.as_str() {
                "unit_new" => UnitOrderAction::New { parent: first_id },
                "war_party" => {
                    let count = parse_u32(
                        parts
                            .next()
                            .ok_or(CommandParseError::MissingArgument("count"))?,
                        "war_party count",
                    )?;
                    let target = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("target_band_id"))?;
                    let (target_band, target_unit) = match target
                        .strip_prefix(UNIT_KEY_UNIT)
                        .and_then(|rest| rest.strip_prefix('='))
                    {
                        Some(unit) => (0, parse_u64(unit, "war_party target unit")?),
                        None => (parse_u64(target, "war_party target band")?, 0),
                    };
                    let rest: Vec<&str> = parts.by_ref().collect();
                    let (source, used) = parse_optional_source(&rest, "war_party")?;
                    if source.is_some() && target_unit != 0 {
                        return Err(CommandParseError::UnexpectedArgument(
                            "war_party: a unit target takes no source".to_string(),
                        ));
                    }
                    let mut food_turns = None;
                    if let Some(token) = rest.get(used) {
                        let value = token
                            .strip_prefix(UNIT_KEY_FOOD)
                            .and_then(|rest| rest.strip_prefix('='))
                            .ok_or_else(|| CommandParseError::UnexpectedToken(token.to_string()))?;
                        food_turns = Some(parse_u32(value, "war_party food")?);
                    }
                    if let Some(extra) = rest.get(used + 1) {
                        return Err(CommandParseError::UnexpectedToken((*extra).to_string()));
                    }
                    UnitOrderAction::WarParty {
                        band_id: first_id,
                        count,
                        target_band,
                        target_unit,
                        food_turns,
                        source,
                    }
                }
                "unit_resize" => UnitOrderAction::Resize {
                    unit: first_id,
                    warriors: parse_u32(
                        parts
                            .next()
                            .ok_or(CommandParseError::MissingArgument("warriors"))?,
                        "unit_resize warriors",
                    )?,
                },
                "unit_disband" => UnitOrderAction::Disband { unit: first_id },
                "unit_rename" => UnitOrderAction::Rename {
                    unit: first_id,
                    name: parts.by_ref().collect::<Vec<_>>().join(" "),
                },
                "unit_orders" => {
                    let mut follow = false;
                    let mut defence_share = None;
                    let mut front = None;
                    let mut pursue = None;
                    for token in parts.by_ref() {
                        if token.eq_ignore_ascii_case(UNIT_WORD_FOLLOW) {
                            follow = true;
                            continue;
                        }
                        let (key, value) = token
                            .split_once('=')
                            .ok_or_else(|| CommandParseError::UnexpectedToken(token.to_string()))?;
                        match key.to_ascii_lowercase().as_str() {
                            WARRIOR_KEY_DEFENCE => {
                                defence_share = Some(parse_f32(value, "unit_orders defence")?);
                            }
                            BATTLE_KEY_PURSUE => pursue = Some(parse_pursue(value)?),
                            BATTLE_KEY_FRONT => {
                                front = Some(parse_word(
                                    value,
                                    &FRONT_ORDER_WORDS,
                                    "unit_orders front",
                                )?);
                            }
                            _ => return Err(CommandParseError::UnexpectedToken(token.to_string())),
                        }
                    }
                    if follow && (defence_share.is_some() || front.is_some() || pursue.is_some()) {
                        return Err(CommandParseError::UnexpectedArgument(
                            "unit_orders: follow cannot be combined with a setting".to_string(),
                        ));
                    }
                    if !follow && defence_share.is_none() && front.is_none() && pursue.is_none() {
                        return Err(CommandParseError::MissingArgument(
                            "follow, or a setting (defence=, front= or pursue=)",
                        ));
                    }
                    UnitOrderAction::Orders {
                        unit: first_id,
                        follow,
                        defence_share,
                        front,
                        pursue,
                    }
                }
                "unit_request" => {
                    let item = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("item"))?
                        .to_string();
                    let count_str = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("count|default"))?;
                    let count = if count_str.eq_ignore_ascii_case(UNIT_WORD_DEFAULT) {
                        None
                    } else {
                        Some(parse_u32(count_str, "unit_request count")?)
                    };
                    UnitOrderAction::Request {
                        unit: first_id,
                        item,
                        count,
                    }
                }
                "unit_march" => {
                    let target_band = parse_u64(
                        parts
                            .next()
                            .ok_or(CommandParseError::MissingArgument("target_band_id"))?,
                        "unit_march target band",
                    )?;
                    let rest: Vec<&str> = parts.by_ref().collect();
                    let (source, used) = parse_optional_source(&rest, "unit_march")?;
                    let (food_turns, muster) =
                        parse_march_tokens(&mut rest[used..].iter().copied(), true)?;
                    UnitOrderAction::March {
                        unit: first_id,
                        target_band,
                        food_turns,
                        muster,
                        source,
                    }
                }
                "unit_attack" => {
                    let enemy_unit = parse_u64(
                        parts
                            .next()
                            .ok_or(CommandParseError::MissingArgument("enemy_unit_id"))?,
                        "unit_attack enemy unit",
                    )?;
                    let (_, muster) = parse_march_tokens(&mut parts, false)?;
                    UnitOrderAction::Attack {
                        unit: first_id,
                        enemy_unit,
                        muster,
                    }
                }
                "unit_recall" => UnitOrderAction::Recall { unit: first_id },
                "unit_victory" => UnitOrderAction::Victory {
                    unit: first_id,
                    order: parse_word(
                        parts.next().ok_or(CommandParseError::MissingArgument(
                            "raid|raze|conquer|withdraw",
                        ))?,
                        &UNIT_VICTORY_WORDS,
                        "unit_victory order",
                    )?,
                },
                "unit_headquarters" => {
                    let token = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("at=|band=|with="))?;
                    UnitOrderAction::Headquarters {
                        unit: first_id,
                        target: parse_headquarters_target(token)?,
                    }
                }
                "unit_source" => {
                    let order = parse_word(
                        parts
                            .next()
                            .ok_or(CommandParseError::MissingArgument("raze|take"))?,
                        &UNIT_SOURCE_WORDS,
                        "unit_source order",
                    )?;
                    let mut band = None;
                    if let Some(token) = parts.next() {
                        let value = token
                            .strip_prefix(UNIT_KEY_BAND)
                            .and_then(|rest| rest.strip_prefix('='))
                            .ok_or_else(|| CommandParseError::UnexpectedToken(token.to_string()))?;
                        if order != UNIT_SOURCE_TAKE {
                            return Err(CommandParseError::UnexpectedToken(token.to_string()));
                        }
                        band = Some(parse_u64(value, "unit_source band")?);
                    }
                    UnitOrderAction::Source {
                        unit: first_id,
                        order,
                        band,
                    }
                }
                "unit_station" => UnitOrderAction::Station {
                    unit: first_id,
                    band: parse_u64(
                        parts
                            .next()
                            .ok_or(CommandParseError::MissingArgument("band_id"))?,
                        "unit_station band",
                    )?,
                },
                _ => UnitOrderAction::Move {
                    unit: first_id,
                    parent: parse_u64(
                        parts
                            .next()
                            .ok_or(CommandParseError::MissingArgument("new_leader_unit_id"))?,
                        "unit_move leader",
                    )?,
                },
            };
            if let Some(extra) = parts.next() {
                return Err(CommandParseError::UnexpectedToken(extra.to_string()));
            }
            Ok(CommandPayload::UnitOrder { faction_id, action })
        }
        "battle_order" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let group = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("army|militia|unit=<id>"))?;
            let (group, unit) = match group.split_once('=') {
                Some((key, value)) if key.eq_ignore_ascii_case(BATTLE_GROUP_UNIT) => (
                    BATTLE_GROUP_UNIT,
                    Some(parse_u64(value, "battle_order unit")?),
                ),
                _ => (group, None),
            };
            let order = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("hold|regroup|retreat"))?;
            let mut pursue = None;
            let mut front = None;
            for token in parts.by_ref() {
                match token.split_once('=') {
                    Some((key, value)) if key.eq_ignore_ascii_case(BATTLE_KEY_PURSUE) => {
                        pursue = Some(parse_pursue(value)?);
                    }
                    Some((key, value)) if key.eq_ignore_ascii_case(BATTLE_KEY_FRONT) => {
                        front = Some(parse_word(value, &FRONT_ORDER_WORDS, "battle_order front")?);
                    }
                    _ => return Err(CommandParseError::UnexpectedToken(token.to_string())),
                }
            }
            Ok(CommandPayload::BattleOrder {
                faction_id: parse_u32(faction_str, "battle_order faction")?,
                band_id: parse_u64(band_str, "battle_order band_id")?,
                group: parse_word(group, &BATTLE_ORDER_GROUPS, "battle_order group")?,
                order: parse_word(order, &BATTLE_ORDER_WORDS, "battle_order order")?,
                pursue,
                front,
                unit,
            })
        }
        "bench_auto_skip" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            if let Some(extra) = parts.next() {
                return Err(CommandParseError::UnexpectedToken(extra.to_string()));
            }
            Ok(CommandPayload::BenchAutoSkip {
                faction_id: parse_u32(faction_str, "bench_auto_skip faction")?,
                band_id: parse_u64(band_str, "bench_auto_skip band_id")?,
            })
        }
        // ⛔ **`abandon_working` KEEPS THE DEPOSIT VERBS' OLD GRAMMAR** - tile, then a closed material
        // token - and is a separate verb from `abandon` for the reason its help states: `abandon <f>
        // <x> <y>` names a *place* and drops every holding on it, so covering a working with an
        // optional trailing material would make a destructive verb quietly more destructive on
        // exactly the hexes that hold two of them.
        "abandon_working" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let x_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("target_x"))?;
            let y_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("target_y"))?;
            let material = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("material"))?;
            if let Some(extra) = parts.next() {
                return Err(CommandParseError::UnexpectedToken(extra.to_string()));
            }
            Ok(CommandPayload::AbandonWorking {
                faction_id: parse_u32(faction_str, "faction")?,
                target_x: parse_u32(x_str, "target_x")?,
                target_y: parse_u32(y_str, "target_y")?,
                material: material.to_string(),
            })
        }
        "extend_pen" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let x_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("target_x"))?;
            let y_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("target_y"))?;
            Ok(CommandPayload::ExtendPen {
                faction_id: parse_u32(faction_str, "extend_pen faction")?,
                target_x: parse_u32(x_str, "extend_pen target_x")?,
                target_y: parse_u32(y_str, "extend_pen target_y")?,
            })
        }
        "set_herd_output" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let herd_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("herd_id"))?;
            let fraction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("fraction"))?;
            Ok(CommandPayload::SetHerdOutput {
                faction_id: parse_u32(faction_str, "set_herd_output faction")?,
                herd_id: herd_str.to_string(),
                fraction: parse_f32(fraction_str, "set_herd_output fraction")?,
            })
        }
        "cancel_order" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            // Both trailing tokens are optional and order-free, so the grammar is resolved by shape
            // rather than position: a numeric token fills the band slot, anything else must be a
            // scope word. Each slot may be filled at most once and no other token is tolerated — a
            // repeat or an extra is a typo, and this verb is destructive enough that guessing which
            // of `42 43` the player meant would clear the wrong band's assignments. An unrecognised
            // word fails closed for the same reason: silently falling back to `all` would
            // mass-unassign a band whose player asked only for `work`.
            let mut band_id = None;
            let mut scope = None;
            for token in parts.by_ref() {
                if token.chars().all(|c| c.is_ascii_digit()) {
                    if band_id.is_some() {
                        return Err(CommandParseError::UnexpectedToken(token.to_string()));
                    }
                    band_id = Some(parse_u64(token, "cancel_order band_id")?);
                } else {
                    if scope.is_some() {
                        return Err(CommandParseError::UnexpectedToken(token.to_string()));
                    }
                    scope =
                        Some(CancelScope::parse(token).ok_or_else(|| {
                            CommandParseError::UnexpectedToken(token.to_string())
                        })?);
                }
            }
            Ok(CommandPayload::CancelOrder {
                faction_id: parse_u32(faction_str, "cancel_order faction")?,
                band_id,
                scope: scope.unwrap_or(CancelScope::All),
            })
        }
        "assign_labor" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let role = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("role"))?
                .to_ascii_lowercase();
            let faction_id = parse_u32(faction_str, "assign_labor faction")?;
            let band = parse_u64(band_str, "assign_labor band_id")?;
            // **The kit is a NAMED token, lifted out of the tail before the role's own shape is
            // read** — so it can sit anywhere after the role and none of the positional forms below
            // has to make room for it. Absent = the job's default.
            let mut tail: Vec<&str> = parts.collect();
            let kit_id = take_named_token(&mut tail, "kit", "assign_labor kit id")?;
            // **The take selection is a PREFIXED token, lifted out beside the kit** — never a third
            // positional one. The forage tail's two optional tokens are already disambiguated by
            // "does this parse as `f32`", and a third would have to be told apart from the floor and
            // from the commit species by shape alone; `take:` says which it is.
            let take_species = take_prefixed_token(&mut tail, TAKE_SELECTION_PREFIX);
            // **Migration mode is a BARE flag token, lifted out beside them** — the band's camp
            // moves with the herd this hunt row works. Only the hunt role reads it.
            let move_with_herd = take_flag_token(&mut tail, FOLLOW_HERD_TOKEN);
            // **Leave the kill** is the other bare flag of the hunt role.
            let leave_kill = take_flag_token(&mut tail, LEAVE_KILL_TOKEN);
            let mut parts = tail.into_iter();
            let (workers, target_x, target_y, fauna_id, floor, species) = match role.as_str() {
                "forage" => {
                    let x = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("target_x"))?;
                    let y = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("target_y"))?;
                    // Two optional tokens, positionally:
                    // `forage <x> <y> [floor] [species] <workers>`. The worker count is always
                    // **last**, so the tail is read whole and the leading 0/1/2 tokens are the
                    // floor and then the species (Flora Roster S1 — which crop a Cultivate/Sow
                    // commits this ground to). Anything longer is a typo, not a longer form.
                    //
                    // **The one-optional-token case is disambiguated by "does it parse as `f32`".**
                    // That is sound, not a heuristic: a `flora_config.json` species key is
                    // snake_case (`wild_emmer`, `river_reed`) and cannot parse as a float, while a
                    // floor is only ever a number — the two token languages are disjoint, and
                    // `a_species_key_never_parses_as_a_floor` pins that against the shipped roster
                    // rather than trusting the claim.
                    let tail: Vec<&str> = parts.collect();
                    let (workers_tok, floor_tok, species_tok) = match tail.as_slice() {
                        [w] => (*w, None, None),
                        [t, w] => {
                            // A retired stance name is refused rather than falling through to the
                            // species reading, which is the one place the two token languages are
                            // not disjoint for a *stale* client: `sustain` is not a float, so
                            // without this it would be read as a crop selection.
                            reject_retired_stance(t)?;
                            match t.parse::<f32>() {
                                Ok(floor) => (*w, Some(floor), None),
                                Err(_) => (*w, None, Some(t.to_string())),
                            }
                        }
                        [t, sp, w] => (
                            *w,
                            Some(parse_f32(t, "assign_labor floor")?),
                            Some(sp.to_string()),
                        ),
                        [] => return Err(CommandParseError::MissingArgument("workers")),
                        [_, _, _, extra, ..] => {
                            return Err(CommandParseError::UnexpectedToken(extra.to_string()))
                        }
                    };
                    (
                        parse_u32(workers_tok, "assign_labor workers")?,
                        Some(parse_u32(x, "assign_labor target_x")?),
                        Some(parse_u32(y, "assign_labor target_y")?),
                        None,
                        floor_tok,
                        species_tok,
                    )
                }
                "hunt" => {
                    let herd = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("herd_id"))?;
                    // `hunt <herd_id> [floor] <workers>` — the floor is **optional**, where the
                    // stance it replaced was required. Symmetric with forage, and it is what makes
                    // the default floor reachable from the command line at all. Disambiguated by
                    // tail length rather than by parsing, because both tokens are numbers here.
                    let tail: Vec<&str> = parts.collect();
                    let (workers_tok, floor_tok) = match tail.as_slice() {
                        [w] => (*w, None),
                        [t, w] => (*w, Some(parse_f32(t, "assign_labor floor")?)),
                        [] => return Err(CommandParseError::MissingArgument("workers")),
                        [_, _, extra, ..] => {
                            return Err(CommandParseError::UnexpectedToken(extra.to_string()))
                        }
                    };
                    (
                        parse_u32(workers_tok, "assign_labor workers")?,
                        None,
                        None,
                        Some(herd.to_string()),
                        floor_tok,
                        None,
                    )
                }
                // **THE TWO DEPOSIT BRANCHES' TAKE ROW** (`docs/plan_extraction.md` §6) —
                // `extract <x> <y> <material> [floor] <workers>`, and the material is NOT optional:
                // one tile can hold two workings (a wooded highland holds timber and rock), so a
                // line naming only the tile names neither of them.
                //
                // **The material rides the `species` slot** because that is the one free-form string
                // this command already carries and it means the same kind of thing on a forage row —
                // *which of the things on this ground are you here for*. The sim's own `"extract"`
                // arm reads it from there, so a token of its own would be a second spelling of one
                // field.
                //
                // **AND IT CARRIES AN OPTIONAL FLOOR** (issue #650) —
                // `extract <x> <y> <material> [floor] <workers>`, the `hunt` arm's shape with a
                // material where the herd id goes. The material is read first and positionally, so
                // what is left is the two-numbers tail `hunt` already disambiguates **by length**
                // rather than by parsing; the forage arm's "does it parse as `f32`" test has nothing
                // to decide here because the free-form token is never in the optional slot.
                //
                // A retired stance name is refused **by name** exactly as forage refuses one: a
                // stale client sending `extract 4 5 wood sustain 3` gets the `RetiredStanceToken`
                // that says what happened, not a float-parse failure naming a token it never typed.
                "extract" => {
                    let x = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("target_x"))?;
                    let y = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("target_y"))?;
                    let material = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("material"))?;
                    let tail: Vec<&str> = parts.collect();
                    let (workers_tok, floor_tok) = match tail.as_slice() {
                        [w] => (*w, None),
                        [t, w] => {
                            reject_retired_stance(t)?;
                            (*w, Some(parse_f32(t, "assign_labor floor")?))
                        }
                        [] => return Err(CommandParseError::MissingArgument("workers")),
                        [_, _, extra, ..] => {
                            return Err(CommandParseError::UnexpectedToken(extra.to_string()))
                        }
                    };
                    (
                        parse_u32(workers_tok, "assign_labor workers")?,
                        Some(parse_u32(x, "assign_labor target_x")?),
                        Some(parse_u32(y, "assign_labor target_y")?),
                        None,
                        floor_tok,
                        Some(material.to_string()),
                    )
                }
                // **A TILE IMPROVEMENT'S CREW** - `tile <branch> <x> <y> <workers>`: the deposit row's
                // twin for a source that yields nothing. It names a tile AND a branch, because one
                // tile can carry improvements of several tile branches; the branch rides the
                // `species` slot as a deposit's material does, for the same reason (one free-form
                // string, one field). It takes no floor: there is no stock to leave anything of.
                "tile" => {
                    let branch = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("branch"))?;
                    let x = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("target_x"))?;
                    let y = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("target_y"))?;
                    let workers_tok = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("workers"))?;
                    if let Some(extra) = parts.next() {
                        return Err(CommandParseError::UnexpectedToken(extra.to_string()));
                    }
                    (
                        parse_u32(workers_tok, "assign_labor workers")?,
                        Some(parse_u32(x, "assign_labor target_x")?),
                        Some(parse_u32(y, "assign_labor target_y")?),
                        None,
                        None,
                        Some(branch.to_ascii_lowercase()),
                    )
                }
                // **A BAND IMPROVEMENT'S CREW** - `band <branch> <workers>`: the tile row's twin for an
                // improvement a band holds at its camp (a drying rack). The band is the one the
                // command is addressed to, so only the branch is named; it rides the `species` slot
                // as a tile row's does. It takes no floor: there is no stock to leave anything of.
                "band" => {
                    let branch = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("branch"))?;
                    let workers_tok = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("workers"))?;
                    if let Some(extra) = parts.next() {
                        return Err(CommandParseError::UnexpectedToken(extra.to_string()));
                    }
                    (
                        parse_u32(workers_tok, "assign_labor workers")?,
                        None,
                        None,
                        None,
                        None,
                        Some(branch.to_ascii_lowercase()),
                    )
                }
                // **A role passes TWO gates: this grammar and the sim's own `handle_assign_labor`.**
                // They are separate enumerations in separate crates, and `builders` sat in the sim's
                // one alone from `docs/plan_standing_upkeep.md` §2.5 — so the client's native bridge,
                // which parses a line here before it sends it, refused every Builders staffing
                // command and the pool could not be filled at all. Adding a role means adding it
                // here too.
                //
                // ⛔ **AND `roadwork` FELL THROUGH THE SAME HOLE, ONE ROLE LATER** (arc #532). The
                // server's dispatch took it, this grammar did not, and the bridge parses before it
                // sends — so the route branch's keeping pool could not be staffed at all, with no
                // error anywhere but the refusal. `command_guard`'s role sweep is what caught it, and
                // is what keeps the two enumerations in step.
                //
                // ⛔ **AND `quarrywork` IS THE THIRD, CAUGHT BEFORE IT SHIPPED** (arc #583). The
                // deposit branches' keeping pool reached the server's dispatch in the commit before
                // the one that gave it a card, and this list is the gate that card's stepper has to
                // pass — so the role was added here alongside the `extract` arm above it rather than
                // after a play report.
                //
                // ⛔ **`agriculture`, `husbandry` AND `quarrywork` ARE RETIRED** with the keeping
                // pools they staffed (`docs/plan_site_crews.md` §4): a site's own crew keeps it, so
                // the tokens are refused here exactly as the sim refuses them.
                "scout" | "warrior" | "roadwork" => {
                    let w = parts
                        .next()
                        .ok_or(CommandParseError::MissingArgument("workers"))?;
                    (
                        parse_u32(w, "assign_labor workers")?,
                        None,
                        None,
                        None,
                        None,
                        None,
                    )
                }
                _ => return Err(CommandParseError::UnexpectedToken(role)),
            };
            Ok(CommandPayload::AssignLabor {
                faction_id,
                band_id: Some(band),
                role,
                workers,
                target_x,
                target_y,
                fauna_id,
                // Retired by the harvest floor arc; the text grammar has no stance token any more.
                policy: None,
                species,
                floor,
                kit_id,
                take_species,
                move_with_herd,
                leave_kill,
            })
        }
        "move_band" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let x_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("target_x"))?;
            let y_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("target_y"))?;
            Ok(CommandPayload::MoveBand {
                faction_id: parse_u32(faction_str, "move_band faction")?,
                band_id: Some(parse_u64(band_str, "move_band band_id")?),
                target_x: parse_u32(x_str, "move_band target_x")?,
                target_y: parse_u32(y_str, "move_band target_y")?,
            })
        }
        "send_expedition" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let workers_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("party_workers"))?;
            let x_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("target_x"))?;
            let y_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("target_y"))?;
            // **The kit is a NAMED token** (`kit <id>`), exactly as on `assign_labor` — the
            // one optional tail this verb takes. Absent = the `expedition` job's default.
            let mut tail: Vec<&str> = parts.collect();
            let kit_id = take_named_token(&mut tail, "kit", "send_expedition kit id")?;
            // **`follow <enemy_unit>`** shadows a sighted enemy army (the tile is where it was seen).
            let follow_unit = take_named_token(&mut tail, "follow", "send_expedition follow unit")?
                .map(|unit| parse_u64(&unit, "send_expedition follow unit"))
                .transpose()?;
            // **The standing order for strangers is a NAMED token too** (`strangers give|offer|
            // keep`); `keep` is the default and may be spelled out.
            let strangers = match take_named_token(
                &mut tail,
                "strangers",
                "send_expedition strangers order",
            )? {
                None => crate::commands::StrangersKind::Keep,
                Some(word) => match word.to_ascii_lowercase().as_str() {
                    "keep" => crate::commands::StrangersKind::Keep,
                    "give" => crate::commands::StrangersKind::Give,
                    "offer" => crate::commands::StrangersKind::Offer,
                    other => return Err(CommandParseError::UnexpectedArgument(other.to_string())),
                },
            };
            // **The pack is the `pack` word and then the shipment's own goods lines**, closing the
            // grammar: anything else after the kit and the order is a misunderstanding of the verb
            // rather than a value to drop — the fail-closed reading the launch verbs take.
            let pack = match tail.split_first() {
                None => Vec::new(),
                Some((first, goods)) if first.eq_ignore_ascii_case("pack") => {
                    parse_goods_lines(goods, "send_expedition pack")?
                }
                Some((extra, _)) => {
                    return Err(CommandParseError::UnexpectedArgument(extra.to_string()))
                }
            };
            Ok(CommandPayload::SendExpedition {
                faction_id: parse_u32(faction_str, "send_expedition faction")?,
                band_id: Some(parse_u64(band_str, "send_expedition band_id")?),
                party_workers: parse_u32(workers_str, "send_expedition party_workers")?,
                target_x: parse_u32(x_str, "send_expedition target_x")?,
                target_y: parse_u32(y_str, "send_expedition target_y")?,
                kit_id,
                pack,
                strangers,
                follow_unit,
            })
        }
        "recall_expedition" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let expedition_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("expedition_band_id"))?;
            Ok(CommandPayload::RecallExpedition {
                faction_id: parse_u32(faction_str, "recall_expedition faction")?,
                expedition_band_id: parse_u64(
                    expedition_str,
                    "recall_expedition expedition_band_id",
                )?,
            })
        }
        // **The founding's grammar is DELIBERATELY CLOSED** — two positional tokens, naming the
        // faction and the party, and nothing else. Everything that shapes a founding is either the
        // party as it already stands or a gate the sim evaluates live, so a trailing token is a
        // misunderstanding of the verb rather than a value to ignore. Same fail-closed reading as
        // the launch verbs.
        "split_band" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let workers_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("workers"))?;
            if let Some(extra) = parts.next() {
                return Err(CommandParseError::UnexpectedArgument(extra.to_string()));
            }
            Ok(CommandPayload::SplitBand {
                faction_id: parse_u32(faction_str, "split_band faction")?,
                band_id: Some(parse_u64(band_str, "split_band band_id")?),
                workers: parse_u32(workers_str, "split_band workers")?,
            })
        }
        // **The shipment's grammar is a NAMED TAIL, and it is closed to everything else.** The
        // four positional tokens name who is sending what-sized party where; the cargo is a
        // repeated `food <amount>` / `fodder <amount>` / `material <id> <amount>` list, because a
        // shipment has no fixed arity and a positional list could not say which of two namespaces an
        // id belongs to. The two commodity names are separate lines because the two accounts never
        // convert - hay is animal feed, and a herd may not eat the bread of the people keeping it.
        // Any token that is not one of those four names is a misunderstanding of the verb and is
        // refused (`UnexpectedArgument`) rather than dropped — the same fail-closed reading
        // the launch verbs take, and the one an empty shipment gets at the server.
        "send_trade_expedition" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let workers_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("party_workers"))?;
            let destination_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("destination_band_id"))?;
            let mut cargo: Vec<crate::TradeCargoItem> = Vec::new();
            let mut kit_id: Option<String> = None;
            // `offer` / `gift` name what the shipment is on offer as; `gift` is the default and is
            // accepted spelled out. Naming it twice, or both words, contradicts the order.
            let mut offer: Option<bool> = None;
            while let Some(token) = parts.next() {
                match token.to_ascii_lowercase().as_str() {
                    word @ ("offer" | "gift") => {
                        if offer.is_some() {
                            return Err(CommandParseError::UnexpectedArgument(token.to_string()));
                        }
                        offer = Some(word == "offer");
                    }
                    "food" => {
                        let amount = parts.next().ok_or(CommandParseError::MissingArgument(
                            "send_trade_expedition food amount",
                        ))?;
                        cargo.push(crate::TradeCargoItem {
                            // The FOOD commodity key the band larder is stored under. Named here
                            // rather than typed by the caller: `food` is the word a player uses, and
                            // the key is the sim's spelling of it.
                            id: crate::commands::FOOD_CARGO_KEY.to_string(),
                            is_material: false,
                            amount: parse_f32(amount, "send_trade_expedition food amount")?,
                        });
                    }
                    "fodder" => {
                        let amount = parts.next().ok_or(CommandParseError::MissingArgument(
                            "send_trade_expedition fodder amount",
                        ))?;
                        cargo.push(crate::TradeCargoItem {
                            // The FODDER commodity key, a second key on the same band store as the
                            // food one and named the same way: `fodder` is the word a player uses,
                            // and the key is the sim's spelling of it. A SEPARATE line from `food`
                            // because the two accounts never convert.
                            id: crate::commands::FODDER_CARGO_KEY.to_string(),
                            is_material: false,
                            amount: parse_f32(amount, "send_trade_expedition fodder amount")?,
                        });
                    }
                    "material" => {
                        let id = parts.next().ok_or(CommandParseError::MissingArgument(
                            "send_trade_expedition material id",
                        ))?;
                        let amount = parts.next().ok_or(CommandParseError::MissingArgument(
                            "send_trade_expedition material amount",
                        ))?;
                        cargo.push(crate::TradeCargoItem {
                            id: id.to_string(),
                            is_material: true,
                            amount: parse_f32(amount, "send_trade_expedition material amount")?,
                        });
                    }
                    "kit" => {
                        let id = parts.next().ok_or(CommandParseError::MissingArgument(
                            "send_trade_expedition kit id",
                        ))?;
                        // A second `kit` is an order that contradicts itself, so it is refused
                        // rather than resolved by a last-wins rule nobody stated.
                        if kit_id.is_some() {
                            return Err(CommandParseError::UnexpectedArgument(token.to_string()));
                        }
                        kit_id = Some(id.to_string());
                    }
                    _ => return Err(CommandParseError::UnexpectedArgument(token.to_string())),
                }
            }
            Ok(CommandPayload::SendTradeExpedition {
                faction_id: parse_u32(faction_str, "send_trade_expedition faction")?,
                band_id: Some(parse_u64(band_str, "send_trade_expedition band_id")?),
                party_workers: parse_u32(workers_str, "send_trade_expedition party_workers")?,
                destination_band_id: parse_u64(
                    destination_str,
                    "send_trade_expedition destination_band_id",
                )?,
                cargo,
                kit_id,
                offer: offer.unwrap_or(false),
            })
        }
        // **A stationed party's grammar is four positional tokens and an optional named `kit <id>`**,
        // closed to everything else on the closed-grammar rule: there is no cargo and no floor, so
        // any other trailing token is a misunderstanding of the verb and is refused.
        "station_expedition" => {
            let faction_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("faction_id"))?;
            let band_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("band_id"))?;
            let workers_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("party_workers"))?;
            let host_str = parts
                .next()
                .ok_or(CommandParseError::MissingArgument("host_band_id"))?;
            let mut kit_id: Option<String> = None;
            while let Some(token) = parts.next() {
                match token.to_ascii_lowercase().as_str() {
                    "kit" => {
                        let id = parts.next().ok_or(CommandParseError::MissingArgument(
                            "station_expedition kit id",
                        ))?;
                        if kit_id.is_some() {
                            return Err(CommandParseError::UnexpectedArgument(token.to_string()));
                        }
                        kit_id = Some(id.to_string());
                    }
                    _ => return Err(CommandParseError::UnexpectedArgument(token.to_string())),
                }
            }
            Ok(CommandPayload::StationExpedition {
                faction_id: parse_u32(faction_str, "station_expedition faction")?,
                band_id: Some(parse_u64(band_str, "station_expedition band_id")?),
                party_workers: parse_u32(workers_str, "station_expedition party_workers")?,
                host_band_id: parse_u64(host_str, "station_expedition host_band_id")?,
                kit_id,
            })
        }
        "resync" => Ok(CommandPayload::Resync),
        "export" | "export_map" => {
            // Remaining tokens (if any) form the destination path; join so
            // paths containing spaces survive whitespace tokenization.
            let path: Vec<&str> = parts.collect();
            let path = if path.is_empty() {
                None
            } else {
                Some(path.join(" "))
            };
            Ok(CommandPayload::ExportMap { path })
        }
        "set_config_override" => {
            // The patch is the remainder of the line **verbatim**. A compact JSON object contains
            // spaces (inside string values, if nowhere else), and re-joining whitespace-split
            // tokens would silently corrupt them — so the two head tokens are re-split off the
            // original line rather than taken from `parts`.
            let after_verb = trimmed
                .split_once(char::is_whitespace)
                .map(|(_, rest)| rest.trim_start())
                .unwrap_or("");
            let (kind_token, patch_json) = after_verb.split_once(char::is_whitespace).ok_or(
                CommandParseError::MissingArgument(if after_verb.is_empty() {
                    "config override kind"
                } else {
                    "config override patch json"
                }),
            )?;
            let kind = ConfigOverrideKind::from_wire_str(&kind_token.to_ascii_lowercase())
                .ok_or_else(|| {
                    CommandParseError::InvalidConfigOverrideKind(kind_token.to_string())
                })?;
            let patch_json = patch_json.trim();
            if patch_json.is_empty() {
                return Err(CommandParseError::MissingArgument(
                    "config override patch json",
                ));
            }
            Ok(CommandPayload::SetConfigOverride {
                kind,
                patch_json: patch_json.to_string(),
            })
        }
        "clear_config_overrides" => Ok(CommandPayload::ClearConfigOverrides),
        other => Err(CommandParseError::UnknownCommand(other.to_string())),
    }
}

/// **A goods list in `send_trade_expedition`'s own words** — `food <amount>`, `fodder <amount>`,
/// `material <id> <amount>`, repeated. Anything else is a misunderstanding of the verb and is refused
/// (`UnexpectedArgument`). `verb` names the command in a missing-argument reason.
fn parse_goods_lines(
    tokens: &[&str],
    verb: &'static str,
) -> Result<Vec<crate::TradeCargoItem>, CommandParseError> {
    let mut goods = Vec::new();
    let mut tokens = tokens.iter().copied();
    while let Some(token) = tokens.next() {
        match token.to_ascii_lowercase().as_str() {
            "food" => {
                let amount = tokens
                    .next()
                    .ok_or(CommandParseError::MissingArgument("food amount"))?;
                goods.push(crate::TradeCargoItem {
                    id: crate::commands::FOOD_CARGO_KEY.to_string(),
                    is_material: false,
                    amount: parse_f32(amount, verb)?,
                });
            }
            "fodder" => {
                let amount = tokens
                    .next()
                    .ok_or(CommandParseError::MissingArgument("fodder amount"))?;
                goods.push(crate::TradeCargoItem {
                    id: crate::commands::FODDER_CARGO_KEY.to_string(),
                    is_material: false,
                    amount: parse_f32(amount, verb)?,
                });
            }
            "material" => {
                let id = tokens
                    .next()
                    .ok_or(CommandParseError::MissingArgument("material id"))?;
                let amount = tokens
                    .next()
                    .ok_or(CommandParseError::MissingArgument("material amount"))?;
                goods.push(crate::TradeCargoItem {
                    id: id.to_string(),
                    is_material: true,
                    amount: parse_f32(amount, verb)?,
                });
            }
            _ => return Err(CommandParseError::UnexpectedArgument(token.to_string())),
        }
    }
    Ok(goods)
}

/// **A treaty's terms** — `[road_rights] [hospitality] [bundle give [goods...] ask [goods...]]...`,
/// in any order, each term at most once (a bundle as often as named). An empty tail is the empty
/// term set, which the server refuses on a proposal.
/// The prefix of a pay-to-stay turn count: `turns=<n>`.
const TURNS_PREFIX: &str = "turns=";
/// The prefix of an envoy's party size: `envoy=<workers>`.
const ENVOY_PREFIX: &str = "envoy=";
/// The word that opens the goods a peace envoy carries.
const GIVE_WORD: &str = "give";
/// The word that opens the goods a stay offer pays.
const PAY_WORD: &str = "pay";

/// What a warn-off dealing verb opens with: faction, band, destination band, and the tokens after.
type DealingHead<'a> = (u32, Option<u64>, u64, Vec<&'a str>);

/// The three words every warn-off dealing verb opens with, and the tokens after them.
fn parse_dealing_head<'a>(
    parts: &mut impl Iterator<Item = &'a str>,
    verb: &'static str,
) -> Result<DealingHead<'a>, CommandParseError> {
    let faction = parts
        .next()
        .ok_or(CommandParseError::MissingArgument("faction_id"))?;
    let band = parts
        .next()
        .ok_or(CommandParseError::MissingArgument("band_id"))?;
    let destination = parts
        .next()
        .ok_or(CommandParseError::MissingArgument("destination_band_id"))?;
    Ok((
        parse_u32(faction, verb)?,
        Some(parse_u64(band, verb)?),
        parse_u64(destination, verb)?,
        parts.collect(),
    ))
}

/// Remove an `envoy=<workers>` token from anywhere in `tokens` and return its count.
fn take_envoy(
    tokens: &mut Vec<&str>,
    verb: &'static str,
) -> Result<Option<u32>, CommandParseError> {
    let Some(at) = tokens
        .iter()
        .position(|token| token.to_ascii_lowercase().starts_with(ENVOY_PREFIX))
    else {
        return Ok(None);
    };
    let token = tokens.remove(at);
    Ok(Some(parse_u32(&token[ENVOY_PREFIX.len()..], verb)?))
}

/// A source: `tile <x> <y>` or `herd <id>`. Returns it and how many tokens it used.
fn parse_source(
    tokens: &[&str],
    verb: &'static str,
) -> Result<(crate::commands::DealingSource, usize), CommandParseError> {
    use crate::commands::DealingSource;
    let kind = tokens.first().ok_or(CommandParseError::MissingArgument(
        "tile <x> <y> | herd <id>",
    ))?;
    match kind.to_ascii_lowercase().as_str() {
        "tile" => {
            let x = tokens
                .get(1)
                .ok_or(CommandParseError::MissingArgument("tile x"))?;
            let y = tokens
                .get(2)
                .ok_or(CommandParseError::MissingArgument("tile y"))?;
            Ok((
                DealingSource::Tile {
                    x: parse_u32(x, verb)?,
                    y: parse_u32(y, verb)?,
                },
                3,
            ))
        }
        "herd" => {
            let id = tokens
                .get(1)
                .ok_or(CommandParseError::MissingArgument("herd id"))?;
            Ok((
                DealingSource::Herd {
                    id: (*id).to_string(),
                },
                2,
            ))
        }
        other => Err(CommandParseError::UnexpectedArgument(other.to_string())),
    }
}

/// `pay <goods...>`: the goods a stay offer pays.
fn parse_pay(
    tokens: &[&str],
    verb: &'static str,
) -> Result<Vec<crate::TradeCargoItem>, CommandParseError> {
    match tokens.split_first() {
        Some((first, goods)) if first.eq_ignore_ascii_case(PAY_WORD) => {
            parse_goods_lines(goods, verb)
        }
        Some((extra, _)) => Err(CommandParseError::UnexpectedArgument((*extra).to_string())),
        None => Err(CommandParseError::MissingArgument("pay <goods...>")),
    }
}

/// **A source a march names after its target band**, when the next token is `tile` or `herd`: the
/// source and how many tokens it used (`0` when the tokens name none).
fn parse_optional_source(
    tokens: &[&str],
    verb: &'static str,
) -> Result<(Option<crate::commands::DealingSource>, usize), CommandParseError> {
    match tokens.first().map(|token| token.to_ascii_lowercase()) {
        Some(word) if word == "tile" || word == "herd" => {
            let (source, used) = parse_source(tokens, verb)?;
            Ok((Some(source), used))
        }
        _ => Ok((None, 0)),
    }
}

fn push_source(line: &mut String, source: &crate::commands::DealingSource) {
    match source {
        crate::commands::DealingSource::Tile { x, y } => line.push_str(&format!(" tile {x} {y}")),
        crate::commands::DealingSource::Herd { id } => line.push_str(&format!(" herd {id}")),
    }
}

fn push_envoy(line: &mut String, workers: Option<u32>) {
    if let Some(workers) = workers {
        line.push_str(&format!(" {ENVOY_PREFIX}{workers}"));
    }
}

fn parse_treaty_terms(
    tokens: &[&str],
    verb: &'static str,
) -> Result<crate::commands::TreatyTermsRequest, CommandParseError> {
    use crate::commands::{BundleRequest, TreatyTermsRequest};
    let mut terms = TreatyTermsRequest::default();
    let mut index = 0;
    while index < tokens.len() {
        match tokens[index].to_ascii_lowercase().as_str() {
            "road_rights" if !terms.road_rights => {
                terms.road_rights = true;
                index += 1;
            }
            "hospitality" if !terms.hospitality => {
                terms.hospitality = true;
                index += 1;
            }
            "bundle" => {
                // A bundle runs to the next term keyword (or the end).
                let end = tokens[index + 1..]
                    .iter()
                    .position(|token| {
                        ["bundle", "road_rights", "hospitality"]
                            .iter()
                            .any(|keyword| token.eq_ignore_ascii_case(keyword))
                    })
                    .map_or(tokens.len(), |offset| index + 1 + offset);
                let (give, ask) = parse_give_and_ask(&tokens[index + 1..end], verb)?;
                terms.bundles.push(BundleRequest { give, ask });
                index = end;
            }
            other => return Err(CommandParseError::UnexpectedArgument(other.to_string())),
        }
    }
    Ok(terms)
}

/// A treaty's terms in the words [`parse_treaty_terms`] reads back.
fn push_treaty_terms(line: &mut String, terms: &crate::commands::TreatyTermsRequest) {
    if terms.road_rights {
        line.push_str(" road_rights");
    }
    if terms.hospitality {
        line.push_str(" hospitality");
    }
    for bundle in &terms.bundles {
        line.push_str(" bundle give");
        push_goods_lines(line, &bundle.give);
        line.push_str(" ask");
        push_goods_lines(line, &bundle.ask);
    }
}

/// **The two legs of a haggle** — `give [goods...] ask [goods...]`. `give` must come first and
/// `ask` must be named; either list may be empty.
#[allow(clippy::type_complexity)] // a pair of goods lists, named at its two call sites
fn parse_give_and_ask(
    tokens: &[&str],
    verb: &'static str,
) -> Result<(Vec<crate::TradeCargoItem>, Vec<crate::TradeCargoItem>), CommandParseError> {
    let Some((first, rest)) = tokens.split_first() else {
        return Err(CommandParseError::MissingArgument("give"));
    };
    if !first.eq_ignore_ascii_case("give") {
        return Err(CommandParseError::UnexpectedArgument(first.to_string()));
    }
    let ask_at = rest
        .iter()
        .position(|token| token.eq_ignore_ascii_case("ask"))
        .ok_or(CommandParseError::MissingArgument("ask"))?;
    Ok((
        parse_goods_lines(&rest[..ask_at], verb)?,
        parse_goods_lines(&rest[ask_at + 1..], verb)?,
    ))
}
/// **A `bench_enqueue_kit` recipe is `recipe <id>`** — two tokens; this is the offset of the id
/// within the pair and the pair's width.
const KIT_RECIPE_VALUE: usize = 1;
const KIT_RECIPE_TOKENS: usize = 2;

/// The **named-token** form the kit selection uses: `kit <id>`, a name followed by its value.
///
/// That shape is the repo's existing one — `queue_espionage_mission … owner 1 target 2 tier 2` and
/// `counterintel_budget … reserve 40` both read it — rather than an invented `kit=<id>`.
///
/// **Named rather than positional because `assign_labor`'s per-role tails already carry optional
/// positionals** (`hunt <herd> [floor] <workers>`) that disambiguate by shape; another positional
/// would make one of them un-omittable. A named token slots in anywhere in the tail, so it needs no
/// ordering rule and extends cleanly.
///
/// Removes the pair from `tokens` and answers the value; `None` when the name is absent. A name with
/// nothing after it is a missing argument, not a value to shrug at.
fn take_named_token(
    tokens: &mut Vec<&str>,
    name: &'static str,
    missing: &'static str,
) -> Result<Option<String>, CommandParseError> {
    let Some(index) = tokens
        .iter()
        .position(|token| token.eq_ignore_ascii_case(name))
    else {
        return Ok(None);
    };
    if index + 1 >= tokens.len() {
        return Err(CommandParseError::MissingArgument(missing));
    }
    let value = tokens.remove(index + 1).to_string();
    tokens.remove(index);
    Ok(Some(value))
}

/// **The `take:` prefix** — how a forage crew says *which plants it carries home*
/// (`take:emmer,flax`). A prefix rather than a third positional token because the forage tail's two
/// optional tokens are already resolved by shape, and a third would be indistinguishable from a
/// commit species.
const TAKE_SELECTION_PREFIX: &str = "take:";

/// **The comma the selection's keys are separated by.** One token, so the line stays whitespace
/// delimited like every other; a `flora_config.json` species key is snake_case and never contains a
/// comma.
const TAKE_SELECTION_SEPARATOR: char = ',';

/// Lift a `<prefix><value>` token out of a role's tail, wherever it sits, and split its value on
/// [`TAKE_SELECTION_SEPARATOR`]. The [`take_named_token`] shape for a one-token form.
///
/// **A bare prefix with nothing after it yields an EMPTY selection**, which is *"take the whole
/// basket"* — the same reading as omitting the token. There is nothing to fail closed on here: an
/// unknown or absent species is judged by the sim against the tile's own basket, which this parser
/// cannot see.
fn take_prefixed_token(tokens: &mut Vec<&str>, prefix: &str) -> Vec<String> {
    // `get(..len)` rather than `len() >= len` + slice: the guard a byte length gives is a byte
    // guard, and a tail token whose prefix-length byte offset lands inside a multibyte character
    // would panic on the slice. `get` returns `None` there instead, which is the same "not this
    // token" answer an ASCII mismatch gives.
    let Some(index) = tokens.iter().position(|token| {
        token
            .get(..prefix.len())
            .is_some_and(|head| head.eq_ignore_ascii_case(prefix))
    }) else {
        return Vec::new();
    };
    let token = tokens.remove(index);
    token[prefix.len()..]
        .split(TAKE_SELECTION_SEPARATOR)
        .map(str::trim)
        .filter(|key| !key.is_empty())
        .map(str::to_string)
        .collect()
}

/// **The bare token that turns migration mode on** for a hunt row (`docs/plan_roaming_bands.md`):
/// `assign_labor <f> <band> hunt <herd> <workers> follow`.
const FOLLOW_HERD_TOKEN: &str = "follow";

/// **The bare token that sets "Leave the kill"** on a hunt row:
/// `assign_labor <f> <band> hunt <herd> 0 <workers> leave_kill`.
const LEAVE_KILL_TOKEN: &str = "leave_kill";

/// Lift a bare flag token out of a role's tail, wherever it sits; `true` when it was present.
fn take_flag_token(tokens: &mut Vec<&str>, flag: &str) -> bool {
    let Some(index) = tokens
        .iter()
        .position(|token| token.eq_ignore_ascii_case(flag))
    else {
        return false;
    };
    tokens.remove(index);
    true
}

/// The parsed source of a source-addressed verb — exactly one of the two forms is filled. A named struct
/// rather than a triple, because three `Option`s in a row are a shape a caller can mis-order.
struct BuildSourceTokens {
    target_x: Option<u32>,
    target_y: Option<u32>,
    herd_id: Option<String>,
}

/// The parsed source of a queue verb - [`BuildSourceTokens`] plus the two shapes a tile alone cannot
/// name: a working (`material`) and a branch's own source on the tile (`branch`, a road), each on the
/// tile pair.
struct SiteSourceTokens {
    tile_or_herd: BuildSourceTokens,
    material: Option<String>,
    branch: Option<String>,
}

/// The prefix of the `branch=<id>` token a `build` line may end with.
const BRANCH_TOKEN_PREFIX: &str = "branch=";

/// The lone `stop_labor` token naming the Roadwork pool (a herd id is never spelled that).
const ROADWORK_TOKEN: &str = "roadwork";

/// ⛔ **WHICH SOURCE A QUEUE VERB NAMES** (`docs/plan_site_crews.md` §2.4) - every one of them:
/// `abandon`, `unqueue`, `work_priority`. The tile-or-herd grammar
/// ([`parse_build_source`]) widened by the two sources a tile alone cannot name:
///
/// - `<x> <y> <material>` - a **working**. One hex can hold two deposits, so the material is part of
///   the key, in the position `abandon_working` / `assign_labor ... extract` carry it.
/// - `<branch> <x> <y>` - a **branch's own source on the tile**, i.e. a road (`route <x> <y>`). A
///   tile can carry a road AND a patch, so the branch is said out loud and leads; the tile pair
///   after it is what `build grade` names. The leading token is a ladder branch id, which this crate
///   cannot check: the server resolves it, and an id it does not know is refused by name.
///
/// The two three-token shapes are told apart by the first token alone: a number leads a working, a
/// word leads a branch. Every other shape falls to [`parse_build_source`], so the tile and herd
/// forms are unchanged.
fn parse_site_source(tokens: &[&str]) -> Result<SiteSourceTokens, CommandParseError> {
    if let Some(band_improvement) = parse_band_improvement_source(tokens)? {
        return Ok(band_improvement);
    }
    match tokens {
        [first, x, y] if first.parse::<u32>().is_err() => Ok(SiteSourceTokens {
            tile_or_herd: BuildSourceTokens {
                target_x: Some(parse_u32(x, "branch target_x")?),
                target_y: Some(parse_u32(y, "branch target_y")?),
                herd_id: None,
            },
            material: None,
            branch: Some(first.to_ascii_lowercase()),
        }),
        [x, y, material] => Ok(SiteSourceTokens {
            tile_or_herd: BuildSourceTokens {
                target_x: Some(parse_u32(x, "working target_x")?),
                target_y: Some(parse_u32(y, "working target_y")?),
                herd_id: None,
            },
            material: Some((*material).to_string()),
            branch: None,
        }),
        // Four or more is no shape at all - `parse_build_source`'s fail-closed rule.
        [_, _, _, extra, ..] => Err(CommandParseError::UnexpectedToken((*extra).to_string())),
        shorter => Ok(SiteSourceTokens {
            tile_or_herd: parse_build_source(shorter)?,
            material: None,
            branch: None,
        }),
    }
}

/// **A BAND IMPROVEMENT'S SOURCE** - `branch=<id>`, with the band before it where the command does
/// not already name one: `abandon <faction> <band> branch=<id>` / `unqueue <faction> <band>
/// branch=<id>`, and `branch=<id>` alone for `work_priority`,
/// whose band is the command's own. It is the `build` line's own `branch=` spelling
/// ([`BRANCH_TOKEN_PREFIX`]) and not a bare word, because a herd id is a free-form word and a lone
/// word cannot be told from one. The band rides `herd_id`, as `build rack <faction> <band>` carries
/// it; the server resolves the branch against the ladder and refuses an id that is not a band's.
/// `None` when no token carries the prefix, so every other source reads as it always has.
fn parse_band_improvement_source(
    tokens: &[&str],
) -> Result<Option<SiteSourceTokens>, CommandParseError> {
    let Some(at) = tokens
        .iter()
        .position(|token| token.starts_with(BRANCH_TOKEN_PREFIX))
    else {
        return Ok(None);
    };
    let id = &tokens[at][BRANCH_TOKEN_PREFIX.len()..];
    if id.is_empty() {
        return Err(CommandParseError::UnexpectedToken(tokens[at].to_string()));
    }
    let band = match (at, tokens) {
        (0, [_]) => None,
        (1, [band, _]) => Some(parse_u64(band, "band improvement band")?.to_string()),
        _ => {
            let stray = tokens
                .iter()
                .enumerate()
                .find(|(index, _)| *index != at)
                .map_or(tokens[at], |(_, token)| *token);
            return Err(CommandParseError::UnexpectedToken(stray.to_string()));
        }
    };
    Ok(Some(SiteSourceTokens {
        tile_or_herd: BuildSourceTokens {
            target_x: None,
            target_y: None,
            herd_id: band,
        },
        material: None,
        branch: Some(id.to_ascii_lowercase()),
    }))
}

/// What `build <verb> <faction>` is followed by, read by token shape.
struct BuildRungTokens {
    band_id: Option<u64>,
    target_x: Option<u32>,
    target_y: Option<u32>,
    herd_id: Option<String>,
    material: Option<String>,
    branch: Option<String>,
}

/// ⛔ **READ A `build` LINE'S SOURCE WITHOUT THE LADDER.** The grammar is `[band] <source>
/// [branch=<id>]` and it is disambiguated by the **leading run of numbers**, because this crate
/// cannot know which verbs are road verbs:
///
/// | numbers, then | meaning |
/// | --- | --- |
/// | 2, nothing | a tile |
/// | 2, one word | a tile and a working's material |
/// | 3, nothing | a band, then a tile |
/// | 3, one word | a band, a tile and a material |
/// | 0 or 1, nothing more | a herd id (a bare number is a herd id too) |
/// | 1, one word | a band, then a herd |
///
/// A band the verb's source kind refuses, or one it needs and does not get, is the **server's** to
/// reject with a typed event - this function only says what was written. A trailing `branch=<id>`
/// names the ladder branch for a verb two branches could claim.
fn parse_build_rung_tail(tokens: &[&str]) -> Result<BuildRungTokens, CommandParseError> {
    let mut branch = None;
    let mut rest: Vec<&str> = Vec::with_capacity(tokens.len());
    for token in tokens {
        match token.strip_prefix(BRANCH_TOKEN_PREFIX) {
            Some(id) if branch.is_none() && !id.is_empty() => {
                branch = Some(id.to_ascii_lowercase());
            }
            Some(_) => return Err(CommandParseError::UnexpectedToken((*token).to_string())),
            None => rest.push(*token),
        }
    }
    let numbers = rest
        .iter()
        .take_while(|token| token.parse::<u64>().is_ok())
        .count();
    let mut out = BuildRungTokens {
        band_id: None,
        target_x: None,
        target_y: None,
        herd_id: None,
        material: None,
        branch,
    };
    match (numbers, rest.as_slice()) {
        (_, []) => return Err(CommandParseError::MissingArgument("source")),
        (0 | 1, [herd]) => out.herd_id = Some((*herd).to_string()),
        (1, [band, herd]) => {
            out.band_id = Some(parse_u64(band, "build band")?);
            out.herd_id = Some((*herd).to_string());
        }
        (2, [x, y]) => {
            out.target_x = Some(parse_u32(x, "build target_x")?);
            out.target_y = Some(parse_u32(y, "build target_y")?);
        }
        (2, [x, y, material]) => {
            out.target_x = Some(parse_u32(x, "build target_x")?);
            out.target_y = Some(parse_u32(y, "build target_y")?);
            out.material = Some((*material).to_string());
        }
        (3, [band, x, y]) => {
            out.band_id = Some(parse_u64(band, "build band")?);
            out.target_x = Some(parse_u32(x, "build target_x")?);
            out.target_y = Some(parse_u32(y, "build target_y")?);
        }
        (3, [band, x, y, material]) => {
            out.band_id = Some(parse_u64(band, "build band")?);
            out.target_x = Some(parse_u32(x, "build target_x")?);
            out.target_y = Some(parse_u32(y, "build target_y")?);
            out.material = Some((*material).to_string());
        }
        // Anything else is no shape - fail closed rather than guess which source was meant.
        (_, [_, extra, ..]) => {
            return Err(CommandParseError::UnexpectedToken((*extra).to_string()))
        }
        (_, [only]) => return Err(CommandParseError::UnexpectedToken((*only).to_string())),
    }
    Ok(out)
}

/// **WHICH SOURCE A SOURCE-ADDRESSED VERB NAMES** — two integer tokens are a **tile**, one token is a
/// **herd id** (`docs/plan_standing_upkeep.md` §2.5's three queue commands share one grammar).
///
/// **The tile form is tested first**, and that is what makes the two shapes distinguishable rather
/// than a guess: a herd id is free-form, so a one-token tail can only be a herd, and a two-token
/// tail can only be a tile — a herd id containing a space is not expressible on this line anyway.
///
/// Returns a [`BuildSourceTokens`] with exactly one form filled.
fn parse_build_source(tokens: &[&str]) -> Result<BuildSourceTokens, CommandParseError> {
    match tokens {
        [herd] => Ok(BuildSourceTokens {
            target_x: None,
            target_y: None,
            herd_id: Some((*herd).to_string()),
        }),
        [x, y] => Ok(BuildSourceTokens {
            target_x: Some(parse_u32(x, "target_x")?),
            target_y: Some(parse_u32(y, "target_y")?),
            herd_id: None,
        }),
        [] => Err(CommandParseError::MissingArgument("source")),
        // Three or more is neither shape. Failing closed rather than taking the first two is the
        // `cancel_order` rule: guessing which source the player meant is how a destructive verb
        // lands on the wrong one.
        [_, _, extra, ..] => Err(CommandParseError::UnexpectedToken((*extra).to_string())),
    }
}

/// **The `key=` tokens a march takes after its target**, in any order: `food=<turns>` (only when
/// `food_allowed`) and `muster=<x>,<y>`. A repeated or unknown token is refused.
/// `at=<x>,<y>`, `band=<id>` or `with=<unit>`.
fn parse_headquarters_target(token: &str) -> Result<HeadquartersTarget, CommandParseError> {
    let unexpected = || CommandParseError::UnexpectedToken(token.to_string());
    let (key, value) = token.split_once('=').ok_or_else(unexpected)?;
    Ok(match key {
        "at" => {
            let (x, y) = value.split_once(',').ok_or_else(unexpected)?;
            HeadquartersTarget::At {
                x: parse_u32(x, "unit_headquarters x")?,
                y: parse_u32(y, "unit_headquarters y")?,
            }
        }
        "band" => HeadquartersTarget::Band(parse_u64(value, "unit_headquarters band")?),
        "with" => HeadquartersTarget::With(parse_u64(value, "unit_headquarters unit")?),
        _ => return Err(unexpected()),
    })
}

#[allow(clippy::type_complexity)]
fn parse_march_tokens<'a>(
    parts: &mut impl Iterator<Item = &'a str>,
    food_allowed: bool,
) -> Result<(Option<u32>, Option<(u32, u32)>), CommandParseError> {
    let mut food_turns = None;
    let mut muster = None;
    for token in parts {
        let unexpected = || CommandParseError::UnexpectedToken(token.to_string());
        let (key, value) = token.split_once('=').ok_or_else(unexpected)?;
        match key.to_ascii_lowercase().as_str() {
            UNIT_KEY_FOOD if food_allowed && food_turns.is_none() => {
                food_turns = Some(parse_u32(value, "unit_march food")?);
            }
            UNIT_KEY_MUSTER if muster.is_none() => {
                let (x, y) = value.split_once(',').ok_or_else(unexpected)?;
                muster = Some((parse_u32(x, "muster x")?, parse_u32(y, "muster y")?));
            }
            _ => return Err(unexpected()),
        }
    }
    Ok((food_turns, muster))
}

/// Append ` muster=<x>,<y>` to a rendered march line when the order gathers first.
fn push_muster_token(line: &mut String, muster: Option<(u32, u32)>) {
    if let Some((x, y)) = muster {
        line.push_str(&format!(" {UNIT_KEY_MUSTER}={x},{y}"));
    }
}

/// The next whitespace token, or the missing-argument error naming it.
fn next_arg<'a>(
    parts: &mut impl Iterator<Item = &'a str>,
    name: &'static str,
) -> Result<&'a str, CommandParseError> {
    parts.next().ok_or(CommandParseError::MissingArgument(name))
}

fn parse_u32(value: &str, context: &'static str) -> Result<u32, CommandParseError> {
    value
        .parse::<u32>()
        .map_err(|source| CommandParseError::InvalidInteger {
            value: value.to_string(),
            context,
            source,
        })
}

fn parse_u64(value: &str, context: &'static str) -> Result<u64, CommandParseError> {
    value
        .parse::<u64>()
        .map_err(|source| CommandParseError::InvalidInteger {
            value: value.to_string(),
            context,
            source,
        })
}

fn parse_u8(value: &str, context: &'static str) -> Result<u8, CommandParseError> {
    value
        .parse::<u8>()
        .map_err(|source| CommandParseError::InvalidInteger {
            value: value.to_string(),
            context,
            source,
        })
}

fn parse_f32(value: &str, context: &'static str) -> Result<f32, CommandParseError> {
    reject_retired_stance(value)?;
    value
        .parse::<f32>()
        .map_err(|source| CommandParseError::InvalidFloat {
            value: value.to_string(),
            context,
            source,
        })
}

/// The four harvest stances the escapement floor replaced, refused **by name** wherever a floor is
/// read (`docs/plan_harvest_floor.md` §8.2).
///
/// A stale client is the reason this exists rather than letting the token fall through. On a hunt it
/// would fail anyway as a bad float, but on a forage assignment `sustain` sits in a position where a
/// **species key** is also legal, so it would be read as a crop selection — rejected downstream by
/// `validate_species_selection`, but reported as a plant that does not exist rather than as a
/// grammar that moved. One retired-token check makes both paths name the actual mistake.
///
/// The list is spelled out rather than read off an enum because `sim_runtime` cannot
/// depend on `core_sim`, and because it must outlive the type: these strings stay refused after the
/// enum is deleted, which is precisely when a stale client is most likely to still be sending them.
fn reject_retired_stance(value: &str) -> Result<(), CommandParseError> {
    const RETIRED_STANCES: [&str; 4] = ["sustain", "surplus", "deplete", "eradicate"];
    if RETIRED_STANCES.contains(&value.to_ascii_lowercase().as_str()) {
        return Err(CommandParseError::RetiredStanceToken(value.to_string()));
    }
    Ok(())
}

fn parse_bool(value: &str, context: &'static str) -> Result<bool, CommandParseError> {
    match value.to_ascii_lowercase().as_str() {
        "true" | "t" | "yes" | "y" | "1" | "on" => Ok(true),
        "false" | "f" | "no" | "n" | "0" | "off" => Ok(false),
        other => Err(CommandParseError::InvalidBoolean {
            value: other.to_string(),
            context,
        }),
    }
}

fn parse_security_policy(token: &str) -> Result<SecurityPolicyKind, CommandParseError> {
    match token.to_ascii_lowercase().as_str() {
        "lenient" | "light" | "open" => Ok(SecurityPolicyKind::Lenient),
        "standard" | "baseline" | "normal" => Ok(SecurityPolicyKind::Standard),
        "hardened" | "secure" | "fortified" => Ok(SecurityPolicyKind::Hardened),
        "crisis" | "panic" | "lockdown" => Ok(SecurityPolicyKind::Crisis),
        other => Err(CommandParseError::InvalidSecurityPolicy(other.to_string())),
    }
}

/// **A command as one line of this grammar** — the inverse of [`parse_command_line`] for the verbs a
/// player process emits (`assign_labor` with the forage / hunt / pool roles, `move_band`,
/// `split_band`, `order`), so a line reads exactly as an operator would type it and parses back to
/// the payload it was rendered from (a unit test holds every rendered verb to that). It is the one
/// renderer both sides of the wire share: `sim_ai` writes it into `decisions.jsonl`
/// (`commands_text`), and the server writes it into a run record's `commands.jsonl` for every
/// command a seat sent. Any other verb falls back to its `Debug` form, which is readable and
/// deliberately does not parse.
/// A switch as the grammar spells it.
fn on_off(on: bool) -> &'static str {
    if on {
        "on"
    } else {
        "off"
    }
}

pub fn render_command_line(payload: &CommandPayload) -> String {
    match payload {
        CommandPayload::AssignLabor {
            faction_id,
            band_id,
            role,
            workers,
            target_x,
            target_y,
            fauna_id,
            floor,
            species,
            kit_id,
            take_species,
            move_with_herd,
            leave_kill,
            ..
        } => {
            let band = band_id.map_or_else(|| NO_BAND.to_owned(), |band| band.to_string());
            let mut line = format!("assign_labor {faction_id} {band} {role}");
            if let (Some(x), Some(y)) = (target_x, target_y) {
                line.push_str(&format!(" {x} {y}"));
            }
            if let Some(herd) = fauna_id {
                line.push_str(&format!(" {herd}"));
            }
            if let Some(floor) = floor {
                line.push_str(&format!(" {floor}"));
            }
            if let Some(species) = species {
                line.push_str(&format!(" {species}"));
            }
            if !take_species.is_empty() {
                line.push_str(&format!(
                    " {TAKE_SELECTION_PREFIX}{}",
                    take_species
                        .iter()
                        .map(String::as_str)
                        .collect::<Vec<_>>()
                        .join(&TAKE_SELECTION_SEPARATOR.to_string())
                ));
            }
            line.push_str(&format!(" {workers}"));
            if let Some(kit) = kit_id {
                line.push_str(&format!(" kit {kit}"));
            }
            if *move_with_herd {
                line.push_str(&format!(" {FOLLOW_HERD_TOKEN}"));
            }
            if *leave_kill {
                line.push_str(&format!(" {LEAVE_KILL_TOKEN}"));
            }
            line
        }
        // **`stop_labor` in the parser's own source shapes** (#871): `roadwork`, `branch=<id>` (a band
        // improvement, the band riding `herd_id` ahead of it where it is named), `<branch> x y`, `x y
        // material`, `x y` or a herd id - the exact inverse of the `stop_labor` arm of
        // [`parse_command_line`], so the run records read it as an operator would type it.
        CommandPayload::StopLabor {
            faction_id,
            band_id,
            target_x,
            target_y,
            herd_id,
            material,
            branch,
            roadwork,
        } => {
            let mut line = format!("stop_labor {faction_id} {band_id}");
            let tile = target_x.zip(*target_y);
            if *roadwork {
                line.push_str(&format!(" {ROADWORK_TOKEN}"));
            } else if let (Some(branch), Some((x, y))) = (branch, tile) {
                line.push_str(&format!(" {branch} {x} {y}"));
            } else if let Some(branch) = branch {
                if let Some(band) = herd_id {
                    line.push_str(&format!(" {band}"));
                }
                line.push_str(&format!(" {BRANCH_TOKEN_PREFIX}{branch}"));
            } else if let Some((x, y)) = tile {
                line.push_str(&format!(" {x} {y}"));
                if let Some(material) = material {
                    line.push_str(&format!(" {material}"));
                }
            } else if let Some(herd) = herd_id {
                line.push_str(&format!(" {herd}"));
            }
            line
        }
        CommandPayload::TribeOrder {
            faction_id,
            band_id,
            action,
        } => match action {
            TribeOrderAction::Work {
                branch,
                x,
                y,
                target_rung,
                priority,
            } => {
                let mut line = format!("tribe_work {faction_id} {band_id} {branch} {x} {y}");
                if let Some(rung) = target_rung {
                    line.push_str(&format!(" {rung}"));
                }
                if let Some(priority) = priority {
                    line.push_str(&format!(" {priority}"));
                }
                line
            }
            TribeOrderAction::StopWork { branch, x, y } => {
                format!("tribe_work {faction_id} {band_id} stop {branch} {x} {y}")
            }
            TribeOrderAction::Levy { level } => {
                format!("tribe_levy {faction_id} {band_id} {level}")
            }
            TribeOrderAction::Scout { range } => {
                format!("tribe_scout {faction_id} {band_id} {range}")
            }
            TribeOrderAction::ApproveProposal { key } => {
                format!("tribe_proposal {faction_id} {band_id} approve {key}")
            }
            TribeOrderAction::DeferProposal { key } => {
                format!("tribe_proposal {faction_id} {band_id} defer {key}")
            }
            TribeOrderAction::Rename { name } => {
                format!("tribe_rename {faction_id} {band_id} {name}")
            }
        },
        CommandPayload::CityOrder {
            faction_id,
            band_id,
            action,
        } => match action {
            CityOrderAction::Focus { focus } => {
                format!("city_focus {faction_id} {band_id} {focus}")
            }
            CityOrderAction::Join => format!("city_join {faction_id} {band_id}"),
        },
        CommandPayload::AssignLeader {
            faction_id,
            leader_id,
            target,
            fill,
        } => {
            let post = match target {
                LeaderPostTarget::Band(band) => format!("band={band}"),
                LeaderPostTarget::Tribe(tribe) => format!("tribe={tribe}"),
                LeaderPostTarget::Unit(unit) => format!("unit={unit}"),
                LeaderPostTarget::Pool => "pool".to_string(),
            };
            let mut line = format!("assign_leader {faction_id} {leader_id} {post}");
            if let Some(fill) = fill {
                line.push_str(&format!(" fill={fill}"));
            }
            line
        }
        CommandPayload::ApproveProposal {
            faction_id,
            band_id,
        } => format!("approve_proposal {faction_id} {band_id}"),
        CommandPayload::SupplyMove {
            faction_id,
            from_band,
            to_band,
            good,
            amount,
            store,
        } => match store {
            Some(store) => format!(
                "supply_move {faction_id} {SUPPLY_MOVE_STORE_TOKEN} {} {} {} {to_band} {good} {amount}",
                store.x, store.y, store.branch
            ),
            None => format!("supply_move {faction_id} {from_band} {to_band} {good} {amount}"),
        },
        CommandPayload::SupplyFill {
            faction_id,
            to_band,
            good,
        } => match good {
            Some(good) => format!("supply_fill {faction_id} {to_band} {good}"),
            None => format!("supply_fill {faction_id} {to_band}"),
        },
        CommandPayload::SupplyNotNow {
            faction_id,
            band_id,
            good,
        } => format!("supply_not_now {faction_id} {band_id} {good}"),
        CommandPayload::BandGoal {
            faction_id,
            band_id,
            good,
            value,
        } => format!("band_goal {faction_id} {band_id} {good} {value}"),
        CommandPayload::StoreGoal {
            faction_id,
            x,
            y,
            branch,
            good,
            value,
        } => match value {
            Some(value) => format!("store_goal {faction_id} {x} {y} {branch} {good} {value}"),
            None => format!(
                "store_goal {faction_id} {x} {y} {branch} {good} {STORE_GOAL_CLEAR_TOKEN}"
            ),
        },
        CommandPayload::DeferProposal {
            faction_id,
            band_id,
            build_key,
        } => format!("defer_proposal {faction_id} {band_id} {build_key}"),
        CommandPayload::BandOrder {
            faction_id,
            band_id,
            kind,
            action,
            row,
        } => {
            let row = match row {
                Some(BandOrderRow::Tile { x, y }) => format!(" {x} {y}"),
                Some(BandOrderRow::Herd { id }) => format!(" {id}"),
                None => String::new(),
            };
            match action {
                BandOrderAction::Set { target, priority } => {
                    format!("band_order {faction_id} {band_id} {kind} set {target} {priority}")
                }
                BandOrderAction::Release => {
                    format!("band_order {faction_id} {band_id} {kind} release{row}")
                }
                BandOrderAction::Claim => {
                    format!("band_order {faction_id} {band_id} {kind} claim{row}")
                }
            }
        }
        CommandPayload::MoveBand {
            faction_id,
            band_id,
            target_x,
            target_y,
        } => {
            let band = band_id.map_or_else(|| NO_BAND.to_owned(), |band| band.to_string());
            format!("move_band {faction_id} {band} {target_x} {target_y}")
        }
        CommandPayload::SetStartingLoadout {
            faction_id,
            band_id,
            kits,
            materials,
        } => {
            let mut line = format!("set_starting_loadout {faction_id} {band_id}");
            for kit in kits {
                line.push_str(&format!(" kit {} {}", kit.kit_id, kit.count));
            }
            for material in materials {
                line.push_str(&format!(
                    " material {} {}",
                    material.material_id, material.units
                ));
            }
            line
        }
        CommandPayload::SplitBand {
            faction_id,
            band_id,
            workers,
        } => {
            let band = band_id.map_or_else(|| NO_BAND.to_owned(), |band| band.to_string());
            format!("split_band {faction_id} {band} {workers}")
        }
        CommandPayload::WarriorSettings {
            faction_id,
            band_id,
            defence_share,
            militia,
            pursue,
            front,
        } => {
            let mut line = format!("warrior_settings {faction_id} {band_id}");
            if let Some(share) = defence_share {
                line.push_str(&format!(" {WARRIOR_KEY_DEFENCE}={share}"));
            }
            if let Some(count) = militia {
                line.push_str(&format!(" {WARRIOR_KEY_MILITIA}={count}"));
            }
            if let Some(on) = pursue {
                line.push_str(&format!(" {BATTLE_KEY_PURSUE}={}", on_off(*on)));
            }
            if let Some(front) = front {
                line.push_str(&format!(" {BATTLE_KEY_FRONT}={front}"));
            }
            line
        }
        CommandPayload::UnitOrder { faction_id, action } => match action {
            UnitOrderAction::New { parent } => format!("unit_new {faction_id} {parent}"),
            UnitOrderAction::WarParty {
                band_id,
                count,
                target_band,
                target_unit,
                food_turns,
                source,
            } => {
                let mut line = if *target_unit != 0 {
                    format!(
                        "war_party {faction_id} {band_id} {count} {UNIT_KEY_UNIT}={target_unit}"
                    )
                } else {
                    format!("war_party {faction_id} {band_id} {count} {target_band}")
                };
                if let Some(source) = source {
                    push_source(&mut line, source);
                }
                if let Some(turns) = food_turns {
                    line.push_str(&format!(" {UNIT_KEY_FOOD}={turns}"));
                }
                line
            }
            UnitOrderAction::Resize { unit, warriors } => {
                format!("unit_resize {faction_id} {unit} {warriors}")
            }
            UnitOrderAction::Disband { unit } => format!("unit_disband {faction_id} {unit}"),
            UnitOrderAction::Rename { unit, name } => {
                format!("unit_rename {faction_id} {unit} {name}")
                    .trim_end()
                    .to_string()
            }
            UnitOrderAction::Orders {
                unit,
                follow,
                defence_share,
                front,
                pursue,
            } => {
                let mut line = format!("unit_orders {faction_id} {unit}");
                if *follow {
                    line.push_str(&format!(" {UNIT_WORD_FOLLOW}"));
                }
                if let Some(share) = defence_share {
                    line.push_str(&format!(" {WARRIOR_KEY_DEFENCE}={share}"));
                }
                if let Some(front) = front {
                    line.push_str(&format!(" {BATTLE_KEY_FRONT}={front}"));
                }
                if let Some(on) = pursue {
                    line.push_str(&format!(" {BATTLE_KEY_PURSUE}={}", on_off(*on)));
                }
                line
            }
            UnitOrderAction::Request { unit, item, count } => {
                let count = count.map_or_else(|| UNIT_WORD_DEFAULT.to_string(), |n| n.to_string());
                format!("unit_request {faction_id} {unit} {item} {count}")
            }
            UnitOrderAction::Move { unit, parent } => {
                format!("unit_move {faction_id} {unit} {parent}")
            }
            UnitOrderAction::Station { unit, band } => {
                format!("unit_station {faction_id} {unit} {band}")
            }
            UnitOrderAction::Headquarters { unit, target } => {
                let target = match target {
                    HeadquartersTarget::At { x, y } => format!("at={x},{y}"),
                    HeadquartersTarget::Band(band) => format!("band={band}"),
                    HeadquartersTarget::With(other) => format!("with={other}"),
                };
                format!("unit_headquarters {faction_id} {unit} {target}")
            }
            UnitOrderAction::March {
                unit,
                target_band,
                food_turns,
                muster,
                source,
            } => {
                let mut line = format!("unit_march {faction_id} {unit} {target_band}");
                if let Some(source) = source {
                    push_source(&mut line, source);
                }
                if let Some(turns) = food_turns {
                    line.push_str(&format!(" {UNIT_KEY_FOOD}={turns}"));
                }
                push_muster_token(&mut line, *muster);
                line
            }
            UnitOrderAction::Attack {
                unit,
                enemy_unit,
                muster,
            } => {
                let mut line = format!("unit_attack {faction_id} {unit} {enemy_unit}");
                push_muster_token(&mut line, *muster);
                line
            }
            UnitOrderAction::MusterAdd { x, y, name } => {
                format!("muster_add {faction_id} {x} {y} {name}")
            }
            UnitOrderAction::MusterRename { id, name } => {
                format!("muster_rename {faction_id} {id} {name}")
            }
            UnitOrderAction::MusterRemove { id } => format!("muster_remove {faction_id} {id}"),
            UnitOrderAction::MusterDefault { id } => {
                let word = id.map_or_else(|| MUSTER_WORD_NONE.to_string(), |id| id.to_string());
                format!("muster_default {faction_id} {word}")
            }
            UnitOrderAction::Recall { unit } => format!("unit_recall {faction_id} {unit}"),
            UnitOrderAction::Victory { unit, order } => {
                format!("unit_victory {faction_id} {unit} {order}")
            }
            UnitOrderAction::Source { unit, order, band } => {
                let mut line = format!("unit_source {faction_id} {unit} {order}");
                if let Some(band) = band {
                    line.push_str(&format!(" {UNIT_KEY_BAND}={band}"));
                }
                line
            }
        },
        CommandPayload::BattleOrder {
            faction_id,
            band_id,
            group,
            order,
            pursue,
            front,
            unit,
        } => {
            let group = match unit {
                Some(unit) => format!("{group}={unit}"),
                None => group.clone(),
            };
            let mut line = format!("battle_order {faction_id} {band_id} {group} {order}");
            if let Some(on) = pursue {
                line.push_str(&format!(" {BATTLE_KEY_PURSUE}={}", on_off(*on)));
            }
            if let Some(front) = front {
                line.push_str(&format!(" {BATTLE_KEY_FRONT}={front}"));
            }
            line
        }
        CommandPayload::Orders {
            faction_id,
            directive,
        } => {
            let directive = match directive {
                OrdersDirective::Ready => ORDERS_READY_TOKEN,
            };
            format!("{ORDERS_VERB} {faction_id} {directive}")
        }
        CommandPayload::AnswerDealing {
            faction,
            dealing_id,
            reply,
        } => {
            let mut line = format!("answer_dealing {faction} {dealing_id}");
            match reply {
                DealingReply::Accept { returned } => {
                    line.push_str(" accept");
                    push_goods_lines(&mut line, returned);
                }
                DealingReply::Refuse => line.push_str(" refuse"),
                DealingReply::Counter { give, ask } => {
                    line.push_str(" counter give");
                    push_goods_lines(&mut line, give);
                    line.push_str(" ask");
                    push_goods_lines(&mut line, ask);
                }
                DealingReply::CounterTerms { terms } => {
                    line.push_str(" counter");
                    push_treaty_terms(&mut line, terms);
                }
                DealingReply::CounterStay { turns, pay } => {
                    line.push_str(&format!(" counter {TURNS_PREFIX}{turns} {PAY_WORD}"));
                    push_goods_lines(&mut line, pay);
                }
            }
            line
        }
        CommandPayload::ProposeTreaty {
            faction_id,
            band_id,
            destination_band_id,
            terms,
        } => {
            let band = band_id.map_or_else(|| NO_BAND.to_owned(), |band| band.to_string());
            let mut line = format!("propose_treaty {faction_id} {band} {destination_band_id}");
            push_treaty_terms(&mut line, terms);
            line
        }
        CommandPayload::SendEnvoy {
            faction_id,
            band_id,
            party_workers,
            destination_band_id,
            terms,
        } => {
            let band = band_id.map_or_else(|| NO_BAND.to_owned(), |band| band.to_string());
            let mut line =
                format!("send_envoy {faction_id} {band} {party_workers} {destination_band_id}");
            push_treaty_terms(&mut line, terms);
            line
        }
        CommandPayload::EndTreaty {
            faction,
            other_faction,
        } => format!("end_treaty {faction} {other_faction}"),
        CommandPayload::DemandLeave {
            faction_id,
            band_id,
            destination_band_id,
            source,
            envoy_workers,
        } => {
            let band = band_id.map_or_else(|| NO_BAND.to_owned(), |band| band.to_string());
            let mut line = format!("demand_leave {faction_id} {band} {destination_band_id}");
            push_source(&mut line, source);
            push_envoy(&mut line, *envoy_workers);
            line
        }
        CommandPayload::OfferStay {
            faction_id,
            band_id,
            destination_band_id,
            source,
            turns,
            pay,
            envoy_workers,
        } => {
            let band = band_id.map_or_else(|| NO_BAND.to_owned(), |band| band.to_string());
            let mut line = format!("offer_stay {faction_id} {band} {destination_band_id}");
            push_source(&mut line, source);
            line.push_str(&format!(" {TURNS_PREFIX}{turns} {PAY_WORD}"));
            push_goods_lines(&mut line, pay);
            push_envoy(&mut line, *envoy_workers);
            line
        }
        CommandPayload::ProposePeace {
            faction_id,
            band_id,
            destination_band_id,
            envoy_workers,
            give,
        } => {
            let band = band_id.map_or_else(|| NO_BAND.to_owned(), |band| band.to_string());
            let mut line = format!("propose_peace {faction_id} {band} {destination_band_id}");
            push_envoy(&mut line, *envoy_workers);
            if !give.is_empty() {
                line.push_str(&format!(" {GIVE_WORD}"));
                push_goods_lines(&mut line, give);
            }
            line
        }
        CommandPayload::BenchAuto {
            faction_id,
            band_id,
            enabled,
        } => format!(
            "bench_auto {faction_id} {band_id} {}",
            if *enabled { "on" } else { "off" }
        ),
        CommandPayload::BenchAutoSkip {
            faction_id,
            band_id,
        } => format!("bench_auto_skip {faction_id} {band_id}"),
        other => format!("{other:?}"),
    }
}

/// A cargo list in the words [`parse_command_line`] reads back: `food <a>`, `fodder <a>`,
/// `material <id> <a>`, in the order given.
fn push_goods_lines(line: &mut String, goods: &[crate::TradeCargoItem]) {
    for item in goods {
        if item.is_material {
            line.push_str(&format!(" material {} {}", item.id, item.amount));
        } else if item.id == crate::commands::FODDER_CARGO_KEY {
            line.push_str(&format!(" fodder {}", item.amount));
        } else {
            line.push_str(&format!(" food {}", item.amount));
        }
    }
}

/// **A rendered line's verb**: its first token — the grammar verb for a rendered command, the
/// variant name for one that fell back to `Debug` (`Resync`, `Turn { steps: 1 }`), so a record can
/// be grouped by verb without re-parsing the line.
pub fn command_line_verb(line: &str) -> &str {
    line.split_whitespace().next().unwrap_or_default()
}

/// The `request_id` a verb parsed from text carries. A text line has no way to name one, so the
/// SENDER (`cargo xtask command`) stamps its own before it sends; a reply is correlated on that.
pub const TEXT_VERB_REQUEST_ID: u64 = 0;

/// What a rendered line shows where the payload named no band — the grammar has no token for it,
/// so the line is readable and deliberately does not parse.
const NO_BAND: &str = "<no band>";
/// The orders verb and its one directive, as [`parse_command_line`] reads them.
pub const ORDERS_VERB: &str = "order";
const ORDERS_READY_TOKEN: &str = "ready";

#[cfg(test)]
mod tests {
    use super::*;
    use crate::commands::{TradeCargoItem, FODDER_CARGO_KEY, FOOD_CARGO_KEY};

    #[test]
    fn load_scenario_parses_its_path_and_refuses_none() {
        assert_eq!(
            parse_command_line("load_scenario /tmp/a b/c.json").unwrap(),
            CommandPayload::LoadScenario {
                request_id: TEXT_VERB_REQUEST_ID,
                path: "/tmp/a b/c.json".to_string(),
            }
        );
        assert!(matches!(
            parse_command_line("load_scenario"),
            Err(CommandParseError::MissingArgument("path"))
        ));
    }

    #[test]
    fn the_scenario_editor_verbs_parse() {
        assert_eq!(
            parse_command_line("list_scenarios").unwrap(),
            CommandPayload::ListScenarios {
                request_id: TEXT_VERB_REQUEST_ID
            }
        );
        assert_eq!(
            parse_command_line("read_scenario core_sim/scenarios/a.json").unwrap(),
            CommandPayload::ReadScenario {
                request_id: TEXT_VERB_REQUEST_ID,
                path: "core_sim/scenarios/a.json".to_string(),
            }
        );
        assert!(matches!(
            parse_command_line("read_scenario"),
            Err(CommandParseError::MissingArgument("path"))
        ));
    }

    #[test]
    fn parse_follow_herd_optional_args() {
        // Bare: no policy, no band.
        assert_eq!(
            parse_command_line("follow_herd 0 game_deer_07").unwrap(),
            CommandPayload::FollowHerd {
                faction_id: 0,
                herd_id: "game_deer_07".to_string(),
                policy: None,
                band_id: None,
            }
        );
        // Policy word only.
        assert_eq!(
            parse_command_line("follow_herd 0 game_deer_07 surplus").unwrap(),
            CommandPayload::FollowHerd {
                faction_id: 0,
                herd_id: "game_deer_07".to_string(),
                policy: Some("surplus".to_string()),
                band_id: None,
            }
        );
        // Lone numeric 3rd token = band id (policy omitted).
        assert_eq!(
            parse_command_line("follow_herd 0 game_deer_07 904").unwrap(),
            CommandPayload::FollowHerd {
                faction_id: 0,
                herd_id: "game_deer_07".to_string(),
                policy: None,
                band_id: Some(904),
            }
        );
        // Both: policy then band.
        assert_eq!(
            parse_command_line("follow_herd 0 game_deer_07 eradicate 904").unwrap(),
            CommandPayload::FollowHerd {
                faction_id: 0,
                herd_id: "game_deer_07".to_string(),
                policy: Some("eradicate".to_string()),
                band_id: Some(904),
            }
        );
    }

    /// **A shipment's manifest is a NAMED, REPEATABLE tail**, and everything outside it is refused.
    ///
    /// A shipment has no fixed arity — it is a list of lines — and a positional list could not say
    /// which of two namespaces an id belongs to (`provisions` is a commodity key, `hide` is a
    /// material id, and the two tables are authored independently). So the grammar is `food
    /// <amount>` / `fodder <amount>` / `material <id> <amount>` repeated, plus the `kit <id>` pair
    /// every party verb takes, and any other token is a misunderstanding of the verb rather than a
    /// value to ignore.
    ///
    /// **THREE ACCOUNTS, THREE NAMES.** Food and fodder are separate commodity lines rather than one
    /// `commodity <key> <amount>` pair, because the player names the good and the parser names the
    /// key: the two stores never convert, so the grammar that loads them must not let a typo turn a
    /// band's bread into the hay its animals eat.
    #[test]
    fn parse_send_trade_expedition_reads_a_repeated_manifest_and_refuses_anything_else() {
        assert_eq!(
            parse_command_line("send_trade_expedition 0 7 4 12 food 5.5").unwrap(),
            CommandPayload::SendTradeExpedition {
                faction_id: 0,
                band_id: Some(7),
                party_workers: 4,
                destination_band_id: 12,
                cargo: vec![TradeCargoItem {
                    id: FOOD_CARGO_KEY.to_string(),
                    is_material: false,
                    amount: 5.5,
                }],
                kit_id: None,
                offer: false,
            }
        );
        // `offer` rides anywhere in the tail; `gift` is the default spelled out; both together, or
        // either twice, contradict the order.
        assert!(matches!(
            parse_command_line("send_trade_expedition 0 7 4 12 offer food 5"),
            Ok(CommandPayload::SendTradeExpedition { offer: true, .. })
        ));
        assert!(matches!(
            parse_command_line("send_trade_expedition 0 7 4 12 food 5 gift"),
            Ok(CommandPayload::SendTradeExpedition { offer: false, .. })
        ));
        assert!(matches!(
            parse_command_line("send_trade_expedition 0 7 4 12 offer gift food 5"),
            Err(CommandParseError::UnexpectedArgument(_))
        ));
        assert!(matches!(
            parse_command_line("send_trade_expedition 0 7 4 12 offer offer food 5"),
            Err(CommandParseError::UnexpectedArgument(_))
        ));
        // A hay line reads exactly like a food line, and lands on its OWN commodity key.
        assert_eq!(
            parse_command_line("send_trade_expedition 0 7 4 12 fodder 9").unwrap(),
            CommandPayload::SendTradeExpedition {
                faction_id: 0,
                band_id: Some(7),
                party_workers: 4,
                destination_band_id: 12,
                cargo: vec![TradeCargoItem {
                    id: FODDER_CARGO_KEY.to_string(),
                    is_material: false,
                    amount: 9.0,
                }],
                kit_id: None,
                offer: false,
            }
        );
        // Several lines, in the order the player named them, with the kit anywhere in the tail —
        // and all THREE accounts in one manifest, interleaved, because nothing about the grammar
        // groups them.
        let CommandPayload::SendTradeExpedition { cargo, kit_id, .. } = parse_command_line(
            "send_trade_expedition 0 7 4 12 food 2 material hide 3 fodder 5 kit none material \
             bone 1",
        )
        .unwrap() else {
            panic!("the verb parses to its own payload");
        };
        assert_eq!(kit_id.as_deref(), Some("none"));
        assert_eq!(
            cargo
                .iter()
                .map(|item| (item.id.as_str(), item.is_material, item.amount))
                .collect::<Vec<_>>(),
            vec![
                (FOOD_CARGO_KEY, false, 2.0),
                ("hide", true, 3.0),
                (FODDER_CARGO_KEY, false, 5.0),
                ("bone", true, 1.0),
            ],
            "every line survives, in order, with its namespace intact — and food and fodder land on \
             two DIFFERENT commodity keys, never merged into one"
        );
        assert_ne!(
            FOOD_CARGO_KEY, FODDER_CARGO_KEY,
            "the assertion above is only a claim about two accounts if the two keys differ"
        );
        // **An EMPTY manifest parses.** Whether a shipment with nothing in it is legal is a question
        // about the band and its packs, which only the server can answer — so it refuses there, with
        // a reason, rather than here as a grammar error.
        assert!(matches!(
            parse_command_line("send_trade_expedition 0 7 4 12"),
            Ok(CommandPayload::SendTradeExpedition { .. })
        ));
        // A stray token is refused rather than dropped.
        assert!(matches!(
            parse_command_line("send_trade_expedition 0 7 4 12 food 2 0.42"),
            Err(CommandParseError::UnexpectedArgument(_))
        ));
        // A named token with nothing after it is a missing argument, not a value to shrug at —
        // for every one of the three names.
        assert!(matches!(
            parse_command_line("send_trade_expedition 0 7 4 12 material hide"),
            Err(CommandParseError::MissingArgument(_))
        ));
        assert!(matches!(
            parse_command_line("send_trade_expedition 0 7 4 12 fodder"),
            Err(CommandParseError::MissingArgument(
                "send_trade_expedition fodder amount"
            ))
        ));
        // And a second `kit` contradicts the first rather than quietly winning.
        assert!(matches!(
            parse_command_line("send_trade_expedition 0 7 4 12 kit none kit big_game"),
            Err(CommandParseError::UnexpectedArgument(_))
        ));
        assert!(matches!(
            parse_command_line("send_trade_expedition 0 7 4"),
            Err(CommandParseError::MissingArgument("destination_band_id"))
        ));
    }

    /// **`split_band` is CLOSED at three positional tokens** — faction, band, workers — and a
    /// fourth is a parse error rather than a silently ignored extra. The worker count is the
    /// player's only input; everything else about the split divides on the share it implies, so
    /// there is nothing a fourth token could legitimately mean.
    ///
    /// It carries the **`BandId`**, never entity bits — the identity that survives a rollback.
    #[test]
    fn parse_split_band_takes_a_faction_a_band_and_a_worker_count() {
        assert_eq!(
            parse_command_line("split_band 0 9001 6").unwrap(),
            CommandPayload::SplitBand {
                faction_id: 0,
                band_id: Some(9001),
                workers: 6,
            }
        );
        assert!(matches!(
            parse_command_line("split_band 0 9001 6 2"),
            Err(CommandParseError::UnexpectedArgument(_))
        ));
        assert!(matches!(
            parse_command_line("split_band 0 9001"),
            Err(CommandParseError::MissingArgument("workers"))
        ));
    }

    /// **The kit is a NAMED token** — `kit <id>`, the same shape `queue_espionage_mission`'s
    /// `owner 1 target 2` already uses. Order-independence inside a longer tail is pinned on the
    /// trade manifest's test; this one pins the closed-grammar verbs.
    #[test]
    fn the_kit_token_is_named_and_closes_a_party_verbs_grammar() {
        // A stationed party's grammar admits the kit and nothing else.
        assert_eq!(
            parse_command_line("station_expedition 0 7 4 9 kit none").unwrap(),
            CommandPayload::StationExpedition {
                faction_id: 0,
                band_id: Some(7),
                party_workers: 4,
                host_band_id: 9,
                kit_id: Some("none".to_string()),
            }
        );
        assert!(matches!(
            parse_command_line("station_expedition 0 7 4 9 kit none 0.42"),
            Err(CommandParseError::UnexpectedArgument(_))
        ));
        // A name with no value after it is a missing argument, not a token to shrug at.
        assert!(matches!(
            parse_command_line("station_expedition 0 7 4 9 kit"),
            Err(CommandParseError::MissingArgument(_))
        ));
    }

    /// The same token on `assign_labor`, on both kit-bearing roles — lifted out of the tail before
    /// each role's own positional shape is read, so neither the forage floor/species pair nor the
    /// hunt floor has to make room for it.
    #[test]
    fn assign_labor_takes_the_kit_token_on_either_kit_bearing_role() {
        let CommandPayload::AssignLabor { kit_id, floor, .. } =
            parse_command_line("assign_labor 0 7 forage 3 4 0.15 wild_emmer 6 kit none").unwrap()
        else {
            panic!("assign_labor payload");
        };
        assert_eq!(kit_id.as_deref(), Some("none"));
        assert_eq!(floor, Some(0.15), "the floor is untouched by the kit token");

        let CommandPayload::AssignLabor {
            kit_id, workers, ..
        } = parse_command_line("assign_labor 0 7 hunt game_fowl_03 kit big_game 0.3 5").unwrap()
        else {
            panic!("assign_labor payload");
        };
        assert_eq!(kit_id.as_deref(), Some("big_game"));
        assert_eq!(workers, 5, "the worker count is still read last");

        // Absent is absent — the server resolves the job's default, the parser invents nothing.
        let CommandPayload::AssignLabor { kit_id, .. } =
            parse_command_line("assign_labor 0 7 hunt game_fowl_03 5").unwrap()
        else {
            panic!("assign_labor payload");
        };
        assert_eq!(kit_id, None);
    }

    #[test]
    fn parse_answer_fork_command() {
        assert_eq!(
            parse_command_line("answer_fork 0 sedentarization.soft_drift yes_trail").unwrap(),
            CommandPayload::AnswerFork {
                faction_id: 0,
                beat_id: "sedentarization.soft_drift".to_string(),
                choice_id: "yes_trail".to_string(),
            }
        );
        assert!(matches!(
            parse_command_line("answer_fork 0 sedentarization.soft_drift"),
            Err(CommandParseError::MissingArgument("choice_id"))
        ));
    }

    #[test]
    fn parse_new_game_command() {
        assert_eq!(
            parse_command_line("new_game earthlike 80 52 0 late_forager_tribe").unwrap(),
            CommandPayload::NewGame {
                preset_id: "earthlike".to_string(),
                width: 80,
                height: 52,
                seed: 0,
                profile_id: "late_forager_tribe".to_string(),
                archetype_counts: Vec::new(),
            }
        );
        // A non-zero seed is preserved verbatim (u64 range).
        assert_eq!(
            parse_command_line("new_game earthlike 80 52 119304647 late_forager_tribe").unwrap(),
            CommandPayload::NewGame {
                preset_id: "earthlike".to_string(),
                width: 80,
                height: 52,
                seed: 119304647,
                profile_id: "late_forager_tribe".to_string(),
                archetype_counts: Vec::new(),
            }
        );
        // **The archetype counts are the optional tail, and an archetype left off is NOT zero.** An
        // explicit `=0` says "none of these"; leaving it off says "use the unattended count", and
        // the two must not collapse into one payload.
        let counts = |entries: &[(&str, u32)]| -> Vec<ArchetypeCount> {
            entries
                .iter()
                .map(|(id, count)| ArchetypeCount {
                    id: (*id).to_string(),
                    count: *count,
                })
                .collect()
        };
        assert_eq!(
            parse_command_line("new_game earthlike 80 52 0 late_forager_tribe major=2 minor=3")
                .unwrap(),
            CommandPayload::NewGame {
                preset_id: "earthlike".to_string(),
                width: 80,
                height: 52,
                seed: 0,
                profile_id: "late_forager_tribe".to_string(),
                archetype_counts: counts(&[("major", 2), ("minor", 3)]),
            }
        );
        assert_eq!(
            parse_command_line("new_game earthlike 80 52 0 late_forager_tribe major=0").unwrap(),
            CommandPayload::NewGame {
                preset_id: "earthlike".to_string(),
                width: 80,
                height: 52,
                seed: 0,
                profile_id: "late_forager_tribe".to_string(),
                archetype_counts: counts(&[("major", 0)]),
            }
        );
        assert!(matches!(
            parse_command_line("new_game earthlike 80 52 0 late_forager_tribe major=many"),
            Err(CommandParseError::InvalidInteger { .. })
        ));
        // The retired bare positional count, and a token with no id, are refused rather than guessed.
        assert!(matches!(
            parse_command_line("new_game earthlike 80 52 0 late_forager_tribe 2"),
            Err(CommandParseError::UnexpectedArgument(_))
        ));
        assert!(matches!(
            parse_command_line("new_game earthlike 80 52 0 late_forager_tribe =2"),
            Err(CommandParseError::UnexpectedArgument(_))
        ));
        // Every other positional argument is required.
        assert!(matches!(
            parse_command_line("new_game earthlike 80 52 0"),
            Err(CommandParseError::MissingArgument("profile_id"))
        ));
        assert!(matches!(
            parse_command_line("new_game earthlike 80 52"),
            Err(CommandParseError::MissingArgument("seed"))
        ));
        assert!(matches!(
            parse_command_line("new_game"),
            Err(CommandParseError::MissingArgument("preset_id"))
        ));
        // Non-numeric width is a parse error, not a silent default.
        assert!(matches!(
            parse_command_line("new_game earthlike wide 52 0 late_forager_tribe"),
            Err(CommandParseError::InvalidInteger { .. })
        ));
    }

    /// **`build <verb> <faction> <source>` carries the verb as text and reads the source by shape.**
    /// A herd id is one token; the verb is never checked here (the ladder is the server's).
    #[test]
    fn parse_build_a_herd() {
        assert_eq!(
            parse_command_line("build tame 0 game_deer_07").unwrap(),
            CommandPayload::BuildRung {
                faction_id: 0,
                band_id: None,
                verb: "tame".to_string(),
                target_x: None,
                target_y: None,
                herd_id: Some("game_deer_07".to_string()),
                material: None,
                branch: None,
            }
        );
        // A source is required, and so is the verb.
        assert!(matches!(
            parse_command_line("build tame 0"),
            Err(CommandParseError::MissingArgument("source"))
        ));
        assert!(matches!(
            parse_command_line("build"),
            Err(CommandParseError::MissingArgument("verb"))
        ));
        // The nine retired per-verb lines are unknown commands now.
        for line in [
            "tame 0 game_deer_07",
            "cultivate 0 7 3",
            "sow 0 7 3",
            "corral 0 7 3",
            "grade 0 5 7 3",
            "pave 0 5 7 3",
            "fell 0 7 3 wood",
            "coppice 0 7 3 wood",
            "quarry 0 7 3 stone",
        ] {
            assert!(
                matches!(
                    parse_command_line(line),
                    Err(CommandParseError::UnknownCommand(_))
                ),
                "the retired per-verb line must not parse: {line}"
            );
        }
    }

    /// `tame` **replaced** the `domesticate` early-claim — it is not an alias for it. The claim
    /// existed to skip the taming investment, which is the whole decision, so the verb is gone: a
    /// script still sending it must fail loudly rather than silently doing something adjacent.
    #[test]
    fn the_domesticate_early_claim_verb_no_longer_exists() {
        assert!(matches!(
            parse_command_line("domesticate 0 game_deer_07"),
            Err(CommandParseError::UnknownCommand(verb)) if verb == "domesticate"
        ));
        assert!(
            !COMMAND_VERBS
                .iter()
                .any(|help| help.verb == "domesticate" || help.aliases.contains(&"domesticate")),
            "the retired early-claim must not linger in the help listing"
        );
    }

    /// The seven debug pokes are gone; `reload_config` is not.
    ///
    /// `heat`, `bias`, `support`, `suppress`, `support_channel`, `spawn_influencer` and
    /// `corruption` were manual injection entry points for systems the sim still runs on its own —
    /// tile temperature, axis bias, the influencer roster, the corruption ledger. Only the pokes
    /// went, with the Inspector tab that was their sole caller.
    #[test]
    fn the_debug_poke_verbs_are_gone_and_reload_config_is_not() {
        const REMOVED: [&str; 7] = [
            "heat",
            "bias",
            "support",
            "suppress",
            "support_channel",
            "spawn_influencer",
            "corruption",
        ];
        for verb in REMOVED {
            assert!(
                matches!(
                    parse_command_line(verb),
                    Err(CommandParseError::UnknownCommand(ref parsed)) if parsed == verb
                ),
                "'{verb}' must no longer parse"
            );
            assert!(
                !COMMAND_VERBS
                    .iter()
                    .any(|help| help.verb == verb || help.aliases.contains(&verb)),
                "'{verb}' must not linger in the help listing"
            );
        }

        // The one verb explicitly kept — every kind token, both spellings of the verb, and the
        // optional path. A neighbouring row's deletion must not take this table entry with it.
        assert!(COMMAND_VERBS.iter().any(
            |help| help.verb == "reload_config" && help.aliases.contains(&"reload_sim_config")
        ));
        for (line, expected) in [
            ("reload_config", ReloadConfigKind::Simulation),
            ("reload_sim_config", ReloadConfigKind::Simulation),
            ("reload_config sim", ReloadConfigKind::Simulation),
            ("reload_config pipeline", ReloadConfigKind::TurnPipeline),
            ("reload_config overlays", ReloadConfigKind::SnapshotOverlays),
            (
                "reload_config crisis_archetypes",
                ReloadConfigKind::CrisisArchetypes,
            ),
            (
                "reload_config crisis_modifiers",
                ReloadConfigKind::CrisisModifiers,
            ),
            (
                "reload_config crisis_telemetry",
                ReloadConfigKind::CrisisTelemetry,
            ),
        ] {
            assert_eq!(
                parse_command_line(line).unwrap(),
                CommandPayload::ReloadConfig {
                    kind: expected,
                    path: None,
                },
                "'{line}' must still parse"
            );
        }
        assert_eq!(
            parse_command_line("reload_config pipeline /tmp/turn_pipeline_config.json").unwrap(),
            CommandPayload::ReloadConfig {
                kind: ReloadConfigKind::TurnPipeline,
                path: Some("/tmp/turn_pipeline_config.json".to_string()),
            }
        );
    }

    /// `reload_config` survives the wire, not just the parser.
    ///
    /// Retiring the seven pokes freed proto field numbers 2, 5..=10, which are `reserved` rather
    /// than reusable. `reload_config` is field 16 and must round-trip untouched.
    #[test]
    fn reload_config_round_trips_the_command_envelope() {
        let envelope = crate::CommandEnvelope {
            payload: parse_command_line("reload_config crisis_telemetry cfg.json").unwrap(),
            correlation_id: Some(7),
        };
        let bytes = envelope.encode_to_vec().expect("encode");
        let decoded = crate::CommandEnvelope::decode(&bytes).expect("decode");
        assert_eq!(decoded.payload, envelope.payload);
        assert_eq!(decoded.correlation_id, Some(7));
    }

    /// A tile is two numbers; a working adds a material; a band leads a road verb's tile.
    #[test]
    fn parse_build_a_tile_a_working_and_a_keeper() {
        let tile =
            |verb: &str, band: Option<u64>, material: Option<&str>| CommandPayload::BuildRung {
                faction_id: 0,
                band_id: band,
                verb: verb.to_string(),
                target_x: Some(7),
                target_y: Some(3),
                herd_id: None,
                material: material.map(str::to_string),
                branch: None,
            };
        assert_eq!(
            parse_command_line("build cultivate 0 7 3").unwrap(),
            tile("cultivate", None, None)
        );
        assert_eq!(
            parse_command_line("build fell 0 7 3 wood").unwrap(),
            tile("fell", None, Some("wood"))
        );
        assert_eq!(
            parse_command_line("build grade 0 5 7 3").unwrap(),
            tile("grade", Some(5), None)
        );
        assert_eq!(
            parse_command_line("build quarry 0 5 7 3 stone").unwrap(),
            tile("quarry", Some(5), Some("stone")),
            "the shape is read; whether the verb takes a band is the server's to refuse"
        );
        // The verb is case-folded; a `branch=` token names the branch.
        assert!(matches!(
            parse_command_line("build GRADE 0 5 7 3 branch=Route"),
            Ok(CommandPayload::BuildRung { verb, branch: Some(branch), .. })
                if verb == "grade" && branch == "route"
        ));
        // Not a shape: an extra token, a lone coordinate, a repeated or empty branch token.
        for line in [
            "build fell 0 7 3 wood extra",
            "build cultivate 0 7 3 4 5 6",
            "build grade 0 5 7 3 branch=a branch=b",
            "build grade 0 5 7 3 branch=",
        ] {
            assert!(parse_command_line(line).is_err(), "must not parse: {line}");
        }
    }

    /// The tail is closed: an unnoticed extra token would be dropped on exactly the verb where a
    /// second material name is the plausible typo.
    #[test]
    fn a_build_line_takes_nothing_after_its_source() {
        assert!(matches!(
            parse_command_line("build quarry 0 7 3 stone wood"),
            Err(CommandParseError::UnexpectedToken(_))
        ));
    }

    /// `abandon_working` keeps the deposit verbs' old grammar: a tile and a closed material token.
    #[test]
    fn parse_abandon_working_needs_its_material_and_takes_nothing_after_it() {
        assert_eq!(
            parse_command_line("abandon_working 0 7 3 wood").unwrap(),
            CommandPayload::AbandonWorking {
                faction_id: 0,
                target_x: 7,
                target_y: 3,
                material: "wood".to_string(),
            }
        );
        assert!(matches!(
            parse_command_line("abandon_working 0 7 3"),
            Err(CommandParseError::MissingArgument("material"))
        ));
        assert!(matches!(
            parse_command_line("abandon_working 0 7"),
            Err(CommandParseError::MissingArgument("target_y"))
        ));
        assert!(matches!(
            parse_command_line("abandon_working 0 7 3 stone wood"),
            Err(CommandParseError::UnexpectedToken(_))
        ));
    }

    /// A ring rides the same `animal:pen` rung as the pen it widens, so it queues on the same
    /// grammar as the four improvement verbs and, like them, names no crew
    /// (`docs/plan_standing_upkeep.md` §2.5).
    #[test]
    fn parse_extend_pen_command() {
        assert_eq!(
            parse_command_line("extend_pen 0 7 3").unwrap(),
            CommandPayload::ExtendPen {
                faction_id: 0,
                target_x: 7,
                target_y: 3,
            }
        );
        assert!(matches!(
            parse_command_line("extend_pen 0 7"),
            Err(CommandParseError::MissingArgument("target_y"))
        ));
    }

    /// **`stop_labor` renders in the grammar the parser reads, for every source shape**, so a seat's
    /// `decisions.jsonl` / `commands.jsonl` line is not the `Debug` fallback.
    #[test]
    fn stop_labor_renders_to_the_line_that_parses_back_for_every_source_shape() {
        let stop = |target: Option<(u32, u32)>,
                    herd: Option<&str>,
                    material: Option<&str>,
                    branch: Option<&str>,
                    roadwork: bool| CommandPayload::StopLabor {
            faction_id: 1,
            band_id: 7,
            target_x: target.map(|(x, _)| x),
            target_y: target.map(|(_, y)| y),
            herd_id: herd.map(str::to_owned),
            material: material.map(str::to_owned),
            branch: branch.map(str::to_owned),
            roadwork,
        };
        for (payload, expected) in [
            (
                stop(Some((4, 9)), None, None, None, false),
                "stop_labor 1 7 4 9",
            ),
            (
                stop(None, Some("game_deer_3"), None, None, false),
                "stop_labor 1 7 game_deer_3",
            ),
            (
                stop(Some((4, 9)), None, Some("wood"), None, false),
                "stop_labor 1 7 4 9 wood",
            ),
            (
                stop(Some((4, 9)), None, None, Some("route"), false),
                "stop_labor 1 7 route 4 9",
            ),
            (
                stop(None, None, None, None, true),
                "stop_labor 1 7 roadwork",
            ),
            (
                stop(None, None, None, Some("rack"), false),
                "stop_labor 1 7 branch=rack",
            ),
        ] {
            let line = render_command_line(&payload);
            assert_eq!(line, expected);
            assert_eq!(
                parse_command_line(&line).unwrap_or_else(|err| panic!("`{line}`: {err}")),
                payload,
                "`{line}`"
            );
        }
    }

    #[test]
    fn parse_assign_labor_forage() {
        assert_eq!(
            parse_command_line("assign_labor 0 904 forage 3 5 6").unwrap(),
            CommandPayload::AssignLabor {
                faction_id: 0,
                band_id: Some(904),
                role: "forage".to_string(),
                workers: 6,
                target_x: Some(3),
                target_y: Some(5),
                fauna_id: None,
                policy: None,
                species: None,
                floor: None,
                kit_id: None,
                take_species: Vec::new(),
                move_with_herd: false,
                leave_kill: false,
            }
        );
    }

    /// **The forage tail is disambiguated by "does the token parse as `f32`", and both readings
    /// round-trip.** `forage <x> <y> [floor] [species] <workers>` has two optional tokens with the
    /// worker count always last, so a single optional token has to be read as one or the other.
    #[test]
    fn parse_assign_labor_forage_one_optional_token_reads_as_floor_or_species() {
        assert_eq!(
            parse_command_line("assign_labor 0 904 forage 3 4 0.5 12").unwrap(),
            CommandPayload::AssignLabor {
                faction_id: 0,
                band_id: Some(904),
                role: "forage".to_string(),
                workers: 12,
                target_x: Some(3),
                target_y: Some(4),
                fauna_id: None,
                policy: None,
                species: None,
                floor: Some(0.5),
                kit_id: None,
                take_species: Vec::new(),
                move_with_herd: false,
                leave_kill: false,
            },
            "a numeric optional token is the FLOOR"
        );
        assert_eq!(
            parse_command_line("assign_labor 0 904 forage 3 4 wild_emmer 12").unwrap(),
            CommandPayload::AssignLabor {
                faction_id: 0,
                band_id: Some(904),
                role: "forage".to_string(),
                workers: 12,
                target_x: Some(3),
                target_y: Some(4),
                fauna_id: None,
                policy: None,
                species: Some("wild_emmer".to_string()),
                floor: None,
                kit_id: None,
                take_species: Vec::new(),
                move_with_herd: false,
                leave_kill: false,
            },
            "a non-numeric optional token is the SPECIES"
        );
    }

    /// **A TILE IMPROVEMENT'S CREW NAMES ITS BRANCH, THEN ITS TILE** - `tile <branch> <x> <y>
    /// <workers>`, the branch riding the `species` slot as a deposit's material does, with no floor.
    #[test]
    fn assign_labor_tile_carries_the_branch_in_the_species_slot() {
        assert_eq!(
            parse_command_line("assign_labor 0 904 tile Orchard 3 4 6").unwrap(),
            CommandPayload::AssignLabor {
                faction_id: 0,
                band_id: Some(904),
                role: "tile".to_string(),
                workers: 6,
                target_x: Some(3),
                target_y: Some(4),
                fauna_id: None,
                policy: None,
                species: Some("orchard".to_string()),
                floor: None,
                kit_id: None,
                take_species: Vec::new(),
                move_with_herd: false,
                leave_kill: false,
            },
        );
        assert!(
            parse_command_line("assign_labor 0 904 tile orchard 3 4").is_err(),
            "the head count is not optional"
        );
        assert!(
            parse_command_line("assign_labor 0 904 tile orchard 3 4 6 7").is_err(),
            "a tile row has no floor to name"
        );
    }

    /// **A BAND IMPROVEMENT'S CREW NAMES ITS BRANCH ONLY** - `band <branch> <workers>`, the branch
    /// riding the `species` slot as a tile row's does. The band is the command's own, so there is no
    /// tile, and a build verb on the same improvement reads a lone number as the band.
    #[test]
    fn assign_labor_band_carries_the_branch_in_the_species_slot() {
        assert_eq!(
            parse_command_line("assign_labor 0 904 band Camp_Stores 3").unwrap(),
            CommandPayload::AssignLabor {
                faction_id: 0,
                band_id: Some(904),
                role: "band".to_string(),
                workers: 3,
                target_x: None,
                target_y: None,
                fauna_id: None,
                policy: None,
                species: Some("camp_stores".to_string()),
                floor: None,
                kit_id: None,
                take_species: Vec::new(),
                move_with_herd: false,
                leave_kill: false,
            },
        );
        assert!(
            parse_command_line("assign_labor 0 904 band camp_stores").is_err(),
            "the head count is not optional"
        );
        assert!(
            parse_command_line("assign_labor 0 904 band camp_stores 3 4").is_err(),
            "a band row names no tile and no floor"
        );
        assert_eq!(
            parse_command_line("build rack 0 904").unwrap(),
            CommandPayload::BuildRung {
                faction_id: 0,
                band_id: None,
                verb: "rack".to_string(),
                target_x: None,
                target_y: None,
                herd_id: Some("904".to_string()),
                material: None,
                branch: None,
            },
            "the grammar cannot tell a band verb from a herd verb, so the server reads the lone number"
        );
    }

    /// **A BAND IMPROVEMENT IS NAMED BY `branch=<id>`** on every queue verb: beside the band for
    /// `abandon` / `unqueue`, alone for the three verbs whose band is the command's own. A bare
    /// word would be read as a herd id, so the prefix is what tells them apart.
    #[test]
    fn the_queue_verbs_name_a_band_improvement_by_branch() {
        assert_eq!(
            parse_command_line("abandon 0 904 branch=Camp_Stores").unwrap(),
            CommandPayload::Abandon {
                faction_id: 0,
                target_x: None,
                target_y: None,
                herd_id: Some("904".to_string()),
                material: None,
                branch: Some("camp_stores".to_string()),
            }
        );
        assert_eq!(
            parse_command_line("unqueue 0 904 branch=camp_stores").unwrap(),
            CommandPayload::Unqueue {
                faction_id: 0,
                target_x: None,
                target_y: None,
                herd_id: Some("904".to_string()),
                material: None,
                branch: Some("camp_stores".to_string()),
            }
        );
        assert_eq!(
            parse_command_line("work_priority 0 904 branch=camp_stores HIGH").unwrap(),
            CommandPayload::WorkPriority {
                faction_id: 0,
                band_id: 904,
                target_x: None,
                target_y: None,
                herd_id: None,
                level: "high".to_string(),
                material: None,
                branch: Some("camp_stores".to_string()),
            }
        );
        assert!(
            parse_command_line("abandon 0 3 4 branch=camp_stores").is_err(),
            "a band improvement names no tile"
        );
        assert!(
            parse_command_line("abandon 0 herd_aurochs branch=camp_stores").is_err(),
            "the band before the branch is a number"
        );
        assert!(parse_command_line("abandon 0 branch=").is_err());
    }

    /// **THE EXTRACT TAIL CARRIES AN OPTIONAL FLOOR, DISAMBIGUATED BY LENGTH** (issue #650) —
    /// `extract <x> <y> <material> [floor] <workers>`, the `hunt` arm's shape with a material where
    /// the herd id goes.
    ///
    /// The material is read **positionally and first**, so the free-form token is never in the
    /// optional slot and the forage arm's *"does it parse as `f32`"* test has nothing to decide
    /// here. Both readings round-trip, and the material still rides the `species` field.
    #[test]
    fn parse_assign_labor_extract_reads_an_optional_floor_after_the_material() {
        let row = |floor: Option<f32>| CommandPayload::AssignLabor {
            faction_id: 0,
            band_id: Some(904),
            role: "extract".to_string(),
            workers: 6,
            target_x: Some(3),
            target_y: Some(5),
            fauna_id: None,
            policy: None,
            species: Some("wood".to_string()),
            floor,
            kit_id: None,
            take_species: Vec::new(),
            move_with_herd: false,
            leave_kill: false,
        };
        assert_eq!(
            parse_command_line("assign_labor 0 904 extract 3 5 wood 6").unwrap(),
            row(None),
            "the short form is unchanged and still names no floor"
        );
        assert_eq!(
            parse_command_line("assign_labor 0 904 extract 3 5 wood 0.8 6").unwrap(),
            row(Some(0.8)),
            "and the long form's optional token is the FLOOR, not a second material"
        );
        assert!(
            matches!(
                parse_command_line("assign_labor 0 904 extract 3 5 wood 0.8 6 7"),
                Err(CommandParseError::UnexpectedToken(_))
            ),
            "anything longer is a typo, not a longer form"
        );
    }

    /// **THE PROOF the disambiguation above rests on**: no `flora_config.json` species key parses as
    /// a float, so the two token languages are disjoint and a single optional token is never
    /// ambiguous. Asserted against the **shipped roster** rather than against the claim — a future
    /// crop named `7` would fail here rather than silently become a floor.
    ///
    /// The roster is inlined because `sim_runtime` does not depend on `core_sim`; the companion test
    /// `core_sim/tests/flora_roster.rs::every_shipped_species_key_is_covered_by_the_command_grammar`
    /// pins this list against the real config.
    #[test]
    fn a_species_key_never_parses_as_a_floor() {
        for key in SPECIES_KEY_SHAPES {
            assert!(
                key.parse::<f32>().is_err(),
                "'{key}' parses as a float, so the forage tail would read it as a floor"
            );
        }
    }

    /// **A stale client's stance token is refused by NAME, on both webs.** The hunt form would fail
    /// anyway as a bad float, but the forage form would not: `sustain` sits where a species key is
    /// also legal, so without `reject_retired_stance` it parses as a crop selection and is reported
    /// three layers later as a plant that does not exist. Both must name the grammar that moved.
    #[test]
    fn a_retired_stance_token_is_refused_by_name_not_read_as_a_species() {
        for stance in ["sustain", "surplus", "deplete", "eradicate", "Sustain"] {
            for line in [
                format!("assign_labor 0 904 forage 3 5 {stance} 6"),
                format!("assign_labor 0 904 forage 3 5 {stance} wild_emmer 6"),
                format!("assign_labor 0 904 hunt herd-7 {stance} 6"),
                // **And the extract form** (issue #650) — its optional slot takes a float too, so
                // without the guard a stale client's `sustain` reports as a bad number rather than
                // as the grammar that moved.
                format!("assign_labor 0 904 extract 3 5 wood {stance} 6"),
            ] {
                assert!(
                    matches!(
                        parse_command_line(&line),
                        Err(CommandParseError::RetiredStanceToken(_))
                    ),
                    "'{line}' should name the retired stance, not fail some other way"
                );
            }
        }
    }

    /// The guard is **exactly** the four retired names — a crop, a floor and a herd id that merely
    /// resemble them still parse, so the check cannot quietly widen into the species language.
    #[test]
    fn the_retired_stance_guard_does_not_swallow_neighbouring_tokens() {
        for line in [
            "assign_labor 0 904 forage 3 5 sustainable_yam 6",
            "assign_labor 0 904 forage 3 5 0.5 6",
            "assign_labor 0 904 hunt deplete-ridge-herd 0.3 6",
        ] {
            assert!(
                parse_command_line(line).is_ok(),
                "'{line}' is legal and must not trip the retired-stance guard"
            );
        }
    }

    /// Species-key shapes the forage grammar must never mistake for a floor. snake_case identifiers,
    /// which is what every `flora_config.json` key is.
    const SPECIES_KEY_SHAPES: [&str; 6] = [
        "wild_emmer",
        "wild_tubers",
        "grapevine",
        "river_reed",
        "tobacco",
        "wild_rice",
    ];

    /// The floor round-trips at both ends of its range and beside a species selection.
    #[test]
    fn parse_assign_labor_forage_with_floor_and_species() {
        assert_eq!(
            parse_command_line("assign_labor 0 904 forage 3 5 0.15 wild_emmer 6").unwrap(),
            CommandPayload::AssignLabor {
                faction_id: 0,
                band_id: Some(904),
                role: "forage".to_string(),
                workers: 6,
                target_x: Some(3),
                target_y: Some(5),
                fauna_id: None,
                policy: None,
                species: Some("wild_emmer".to_string()),
                floor: Some(0.15),
                kit_id: None,
                take_species: Vec::new(),
                move_with_herd: false,
                leave_kill: false,
            }
        );
        // A fourth token is a typo, not a longer form — fail closed rather than silently drop it.
        assert!(matches!(
            parse_command_line("assign_labor 0 904 forage 3 5 0.15 wild_emmer 6 7"),
            Err(CommandParseError::UnexpectedToken(_))
        ));
        // With BOTH optional tokens present the first is unambiguously the floor, so a non-numeric
        // one there is a parse error rather than a second species — and a *retired stance* there
        // names itself rather than reporting as a bad float.
        assert!(matches!(
            parse_command_line("assign_labor 0 904 forage 3 5 wheat wild_emmer 6"),
            Err(CommandParseError::InvalidFloat { .. })
        ));
        assert!(matches!(
            parse_command_line("assign_labor 0 904 forage 3 5 sustain wild_emmer 6"),
            Err(CommandParseError::RetiredStanceToken(_))
        ));
    }

    /// **THE TAKE SELECTION IS A PREFIXED TOKEN, so it cannot be confused with the two positional
    /// ones** (the selective gather). `take:` may sit anywhere after the role, exactly like `kit`,
    /// and it is lifted out before the forage tail's own "does this parse as `f32`" reading runs —
    /// which is the whole reason it is prefixed rather than made a third position: a third
    /// positional token would be indistinguishable from the commit species beside it.
    #[test]
    fn parse_assign_labor_forage_take_selection() {
        let with_take = |line: &str| match parse_command_line(line).unwrap() {
            CommandPayload::AssignLabor {
                workers,
                floor,
                species,
                take_species,
                kit_id,
                ..
            } => (workers, floor, species, take_species, kit_id),
            other => panic!("expected an assign_labor payload, got {other:?}"),
        };

        // Beside BOTH positional tokens, and the positional reading is untouched by it.
        assert_eq!(
            with_take("assign_labor 0 904 forage 3 5 0.15 wild_emmer take:wild_emmer,flax 6"),
            (
                6,
                Some(0.15),
                Some("wild_emmer".to_string()),
                vec!["wild_emmer".to_string(), "flax".to_string()],
                None,
            )
        );
        // Anywhere after the role, and beside the kit token — neither eats the other.
        assert_eq!(
            with_take("assign_labor 0 904 forage 3 5 take:flax kit none 0.5 6"),
            (
                6,
                Some(0.5),
                None,
                vec!["flax".to_string()],
                Some("none".to_string()),
            )
        );
        // Absent is the whole basket, and so is a bare prefix — there is nothing to fail closed on
        // here, because which plants grow on a tile is the sim's question and not the parser's.
        assert_eq!(
            with_take("assign_labor 0 904 forage 3 5 6").3,
            Vec::<String>::new()
        );
        assert_eq!(
            with_take("assign_labor 0 904 forage 3 5 take: 6").3,
            Vec::<String>::new()
        );
        // A lone species token is still the COMMIT crop, never a selection — the two are different
        // decisions and the grammar keeps them apart.
        assert_eq!(
            with_take("assign_labor 0 904 forage 3 5 wild_emmer 6"),
            (6, None, Some("wild_emmer".to_string()), Vec::new(), None)
        );
    }

    /// **A MULTIBYTE TAIL TOKEN IS NOT A `take:` PREFIX, AND IS NOT A PANIC EITHER.** The prefix
    /// scan runs over the tail of *every* `assign_labor` line, before the role dispatch, so any
    /// role's tail can carry one; a species key long enough to reach the prefix's byte length whose
    /// character boundary falls inside it must read as "not this token" rather than slicing a
    /// character in half.
    #[test]
    fn parse_assign_labor_multibyte_tail_token_is_not_a_take_prefix() {
        assert_eq!(
            parse_command_line("assign_labor 0 904 forage 3 5 wildé 6").unwrap(),
            CommandPayload::AssignLabor {
                faction_id: 0,
                band_id: Some(904),
                role: "forage".to_string(),
                workers: 6,
                target_x: Some(3),
                target_y: Some(5),
                fauna_id: None,
                policy: None,
                species: Some("wildé".to_string()),
                floor: None,
                kit_id: None,
                take_species: Vec::new(),
                move_with_herd: false,
                leave_kill: false,
            }
        );
        // And on a role that never reads a species at all — the scan is upstream of the dispatch.
        assert!(parse_command_line("assign_labor 0 904 roadwork wildé").is_err());
    }

    /// **Hunt's floor is OPTIONAL**, where the stance it replaced was required — symmetric with
    /// forage, and what makes the default floor reachable. Both tokens are numbers, so the tail is
    /// disambiguated by length.
    #[test]
    fn parse_assign_labor_hunt_floor_is_optional() {
        assert_eq!(
            parse_command_line("assign_labor 0 904 hunt game_deer_07 4").unwrap(),
            CommandPayload::AssignLabor {
                faction_id: 0,
                band_id: Some(904),
                role: "hunt".to_string(),
                workers: 4,
                target_x: None,
                target_y: None,
                fauna_id: Some("game_deer_07".to_string()),
                policy: None,
                species: None,
                floor: None,
                kit_id: None,
                take_species: Vec::new(),
                move_with_herd: false,
                leave_kill: false,
            },
            "one tail token is the worker count; the floor defaults"
        );
        for floor in [0.0_f32, 0.15, 0.3, 0.5, 1.0] {
            assert_eq!(
                parse_command_line(&format!("assign_labor 0 904 hunt game_deer_07 {floor} 4"))
                    .unwrap(),
                CommandPayload::AssignLabor {
                    faction_id: 0,
                    band_id: Some(904),
                    role: "hunt".to_string(),
                    workers: 4,
                    target_x: None,
                    target_y: None,
                    fauna_id: Some("game_deer_07".to_string()),
                    policy: None,
                    species: None,
                    floor: Some(floor),
                    kit_id: None,
                    take_species: Vec::new(),
                    move_with_herd: false,
                    leave_kill: false,
                },
                "hunt floor {floor} should round-trip"
            );
        }
        // The retired stance tokens are no longer a grammar, and they say so by name rather than
        // reporting as a bad float — see `reject_retired_stance`.
        assert!(matches!(
            parse_command_line("assign_labor 0 904 hunt game_deer_07 sustain 4"),
            Err(CommandParseError::RetiredStanceToken(_))
        ));
        // A third tail token is a typo, not a longer form.
        assert!(matches!(
            parse_command_line("assign_labor 0 904 hunt game_deer_07 0.5 4 9"),
            Err(CommandParseError::UnexpectedToken(_))
        ));
    }

    #[test]
    fn parse_assign_labor_scout_and_warrior() {
        assert_eq!(
            parse_command_line("assign_labor 0 904 scout 5").unwrap(),
            CommandPayload::AssignLabor {
                faction_id: 0,
                band_id: Some(904),
                role: "scout".to_string(),
                workers: 5,
                target_x: None,
                target_y: None,
                fauna_id: None,
                policy: None,
                species: None,
                floor: None,
                kit_id: None,
                take_species: Vec::new(),
                move_with_herd: false,
                leave_kill: false,
            }
        );
        assert_eq!(
            parse_command_line("assign_labor 0 904 warrior 2").unwrap(),
            CommandPayload::AssignLabor {
                faction_id: 0,
                band_id: Some(904),
                role: "warrior".to_string(),
                workers: 2,
                target_x: None,
                target_y: None,
                fauna_id: None,
                policy: None,
                species: None,
                floor: None,
                kit_id: None,
                take_species: Vec::new(),
                move_with_herd: false,
                leave_kill: false,
            }
        );
    }

    /// **`builders` is not a role any more** (`docs/plan_labor_at_scale.md`, "Builds join the site's
    /// crew"): a build is staffed by the sim from the site's own priority, so the band-wide pool
    /// and its staffing line are gone, and an unknown role is refused by name.
    #[test]
    fn parse_assign_labor_refuses_the_retired_builders_role() {
        assert!(matches!(
            parse_command_line("assign_labor 0 7 builders 3"),
            Err(CommandParseError::UnexpectedToken(role)) if role == "builders"
        ));
        assert!(matches!(
            parse_command_line("assign_labor 0 7 buildings 3"),
            Err(CommandParseError::UnexpectedToken(role)) if role == "buildings"
        ));
    }

    #[test]
    fn parse_move_band_command() {
        assert_eq!(
            parse_command_line("move_band 0 904 12 7").unwrap(),
            CommandPayload::MoveBand {
                faction_id: 0,
                band_id: Some(904),
                target_x: 12,
                target_y: 7,
            }
        );
    }

    #[test]
    fn parse_assign_labor_and_move_band_rejects_malformed() {
        // Missing the trailing worker count on a forage assignment.
        assert!(matches!(
            parse_command_line("assign_labor 0 904 forage 3 5"),
            Err(CommandParseError::MissingArgument("workers"))
        ));
        // Missing the trailing worker count on a hunt assignment (herd present, nothing after) —
        // the floor is optional, so the only required tail token is the crew.
        assert!(matches!(
            parse_command_line("assign_labor 0 904 hunt game_deer_07"),
            Err(CommandParseError::MissingArgument("workers"))
        ));
        // Unknown role → rejected, not a silent wrong payload.
        assert!(matches!(
            parse_command_line("assign_labor 0 904 fish 3"),
            Err(CommandParseError::UnexpectedToken(role)) if role == "fish"
        ));
        // Non-numeric worker count.
        assert!(matches!(
            parse_command_line("assign_labor 0 904 scout abc"),
            Err(CommandParseError::InvalidInteger { .. })
        ));
        // move_band missing the y coordinate.
        assert!(matches!(
            parse_command_line("move_band 0 904 12"),
            Err(CommandParseError::MissingArgument("target_y"))
        ));
    }

    #[test]
    fn parse_counterintel_policy_command() {
        let payload = parse_command_line("counterintel_policy 3 hardened").unwrap();
        assert_eq!(
            payload,
            CommandPayload::UpdateCounterIntelPolicy {
                faction: 3,
                policy: SecurityPolicyKind::Hardened,
            }
        );
    }

    #[test]
    fn parse_set_hospitality_command() {
        assert_eq!(
            parse_command_line("set_hospitality 1 closed").unwrap(),
            CommandPayload::SetHospitality {
                faction: 1,
                open: false,
                other_faction: None,
            }
        );
        assert_eq!(
            parse_command_line("set_hospitality 1 closed 2").unwrap(),
            CommandPayload::SetHospitality {
                faction: 1,
                open: false,
                other_faction: Some(2),
            }
        );
        assert_eq!(
            parse_command_line("set_hospitality 0 open").unwrap(),
            CommandPayload::SetHospitality {
                faction: 0,
                open: true,
                other_faction: None,
            }
        );
        assert!(matches!(
            parse_command_line("set_hospitality 0"),
            Err(CommandParseError::MissingArgument(_))
        ));
        assert!(matches!(
            parse_command_line("set_hospitality 0 open now"),
            Err(CommandParseError::UnexpectedArgument(_))
        ));
    }

    #[test]
    fn treaty_verbs_parse_and_render_round_trip() {
        use crate::commands::{BundleRequest, TreatyTermsRequest};
        let hide = |amount: f32| TradeCargoItem {
            id: "hide".to_string(),
            is_material: true,
            amount,
        };
        let food = |amount: f32| TradeCargoItem {
            id: FOOD_CARGO_KEY.to_string(),
            is_material: false,
            amount,
        };
        let terms = TreatyTermsRequest {
            road_rights: true,
            hospitality: true,
            bundles: vec![
                BundleRequest {
                    give: vec![hide(2.0)],
                    ask: vec![food(5.0)],
                },
                BundleRequest {
                    give: vec![food(1.0)],
                    ask: vec![],
                },
            ],
        };
        let propose = CommandPayload::ProposeTreaty {
            faction_id: 0,
            band_id: Some(7),
            destination_band_id: 12,
            terms: terms.clone(),
        };
        let line = render_command_line(&propose);
        assert_eq!(
            line,
            "propose_treaty 0 7 12 road_rights hospitality bundle give material hide 2 ask \
             food 5 bundle give food 1 ask"
        );
        assert_eq!(parse_command_line(&line).unwrap(), propose);
        let envoy = CommandPayload::SendEnvoy {
            faction_id: 0,
            band_id: Some(7),
            party_workers: 3,
            destination_band_id: 12,
            terms: TreatyTermsRequest {
                road_rights: true,
                ..Default::default()
            },
        };
        let line = render_command_line(&envoy);
        assert_eq!(line, "send_envoy 0 7 3 12 road_rights");
        assert_eq!(parse_command_line(&line).unwrap(), envoy);
        assert_eq!(
            parse_command_line("end_treaty 0 1").unwrap(),
            CommandPayload::EndTreaty {
                faction: 0,
                other_faction: 1,
            }
        );
        // A treaty counter carries the terms; a trade counter still carries give/ask.
        let counter = CommandPayload::AnswerDealing {
            faction: 1,
            dealing_id: 4,
            reply: DealingReply::CounterTerms { terms },
        };
        let line = render_command_line(&counter);
        assert_eq!(parse_command_line(&line).unwrap(), counter);
        assert!(matches!(
            parse_command_line("answer_dealing 1 4 counter give food 1 ask food 2"),
            Ok(CommandPayload::AnswerDealing {
                reply: DealingReply::Counter { .. },
                ..
            })
        ));
        // Closed grammar: an unknown term is refused, a duplicate term too.
        assert!(matches!(
            parse_command_line("propose_treaty 0 7 12 free_lunch"),
            Err(CommandParseError::UnexpectedArgument(_))
        ));
        assert!(matches!(
            parse_command_line("propose_treaty 0 7 12 road_rights road_rights"),
            Err(CommandParseError::UnexpectedArgument(_))
        ));
    }

    #[test]
    fn parse_set_accept_own_gifts_command() {
        assert_eq!(
            parse_command_line("set_accept_own_gifts 1 off").unwrap(),
            CommandPayload::SetAcceptOwnGifts {
                faction: 1,
                accept: false,
            }
        );
        assert_eq!(
            parse_command_line("set_accept_own_gifts 0 on").unwrap(),
            CommandPayload::SetAcceptOwnGifts {
                faction: 0,
                accept: true,
            }
        );
        assert!(matches!(
            parse_command_line("set_accept_own_gifts 0"),
            Err(CommandParseError::MissingArgument(_))
        ));
        assert!(matches!(
            parse_command_line("set_accept_own_gifts 0 maybe"),
            Err(CommandParseError::InvalidBoolean { .. })
        ));
        assert!(matches!(
            parse_command_line("set_accept_own_gifts 0 on now"),
            Err(CommandParseError::UnexpectedArgument(_))
        ));
    }

    /// **The warn-off verbs render in the grammar and parse back**: a demand on a tile and on a herd,
    /// by road and by envoy; a stay offer; peace with and without goods; and the pay-to-stay counter.
    #[test]
    fn warn_off_verbs_parse_and_render_round_trip() {
        use crate::commands::DealingSource;
        let food = |amount: f32| crate::TradeCargoItem {
            id: crate::commands::FOOD_CARGO_KEY.to_string(),
            is_material: false,
            amount,
        };
        let hide = crate::TradeCargoItem {
            id: "hide".to_string(),
            is_material: true,
            amount: 2.0,
        };
        for payload in [
            CommandPayload::DemandLeave {
                faction_id: 0,
                band_id: Some(7),
                destination_band_id: 12,
                source: DealingSource::Tile { x: 3, y: 4 },
                envoy_workers: None,
            },
            CommandPayload::DemandLeave {
                faction_id: 0,
                band_id: Some(7),
                destination_band_id: 12,
                source: DealingSource::Herd {
                    id: "herd-9".to_string(),
                },
                envoy_workers: Some(2),
            },
            CommandPayload::OfferStay {
                faction_id: 1,
                band_id: Some(8),
                destination_band_id: 3,
                source: DealingSource::Tile { x: 1, y: 2 },
                turns: 20,
                pay: vec![food(5.0), hide],
                envoy_workers: Some(3),
            },
            CommandPayload::ProposePeace {
                faction_id: 1,
                band_id: Some(8),
                destination_band_id: 3,
                envoy_workers: None,
                give: Vec::new(),
            },
            CommandPayload::ProposePeace {
                faction_id: 1,
                band_id: Some(8),
                destination_band_id: 3,
                envoy_workers: Some(2),
                give: vec![food(4.0)],
            },
            CommandPayload::AnswerDealing {
                faction: 1,
                dealing_id: 6,
                reply: DealingReply::CounterStay {
                    turns: 15,
                    pay: vec![food(2.5)],
                },
            },
        ] {
            let line = render_command_line(&payload);
            assert_eq!(
                parse_command_line(&line).ok().as_ref(),
                Some(&payload),
                "{line}"
            );
        }
        assert_eq!(
            render_command_line(&CommandPayload::DemandLeave {
                faction_id: 0,
                band_id: Some(7),
                destination_band_id: 12,
                source: DealingSource::Tile { x: 3, y: 4 },
                envoy_workers: Some(2),
            }),
            "demand_leave 0 7 12 tile 3 4 envoy=2"
        );
        // The grammar is closed: a source is named, turns and pay come with a stay offer.
        assert!(matches!(
            parse_command_line("demand_leave 0 7 12"),
            Err(CommandParseError::MissingArgument(_))
        ));
        assert!(matches!(
            parse_command_line("demand_leave 0 7 12 tile 3 4 extra"),
            Err(CommandParseError::UnexpectedArgument(_))
        ));
        assert!(matches!(
            parse_command_line("offer_stay 0 7 12 tile 3 4 pay food 2"),
            Err(CommandParseError::UnexpectedArgument(_))
        ));
        assert!(matches!(
            parse_command_line("offer_stay 0 7 12 tile 3 4 turns=5"),
            Err(CommandParseError::MissingArgument(_))
        ));
        assert!(matches!(
            parse_command_line("propose_peace 0 7 12 food 2"),
            Err(CommandParseError::UnexpectedArgument(_))
        ));
    }

    /// **The bench's auto-craft verbs render in the grammar and parse back.**
    #[test]
    fn a_rendered_bench_auto_verb_parses_back_to_itself() {
        for payload in [
            CommandPayload::BenchAuto {
                faction_id: 2,
                band_id: 7,
                enabled: true,
            },
            CommandPayload::BenchAuto {
                faction_id: 2,
                band_id: 7,
                enabled: false,
            },
            CommandPayload::BenchAutoSkip {
                faction_id: 2,
                band_id: 7,
            },
        ] {
            let line = render_command_line(&payload);
            assert_eq!(
                parse_command_line(&line).ok().as_ref(),
                Some(&payload),
                "{line}"
            );
        }
    }

    /// **A rendered answer parses back to itself** — the decision log's `commands_text` for an AI's
    /// answer is the grammar an operator would type, goods and all.
    #[test]
    fn a_rendered_answer_dealing_parses_back_to_itself() {
        use crate::commands::DealingReply;
        let line_of = |reply| {
            render_command_line(&CommandPayload::AnswerDealing {
                faction: 2,
                dealing_id: 9,
                reply,
            })
        };
        for reply in [
            DealingReply::Accept {
                returned: Vec::new(),
            },
            DealingReply::Accept {
                returned: vec![
                    TradeCargoItem {
                        id: FOOD_CARGO_KEY.to_string(),
                        is_material: false,
                        amount: 3.06,
                    },
                    TradeCargoItem {
                        id: FODDER_CARGO_KEY.to_string(),
                        is_material: false,
                        amount: 1.5,
                    },
                    TradeCargoItem {
                        id: "bone".to_string(),
                        is_material: true,
                        amount: 0.25,
                    },
                ],
            },
            DealingReply::Refuse,
            DealingReply::Counter {
                give: vec![TradeCargoItem {
                    id: "hide".to_string(),
                    is_material: true,
                    amount: 2.0,
                }],
                ask: Vec::new(),
            },
        ] {
            let line = line_of(reply.clone());
            assert_eq!(
                parse_command_line(&line).expect("a rendered answer parses"),
                CommandPayload::AnswerDealing {
                    faction: 2,
                    dealing_id: 9,
                    reply
                },
                "{line}"
            );
        }
        assert_eq!(
            line_of(DealingReply::Accept {
                returned: Vec::new()
            }),
            "answer_dealing 2 9 accept"
        );
    }

    /// `answer_dealing` accepts with a return list in `send_trade_expedition`'s cargo words, refuses
    /// bare, and counters with two legs.
    #[test]
    fn parse_answer_dealing_reads_accept_with_a_return_refuse_and_counter() {
        use crate::commands::DealingReply;
        assert_eq!(
            parse_command_line("answer_dealing 1 7 accept food 2.5 material hide 3").unwrap(),
            CommandPayload::AnswerDealing {
                faction: 1,
                dealing_id: 7,
                reply: DealingReply::Accept {
                    returned: vec![
                        TradeCargoItem {
                            id: FOOD_CARGO_KEY.to_string(),
                            is_material: false,
                            amount: 2.5,
                        },
                        TradeCargoItem {
                            id: "hide".to_string(),
                            is_material: true,
                            amount: 3.0,
                        },
                    ],
                },
            }
        );
        assert_eq!(
            parse_command_line("answer_dealing 1 7 accept").unwrap(),
            CommandPayload::AnswerDealing {
                faction: 1,
                dealing_id: 7,
                reply: DealingReply::Accept {
                    returned: Vec::new()
                },
            }
        );
        assert_eq!(
            parse_command_line("answer_dealing 1 7 refuse").unwrap(),
            CommandPayload::AnswerDealing {
                faction: 1,
                dealing_id: 7,
                reply: DealingReply::Refuse,
            }
        );
        assert!(matches!(
            parse_command_line("answer_dealing 1 7 refuse food 1"),
            Err(CommandParseError::UnexpectedArgument(_))
        ));
        assert_eq!(
            parse_command_line("answer_dealing 1 7 counter give food 4 ask material hide 2")
                .unwrap(),
            CommandPayload::AnswerDealing {
                faction: 1,
                dealing_id: 7,
                reply: DealingReply::Counter {
                    give: vec![TradeCargoItem {
                        id: FOOD_CARGO_KEY.to_string(),
                        is_material: false,
                        amount: 4.0,
                    }],
                    ask: vec![TradeCargoItem {
                        id: "hide".to_string(),
                        is_material: true,
                        amount: 2.0,
                    }],
                },
            }
        );
        assert!(matches!(
            parse_command_line("answer_dealing 1 7 counter food 1"),
            Err(CommandParseError::UnexpectedArgument(_))
        ));
        assert!(matches!(
            parse_command_line("answer_dealing 1 7 counter give food 1"),
            Err(CommandParseError::MissingArgument("ask"))
        ));
        let other = parse_command_line("answer_dealing 1 7 haggle").unwrap_err();
        assert!(
            matches!(other, CommandParseError::UnsupportedAnswer(ref word) if word == "haggle"),
            "{other}"
        );
        assert!(matches!(
            parse_command_line("answer_dealing 1 7"),
            Err(CommandParseError::MissingArgument(_))
        ));
    }

    /// `propose_trade` names both legs; either may be empty, `give` leads and `ask` is required.
    #[test]
    fn parse_propose_trade_reads_both_legs() {
        assert_eq!(
            parse_command_line("propose_trade 0 7 3 12 give food 5 fodder 2 ask material hide 1.5")
                .unwrap(),
            CommandPayload::ProposeTrade {
                faction_id: 0,
                band_id: Some(7),
                party_workers: 3,
                destination_band_id: 12,
                give: vec![
                    TradeCargoItem {
                        id: FOOD_CARGO_KEY.to_string(),
                        is_material: false,
                        amount: 5.0,
                    },
                    TradeCargoItem {
                        id: crate::commands::FODDER_CARGO_KEY.to_string(),
                        is_material: false,
                        amount: 2.0,
                    },
                ],
                ask: vec![TradeCargoItem {
                    id: "hide".to_string(),
                    is_material: true,
                    amount: 1.5,
                }],
            }
        );
        assert!(matches!(
            parse_command_line("propose_trade 0 7 3 12 give ask"),
            Ok(CommandPayload::ProposeTrade { give, ask, .. }) if give.is_empty() && ask.is_empty()
        ));
        assert!(matches!(
            parse_command_line("propose_trade 0 7 3 12 give food 5"),
            Err(CommandParseError::MissingArgument("ask"))
        ));
        assert!(matches!(
            parse_command_line("propose_trade 0 7 3 12 ask food 5"),
            Err(CommandParseError::UnexpectedArgument(_))
        ));
        assert!(matches!(
            parse_command_line("propose_trade 0 7 3 12"),
            Err(CommandParseError::MissingArgument("give"))
        ));
    }

    /// `send_expedition` takes an optional `strangers` order and a trailing `pack` list.
    #[test]
    fn parse_send_expedition_reads_a_pack_and_a_strangers_order() {
        use crate::commands::StrangersKind;
        let CommandPayload::SendExpedition {
            pack,
            strangers,
            kit_id,
            ..
        } = parse_command_line(
            "send_expedition 0 7 2 5 6 kit none strangers offer pack food 3 material hide 1",
        )
        .unwrap()
        else {
            panic!("a scout");
        };
        assert_eq!(strangers, StrangersKind::Offer);
        assert_eq!(kit_id.as_deref(), Some("none"));
        assert_eq!(pack.len(), 2);
        let CommandPayload::SendExpedition {
            pack, strangers, ..
        } = parse_command_line("send_expedition 0 7 2 5 6").unwrap()
        else {
            panic!("a scout");
        };
        assert!(pack.is_empty());
        assert_eq!(strangers, StrangersKind::Keep);
        assert!(matches!(
            parse_command_line("send_expedition 0 7 2 5 6 strangers hug"),
            Err(CommandParseError::UnexpectedArgument(_))
        ));
        assert!(matches!(
            parse_command_line("send_expedition 0 7 2 5 6 food 3"),
            Err(CommandParseError::UnexpectedArgument(_))
        ));
    }

    #[test]
    fn parse_counterintel_budget_command() {
        let payload = parse_command_line("counterintel_budget 2 reserve 5.5").unwrap();
        assert_eq!(
            payload,
            CommandPayload::AdjustCounterIntelBudget {
                faction: 2,
                reserve: Some(5.5),
                delta: None,
            }
        );

        let delta_payload = parse_command_line("counterintel_budget 1 delta -1.25").unwrap();
        assert_eq!(
            delta_payload,
            CommandPayload::AdjustCounterIntelBudget {
                faction: 1,
                reserve: None,
                delta: Some(-1.25),
            }
        );
    }

    #[test]
    fn parse_queue_espionage_mission_command() {
        let payload = parse_command_line(
            "queue_espionage_mission probe_basic owner 1 target 2 discovery 17 agent 8 tier 2 tick 42",
        )
        .unwrap();
        assert_eq!(
            payload,
            CommandPayload::QueueEspionageMission {
                mission_id: "probe_basic".into(),
                owner_faction: 1,
                target_owner_faction: 2,
                discovery_id: 17,
                agent_handle: 8,
                target_tier: Some(2),
                scheduled_tick: Some(42),
            }
        );
    }

    #[test]
    fn parse_queue_espionage_mission_auto_agent() {
        let payload =
            parse_command_line("queue_mission sweep_auto owner 3 target 4 discovery 11 agent auto")
                .unwrap();
        assert_eq!(
            payload,
            CommandPayload::QueueEspionageMission {
                mission_id: "sweep_auto".into(),
                owner_faction: 3,
                target_owner_faction: 4,
                discovery_id: 11,
                agent_handle: u32::MAX,
                target_tier: None,
                scheduled_tick: None,
            }
        );
    }

    /// Both trailing tokens are optional, so the grammar is resolved by shape: a number is the
    /// band, a word is the scope, and either may be omitted.
    #[test]
    fn parse_cancel_order_band_and_scope_are_each_optional() {
        assert_eq!(
            parse_command_line("cancel_order 1 42 work").unwrap(),
            CommandPayload::CancelOrder {
                faction_id: 1,
                band_id: Some(42),
                scope: CancelScope::Work,
            }
        );
        // No scope token → the historical clear-everything behaviour.
        assert_eq!(
            parse_command_line("cancel_order 1 42").unwrap(),
            CommandPayload::CancelOrder {
                faction_id: 1,
                band_id: Some(42),
                scope: CancelScope::All,
            }
        );
        // Band omitted, scope given — the default-band picker still applies.
        assert_eq!(
            parse_command_line("cancel_order 1 work").unwrap(),
            CommandPayload::CancelOrder {
                faction_id: 1,
                band_id: None,
                scope: CancelScope::Work,
            }
        );
        assert_eq!(
            parse_command_line("cancel_order 1 42 ROLES").unwrap(),
            CommandPayload::CancelOrder {
                faction_id: 1,
                band_id: Some(42),
                scope: CancelScope::Roles,
            }
        );
        // Shape, not position: the two trailing tokens may arrive in either order.
        assert_eq!(
            parse_command_line("cancel_order 1 work 42").unwrap(),
            CommandPayload::CancelOrder {
                faction_id: 1,
                band_id: Some(42),
                scope: CancelScope::Work,
            }
        );
    }

    #[test]
    fn parse_cancel_order_travel_scope() {
        assert_eq!(
            parse_command_line("cancel_order 0 7 travel").unwrap(),
            CommandPayload::CancelOrder {
                faction_id: 0,
                band_id: Some(7),
                scope: CancelScope::Travel,
            }
        );
    }

    /// A slot filled twice is a typo, and this verb is destructive: a fat-fingered second band id
    /// would otherwise silently clear a *different* band's assignments.
    #[test]
    fn parse_cancel_order_rejects_a_repeated_slot() {
        assert!(matches!(
            parse_command_line("cancel_order 1 42 43"),
            Err(CommandParseError::UnexpectedToken(token)) if token == "43"
        ));
        assert!(matches!(
            parse_command_line("cancel_order 1 work roles"),
            Err(CommandParseError::UnexpectedToken(token)) if token == "roles"
        ));
    }

    /// Trailing junk past a complete command is rejected rather than discarded.
    #[test]
    fn parse_cancel_order_rejects_trailing_tokens() {
        assert!(matches!(
            parse_command_line("cancel_order 1 42 work junk"),
            Err(CommandParseError::UnexpectedToken(token)) if token == "junk"
        ));
    }

    /// Fail closed: silently falling back to `all` would mass-unassign a band that asked for `work`.
    #[test]
    fn parse_cancel_order_rejects_an_unrecognised_scope() {
        assert!(matches!(
            parse_command_line("cancel_order 1 42 bogus"),
            Err(CommandParseError::UnexpectedToken(token)) if token == "bogus"
        ));
    }

    /// **A RETIRED VERB IS REFUSED, not silently accepted.** `abandon_improvement` is gone with the
    /// stored-verb authority it cleared (`docs/plan_standing_upkeep.md` §2.4) — the build verb is
    /// derived from the meter, so there is nothing for it to clear. A stale client sending it gets an
    /// error rather than a no-op it would read as success.
    #[test]
    fn parse_refuses_the_retired_abandon_improvement() {
        for line in [
            "abandon_improvement 1 forage 4 7",
            "abandon 1 hunt game_test",
            // The per-entry and per-site kit overrides, retired with `docs/plan_pool_toe.md` §4.
            "build_kit 0 12 34 kit tillage",
            "upkeep_kit 0 game_deer_07 kit none",
        ] {
            assert!(
                parse_command_line(line).is_err(),
                "the retired verb must not parse: {line}"
            );
        }
    }

    /// **`work_priority` names a BAND, a SOURCE and a LEVEL** — `abandon`'s grammar with a
    /// different trailing token, because it addresses the same thing in the same words
    /// (`docs/plan_standing_upkeep.md` §4.9 item 9b). Both source shapes, and the level case-folded
    /// exactly as `upkeep_mode`'s mode is.
    #[test]
    fn parse_work_priority_reads_the_band_the_source_and_the_level() {
        assert_eq!(
            parse_command_line("work_priority 1 7 4 9 low").unwrap(),
            CommandPayload::WorkPriority {
                faction_id: 1,
                band_id: 7,
                target_x: Some(4),
                target_y: Some(9),
                herd_id: None,
                level: "low".to_string(),
                material: None,
                branch: None,
            }
        );
        assert_eq!(
            parse_command_line("work_priority 1 7 herd_aurochs HIGH").unwrap(),
            CommandPayload::WorkPriority {
                faction_id: 1,
                band_id: 7,
                target_x: None,
                target_y: None,
                herd_id: Some("herd_aurochs".to_string()),
                level: "high".to_string(),
                material: None,
                branch: None,
            }
        );
    }

    /// **`stop_labor` reads the band and any of the five source shapes** (#871): a tile, a herd, a
    /// working (`<x> <y> <material>`), a tile improvement (`<branch> <x> <y>`) and the Roadwork pool
    /// (the lone token `roadwork`), with no trailing level and a refusal when no source is named.
    #[test]
    fn the_proposal_verbs_parse_and_render_back() {
        let approve = parse_command_line("approve_proposal 1 7").unwrap();
        assert_eq!(
            approve,
            CommandPayload::ApproveProposal {
                faction_id: 1,
                band_id: 7
            }
        );
        assert_eq!(render_command_line(&approve), "approve_proposal 1 7");
        let defer = parse_command_line("defer_proposal 1 7 food_stores:storage_pit@4,9").unwrap();
        assert_eq!(
            defer,
            CommandPayload::DeferProposal {
                faction_id: 1,
                band_id: 7,
                build_key: "food_stores:storage_pit@4,9".to_string()
            }
        );
        assert_eq!(
            render_command_line(&defer),
            "defer_proposal 1 7 food_stores:storage_pit@4,9"
        );
        assert!(parse_command_line("approve_proposal 1").is_err());
        assert!(parse_command_line("defer_proposal 1 7").is_err());
    }

    #[test]
    fn band_order_parses_and_renders_back_in_all_three_forms() {
        let set = parse_command_line("band_order 1 7 stone set 60 HIGH").unwrap();
        assert_eq!(
            set,
            CommandPayload::BandOrder {
                faction_id: 1,
                band_id: 7,
                kind: "stone".to_string(),
                action: BandOrderAction::Set {
                    target: 60,
                    priority: "high".to_string(),
                },
                row: None,
            }
        );
        assert_eq!(
            render_command_line(&set),
            "band_order 1 7 stone set 60 high"
        );
        for (line, action) in [
            ("band_order 1 7 stone release", BandOrderAction::Release),
            ("band_order 1 7 stone claim", BandOrderAction::Claim),
        ] {
            let parsed = parse_command_line(line).unwrap();
            assert_eq!(
                parsed,
                CommandPayload::BandOrder {
                    faction_id: 1,
                    band_id: 7,
                    kind: "stone".to_string(),
                    action,
                    row: None,
                }
            );
            assert_eq!(render_command_line(&parsed), line);
        }
        for (line, row) in [
            (
                "band_order 1 7 food release 12 5",
                BandOrderRow::Tile { x: 12, y: 5 },
            ),
            (
                "band_order 1 7 food claim boar_east",
                BandOrderRow::Herd {
                    id: "boar_east".to_string(),
                },
            ),
        ] {
            let parsed = parse_command_line(line).unwrap();
            let CommandPayload::BandOrder { row: found, .. } = &parsed else {
                panic!("a band order");
            };
            assert_eq!(found.as_ref(), Some(&row));
            assert_eq!(render_command_line(&parsed), line);
        }
        assert!(parse_command_line("band_order 1 7 stone set 60").is_err());
        assert!(parse_command_line("band_order 1 7 stone set").is_err());
        assert!(parse_command_line("band_order 1 7 stone").is_err());
        assert!(parse_command_line("band_order 1 7 stone drop").is_err());
    }

    #[test]
    fn parse_stop_labor_reads_every_source_shape() {
        let stop =
            |x, y, herd: Option<&str>, material: Option<&str>, branch: Option<&str>, roadwork| {
                CommandPayload::StopLabor {
                    faction_id: 1,
                    band_id: 7,
                    target_x: x,
                    target_y: y,
                    herd_id: herd.map(str::to_string),
                    material: material.map(str::to_string),
                    branch: branch.map(str::to_string),
                    roadwork,
                }
            };
        assert_eq!(
            parse_command_line("stop_labor 1 7 4 9").unwrap(),
            stop(Some(4), Some(9), None, None, None, false)
        );
        assert_eq!(
            parse_command_line("stop_labor 1 7 game_deer_3").unwrap(),
            stop(None, None, Some("game_deer_3"), None, None, false)
        );
        assert_eq!(
            parse_command_line("stop_labor 1 7 4 9 wood").unwrap(),
            stop(Some(4), Some(9), None, Some("wood"), None, false)
        );
        assert_eq!(
            parse_command_line("stop_labor 1 7 route 4 9").unwrap(),
            stop(Some(4), Some(9), None, None, Some("route"), false)
        );
        assert_eq!(
            parse_command_line("stop_labor 1 7 roadwork").unwrap(),
            stop(None, None, None, None, None, true)
        );
        assert!(
            parse_command_line("stop_labor 1 7").is_err(),
            "a stop with no source names nothing to stop"
        );
    }

    /// ⛔ **THE SITE SOURCE GRAMMAR NAMES A WORKING AND A ROAD** (`docs/plan_site_crews.md` §2.4) —
    /// `<x> <y> <material>` and `<branch> <x> <y>` (`route 4 9`), on every queue verb, with the tile and herd forms
    /// untouched. A working's material rides where `fell` carries it; the branch
    /// token leads, because the same tile pair alone names the patch.
    #[test]
    fn the_queue_verbs_name_a_working_and_a_road() {
        assert_eq!(
            parse_command_line("work_priority 1 7 4 9 wood low").unwrap(),
            CommandPayload::WorkPriority {
                faction_id: 1,
                band_id: 7,
                target_x: Some(4),
                target_y: Some(9),
                herd_id: None,
                level: "low".to_string(),
                material: Some("wood".to_string()),
                branch: None,
            }
        );
        assert_eq!(
            parse_command_line("unqueue 1 route 4 9").unwrap(),
            CommandPayload::Unqueue {
                faction_id: 1,
                target_x: Some(4),
                target_y: Some(9),
                herd_id: None,
                material: None,
                branch: Some("route".to_string()),
            }
        );
        assert_eq!(
            parse_command_line("abandon 1 4 9 stone").unwrap(),
            CommandPayload::Abandon {
                faction_id: 1,
                target_x: Some(4),
                target_y: Some(9),
                herd_id: None,
                material: Some("stone".to_string()),
                branch: None,
            }
        );
        assert_eq!(
            parse_command_line("abandon 1 4 9").unwrap(),
            CommandPayload::Abandon {
                faction_id: 1,
                target_x: Some(4),
                target_y: Some(9),
                herd_id: None,
                material: None,
                branch: None,
            },
            "the bare tile is still the place"
        );
        // A lone `route` is still a herd id — the branch form is the three-token one.
        assert!(matches!(
            parse_command_line("work_priority 1 7 route high"),
            Ok(CommandPayload::WorkPriority {
                herd_id: Some(_),
                branch: None,
                ..
            })
        ));
        // …and a road with a bad coordinate fails on the coordinate, never as a working.
        assert!(matches!(
            parse_command_line("work_priority 1 7 route x 9 high"),
            Err(CommandParseError::InvalidInteger { .. })
        ));
    }

    /// **The LEVEL is not validated here, and the arity is** — `upkeep_mode`'s rule, for its reason:
    /// which levels exist is the sim's to say (it refuses an unknown one by name), but a missing or
    /// extra token is a typo and guessing at one would rank a row the player never named.
    #[test]
    fn parse_work_priority_takes_any_level_token_but_needs_a_source() {
        assert!(matches!(
            parse_command_line("work_priority 1 7 4 9 sideways"),
            Ok(CommandPayload::WorkPriority { .. })
        ));
        assert!(matches!(
            parse_command_line("work_priority 1 7"),
            Err(CommandParseError::MissingArgument("level"))
        ));
        assert!(matches!(
            parse_command_line("work_priority 1 7 low"),
            Err(CommandParseError::MissingArgument("source"))
        ));
        assert!(matches!(
            parse_command_line("work_priority 1 7 4 9 wood extra low"),
            Err(CommandParseError::UnexpectedToken(_))
        ));
    }

    #[test]
    fn parse_station_expedition_reads_four_tokens_and_an_optional_kit() {
        assert_eq!(
            parse_command_line("station_expedition 0 7 4 12").unwrap(),
            CommandPayload::StationExpedition {
                faction_id: 0,
                band_id: Some(7),
                party_workers: 4,
                host_band_id: 12,
                kit_id: None,
            }
        );
        let CommandPayload::StationExpedition { kit_id, .. } =
            parse_command_line("station_expedition 0 7 4 12 kit none").unwrap()
        else {
            panic!("a station order parses to a station payload");
        };
        assert_eq!(kit_id.as_deref(), Some("none"));
        assert!(parse_command_line("station_expedition 0 7 4").is_err());
        assert!(parse_command_line("station_expedition 0 7 4 12 food 3").is_err());
        assert!(parse_command_line("station_expedition 0 7 4 12 kit a kit b").is_err());
        assert!(parse_command_line("station_expedition 0 7 4 12 kit").is_err());
    }

    /// **`bench_auto` takes a band and `on|off`; `bench_auto_skip` takes a band alone.**
    #[test]
    fn parse_bench_auto_verbs() {
        assert_eq!(
            parse_command_line("bench_auto 1 7 on").unwrap(),
            CommandPayload::BenchAuto {
                faction_id: 1,
                band_id: 7,
                enabled: true,
            }
        );
        assert_eq!(
            parse_command_line("bench_auto 1 7 OFF").unwrap(),
            CommandPayload::BenchAuto {
                faction_id: 1,
                band_id: 7,
                enabled: false,
            }
        );
        assert!(parse_command_line("bench_auto 1 7").is_err());
        assert!(parse_command_line("bench_auto 1 7 sideways").is_err());
        assert!(parse_command_line("bench_auto 1 7 on extra").is_err());
        assert_eq!(
            parse_command_line("bench_auto_skip 1 7").unwrap(),
            CommandPayload::BenchAutoSkip {
                faction_id: 1,
                band_id: 7,
            }
        );
        assert!(parse_command_line("bench_auto_skip 1").is_err());
        assert!(parse_command_line("bench_auto_skip 1 7 extra").is_err());
    }

    /// **`bench_priority` names a BAND and a LEVEL, and no source at all** — the bench family's own
    /// shape (`bench_enqueue` / the queue edits are all `<faction> <band> …`), and
    /// deliberately not a `work_priority` token: that grammar reads a lone token as a **herd id**, so
    /// `work_priority <f> <b> bench low` would be ambiguous with a herd named `bench`.
    #[test]
    fn parse_bench_priority_reads_the_band_and_the_level() {
        assert_eq!(
            parse_command_line("bench_priority 1 7 order 2 low").unwrap(),
            CommandPayload::BenchPriority {
                faction_id: 1,
                band_id: 7,
                order: 2,
                level: "low".to_string(),
            }
        );
        // Case-folded, exactly as `upkeep_mode`'s mode and `work_priority`'s level are.
        assert_eq!(
            parse_command_line("bench_priority 1 7 order 0 HIGH").unwrap(),
            CommandPayload::BenchPriority {
                faction_id: 1,
                band_id: 7,
                order: 0,
                level: "high".to_string(),
            }
        );
    }

    /// **The LEVEL is not validated here, and the arity is** — the rule `upkeep_mode` and
    /// `work_priority` both carry: which levels exist is the sim's to say (it refuses an unknown one
    /// by name), but a missing or extra token is a typo.
    #[test]
    fn parse_bench_priority_takes_any_level_token_but_exactly_three() {
        assert!(matches!(
            parse_command_line("bench_priority 1 7 order 0 sideways"),
            Ok(CommandPayload::BenchPriority { .. })
        ));
        assert!(matches!(
            parse_command_line("bench_priority 1 7 order 0"),
            Err(CommandParseError::MissingArgument("level"))
        ));
        assert!(matches!(
            parse_command_line("bench_priority 1 7 order 0 low extra"),
            Err(CommandParseError::UnexpectedToken(_))
        ));
    }

    /// **The bench queue's four verbs** — an enqueue names its recipe and its COUNT (required: every
    /// order has one) and may name a crew; the three edits name an order index. Each round-trips
    /// through the proto, so the text and the wire cannot read one line two ways.
    #[test]
    fn parse_the_bench_queue_verbs_and_round_trip_them() {
        let lines = [
            (
                "bench_enqueue 1 7 recipe spears count 3",
                CommandPayload::BenchEnqueue {
                    faction_id: 1,
                    band_id: 7,
                    recipe_id: "spears".to_string(),
                    count: 3,
                },
            ),
            (
                "bench_order_count 1 7 order 1 count 5",
                CommandPayload::BenchOrderCount {
                    faction_id: 1,
                    band_id: 7,
                    order: 1,
                    count: 5,
                },
            ),
            (
                "bench_remove 1 7 order 0",
                CommandPayload::BenchRemoveOrder {
                    faction_id: 1,
                    band_id: 7,
                    order: 0,
                },
            ),
            (
                "bench_raise 1 7 order 2",
                CommandPayload::BenchRaiseOrder {
                    faction_id: 1,
                    band_id: 7,
                    order: 2,
                },
            ),
            (
                "bench_enqueue_kit 1 7 kit stalking kits 3 recipe spears recipe sled",
                CommandPayload::BenchEnqueueKit {
                    faction_id: 1,
                    band_id: 7,
                    kit_id: "stalking".to_string(),
                    kits: 3,
                    recipes: vec!["spears".to_string(), "sled".to_string()],
                },
            ),
            (
                "bench_remove_kit 1 7 kit_order 3",
                CommandPayload::BenchRemoveKit {
                    faction_id: 1,
                    band_id: 7,
                    kit_order: 3,
                },
            ),
            (
                "bench_move 1 7 order 2 priority high place 0",
                CommandPayload::BenchMove {
                    faction_id: 1,
                    band_id: 7,
                    target: BenchMoveTarget::Order(2),
                    level: "high".to_string(),
                    place: 0,
                },
            ),
            (
                "bench_move 1 7 kit_order 3 priority low place 4",
                CommandPayload::BenchMove {
                    faction_id: 1,
                    band_id: 7,
                    target: BenchMoveTarget::KitOrder(3),
                    level: "low".to_string(),
                    place: 4,
                },
            ),
            (
                "bench_kit_count 1 7 kit_order 3 count 9",
                CommandPayload::BenchKitCount {
                    faction_id: 1,
                    band_id: 7,
                    kit_order: 3,
                    count: 9,
                },
            ),
            (
                "bench_raise_kit 1 7 kit_order 3",
                CommandPayload::BenchRaiseKit {
                    faction_id: 1,
                    band_id: 7,
                    kit_order: 3,
                },
            ),
        ];
        for (line, expected) in lines {
            let parsed = parse_command_line(line).expect(line);
            assert_eq!(parsed, expected, "{line}");
            let envelope = crate::commands::CommandEnvelope {
                payload: parsed.clone(),
                correlation_id: None,
            };
            let bytes = envelope.encode_to_vec().expect("encodes");
            let decoded = crate::commands::CommandEnvelope::decode(&bytes).expect("decodes");
            assert_eq!(decoded.payload, parsed, "{line} survives the proto");
        }
        assert!(matches!(
            parse_command_line("bench_enqueue 1 7 recipe spears"),
            Err(CommandParseError::MissingArgument("count"))
        ));
        assert!(matches!(
            parse_command_line("bench_remove 1 7"),
            Err(CommandParseError::MissingArgument("order"))
        ));
        assert!(
            parse_command_line("set_bench 1 7 recipe spears").is_err(),
            "the retired verb is gone, not aliased"
        );
    }

    /// **`upkeep_mode` names a BAND and a MODE, and nothing else** — maintenance is a band-level
    /// standing role (`docs/plan_standing_upkeep.md` §2.5), so there is no source in this grammar at
    /// all. It governs the one keeping pool left, `roadwork` (`docs/plan_site_crews.md` §1).
    #[test]
    fn parse_upkeep_mode_reads_the_band_and_the_mode() {
        assert_eq!(
            parse_command_line("upkeep_mode 1 7 priority").unwrap(),
            CommandPayload::UpkeepMode {
                faction_id: 1,
                band_id: 7,
                mode: "priority".to_string(),
            }
        );
        // Case-folded, like every other token language in this parser.
        assert_eq!(
            parse_command_line("upkeep_mode 1 7 SPREAD").unwrap(),
            CommandPayload::UpkeepMode {
                faction_id: 1,
                band_id: 7,
                mode: "spread".to_string(),
            }
        );
    }

    /// **The MODE is not validated here, and the arity is.** Which modes exist is the sim's to say —
    /// it refuses an unknown one by name, exactly as it refuses an unknown kit — but a missing or
    /// extra token is a typo, and a parser that guessed at one would apply a mode the player never
    /// typed.
    #[test]
    fn parse_upkeep_mode_takes_any_token_but_exactly_three() {
        assert!(matches!(
            parse_command_line("upkeep_mode 1 7 sideways"),
            Ok(CommandPayload::UpkeepMode { .. })
        ));
        assert!(matches!(
            parse_command_line("upkeep_mode 1 7"),
            Err(CommandParseError::MissingArgument("mode"))
        ));
        assert!(matches!(
            parse_command_line("upkeep_mode 1 7 spread extra"),
            Err(CommandParseError::UnexpectedToken(_))
        ));
    }

    /// The patch is the **rest of the line**, verbatim: a compact JSON object carries spaces inside
    /// its string values, and whitespace-tokenizing then re-joining would corrupt them (and any
    /// deliberate formatting). Only the verb and the kind are tokens.
    #[test]
    fn parse_set_config_override_takes_the_rest_of_the_line_verbatim() {
        let json = r#"{"forage": {"per_worker_biomass_capacity": 12.0}, "note": "a b  c"}"#;
        assert_eq!(
            parse_command_line(&format!("set_config_override labor {json}")).unwrap(),
            CommandPayload::SetConfigOverride {
                kind: ConfigOverrideKind::Labor,
                patch_json: json.to_string(),
            }
        );
    }

    /// An unknown kind is rejected, never defaulted — guessing which config a designer meant to
    /// retune would install numbers nobody asked for.
    #[test]
    fn parse_set_config_override_rejects_an_unknown_kind() {
        assert!(matches!(
            parse_command_line("set_config_override flora {}"),
            Err(CommandParseError::InvalidConfigOverrideKind(kind)) if kind == "flora"
        ));
        assert!(matches!(
            parse_command_line("set_config_override labor"),
            Err(CommandParseError::MissingArgument(
                "config override patch json"
            ))
        ));
        assert!(matches!(
            parse_command_line("set_config_override"),
            Err(CommandParseError::MissingArgument("config override kind"))
        ));
    }

    #[test]
    fn parse_clear_config_overrides() {
        assert_eq!(
            parse_command_line("clear_config_overrides").unwrap(),
            CommandPayload::ClearConfigOverrides
        );
    }

    /// ⛔ **THE OPENING LOADOUT'S NAMED TAIL PARSES INTO BOTH HALVES, IN ORDER.**
    ///
    /// The grammar is closed: anything that is neither `kit` nor `material` is a misunderstanding of
    /// the verb and is refused rather than dropped, because a silently ignored token would spend the
    /// player's budget on something other than what they typed.
    #[test]
    fn parse_set_starting_loadout_reads_kits_and_materials() {
        assert_eq!(
            parse_command_line(
                "set_starting_loadout 0 4 kit big_game 6 kit trapping 3 material bone 3 material fibre 17"
            )
            .unwrap(),
            CommandPayload::SetStartingLoadout {
                faction_id: 0,
                band_id: 4,
                kits: vec![
                    crate::commands::StartingKitAllocation {
                        kit_id: "big_game".to_string(),
                        count: 6,
                    },
                    crate::commands::StartingKitAllocation {
                        kit_id: "trapping".to_string(),
                        count: 3,
                    },
                ],
                materials: vec![
                    crate::StartingMaterialAllocation {
                        material_id: "bone".to_string(),
                        units: 3,
                    },
                    crate::StartingMaterialAllocation {
                        material_id: "fibre".to_string(),
                        units: 17,
                    },
                ],
            }
        );
    }

    /// **An empty tail is a real order** — *spend nothing*, a replacement that empties the
    /// loadout — and not a missing argument.
    #[test]
    fn parse_set_starting_loadout_accepts_an_empty_allocation() {
        assert_eq!(
            parse_command_line("set_starting_loadout 0 4").unwrap(),
            CommandPayload::SetStartingLoadout {
                faction_id: 0,
                band_id: 4,
                kits: Vec::new(),
                materials: Vec::new(),
            }
        );
    }

    #[test]
    fn parse_set_starting_loadout_refuses_a_token_it_does_not_know() {
        assert!(matches!(
            parse_command_line("set_starting_loadout 0 4 gear big_game 1"),
            Err(CommandParseError::UnexpectedArgument(token)) if token == "gear"
        ));
        assert!(matches!(
            parse_command_line("set_starting_loadout 0 4 kit big_game"),
            Err(CommandParseError::MissingArgument(
                "set_starting_loadout kit count"
            ))
        ));
        assert!(matches!(
            parse_command_line("set_starting_loadout"),
            Err(CommandParseError::MissingArgument("faction_id"))
        ));
    }

    /// **MIGRATION MODE IS A BARE `follow` TOKEN ON THE HUNT LINE** — it is lifted out of the tail
    /// wherever it sits, renders last, and the line parses back to the payload it came from. Absent,
    /// the flag is off.
    #[test]
    fn a_hunt_line_carries_migration_mode_as_a_bare_follow_token() {
        let parsed = |line: &str| {
            let Ok(CommandPayload::AssignLabor {
                move_with_herd,
                workers,
                fauna_id,
                kit_id,
                ..
            }) = parse_command_line(line)
            else {
                panic!("{line:?} must parse as assign_labor");
            };
            (move_with_herd, workers, fauna_id, kit_id)
        };
        assert_eq!(
            parsed("assign_labor 0 7 hunt herd_a 0.5 4 follow"),
            (true, 4, Some("herd_a".to_string()), None)
        );
        assert_eq!(
            parsed("assign_labor 0 7 hunt herd_a follow 4 kit spear"),
            (
                true,
                4,
                Some("herd_a".to_string()),
                Some("spear".to_string())
            )
        );
        assert!(!parsed("assign_labor 0 7 hunt herd_a 4").0);

        let payload = parse_command_line("assign_labor 0 7 hunt herd_a 0.5 4 kit spear follow")
            .expect("the line parses");
        let rendered = render_command_line(&payload);
        assert!(rendered.ends_with(" follow"), "rendered: {rendered}");
        assert_eq!(parse_command_line(&rendered).expect("round trip"), payload);

        let unset = parse_command_line("assign_labor 0 7 hunt herd_a 4").expect("parses");
        assert!(!render_command_line(&unset).contains("follow"));
    }

    /// The rendered line is the grammar's: it parses back to the payload it was rendered from.
    #[test]
    fn a_rendered_command_line_parses_back_to_itself() {
        let assign_with =
            |role: &str,
             x: Option<u32>,
             fauna: Option<&str>,
             floor: Option<f32>,
             kit: Option<&str>| CommandPayload::AssignLabor {
                faction_id: 1,
                band_id: Some(7001),
                role: role.to_owned(),
                workers: 5,
                target_x: x,
                target_y: x.map(|x| x + 1),
                fauna_id: fauna.map(str::to_owned),
                policy: None,
                species: None,
                floor,
                kit_id: kit.map(str::to_owned),
                take_species: Vec::new(),
                move_with_herd: false,
                leave_kill: false,
            };
        let assign = |role: &str, x: Option<u32>, fauna: Option<&str>| {
            assign_with(role, x, fauna, None, None)
        };
        for payload in [
            assign("forage", Some(3), None),
            assign("hunt", None, Some("game_boar_05")),
            assign("scout", None, None),
            CommandPayload::MoveBand {
                faction_id: 1,
                band_id: Some(7001),
                target_x: 4,
                target_y: 9,
            },
            CommandPayload::SplitBand {
                faction_id: 1,
                band_id: Some(7001),
                workers: 4,
            },
            CommandPayload::Orders {
                faction_id: 1,
                directive: OrdersDirective::Ready,
            },
            CommandPayload::SetStartingLoadout {
                faction_id: 1,
                band_id: 7001,
                kits: vec![
                    crate::commands::StartingKitAllocation {
                        kit_id: "gathering".to_owned(),
                        count: 8,
                    },
                    crate::commands::StartingKitAllocation {
                        kit_id: "big_game".to_owned(),
                        count: 9,
                    },
                ],
                materials: vec![crate::commands::StartingMaterialAllocation {
                    material_id: "fibre".to_owned(),
                    units: 17,
                }],
            },
        ] {
            let line = render_command_line(&payload);
            let back = parse_command_line(&line).unwrap_or_else(|err| panic!("`{line}`: {err}"));
            assert_eq!(back, payload, "`{line}`");
        }
        assert_eq!(
            render_command_line(&CommandPayload::SetStartingLoadout {
                faction_id: 1,
                band_id: 7001,
                kits: vec![crate::commands::StartingKitAllocation {
                    kit_id: "gathering".to_owned(),
                    count: 8,
                }],
                materials: Vec::new(),
            }),
            "set_starting_loadout 1 7001 kit gathering 8"
        );
        assert_eq!(
            render_command_line(&assign("forage", Some(3), None)),
            "assign_labor 1 7001 forage 3 4 5"
        );
        let with_kit = assign_with(
            "hunt",
            None,
            Some("game_boar_05"),
            Some(0.5),
            Some("stone_knife"),
        );
        let line = render_command_line(&with_kit);
        assert_eq!(
            line,
            "assign_labor 1 7001 hunt game_boar_05 0.5 5 kit stone_knife"
        );
        assert_eq!(parse_command_line(&line).expect("parses"), with_kit);
        assert_eq!(
            render_command_line(&CommandPayload::Orders {
                faction_id: 2,
                directive: OrdersDirective::Ready,
            }),
            "order 2 ready"
        );
        assert_eq!(command_line_verb("order 2 ready"), ORDERS_VERB);
        let fallback = render_command_line(&CommandPayload::Resync);
        assert!(
            fallback.contains("Resync"),
            "an unrendered verb falls back to its debug form"
        );
        assert_eq!(command_line_verb(&fallback), "Resync");
        assert_eq!(command_line_verb(""), "");
    }

    /// **A city's orders are band-addressed and round-trip** (#865).
    #[test]
    fn the_city_verbs_parse_and_render_back_and_round_trip_the_proto() {
        use crate::commands::{CityOrderAction, CommandEnvelope};
        let cases = [
            (
                "city_focus 0 904 learning",
                CityOrderAction::Focus {
                    focus: "learning".into(),
                },
            ),
            ("city_join 0 904", CityOrderAction::Join),
        ];
        for (line, action) in cases {
            let expected = CommandPayload::CityOrder {
                faction_id: 0,
                band_id: 904,
                action,
            };
            let parsed = parse_command_line(line).expect(line);
            assert_eq!(parsed, expected, "{line}");
            assert_eq!(render_command_line(&parsed), line, "{line}");
            let envelope = CommandEnvelope {
                payload: parsed,
                correlation_id: None,
            };
            let bytes = envelope.encode_to_vec().expect("encodes");
            assert_eq!(
                CommandEnvelope::decode(bytes.as_slice()).expect("decodes"),
                envelope,
                "{line}"
            );
        }
    }

    /// **A tribe's orders are band-addressed and round-trip** (#862): the shapes
    /// `render_command_line` writes parse back to the same payload, and the proto round trip keeps it.
    #[test]
    fn the_battle_verbs_parse_render_back_and_round_trip_the_proto() {
        use crate::commands::CommandEnvelope;
        let cases = [
            (
                "warrior_settings 1 7 defence=0.6 militia=12 pursue=on front=wear_down",
                CommandPayload::WarriorSettings {
                    faction_id: 1,
                    band_id: 7,
                    defence_share: Some(0.6),
                    militia: Some(12),
                    pursue: Some(true),
                    front: Some("wear_down".into()),
                },
            ),
            (
                "warrior_settings 1 7 pursue=off",
                CommandPayload::WarriorSettings {
                    faction_id: 1,
                    band_id: 7,
                    defence_share: None,
                    militia: None,
                    pursue: Some(false),
                    front: None,
                },
            ),
            (
                "battle_order 1 7 army regroup",
                CommandPayload::BattleOrder {
                    faction_id: 1,
                    band_id: 7,
                    group: "army".into(),
                    order: "regroup".into(),
                    pursue: None,
                    front: None,
                    unit: None,
                },
            ),
            (
                "battle_order 1 7 army hold front=strike_hard",
                CommandPayload::BattleOrder {
                    faction_id: 1,
                    band_id: 7,
                    group: "army".into(),
                    order: "hold".into(),
                    pursue: None,
                    front: Some("strike_hard".into()),
                    unit: None,
                },
            ),
            (
                "battle_order 1 7 militia hold pursue=off",
                CommandPayload::BattleOrder {
                    faction_id: 1,
                    band_id: 7,
                    group: "militia".into(),
                    order: "hold".into(),
                    pursue: Some(false),
                    front: None,
                    unit: None,
                },
            ),
            (
                "battle_order 2 7 unit=9 retreat",
                CommandPayload::BattleOrder {
                    faction_id: 2,
                    band_id: 7,
                    group: "unit".into(),
                    order: "retreat".into(),
                    pursue: None,
                    front: None,
                    unit: Some(9),
                },
            ),
            (
                "unit_march 1 4 12 food=6",
                CommandPayload::UnitOrder {
                    faction_id: 1,
                    action: UnitOrderAction::March {
                        unit: 4,
                        target_band: 12,
                        food_turns: Some(6),
                        muster: None,
                        source: None,
                    },
                },
            ),
            (
                "unit_march 1 4 12 tile 3 4 food=6 muster=1,2",
                CommandPayload::UnitOrder {
                    faction_id: 1,
                    action: UnitOrderAction::March {
                        unit: 4,
                        target_band: 12,
                        food_turns: Some(6),
                        muster: Some((1, 2)),
                        source: Some(crate::commands::DealingSource::Tile { x: 3, y: 4 }),
                    },
                },
            ),
            (
                "war_party 1 7 5 9 herd herd-3 food=4",
                CommandPayload::UnitOrder {
                    faction_id: 1,
                    action: UnitOrderAction::WarParty {
                        band_id: 7,
                        count: 5,
                        target_band: 9,
                        target_unit: 0,
                        food_turns: Some(4),
                        source: Some(crate::commands::DealingSource::Herd {
                            id: "herd-3".to_string(),
                        }),
                    },
                },
            ),
            (
                "unit_source 1 4 raze",
                CommandPayload::UnitOrder {
                    faction_id: 1,
                    action: UnitOrderAction::Source {
                        unit: 4,
                        order: "raze".to_string(),
                        band: None,
                    },
                },
            ),
            (
                "unit_source 1 4 take band=9",
                CommandPayload::UnitOrder {
                    faction_id: 1,
                    action: UnitOrderAction::Source {
                        unit: 4,
                        order: "take".to_string(),
                        band: Some(9),
                    },
                },
            ),
            (
                "unit_attack 1 4 17",
                CommandPayload::UnitOrder {
                    faction_id: 1,
                    action: UnitOrderAction::Attack {
                        unit: 4,
                        enemy_unit: 17,
                        muster: None,
                    },
                },
            ),
            (
                "unit_march 1 4 12",
                CommandPayload::UnitOrder {
                    faction_id: 1,
                    action: UnitOrderAction::March {
                        unit: 4,
                        target_band: 12,
                        food_turns: None,
                        muster: None,
                        source: None,
                    },
                },
            ),
            (
                "unit_recall 1 4",
                CommandPayload::UnitOrder {
                    faction_id: 1,
                    action: UnitOrderAction::Recall { unit: 4 },
                },
            ),
            (
                "unit_victory 1 4 conquer",
                CommandPayload::UnitOrder {
                    faction_id: 1,
                    action: UnitOrderAction::Victory {
                        unit: 4,
                        order: "conquer".into(),
                    },
                },
            ),
        ];
        for (line, payload) in cases {
            assert_eq!(parse_command_line(line).expect(line), payload, "{line}");
            assert_eq!(render_command_line(&payload), line);
            let envelope = CommandEnvelope {
                payload,
                correlation_id: None,
            };
            let bytes = envelope.encode_to_vec().expect("encode");
            assert_eq!(
                CommandEnvelope::decode(&bytes).expect("decode"),
                envelope,
                "{line}"
            );
        }
    }

    #[test]
    fn the_unit_verbs_parse_and_render_back() {
        for line in [
            "unit_new 1 3",
            "war_party 1 7 5 9",
            "war_party 1 7 5 9 food=4",
            "war_party 1 7 5 unit=17",
            "war_party 1 7 5 unit=17 food=4",
            "unit_resize 1 4 9",
            "unit_disband 1 4",
            "unit_rename 1 4 Old Guard",
            "unit_rename 1 4",
            "unit_orders 1 4 follow",
            "unit_orders 1 4 defence=0.25 front=wear_down pursue=off",
            "unit_request 1 4 spear 5",
            "unit_request 1 4 spear default",
            "unit_move 1 4 2",
            "unit_station 1 4 3",
            "unit_headquarters 1 4 at=0,7",
            "unit_headquarters 1 4 band=3",
            "unit_headquarters 1 4 with=9",
            "assign_leader 1 2 unit=4 fill=3",
            "unit_march 1 4 12 food=6 muster=3,0",
            "unit_march 1 4 12 muster=3,0",
            "unit_attack 1 4 17 muster=5,6",
            "muster_add 1 3 0 Ford camp",
            "muster_rename 1 2 North ford",
            "muster_remove 1 2",
            "muster_default 1 2",
            "muster_default 1 none",
        ] {
            let payload = parse_command_line(line).expect(line);
            assert_eq!(render_command_line(&payload), line);
        }
    }

    #[test]
    fn a_march_takes_its_key_tokens_in_any_order() {
        let both = parse_command_line("unit_march 1 4 12 muster=3,0 food=6").expect("both");
        assert_eq!(
            both,
            parse_command_line("unit_march 1 4 12 food=6 muster=3,0").expect("both")
        );
        assert_eq!(
            render_command_line(&both),
            "unit_march 1 4 12 food=6 muster=3,0"
        );
    }

    #[test]
    fn the_muster_verbs_refuse_what_their_grammar_does_not_take() {
        for line in [
            "muster_add 1",
            "muster_add 1 3",
            "muster_add 1 x 2 Ford",
            "muster_rename 1",
            "muster_rename 1 x Ford",
            "muster_remove 1",
            "muster_remove 1 2 extra",
            "muster_default 1",
            "muster_default 1 none extra",
            "unit_attack 1 4 17 food=6",
            "unit_attack 1 4 17 muster=3",
            "unit_attack 1 4 17 muster=a,b",
            "unit_attack 1 4 17 muster=3,0 muster=4,0",
            "unit_march 1 4 12 muster",
            "unit_march 1 4 12 food=6 food=7",
        ] {
            assert!(parse_command_line(line).is_err(), "{line}");
        }
    }

    #[test]
    fn the_unit_verbs_refuse_what_their_grammar_does_not_take() {
        for line in [
            "unit_new 1",
            "unit_new 1 x",
            "unit_new 1 3 extra",
            "war_party 1 7",
            "war_party 1 7 many 9",
            "war_party 1 7 5 9 vanguard",
            "war_party 1 7 5 unit=",
            "war_party 1 7 5 unit=x",
            "warrior_settings 1 7 militia=half",
            "unit_resize 1 4",
            "unit_orders 1 4",
            "unit_orders 1 4 follow pursue=on",
            "unit_orders 1 4 front=charge",
            "unit_orders 1 4 stance=on",
            "unit_request 1 4 spear",
            "unit_request 1 4 spear lots",
            "unit_move 1 4",
            "unit_station 1 4",
            "unit_disband 1 4 extra",
        ] {
            assert!(parse_command_line(line).is_err(), "{line}");
        }
    }

    #[test]
    fn the_battle_verbs_refuse_what_their_grammar_does_not_take() {
        for line in [
            "warrior_settings 1 7",
            "warrior_settings 1 7 militia=most",
            "warrior_settings 1 7 defence=lots",
            "warrior_settings 1 7 stance=on",
            "warrior_settings 1 7 half",
            "warrior_settings 1 7 front=charge",
            "battle_order 1 7 army",
            "battle_order 1 7 pack hold",
            "battle_order 1 7 army charge",
            "battle_order 1 7 army hold extra",
            "battle_order 1 7 army hold pursue=maybe",
        ] {
            assert!(parse_command_line(line).is_err(), "{line}");
        }
    }

    #[test]
    fn assign_leader_parses_renders_back_and_round_trips_the_proto() {
        use crate::commands::{CommandEnvelope, LeaderPostTarget};
        let cases = [
            (
                "assign_leader 0 7 band=904",
                LeaderPostTarget::Band(904),
                None,
            ),
            (
                "assign_leader 0 7 tribe=2",
                LeaderPostTarget::Tribe(2),
                None,
            ),
            (
                "assign_leader 0 7 tribe=2 fill=9",
                LeaderPostTarget::Tribe(2),
                Some(9),
            ),
            ("assign_leader 0 7 unit=4", LeaderPostTarget::Unit(4), None),
            ("assign_leader 0 7 pool", LeaderPostTarget::Pool, None),
            (
                "assign_leader 0 7 pool fill=9",
                LeaderPostTarget::Pool,
                Some(9),
            ),
        ];
        for (line, target, fill) in cases {
            let expected = CommandPayload::AssignLeader {
                faction_id: 0,
                leader_id: 7,
                target,
                fill,
            };
            let parsed = parse_command_line(line).expect(line);
            assert_eq!(parsed, expected, "{line}");
            assert_eq!(render_command_line(&parsed), line, "{line}");
            let envelope = CommandEnvelope {
                payload: parsed,
                correlation_id: None,
            };
            let bytes = envelope.encode_to_vec().expect(line);
            let decoded = CommandEnvelope::decode(&bytes).expect(line);
            assert_eq!(decoded.payload, expected, "{line}");
        }
        for line in [
            "assign_leader 0 7",
            "assign_leader 0 7 city=1",
            "assign_leader 0 7 band=904 9",
        ] {
            assert!(parse_command_line(line).is_err(), "{line}");
        }
    }

    #[test]
    fn the_tribe_verbs_parse_and_render_back_and_round_trip_the_proto() {
        use crate::commands::{CommandEnvelope, TribeOrderAction};
        let cases = [
            (
                "tribe_work 0 904 food_stores 14 11",
                TribeOrderAction::Work {
                    branch: "food_stores".into(),
                    x: 14,
                    y: 11,
                    target_rung: None,
                    priority: None,
                },
            ),
            (
                "tribe_work 0 904 food_stores 14 11 food_stores:storage_pit high",
                TribeOrderAction::Work {
                    branch: "food_stores".into(),
                    x: 14,
                    y: 11,
                    target_rung: Some("food_stores:storage_pit".into()),
                    priority: Some("high".into()),
                },
            ),
            (
                "tribe_work 0 904 stop food_stores 14 11",
                TribeOrderAction::StopWork {
                    branch: "food_stores".into(),
                    x: 14,
                    y: 11,
                },
            ),
            (
                "tribe_levy 0 904 low",
                TribeOrderAction::Levy {
                    level: "low".into(),
                },
            ),
            ("tribe_scout 0 904 6", TribeOrderAction::Scout { range: 6 }),
            (
                "tribe_rename 0 904 New Oskar",
                TribeOrderAction::Rename {
                    name: "New Oskar".into(),
                },
            ),
            (
                "tribe_proposal 0 904 approve monument@44,28",
                TribeOrderAction::ApproveProposal {
                    key: "monument@44,28".into(),
                },
            ),
            (
                "tribe_proposal 0 904 defer road:3-7",
                TribeOrderAction::DeferProposal {
                    key: "road:3-7".into(),
                },
            ),
        ];
        for (line, action) in cases {
            let expected = CommandPayload::TribeOrder {
                faction_id: 0,
                band_id: 904,
                action,
            };
            let parsed = parse_command_line(line).expect(line);
            assert_eq!(parsed, expected, "{line}");
            assert_eq!(render_command_line(&parsed), line, "{line}");
            let envelope = CommandEnvelope {
                payload: parsed,
                correlation_id: None,
            };
            let bytes = envelope.encode_to_vec().expect("encodes");
            assert_eq!(
                CommandEnvelope::decode(bytes.as_slice()).expect("decodes"),
                envelope,
                "{line}"
            );
        }
        // An unknown level is the sim's to refuse by name, so the parser passes it through lowered.
        assert_eq!(
            parse_command_line("tribe_levy 0 904 SIDEWAYS").unwrap(),
            CommandPayload::TribeOrder {
                faction_id: 0,
                band_id: 904,
                action: TribeOrderAction::Levy {
                    level: "sideways".into()
                },
            }
        );
        assert!(matches!(
            parse_command_line("tribe_work 0 904"),
            Err(CommandParseError::MissingArgument(_))
        ));
    }

    /// **The logistics verbs (#1075) round-trip** text -> payload -> text -> protobuf -> payload.
    #[test]
    fn the_logistics_verbs_round_trip() {
        let cases = [
            (
                "supply_move 0 904 905 provisions 12",
                CommandPayload::SupplyMove {
                    faction_id: 0,
                    from_band: 904,
                    to_band: 905,
                    good: "provisions".into(),
                    amount: 12,
                    store: None,
                },
            ),
            (
                "supply_move 0 store 14 9 food_stores 905 provisions 12",
                CommandPayload::SupplyMove {
                    faction_id: 0,
                    from_band: 905,
                    to_band: 905,
                    good: "provisions".into(),
                    amount: 12,
                    store: Some(SupplyStoreSource {
                        x: 14,
                        y: 9,
                        branch: "food_stores".into(),
                    }),
                },
            ),
            (
                "supply_fill 0 905",
                CommandPayload::SupplyFill {
                    faction_id: 0,
                    to_band: 905,
                    good: None,
                },
            ),
            (
                "supply_fill 0 905 hide",
                CommandPayload::SupplyFill {
                    faction_id: 0,
                    to_band: 905,
                    good: Some("hide".into()),
                },
            ),
            (
                "supply_not_now 0 905 fodder",
                CommandPayload::SupplyNotNow {
                    faction_id: 0,
                    band_id: 905,
                    good: "fodder".into(),
                },
            ),
            (
                "store_goal 0 4 7 food_stores provisions 120",
                CommandPayload::StoreGoal {
                    faction_id: 0,
                    x: 4,
                    y: 7,
                    branch: "food_stores".into(),
                    good: "provisions".into(),
                    value: Some(120),
                },
            ),
            (
                "store_goal 0 4 7 goods_stores hide clear",
                CommandPayload::StoreGoal {
                    faction_id: 0,
                    x: 4,
                    y: 7,
                    branch: "goods_stores".into(),
                    good: "hide".into(),
                    value: None,
                },
            ),
            (
                "band_goal 0 904 food 10",
                CommandPayload::BandGoal {
                    faction_id: 0,
                    band_id: 904,
                    good: "food".into(),
                    value: 10,
                },
            ),
        ];
        for (line, expected) in cases {
            let parsed = parse_command_line(line).unwrap();
            assert_eq!(parsed, expected, "{line}");
            assert_eq!(render_command_line(&parsed), line, "{line}");
            let envelope = crate::CommandEnvelope {
                payload: parsed,
                correlation_id: None,
            };
            let bytes = envelope.encode_to_vec().expect("encodes");
            assert_eq!(
                crate::CommandEnvelope::decode(bytes.as_slice()).expect("decodes"),
                envelope,
                "{line}"
            );
        }
        assert!(matches!(
            parse_command_line("supply_move 0 904 905 provisions"),
            Err(CommandParseError::MissingArgument(_))
        ));
    }
}
