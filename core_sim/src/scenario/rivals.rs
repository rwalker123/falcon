//! **The `rivals` section of a scenario** (`.claude/rules/core_sim/scenarios.md` -> "Scenario
//! section"): which faction seats a dev launcher (`scripts/run_stack.sh --scenario`) plays with an
//! AI process, and as which profile.
//!
//! The sim does not know AI profiles exist. Pass 1 checks only the seat itself (a faction the file
//! seats, not the human, listed once); `profile` and `difficulty` are opaque strings the launcher
//! hands to `sim_ai`, which refuses an unknown one. The section is never applied to the world, and
//! an export writes it empty.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

use super::bands::FactionSection;
use super::ScenarioRefusal;

/// The human's faction index: a rival never takes the player's seat.
const HUMAN_FACTION: u32 = 0;

/// One AI-played seat.
#[derive(Debug, Clone, PartialEq, Eq, Deserialize, Serialize, schemars::JsonSchema)]
#[serde(deny_unknown_fields)]
pub struct RivalEntry {
    /// The faction the AI plays: one of the file's `factions[].faction`, never `0`.
    pub faction: u32,
    /// A `sim_ai` profile id (`forager`, `rover`, ...), read by the launcher, not the sim.
    pub profile: String,
    /// A `sim_ai` difficulty id (`easy`, `normal`, `hard`), read by the launcher, not the sim.
    pub difficulty: String,
}

/// Pass 1: each rival sits a seat the file fills, is not the human, and is listed once.
pub(super) fn check(
    rivals: &[RivalEntry],
    factions: &[FactionSection],
    refusals: &mut Vec<ScenarioRefusal>,
) {
    let mut seen: BTreeMap<u32, usize> = BTreeMap::new();
    for (i, rival) in rivals.iter().enumerate() {
        let at = format!("rivals[{i}]");
        if rival.faction == HUMAN_FACTION {
            refusals.push(ScenarioRefusal::new(
                format!("{at}.faction"),
                "faction 0 is the human's seat; a rival takes another",
            ));
        } else if !factions.iter().any(|f| f.faction == rival.faction) {
            refusals.push(ScenarioRefusal::new(
                format!("{at}.faction"),
                format!("faction {} is not a faction this file seats", rival.faction),
            ));
        }
        if let Some(first) = seen.insert(rival.faction, i) {
            refusals.push(ScenarioRefusal::new(
                format!("{at}.faction"),
                format!("faction {} is already rivals[{first}]", rival.faction),
            ));
        }
    }
}
