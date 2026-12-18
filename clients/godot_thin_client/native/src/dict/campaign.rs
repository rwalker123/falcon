//! `campaign` section -- campaign profiles and labels, victory state, the command
//! event feed, and The Telling's voice/fork/stance payloads.

use flatbuffers::{ForwardsUOffset, Vector};
use godot::prelude::*;
use shadow_scale_flatbuffers::shadow_scale::sim as fb;

use crate::dict::strings_to_variant_array;

pub(crate) fn campaign_label_to_dict(label: fb::CampaignLabel<'_>) -> VarDictionary {
    let mut dict = VarDictionary::new();
    if let Some(profile_id) = label.profileId() {
        let _ = dict.insert("profile_id", profile_id);
    }
    if let Some(title) = label.title() {
        let _ = dict.insert("title", title);
    }
    if let Some(loc_key) = label.titleLocKey() {
        let _ = dict.insert("title_loc_key", loc_key);
    }
    if let Some(subtitle) = label.subtitle() {
        let _ = dict.insert("subtitle", subtitle);
    }
    if let Some(loc_key) = label.subtitleLocKey() {
        let _ = dict.insert("subtitle_loc_key", loc_key);
    }
    dict
}

/// The campaign profile roster as an array. Hoisted out of `snapshot_to_dict`, which had it
/// inlined, once the delta path became a second consumer (`WorldDelta.campaign_profiles` — see
/// `docs/plan_delta_streaming.md` §2.4).
pub(crate) fn campaign_profiles_to_array(
    profiles: flatbuffers::Vector<'_, flatbuffers::ForwardsUOffset<fb::CampaignProfile<'_>>>,
) -> VarArray {
    let mut arr = VarArray::new();
    for profile in profiles {
        arr.push(&campaign_profile_to_dict(profile).to_variant());
    }
    arr
}

pub(crate) fn campaign_profile_to_dict(profile: fb::CampaignProfile<'_>) -> VarDictionary {
    let mut dict = VarDictionary::new();
    if let Some(id) = profile.id() {
        let _ = dict.insert("id", id);
    }
    if let Some(title) = profile.title() {
        let _ = dict.insert("title", title);
    }
    if let Some(loc_key) = profile.titleLocKey() {
        let _ = dict.insert("title_loc_key", loc_key);
    }
    if let Some(subtitle) = profile.subtitle() {
        let _ = dict.insert("subtitle", subtitle);
    }
    if let Some(loc_key) = profile.subtitleLocKey() {
        let _ = dict.insert("subtitle_loc_key", loc_key);
    }
    if let Some(units) = profile.startingUnits() {
        let units_array = campaign_starting_units_to_array(units);
        if !units_array.is_empty() {
            let _ = dict.insert("starting_units", &units_array);
        }
    }
    if let Some(entries) = profile.inventory() {
        let inventory_array = campaign_inventory_to_array(entries);
        if !inventory_array.is_empty() {
            let _ = dict.insert("inventory", &inventory_array);
        }
    }
    if let Some(tags) = profile.knowledgeTags() {
        let tag_array = strings_to_variant_array(tags);
        if !tag_array.is_empty() {
            let _ = dict.insert("knowledge_tags", &tag_array);
        }
    }
    if let Some(primary) = profile.primaryFoodModule() {
        if !primary.is_empty() {
            let _ = dict.insert("primary_food_module", primary);
        }
    }
    if let Some(secondary) = profile.secondaryFoodModule() {
        if !secondary.is_empty() {
            let _ = dict.insert("secondary_food_module", secondary);
        }
    }
    dict
}

fn campaign_starting_units_to_array(
    units: Vector<'_, ForwardsUOffset<fb::CampaignStartingUnit<'_>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for unit in units {
        let mut dict = VarDictionary::new();
        if let Some(kind) = unit.kind() {
            let _ = dict.insert("kind", kind);
        }
        let _ = dict.insert("count", unit.count() as i64);
        if let Some(tags) = unit.tags() {
            let tag_array = strings_to_variant_array(tags);
            if !tag_array.is_empty() {
                let _ = dict.insert("tags", &tag_array);
            }
        }
        array.push(&dict.to_variant());
    }
    array
}

fn campaign_inventory_to_array(
    inventory: Vector<'_, ForwardsUOffset<fb::CampaignInventoryEntry<'_>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for entry in inventory {
        let mut dict = VarDictionary::new();
        if let Some(item) = entry.item() {
            let _ = dict.insert("item", item);
        }
        let _ = dict.insert("quantity", entry.quantity());
        array.push(&dict.to_variant());
    }
    array
}

/// The Telling (docs/plan_the_telling.md): each faction's narrator MEDIUM — oral saga ->
/// painted chronicle -> written record. PRESENTATIONAL only; it never selects different copy.
/// `medium_id` stays a free-form string (the species/policy/register convention), so a new
/// medium needs no schema change and the client must key its styling off a table with a
/// fallback rather than a match assuming the shipped three are exhaustive.
pub(crate) fn voice_medium_to_array(
    states: Vector<'_, ForwardsUOffset<fb::VoiceMediumState<'_>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for state in states {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("faction", state.faction() as i64);
        if let Some(medium_id) = state.mediumId() {
            let _ = dict.insert("medium_id", medium_id);
        }
        let _ = dict.insert("medium_index", state.mediumIndex() as i64);
        array.push(&dict.to_variant());
    }
    array
}

/// The viewer's own FACTION POLICIES (docs/plan_band_fission.md §Defection) — one row, the viewer's
/// faction. `open_borders`: whether another people's unhappy leavers, and defecting parties, may join
/// this faction's bands. Every faction starts open; `set_open_borders <faction> <open|closed>` flips
/// it.
pub(crate) fn faction_policies_to_array(
    states: Vector<'_, ForwardsUOffset<fb::FactionPolicyState<'_>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for state in states {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("faction", state.faction() as i64);
        let _ = dict.insert("open_borders", state.openBorders());
        // The standing answer to a gift from this people's own people (on = lands on arrival).
        let _ = dict.insert("accept_own_gifts", state.acceptOwnGifts());
        // Logistics (L1): whether the pass answers chiefs' open asks from leaderless bands.
        let _ = dict.insert("answer_for_me", state.answerForMe());
        // The viewer's per-people overrides of `open_borders`: [{other_faction, open}].
        let mut overrides = VarArray::new();
        if let Some(list) = state.borderOverrides() {
            for row in list {
                let mut entry = VarDictionary::new();
                let _ = entry.insert("other_faction", row.otherFaction() as i64);
                let _ = entry.insert("open", row.open());
                overrides.push(&entry.to_variant());
            }
        }
        let _ = dict.insert("border_overrides", &overrides);
        array.push(&dict.to_variant());
    }
    array
}

/// Every faction's NAME — world-visible, one row per faction in id order. Event labels say
/// `Faction N` and carry the id as `from=`/`to=`; the client substitutes this name by joining on it.
pub(crate) fn faction_names_to_array(
    states: Vector<'_, ForwardsUOffset<fb::FactionNameState<'_>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for state in states {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("faction", state.faction() as i64);
        let _ = dict.insert("name", state.name().unwrap_or_default());
        array.push(&dict.to_variant());
    }
    array
}

/// The Telling (docs/plan_the_telling.md): one register's rendering of a player-visible line.
/// `register` is a FREE-FORM string by design — a new voice register needs no schema change — so
/// the decoder never enumerates them and the client builds its toggle from what is present.
fn voice_lines_to_array(lines: Vector<'_, ForwardsUOffset<fb::VoiceLine<'_>>>) -> VarArray {
    let mut array = VarArray::new();
    for line in lines {
        let mut dict = VarDictionary::new();
        if let Some(register) = line.register() {
            let _ = dict.insert("register", register);
        }
        if let Some(text) = line.text() {
            let _ = dict.insert("text", text);
        }
        array.push(&dict.to_variant());
    }
    array
}

/// Pending narrative forks, per faction — the same per-faction-with-nested-children shape as
/// `discovered_sites_to_array`, one level deeper (each fork nests narration / choices / gloss).
///
/// `is_defer` is computed SERVER-side and exactly one choice per fork carries it; it is copied
/// through verbatim so the client never has to re-derive which choice writes nothing.
pub(crate) fn pending_forks_to_array(
    states: Vector<'_, ForwardsUOffset<fb::PendingForksState<'_>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for state in states {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("faction", state.faction() as i64);
        let mut forks = VarArray::new();
        if let Some(entries) = state.forks() {
            for fork in entries {
                let mut fork_dict = VarDictionary::new();
                if let Some(beat_id) = fork.beatId() {
                    let _ = fork_dict.insert("beat_id", beat_id);
                }
                if let Some(wardrobe_id) = fork.wardrobeId() {
                    let _ = fork_dict.insert("wardrobe_id", wardrobe_id);
                }
                let _ = fork_dict.insert("posted_tick", fork.postedTick() as i64);
                if let Some(narration) = fork.narration() {
                    let _ = fork_dict.insert("narration", &voice_lines_to_array(narration));
                }
                let mut choices = VarArray::new();
                if let Some(entries) = fork.choices() {
                    for choice in entries {
                        let mut choice_dict = VarDictionary::new();
                        if let Some(choice_id) = choice.choiceId() {
                            let _ = choice_dict.insert("choice_id", choice_id);
                        }
                        if let Some(label) = choice.label() {
                            let _ = choice_dict.insert("label", &voice_lines_to_array(label));
                        }
                        let _ = choice_dict.insert("is_defer", choice.isDefer());
                        choices.push(&choice_dict.to_variant());
                    }
                }
                let _ = fork_dict.insert("choices", &choices);
                let mut gloss = VarArray::new();
                if let Some(entries) = fork.gloss() {
                    for entry in entries {
                        let mut gloss_dict = VarDictionary::new();
                        if let Some(signal) = entry.signal() {
                            let _ = gloss_dict.insert("signal", signal);
                        }
                        let _ = gloss_dict.insert("value", entry.value());
                        gloss.push(&gloss_dict.to_variant());
                    }
                }
                let _ = fork_dict.insert("gloss", &gloss);
                let _ = fork_dict.insert("answered_choice", fork.answeredChoice().unwrap_or(""));
                forks.push(&fork_dict.to_variant());
            }
        }
        let _ = dict.insert("forks", &forks);
        array.push(&dict.to_variant());
    }
    array
}

/// Per-faction stance axes — the EFFECTIVE value of each axis in [-1, 1] (behaviour + declared
/// offsets). `axis` is a free-form string for the same reason `register` is.
pub(crate) fn stance_axes_to_array(
    states: Vector<'_, ForwardsUOffset<fb::StanceState<'_>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for state in states {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("faction", state.faction() as i64);
        let mut axes = VarArray::new();
        if let Some(entries) = state.axes() {
            for entry in entries {
                let mut axis_dict = VarDictionary::new();
                if let Some(axis) = entry.axis() {
                    let _ = axis_dict.insert("axis", axis);
                }
                let _ = axis_dict.insert("value", entry.value());
                axes.push(&axis_dict.to_variant());
            }
        }
        let _ = dict.insert("axes", &axes);
        array.push(&dict.to_variant());
    }
    array
}

pub(crate) fn command_events_to_array(
    events: Vector<'_, ForwardsUOffset<fb::CommandEventState<'_>>>,
) -> VarArray {
    let mut array = VarArray::new();
    for event in events {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("tick", event.tick() as i64);
        if let Some(kind) = event.kind() {
            let _ = dict.insert("kind", kind);
        }
        let _ = dict.insert("faction", event.faction() as i64);
        if let Some(label) = event.label() {
            let _ = dict.insert("label", label);
        }
        if let Some(detail) = event.detail() {
            let _ = dict.insert("detail", detail);
        }
        // The sim's monotonic sequence, and the ONE key the client de-duplicates on. It is
        // ONE-BASED: `0` is the FlatBuffers default and means "this row never went through
        // `CommandEventLog::push`", so the client must treat 0 as unsequenced and fall back to its
        // signature de-dup rather than letting every such row collide on key 0.
        let _ = dict.insert("seq", event.seq() as i64);
        // The one band this row is about, or 0 (`HudConst.NO_BAND_ID`) when it is about none —
        // no real band holds 0. A refused `starting_loadout` carries the band it refused.
        let _ = dict.insert("band", event.band() as i64);
        array.push(&dict.to_variant());
    }
    array
}

pub(crate) fn victory_state_to_dict(state: fb::VictoryState<'_>) -> VarDictionary {
    let mut dict = VarDictionary::new();
    let mut modes_array = VarArray::new();
    let winner_mode_id = state
        .winner()
        .and_then(|winner| winner.mode())
        .map(|raw| raw.to_owned());
    let mut winner_label: Option<String> = None;

    if let Some(modes) = state.modes() {
        for mode in modes {
            let id = mode.id().unwrap_or("");
            let kind = mode.kind().unwrap_or("");
            let label_source = if id.is_empty() { kind } else { id };
            let label_text = format_victory_label(label_source);
            let kind_label = format_victory_label(kind);
            let progress = mode.progress();
            let threshold = mode.threshold();
            let mut progress_pct = 0.0f32;
            if threshold > f32::EPSILON {
                progress_pct = (progress / threshold).clamp(0.0, 1.0);
            }

            let mut entry = VarDictionary::new();
            let _ = entry.insert("id", id);
            let _ = entry.insert("kind", kind);
            let _ = entry.insert("label", label_text.clone());
            let _ = entry.insert("kind_label", kind_label);
            let _ = entry.insert("progress", f64::from(progress));
            let _ = entry.insert("threshold", f64::from(threshold));
            let _ = entry.insert("achieved", mode.achieved());
            let _ = entry.insert("progress_pct", f64::from(progress_pct));
            modes_array.push(&entry.to_variant());

            if let Some(target) = winner_mode_id.as_ref() {
                if !target.is_empty() && target == id {
                    winner_label = Some(label_text);
                }
            }
        }
    }

    if !modes_array.is_empty() {
        let _ = dict.insert("modes", &modes_array);
    }

    if let Some(winner) = state.winner() {
        let mut winner_dict = VarDictionary::new();
        if let Some(mode) = winner.mode() {
            let _ = winner_dict.insert("mode", mode);
        }
        let label_text = winner_label
            .or_else(|| winner.mode().map(format_victory_label))
            .unwrap_or_else(|| "Victory".to_string());
        let _ = winner_dict.insert("label", label_text);
        let _ = winner_dict.insert("faction", winner.faction() as i64);
        let _ = winner_dict.insert("tick", winner.tick() as i64);
        let _ = dict.insert("winner", &winner_dict);
    }

    dict
}

fn format_victory_label(raw: &str) -> String {
    if raw.is_empty() {
        return String::new();
    }
    raw.split(['_', '-', '.'])
        .filter(|segment| !segment.is_empty())
        .map(|segment| {
            let mut chars = segment.chars();
            let mut formatted = String::new();
            if let Some(first) = chars.next() {
                formatted.extend(first.to_uppercase());
            }
            formatted.extend(chars.flat_map(|c| c.to_lowercase()));
            formatted
        })
        .collect::<Vec<_>>()
        .join(" ")
}

/// **THE CAMPAIGN-WIDE HALF OF THE OUTFITTING WINDOW** (`CampaignSection.openingLoadout`, issue
/// #629) — the profile's pick list, its two pre-fills, and the recipes the faction could put on a
/// bench today.
///
/// ⛔ **A WINDOW IS A FACT ABOUT ONE BAND, AND IT IS NOT IN HERE.** Whether it is open and its
/// `carryCapacity` ride `PopulationCohortState.loadoutWindow`
/// (`dict::population::loadout_window_to_dict`): every band gets a window of its own — the spawned
/// band's grant, and a take on the parent for every band a split hands one to. What is left here is
/// one per WORLD and would be pure duplication on every cohort — including the two WEIGHTS an order
/// is measured in (`item_carry_weight`, `material_carry_weight`, #732).
///
/// **THE KIT ROSTER AND THE RECIPE COSTS ARE DELIBERATELY NOT IN HERE EITHER.** The roster rides
/// `SubsistenceSection.equipmentConfigJson` and a recipe's inputs ride `SubsistenceSection.recipes`,
/// both already decoded on both paths, so the picker JOINS onto what is published rather than
/// reading a second copy of it.
///
/// Every field is inserted UNCONDITIONALLY, empty vectors included: this dict is the whole of the
/// campaign's half, so a client reading a missing key would have to invent the difference between
/// *"the profile offers no materials"* and *"the frame did not say"*. Absence is decided one level
/// up, by whether `openingLoadout` rode the section at all.
pub(crate) fn opening_loadout_to_dict(state: fb::OpeningLoadoutState<'_>) -> VarDictionary {
    let mut dict = VarDictionary::new();
    // **THE PICK LIST IS ALSO THE DRAW ORDER** — the profile's own order, which the resources column
    // and the legend above the recipe list both render in, so the two cannot disagree.
    let _ = dict.insert(
        "pickable_materials",
        &state
            .pickableMaterials()
            .map(strings_to_variant_array)
            .unwrap_or_default(),
    );
    let _ = dict.insert(
        "material_defaults",
        &material_allocations_to_array(state.materialDefaults()),
    );
    // Published as IDS so the client never has to sniff a craft offer's refusal SENTENCE to work out
    // which bench tools are still knowledge-gated.
    let _ = dict.insert(
        "craftable_recipe_ids",
        &state
            .craftableRecipeIds()
            .map(strings_to_variant_array)
            .unwrap_or_default(),
    );
    // THE TWO WEIGHTS AN ORDER IS MEASURED IN (#732): load = item weight × expanded item units +
    // material weight × material units, against the band window's `carry_capacity`. A kit weighs
    // the items it expands to.
    let _ = dict.insert("item_carry_weight", f64::from(state.itemCarryWeight()));
    let _ = dict.insert(
        "material_carry_weight",
        f64::from(state.materialCarryWeight()),
    );
    dict
}

/// **A band window's kit allocation** — `BandLoadoutWindowState.kits`, the rows the band actually
/// holds, decoded by `dict::population::loadout_window_to_dict`. The material twin is
/// [`material_allocations_to_array`].
///
/// **ALREADY FITTED to that band's `carryCapacity` sim-side**, when the sim applied the default
/// outfit (`outfit_band_with_defaults`): the capacity is the band's workers × per-worker carry rather
/// than a config number, so the profile cannot sum-check its own pre-fill. The client draws these
/// counts as-is; re-fitting them against the capacity here would be a second clamp to disagree with
/// the first.
pub(crate) fn kit_allocations_to_array(
    defaults: Option<Vector<'_, ForwardsUOffset<fb::OpeningKitDefault<'_>>>>,
) -> VarArray {
    let mut array = VarArray::new();
    let Some(defaults) = defaults else {
        return array;
    };
    for entry in defaults {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("kit_id", entry.kitId().unwrap_or(""));
        let _ = dict.insert("count", entry.count() as i64);
        array.push(&dict.to_variant());
    }
    array
}

/// **A material allocation** in the `OpeningMaterialDefault` row shape. Two readers decode through
/// it: a band window's `materials` (the rows the band actually holds) and the campaign section's
/// `materialDefaults` (the AI seat's pre-fill, which no client surface reads).
pub(crate) fn material_allocations_to_array(
    defaults: Option<Vector<'_, ForwardsUOffset<fb::OpeningMaterialDefault<'_>>>>,
) -> VarArray {
    let mut array = VarArray::new();
    let Some(defaults) = defaults else {
        return array;
    };
    for entry in defaults {
        let mut dict = VarDictionary::new();
        let _ = dict.insert("material_id", entry.materialId().unwrap_or(""));
        let _ = dict.insert("units", entry.units() as i64);
        array.push(&dict.to_variant());
    }
    array
}
