//! **Every line the Telling can have spoken**, listed from the live catalogs.
//!
//! The narrator's pronunciations are generated ahead of time (`narrator_lexicon`), so the set of
//! lines has to be knowable without playing a game. It is: each line is an authored template over
//! nouns drawn from finite content. This renders them all, through the renderer the turn uses.
//!
//! Spoken: every wardrobe voice and every fork choice's echo, in every register, plus the one
//! command-feed line a narrative kind carries. Never choice labels or the gloss.

use std::collections::{BTreeMap, BTreeSet};

use crate::{
    fauna_config::FaunaConfig, leader_names::LeaderNameCatalog, sites_config::SitesConfig,
};

use super::{
    catalog::{BeatCatalog, BeatDefinition, NounBinding},
    config::BeatConfig,
    memory,
    nouns::{self, Noun, NounUniverse},
};

/// The name the command feed gives the Telling.
pub const TELLING_FEED_NAME: &str = "The Telling";

/// The feed line of a refused command. A refused `answer_fork` posts it under
/// `narrative_fork`, so the narrator reads it with the rest of the panel's page.
pub fn command_failure_summary(command_name: &str) -> String {
    format!("{command_name} failed")
}

/// The content the spoken lines are composed from.
pub struct SpokenContent<'a> {
    pub beats: &'a BeatCatalog,
    pub config: &'a BeatConfig,
    pub fauna: &'a FaunaConfig,
    pub sites: &'a SitesConfig,
    pub leaders: &'a LeaderNameCatalog,
}

/// [`every_spoken_text`] over the content built into the game.
pub fn every_shipped_spoken_text() -> BTreeSet<String> {
    every_spoken_text(&SpokenContent {
        beats: &BeatCatalog::builtin(),
        config: &BeatConfig::builtin(),
        fauna: &FaunaConfig::builtin(),
        sites: &SitesConfig::builtin(),
        leaders: &LeaderNameCatalog::builtin(),
    })
}

/// Every text `content` can put in front of the narrator, trimmed as the client trims it.
pub fn every_spoken_text(content: &SpokenContent<'_>) -> BTreeSet<String> {
    let mut texts = BTreeSet::from([command_failure_summary(TELLING_FEED_NAME)]);
    let registers = &content.config.voice.registers;
    for beat in content.beats.beats() {
        let slots: BTreeMap<&str, Vec<Noun>> = beat
            .nouns
            .iter()
            .map(|(slot, binding)| {
                let nouns = binding_nouns(binding, content, &mut BTreeSet::new());
                (slot.as_str(), nouns)
            })
            .collect();
        // The same fallbacks `telling_tick` applies to a register the content omits.
        for entry in &beat.wardrobe {
            let required = entry.fit.requires_noun.iter().map(String::as_str).collect();
            for register in registers {
                let template = entry.voice.get(register).unwrap_or(&beat.soul.question);
                render_every(template, beat, &slots, &required, &mut texts);
            }
        }
        // An echo renders against whichever dressing the fork posted with, so a slot is only
        // certain to be filled when every dressing requires it.
        let required_by_all = beat
            .nouns
            .keys()
            .filter(|slot| {
                beat.wardrobe
                    .iter()
                    .all(|entry| entry.fit.requires_noun.contains(slot))
            })
            .map(String::as_str)
            .collect();
        for choice in &beat.choices {
            for register in registers {
                let template = choice.echo.get(register).unwrap_or(&choice.id);
                render_every(template, beat, &slots, &required_by_all, &mut texts);
            }
        }
    }
    texts
}

/// Every noun a slot's `from` and `fallback` resolvers can produce. `visited` holds the thread
/// kinds already being expanded, since a thread may be written from a slot that reads one.
fn binding_nouns(
    binding: &NounBinding,
    content: &SpokenContent<'_>,
    visited: &mut BTreeSet<String>,
) -> Vec<Noun> {
    let universe = NounUniverse {
        sites: content.sites,
        fauna: content.fauna,
        leaders: content.leaders,
    };
    let mut out = Vec::new();
    for resolver in [Some(&binding.from), binding.fallback.as_ref()]
        .into_iter()
        .flatten()
    {
        if let Some(found) = nouns::every_noun(resolver, &universe) {
            out.extend(found);
        } else if let Some((kind, _)) = memory::parse_thread_resolver(resolver) {
            if !visited.insert(kind.to_string()) {
                continue;
            }
            for writer in content.beats.beats() {
                for remembers in writer.remembers.iter().filter(|r| r.kind == kind) {
                    if let Some(source) = writer.nouns.get(&remembers.slot) {
                        out.extend(binding_nouns(source, content, visited));
                    }
                }
            }
            visited.remove(kind);
        }
    }
    out
}

/// Render `template` over every combination of the nouns its slots can hold.
fn render_every(
    template: &str,
    beat: &BeatDefinition,
    slots: &BTreeMap<&str, Vec<Noun>>,
    required: &BTreeSet<&str>,
    out: &mut BTreeSet<String>,
) {
    // Validated at catalog load, so a parse failure cannot reach here.
    let used: BTreeSet<String> = nouns::template_placeholders(template)
        .unwrap_or_default()
        .into_iter()
        .map(|placeholder| placeholder.slot)
        .collect();
    let mut bindings = vec![BTreeMap::<String, Noun>::new()];
    for slot in used {
        let Some(binding) = beat.nouns.get(&slot) else {
            continue;
        };
        let can_be_empty = !required.contains(slot.as_str())
            && !nouns::always_resolves(&binding.from)
            && !binding
                .fallback
                .as_deref()
                .is_some_and(nouns::always_resolves);
        let choices = slots.get(slot.as_str()).map(Vec::as_slice).unwrap_or(&[]);
        let mut next = Vec::new();
        for bound in &bindings {
            for noun in choices {
                let mut with_noun = bound.clone();
                with_noun.insert(slot.clone(), noun.clone());
                next.push(with_noun);
            }
            if can_be_empty {
                next.push(bound.clone());
            }
        }
        bindings = next;
    }
    for bound in bindings {
        out.insert(nouns::render(template, &bound).trim().to_string());
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::band_names::suffixed_name;
    use crate::telling::nouns::{MAX_SPOKEN_BAND_COUNT, SPOKEN_LEADER_NAME_PASSES};

    #[test]
    fn the_shipped_lines_are_listed_with_every_noun_filled_in() {
        let texts = every_shipped_spoken_text();
        assert!(texts.iter().all(|text| !text.contains(['{', '}'])));
        // Both ends of the counted range, and the last listed pass over the leader names.
        for count in [1, MAX_SPOKEN_BAND_COUNT] {
            let opening = format!("We are {count}.");
            assert!(texts.iter().any(|text| text.starts_with(&opening)));
        }
        // The suffix alone, spelled as the game spells it (the cycles count from zero).
        let last_pass = suffixed_name("", SPOKEN_LEADER_NAME_PASSES - 1);
        let suffix = format!("{last_pass} began to keep");
        assert!(texts.iter().any(|text| text.contains(&suffix)));
        assert!(texts.contains(&command_failure_summary(TELLING_FEED_NAME)));
    }

    /// A remembered place is one of the sites the writing beat could have drawn.
    #[test]
    fn a_thread_slot_is_filled_from_whatever_writes_the_thread() {
        let texts = every_shipped_spoken_text();
        for site in SitesConfig::builtin().catalog.values() {
            let line = format!("{} again.", site.display_name);
            assert!(texts.iter().any(|text| text.starts_with(&line)), "{line}");
        }
    }
}
