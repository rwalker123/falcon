//! The viewer's people's leaders (`LeaderSection`), one dict per leader.

use flatbuffers::{ForwardsUOffset, Vector};
use godot::prelude::*;
use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

/// `[{id, name, specialty, specialty_word, experience, experience_by_kind, home_kind, home_id,
/// home_name, post_kind, post_id, post_name, earned_turn, since_turn, stage, statistics, army}]`, in id order. `home_kind` is
/// 1 band, 2 tribe, 3 city, 4 unit; `post_kind` 0 the pool, 1 a band, 2 a tribe, 3 a unit.
/// `experience_by_kind` is `[{specialty, specialty_word, points, help, help_at_home}]`, the kinds
/// with points above 0. `statistics` is `[{id, fill}]`, empty for a leader with none, and `army` is
/// `{help, attacking, defending, hold, range_hexes, units}`: what they give as a unit's leader away from home.
pub(crate) fn leaders_to_array(list: Vector<'_, ForwardsUOffset<fb::LeaderState<'_>>>) -> VarArray {
    let mut array = VarArray::new();
    for row in list {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("id", row.id() as i64);
        let _ = dict.insert("name", row.name().unwrap_or_default());
        let _ = dict.insert("specialty", row.specialty().unwrap_or_default());
        let _ = dict.insert("specialty_word", row.specialtyWord().unwrap_or_default());
        let _ = dict.insert("experience", f64::from(row.experience()));
        let mut by_kind = VarArray::new();
        if let Some(kinds) = row.experienceByKind() {
            for kind in kinds {
                let mut entry = VarDictionary::new();
                let _ = entry.insert("specialty", kind.specialty().unwrap_or_default());
                let _ = entry.insert("specialty_word", kind.specialtyWord().unwrap_or_default());
                let _ = entry.insert("points", f64::from(kind.points()));
                let _ = entry.insert("help", f64::from(kind.help()));
                let _ = entry.insert("help_at_home", f64::from(kind.helpAtHome()));
                by_kind.push(&entry.to_variant());
            }
        }
        let _ = dict.insert("experience_by_kind", &by_kind);
        let _ = dict.insert("home_kind", i64::from(row.homeKind()));
        let _ = dict.insert("home_id", row.homeId() as i64);
        let _ = dict.insert("home_name", row.homeName().unwrap_or_default());
        let _ = dict.insert("post_kind", i64::from(row.postKind()));
        let _ = dict.insert("post_id", row.postId() as i64);
        let _ = dict.insert("post_name", row.postName().unwrap_or_default());
        let _ = dict.insert("earned_turn", row.earnedTurn() as i64);
        let _ = dict.insert("since_turn", row.sinceTurn() as i64);
        let _ = dict.insert("stage", row.stage().unwrap_or_default());
        let mut statistics = VarArray::new();
        if let Some(rows) = row.statistics() {
            for statistic in rows {
                let mut entry = VarDictionary::new();
                let _ = entry.insert("id", statistic.id().unwrap_or_default());
                let _ = entry.insert("fill", f64::from(statistic.fill()));
                statistics.push(&entry.to_variant());
            }
        }
        let _ = dict.insert("statistics", &statistics);
        let mut army = VarDictionary::new();
        if let Some(gives) = row.army() {
            let _ = army.insert("help", f64::from(gives.help()));
            let _ = army.insert("attacking", f64::from(gives.attacking()));
            let _ = army.insert("defending", f64::from(gives.defending()));
            let _ = army.insert("hold", f64::from(gives.hold()));
            let _ = army.insert("range_hexes", i64::from(gives.rangeHexes()));
            let _ = army.insert("units", i64::from(gives.units()));
        }
        let _ = dict.insert("army", &army);
        array.push(&dict.to_variant());
    }
    array
}

/// `[{id, name, description}]`: the configured statistics the leader rows are read against, in wire order.
pub(crate) fn leader_statistics_to_array(
    list: Vector<'_, ForwardsUOffset<fb::LeaderStatisticDef<'_>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for row in list {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("id", row.id().unwrap_or_default());
        let _ = dict.insert("name", row.name().unwrap_or_default());
        let _ = dict.insert("description", row.description().unwrap_or_default());
        array.push(&dict.to_variant());
    }
    array
}
