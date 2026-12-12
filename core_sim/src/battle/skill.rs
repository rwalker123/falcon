//! **Skill** - a band's two skill levels, the army's and the militia's (`docs/plan_battles.md` ->
//! "Skill"). A level is in `[0, battle.skill_max]` and multiplies a group's people's attack and
//! defence in the roll by `(1 + skill)`. Pure functions over [`BandSkill`] and [`BattleConfig`];
//! `battle/system.rs` calls them at the turn's seams.
//!
//! - **The army trains in peace** toward `battle.skill_trained`, and never above it from training.
//! - **Battle teaches**: each round a group fights adds `battle_gain x (1 - skill / skill_max)`.
//! - **Recruits dilute the army**: the level becomes the headcount-weighted mean with the recruits
//!   at zero. Losses fall evenly on a group, so they never move the mean by themselves.
//! - **The militia** is one band-level value, raised only by battle.

use serde::{Deserialize, Serialize};

use crate::combat_config::BattleConfig;

/// **A band's skill, saved with its `LaborAllocation`.**
#[derive(Debug, Clone, Copy, PartialEq, Default, Serialize, Deserialize)]
pub struct BandSkill {
    /// The army's level.
    pub army: f32,
    /// The militia's level.
    pub militia: f32,
    /// The army headcount the level was last settled against, so a bigger army reads as recruits
    /// ([`BandSkill::settle_headcount`]).
    pub army_headcount: f32,
}

/// The word a skill level reads as.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum SkillTier {
    Raw,
    Trained,
    Seasoned,
    Veteran,
}

impl SkillTier {
    /// The tier of `skill` under the config's cut points.
    pub fn of(skill: f32, config: &BattleConfig) -> Self {
        if skill >= config.skill_tier_veteran {
            Self::Veteran
        } else if skill >= config.skill_tier_seasoned {
            Self::Seasoned
        } else if skill >= config.skill_tier_trained {
            Self::Trained
        } else {
            Self::Raw
        }
    }

    /// The wire word.
    pub fn word(self) -> &'static str {
        match self {
            Self::Raw => "raw",
            Self::Trained => "trained",
            Self::Seasoned => "seasoned",
            Self::Veteran => "veteran",
        }
    }
}

/// **A round's teaching**: `skill + battle_gain x (1 - skill / skill_max)`, kept in `[0, skill_max]`.
pub fn after_a_round(skill: f32, config: &BattleConfig) -> f32 {
    let gain = config.battle_gain * (1.0 - skill / config.skill_max);
    (skill + gain).clamp(0.0, config.skill_max)
}

impl BandSkill {
    /// **Recruits dilute the army.** A headcount above the one the level was settled against means
    /// recruits at skill 0 joined, so the level becomes the headcount-weighted mean. A smaller
    /// headcount only updates the base (losses fall evenly and do not move the mean).
    pub fn settle_headcount(&mut self, headcount: f32) {
        if headcount > self.army_headcount && headcount > 0.0 {
            self.army *= self.army_headcount / headcount;
        }
        self.army_headcount = headcount.max(0.0);
    }

    /// **The army trains in peace**: toward `skill_trained` by `train_rate_per_turn`, never above it
    /// from training (a level already higher is left alone).
    pub fn train_in_peace(&mut self, config: &BattleConfig) {
        if self.army < config.skill_trained {
            self.army = (self.army + config.train_rate_per_turn).min(config.skill_trained);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::combat_config::CombatConfig;

    fn config() -> BattleConfig {
        CombatConfig::builtin().battle.clone()
    }

    #[test]
    fn the_army_trains_to_the_trained_level_and_no_further() {
        let cfg = config();
        let mut skill = BandSkill::default();
        for _ in 0..1000 {
            skill.train_in_peace(&cfg);
        }
        assert_eq!(skill.army, cfg.skill_trained);
        let mut veteran = BandSkill {
            army: cfg.skill_trained + 0.1,
            ..Default::default()
        };
        veteran.train_in_peace(&cfg);
        assert_eq!(
            veteran.army,
            cfg.skill_trained + 0.1,
            "training never lowers it"
        );
    }

    #[test]
    fn battle_teaches_less_each_time_and_stops_at_the_top() {
        let cfg = config();
        let first = after_a_round(0.0, &cfg);
        let later_start = cfg.skill_max * 0.8;
        let later = after_a_round(later_start, &cfg) - later_start;
        assert!(first > later && later > 0.0);
        let mut skill = 0.0;
        for _ in 0..10_000 {
            skill = after_a_round(skill, &cfg);
        }
        assert!(skill <= cfg.skill_max && skill > cfg.skill_max * 0.99);
    }

    #[test]
    fn recruits_dilute_and_losses_do_not() {
        let mut skill = BandSkill {
            army: 0.2,
            militia: 0.0,
            army_headcount: 10.0,
        };
        skill.settle_headcount(5.0);
        assert_eq!(skill.army, 0.2, "losses do not move the mean");
        skill.settle_headcount(10.0);
        assert!(
            (skill.army - 0.1).abs() < 1e-6,
            "five recruits at zero halve it"
        );
        assert_eq!(skill.army_headcount, 10.0);
    }

    #[test]
    fn the_tier_words_follow_the_cut_points() {
        let cfg = config();
        assert_eq!(SkillTier::of(0.0, &cfg), SkillTier::Raw);
        assert_eq!(
            SkillTier::of(cfg.skill_tier_trained, &cfg),
            SkillTier::Trained
        );
        assert_eq!(
            SkillTier::of(cfg.skill_tier_seasoned, &cfg),
            SkillTier::Seasoned
        );
        assert_eq!(
            SkillTier::of(cfg.skill_tier_veteran, &cfg).word(),
            "veteran"
        );
    }
}
