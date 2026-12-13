//! **Surprise** - who is caught unready when a battle opens (`docs/plan_battles.md` -> "Surprise").
//!
//! The question is asked of one function, [`is_surprised`], so scouting, sentries and ambushes plug
//! into it later without any caller reading a visibility map for itself. The effect (round 1 only) is
//! applied by `battle/front.rs` and `battle/round.rs` from [`crate::battle::Battle::surprise`].

use bevy::math::UVec2;

use crate::orders::FactionId;
use crate::visibility::{VisibilityLedger, VisibilityState};

/// **What the world shows a camp** - the sight the camp's faction held at the end of the turn
/// before. `None` is a world with no visibility ledger at all (a bare test world): nothing was in
/// sight.
#[derive(Debug, Clone, Copy)]
pub struct WorldView<'a> {
    pub visibility: Option<&'a VisibilityLedger>,
}

/// **Whether the camp of `camp` faction is surprised by an attacker standing on `attacker_tiles`.**
///
/// Today's rule: the camp is surprised if **none** of the attacker's tiles were in the camp faction's
/// sight (`VisibilityState::Active` in its `FactionVisibilityMap`) at the end of the turn before the
/// battle starts. `attacker_tiles` are therefore the tiles the attacker held at the END OF THE
/// PREVIOUS TURN (a herd's `previous_pos`), never where it stands now.
///
/// Scouting reports, sentries on the watch and ambushes laid in advance plug in here: each is another
/// way for the answer to be `false` (the camp was warned) or, for a trap the attacker walks into,
/// for the attacking side to be the surprised one.
pub fn is_surprised(world: &WorldView, camp: FactionId, attacker_tiles: &[UVec2]) -> bool {
    let Some(map) = world.visibility.and_then(|ledger| ledger.get_faction(camp)) else {
        return true;
    };
    !attacker_tiles.iter().any(|tile| {
        map.get(tile.x, tile.y)
            .is_some_and(|seen| seen.state == VisibilityState::Active)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const CAMP: FactionId = FactionId(0);

    fn ledger_seeing(tile: UVec2) -> VisibilityLedger {
        let mut ledger = VisibilityLedger::default();
        ledger
            .ensure_faction(CAMP, 8, 8)
            .mark_active(tile.x, tile.y, 1);
        ledger
    }

    #[test]
    fn an_attacker_in_sight_the_turn_before_does_not_surprise() {
        let ledger = ledger_seeing(UVec2::new(3, 3));
        let view = WorldView {
            visibility: Some(&ledger),
        };
        assert!(!is_surprised(&view, CAMP, &[UVec2::new(3, 3)]));
        assert!(is_surprised(&view, CAMP, &[UVec2::new(5, 5)]));
    }

    #[test]
    fn a_world_with_no_sight_surprises() {
        let view = WorldView { visibility: None };
        assert!(is_surprised(&view, CAMP, &[UVec2::new(3, 3)]));
        let empty = VisibilityLedger::default();
        let view = WorldView {
            visibility: Some(&empty),
        };
        assert!(is_surprised(&view, CAMP, &[UVec2::new(3, 3)]));
    }
}
