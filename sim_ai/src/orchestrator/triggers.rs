//! **The two triggers that shift a people to Military** (`docs/plan_ai_opponents.md` §4): a
//! *threat* and a *planned attack*. Both are pure functions of the view (and of the state they
//! carry between turns), so the rules orchestrator and its tests read them the same way.
//!
//! - **A threat**: a foreign army in `snapshot.sighted_armies` standing within `war_reach_tiles` of
//!   an own resident band, or at the gates of one (`status == "at_gates"`); or an own camp under
//!   attack by a foreign unit (`snapshot.battles`, `attacker_kind == "unit"`). The threat clears
//!   after `tuning.threat_clear_turns` quiet turns ([`ThreatState`]).
//! - **A planned attack**: the people's own intention, made only by an expansionist people that
//!   will raid, against the best target `War`'s targeting would pick ([`AttackState`]). It holds
//!   while the target still qualifies or a unit is away, is *made* once a unit was seen away on it
//!   and none is out on it now, and is *dropped* when no unit is away on it and the target no longer qualifies;
//!   either ending starts the `tuning.attack_rest_turns` rest.

use crate::geometry::Tile;
use crate::specialists::targeting::{
    any_unit_away_on, estimated_size, Targeting, KIND_HEADQUARTERS, KIND_SCOUTS,
};
use crate::view::{band_tile, SeatView};

/// `SightedArmyState::status` of an army standing at a camp's gates (`army/mod.rs`).
const STATUS_AT_GATES: &str = "at_gates";
/// `BattleState::attacker_kind` of a foreign unit (the other kind is a herd's pack).
const ATTACKER_UNIT: &str = "unit";

/// **What threatens the seat**, as one turn's frame shows it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Threat {
    /// The enemy unit's id (`0` for an attacker the frame names no sighting for).
    pub unit: u64,
    /// Its warriors, as the seat sees them (`0` when unseen).
    pub warriors: u32,
    /// The own band it stands near, closes on, or attacked.
    pub band: u64,
    pub evidence: ThreatEvidence,
}

/// Why a [`Threat`] is one.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ThreatEvidence {
    /// A sighted army this many hexes from the band.
    Near { distance: u32 },
    /// A sighted army at the band's gates.
    AtGates,
    /// The band's camp is under attack by this unit now.
    Attacked { attacker: String },
}

impl Threat {
    /// The sentence a plan's `triggers` carries.
    pub fn describe(&self) -> String {
        match &self.evidence {
            ThreatEvidence::Near { distance } => format!(
                "threat: army {} ({} warriors) {distance} hexes from band {}",
                self.unit, self.warriors, self.band
            ),
            ThreatEvidence::AtGates => format!(
                "threat: army {} ({} warriors) at the gates of band {}",
                self.unit, self.warriors, self.band
            ),
            ThreatEvidence::Attacked { attacker } => {
                format!("threat: band {} attacked by {attacker}", self.band)
            }
        }
    }
}

/// **Every foreign army that threatens the seat in this frame**: sighted (in sight, size above
/// zero, not a `scouts` party or a headquarters) within `reach_tiles` of an own resident band or at its gates.
pub fn sighted_threats(view: &SeatView, faction: u32, reach_tiles: u32) -> Vec<Threat> {
    let grid = view.grid();
    view.snapshot
        .sighted_armies
        .iter()
        .filter(|army| {
            army.in_sight
                && estimated_size(army) > 0
                && army.faction != faction
                && army.kind != KIND_SCOUTS
                && army.kind != KIND_HEADQUARTERS
        })
        .filter_map(|army| {
            let at = Tile::new(army.x, army.y);
            let (band, distance) = view
                .own_bands(faction)
                .map(|band| (band.band_id, grid.distance(band_tile(band), at)))
                .min_by_key(|&(id, distance)| (distance, id))?;
            let gates = army.status == STATUS_AT_GATES;
            if distance > reach_tiles && !gates {
                return None;
            }
            let band = if gates && army.toward_band != 0 {
                army.toward_band
            } else {
                band
            };
            Some(Threat {
                unit: army.unit,
                warriors: estimated_size(army),
                band,
                evidence: if gates {
                    ThreatEvidence::AtGates
                } else {
                    ThreatEvidence::Near { distance }
                },
            })
        })
        .collect()
}

/// **The strongest threat in this frame**, if there is one: the sighted army with the most
/// warriors that stands within `reach_tiles` of an own resident band or at its gates (ties: the
/// nearer, then the lower unit id), else an own camp under attack by a foreign unit.
pub fn read_threat(view: &SeatView, faction: u32, reach_tiles: u32) -> Option<Threat> {
    let near = sighted_threats(view, faction, reach_tiles)
        .into_iter()
        .min_by(|a, b| {
            let distance = |threat: &Threat| match threat.evidence {
                ThreatEvidence::Near { distance } => distance,
                _ => 0,
            };
            b.warriors
                .cmp(&a.warriors)
                .then(distance(a).cmp(&distance(b)))
                .then(a.unit.cmp(&b.unit))
        });
    near.or_else(|| attacked_camp(view, faction))
}

/// An own camp under attack by a foreign unit: the frame's `battles` are the viewer's camps'.
pub fn attacked_camp(view: &SeatView, faction: u32) -> Option<Threat> {
    view.snapshot
        .battles
        .iter()
        .filter(|battle| {
            battle.attacker_kind == ATTACKER_UNIT
                && battle.has_attacker_faction
                && battle.attacker_faction != faction
        })
        .map(|battle| {
            let warriors = view
                .snapshot
                .sighted_armies
                .iter()
                .find(|army| army.unit == battle.attacker_unit)
                .map_or(0, estimated_size);
            Threat {
                unit: battle.attacker_unit,
                warriors,
                band: battle.camp,
                evidence: ThreatEvidence::Attacked {
                    attacker: battle.attacker_name.clone(),
                },
            }
        })
        .min_by(|a, b| b.warriors.cmp(&a.warriors).then(a.unit.cmp(&b.unit)))
}

/// **The threat trigger's memory**: the last turn a threat was observed, and what it was. It holds
/// until `clear_turns` quiet turns have passed since.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ThreatState {
    last: Option<(u64, Threat)>,
}

impl ThreatState {
    /// Fold in this turn's reading: a threat refreshes the memory.
    pub fn observe(&mut self, tick: u64, seen: Option<Threat>) {
        if let Some(threat) = seen {
            self.last = Some((tick, threat));
        }
    }

    /// The threat in force at `tick`, or `None` once `clear_turns` quiet turns have passed.
    pub fn holding(&self, tick: u64, clear_turns: u32) -> Option<&Threat> {
        self.last
            .as_ref()
            .filter(|(seen, _)| tick.saturating_sub(*seen) < u64::from(clear_turns))
            .map(|(_, threat)| threat)
    }

    /// Forget what was seen after `tick` (a rewound world).
    pub fn forget_after(&mut self, tick: u64) {
        if self.last.as_ref().is_some_and(|(seen, _)| *seen > tick) {
            self.last = None;
        }
    }
}

/// **A planned attack**: the band the people has decided to attack and where it stands.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PlannedAttack {
    pub band: u64,
    /// The band's people as last seen.
    pub size: u32,
    /// The warriors the attack wants, as last computed.
    pub army_wanted: u32,
    pub since_tick: u64,
    /// A unit has been seen away on it: when all are home again, the attack is made.
    pub launched: bool,
}

impl PlannedAttack {
    /// The sentence a plan's `triggers` carries.
    pub fn describe(&self) -> String {
        format!("planned attack: band {} (size {})", self.band, self.size)
    }
}

/// **The planned-attack trigger's memory**: the attack in force and when the last one ended.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct AttackState {
    pub attack: Option<PlannedAttack>,
    pub last_end: Option<u64>,
}

impl AttackState {
    /// Advance one turn. `may_plan` is whether the people's character allows an attack at all
    /// (`will_raid` and expansionist); `rest_turns` is `tuning.attack_rest_turns`.
    pub fn step(
        &mut self,
        view: &SeatView,
        targeting: &Targeting,
        tick: u64,
        may_plan: bool,
        rest_turns: u32,
    ) {
        if let Some(attack) = &mut self.attack {
            let away_on = any_unit_away_on(view, attack.band);
            let target = targeting
                .best_from_own(view, Some(attack.band))
                .map(|(_, t)| t);
            if let Some(target) = target {
                attack.size = target.size;
                attack.army_wanted = target.army_wanted;
            }
            if away_on {
                attack.launched = true;
                return;
            }
            if attack.launched || target.is_none() {
                // Made (a unit went against the band and none is out on it now) or dropped (nothing
                // to attack, nobody away on it).
                self.attack = None;
                self.last_end = Some(tick);
            }
            return;
        }
        let rested = self
            .last_end
            .is_none_or(|end| tick.saturating_sub(end) >= u64::from(rest_turns));
        if !may_plan || !rested {
            return;
        }
        if let Some((_, target)) = targeting.best_from_own(view, None) {
            self.attack = Some(PlannedAttack {
                band: target.band,
                size: target.size,
                army_wanted: target.army_wanted,
                since_tick: tick,
                launched: any_unit_away_on(view, target.band),
            });
        }
    }

    /// Forget what was stamped after `tick` (a rewound world).
    pub fn forget_after(&mut self, tick: u64) {
        if self
            .attack
            .as_ref()
            .is_some_and(|attack| attack.since_tick > tick)
        {
            self.attack = None;
        }
        if self.last_end.is_some_and(|end| end > tick) {
            self.last_end = None;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::profile::AiProfiles;
    use crate::view::VISIBILITY_ACTIVE;
    use sim_runtime::{
        BattleState, PopulationCohortState, SightedArmyState, UnitState, WorldSnapshot,
    };

    const FACTION: u32 = 2;
    const RIVAL: u32 = 5;
    const OWN_BAND: u64 = 10;
    const RIVAL_BAND: u64 = 50;
    const RASTER: u32 = 40;
    const CAPACITY: u32 = 10;
    const FIGHT_ODDS: f32 = 1.5;

    fn reach() -> u32 {
        AiProfiles::builtin().tuning.war_reach_tiles
    }

    fn base() -> SeatView {
        let mut snapshot = WorldSnapshot::default();
        snapshot.visibility_raster.width = RASTER;
        snapshot.visibility_raster.height = RASTER;
        snapshot.visibility_raster.samples = vec![VISIBILITY_ACTIVE; (RASTER * RASTER) as usize];
        snapshot.populations = vec![
            PopulationCohortState {
                band_id: OWN_BAND,
                faction: FACTION,
                size: 40,
                war_party_max: CAPACITY,
                ..Default::default()
            },
            PopulationCohortState {
                band_id: RIVAL_BAND,
                faction: RIVAL,
                current_x: 3,
                size: 20,
                ..Default::default()
            },
        ];
        SeatView {
            snapshot,
            last_acted_tick: None,
        }
    }

    fn army(unit: u64, size: u32, x: u32) -> SightedArmyState {
        SightedArmyState {
            unit,
            faction: RIVAL,
            size_low: size,
            size_high: size,
            x,
            in_sight: true,
            ..Default::default()
        }
    }

    fn targeting() -> Targeting {
        Targeting::new(FACTION, AiProfiles::builtin().tuning.war(), FIGHT_ODDS)
    }

    #[test]
    fn an_army_within_reach_is_a_threat_and_the_strongest_is_named() {
        let mut view = base();
        assert_eq!(read_threat(&view, FACTION, reach()), None);
        view.snapshot.sighted_armies = vec![army(7, 3, 2), army(8, 6, 4)];
        let threat = read_threat(&view, FACTION, reach()).expect("two armies in reach");
        assert_eq!(
            (threat.unit, threat.warriors, threat.band),
            (8, 6, OWN_BAND)
        );
        assert_eq!(
            threat.describe(),
            format!("threat: army 8 (6 warriors) 4 hexes from band {OWN_BAND}")
        );
    }

    #[test]
    fn an_army_out_of_reach_or_out_of_sight_or_scouts_is_no_threat_but_one_at_the_gates_is() {
        let mut view = base();
        let mut far = army(7, 6, reach() + 5);
        view.snapshot.sighted_armies = vec![far.clone()];
        assert_eq!(read_threat(&view, FACTION, reach()), None, "out of reach");
        far.status = STATUS_AT_GATES.to_owned();
        view.snapshot.sighted_armies = vec![far];
        let gates = read_threat(&view, FACTION, reach()).expect("at the gates, however far");
        assert_eq!(gates.evidence, ThreatEvidence::AtGates);
        let mut unseen = army(7, 6, 2);
        unseen.in_sight = false;
        let mut scouts = army(8, 6, 2);
        scouts.kind = KIND_SCOUTS.to_owned();
        let mut own = army(9, 6, 2);
        own.faction = FACTION;
        view.snapshot.sighted_armies = vec![unseen, scouts, own];
        assert_eq!(read_threat(&view, FACTION, reach()), None);
    }

    #[test]
    fn an_own_camp_attacked_by_a_foreign_unit_is_a_threat_and_a_herds_pack_is_not() {
        let mut view = base();
        view.snapshot.battles = vec![BattleState {
            camp: OWN_BAND,
            attacker_kind: "pack".to_owned(),
            ..Default::default()
        }];
        assert_eq!(read_threat(&view, FACTION, reach()), None);
        view.snapshot.battles = vec![BattleState {
            camp: OWN_BAND,
            attacker_kind: ATTACKER_UNIT.to_owned(),
            has_attacker_faction: true,
            attacker_faction: RIVAL,
            attacker_unit: 7,
            attacker_name: "Ash Band".to_owned(),
            ..Default::default()
        }];
        let threat = read_threat(&view, FACTION, reach()).expect("attacked");
        assert_eq!(
            threat.describe(),
            format!("threat: band {OWN_BAND} attacked by Ash Band")
        );
    }

    #[test]
    fn a_threat_holds_until_the_quiet_turns_have_passed() {
        let mut state = ThreatState::default();
        let threat = Threat {
            unit: 7,
            warriors: 6,
            band: OWN_BAND,
            evidence: ThreatEvidence::Near { distance: 3 },
        };
        let clear = AiProfiles::builtin().tuning.threat_clear_turns;
        assert!(state.holding(1, clear).is_none());
        state.observe(10, Some(threat));
        assert!(state.holding(10, clear).is_some());
        assert!(state.holding(10 + u64::from(clear) - 1, clear).is_some());
        assert!(
            state.holding(10 + u64::from(clear), clear).is_none(),
            "{clear} quiet turns clear it"
        );
        state.observe(11, None);
        state.forget_after(9);
        assert!(
            state.holding(10, clear).is_none(),
            "a rewound threat is gone"
        );
    }

    fn away(view: &mut SeatView) {
        view.snapshot.army = vec![UnitState {
            id: 1,
            kind: "war_party".to_owned(),
            status: "marching".to_owned(),
            target_band: RIVAL_BAND,
            ..Default::default()
        }];
    }

    #[test]
    fn a_unit_away_on_something_else_does_not_launch_a_planned_attack() {
        let t = targeting();
        let rest = AiProfiles::builtin().tuning.attack_rest_turns;
        let mut state = AttackState::default();
        let mut view = base();
        // A defence party is out chasing an army when the attack is planned.
        view.snapshot.army = vec![UnitState {
            id: 1,
            kind: "war_party".to_owned(),
            status: "marching".to_owned(),
            target_unit: 77,
            ..Default::default()
        }];
        state.step(&view, &t, 1, true, rest);
        assert!(state.attack.as_ref().is_some_and(|a| !a.launched));
        state.step(&view, &t, 2, true, rest);
        assert!(state.attack.as_ref().is_some_and(|a| !a.launched));
        // It comes home: nothing marched on the target, so the attack is not made.
        view.snapshot.army.clear();
        state.step(&view, &t, 3, true, rest);
        assert!(state.attack.is_some(), "not made, still held");
        assert_eq!(state.last_end, None, "no rest timer started");
    }

    #[test]
    fn an_attack_is_planned_on_the_best_target_held_while_it_qualifies_and_made_when_the_unit_is_home(
    ) {
        let t = targeting();
        let rest = AiProfiles::builtin().tuning.attack_rest_turns;
        let mut state = AttackState::default();
        let mut view = base();
        state.step(&view, &t, 1, false, rest);
        assert_eq!(state.attack, None, "a people that may not plan, plans none");
        state.step(&view, &t, 1, true, rest);
        let planned = state.attack.clone().expect("a target in reach");
        assert_eq!((planned.band, planned.launched), (RIVAL_BAND, false));
        assert_eq!(planned.describe(), "planned attack: band 50 (size 20)");
        state.step(&view, &t, 2, true, rest);
        assert!(state.attack.is_some(), "held while the target qualifies");
        away(&mut view);
        state.step(&view, &t, 3, true, rest);
        assert!(state.attack.as_ref().is_some_and(|a| a.launched));
        view.snapshot.populations[1].size = 0; // out of sight with a unit away: still held
        state.step(&view, &t, 4, true, rest);
        assert!(state.attack.is_some(), "held while a unit is away");
        view.snapshot.army.clear();
        state.step(&view, &t, 5, true, rest);
        assert_eq!(state.attack, None, "made: every unit home again");
        assert_eq!(state.last_end, Some(5));
    }

    #[test]
    fn an_attack_whose_target_stops_qualifying_with_nobody_away_is_dropped_and_rests() {
        let t = targeting();
        let rest = AiProfiles::builtin().tuning.attack_rest_turns;
        let mut state = AttackState::default();
        let mut view = base();
        state.step(&view, &t, 1, true, rest);
        assert!(state.attack.is_some());
        view.snapshot.populations[1].current_x = reach() + 5;
        state.step(&view, &t, 2, true, rest);
        assert_eq!(state.attack, None, "dropped");
        // Back in reach, but resting.
        view.snapshot.populations[1].current_x = 3;
        state.step(&view, &t, 3, true, rest);
        assert_eq!(state.attack, None, "resting");
        state.step(&view, &t, 2 + u64::from(rest), true, rest);
        assert!(state.attack.is_some(), "the rest has passed");
        state.forget_after(1);
        assert_eq!(state, AttackState::default());
    }
}
