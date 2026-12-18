//! Campaign-section FlatBuffers serialization.

use crate::codec::{
    changed_scalar, decode_strings, map_rows, map_rows_if_present, text, FbBuilder,
};
use crate::state::campaign::{
    BorderOverrideState, CampaignInventoryEntryState, CampaignLabel, CampaignProfileState,
    CampaignStartingUnitState, CommandEventState, FactionNameState, FactionPolicyState,
    ForkChoiceState, GlossEntryState, LineageConstantsState, OpeningLoadoutState,
    OpeningMaterialDefaultState, PendingForkState, PendingForksState, StanceAxisState, StanceState,
    VictoryModeSnapshotState, VictoryResultState, VictorySnapshotState, VoiceLineState,
    VoiceMediumState,
};
use crate::world::{WorldDelta, WorldSnapshot};
use flatbuffers::{ForwardsUOffset, WIPOffset};
use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

pub(crate) fn serialize_campaign_section<'a>(
    builder: &mut FbBuilder<'a>,
    snapshot: &WorldSnapshot,
    victory_state: WIPOffset<fb::VictoryState<'a>>,
) -> WIPOffset<fb::CampaignSection<'a>> {
    let campaign_profiles = create_campaign_profiles(builder, &snapshot.campaign_profiles);
    let command_events = create_command_events(builder, &snapshot.command_events);
    let pending_forks = create_pending_forks(builder, &snapshot.pending_forks);
    let stance_axes = create_stance_axes(builder, &snapshot.stance_axes);
    let voice_medium = create_voice_medium(builder, &snapshot.voice_medium);
    let opening_loadout = create_opening_loadout(builder, &snapshot.opening_loadout);
    let faction_policies = create_faction_policies(builder, &snapshot.faction_policies);
    let faction_names = create_faction_names(builder, &snapshot.faction_names);
    fb::CampaignSection::create(
        builder,
        &fb::CampaignSectionArgs {
            campaignProfiles: Some(campaign_profiles),
            commandEvents: Some(command_events),
            victory: Some(victory_state),
            pendingForks: Some(pending_forks),
            stanceAxes: Some(stance_axes),
            voiceMedium: Some(voice_medium),
            commandEventsRetentionTurns: snapshot.command_events_retention_turns,
            lineagePeoplePerLine: snapshot.lineage_constants.people_per_line,
            lineageFreeBreedingAt: snapshot.lineage_constants.free_breeding_at,
            openingLoadout: Some(opening_loadout),
            factionPolicies: Some(faction_policies),
            factionNames: Some(faction_names),
        },
    )
}

pub(crate) fn serialize_campaign_section_delta<'a>(
    builder: &mut FbBuilder<'a>,
    delta: &WorldDelta,
    victory_state: Option<WIPOffset<fb::VictoryState<'a>>>,
) -> WIPOffset<fb::CampaignSection<'a>> {
    let campaign_profiles = delta
        .campaign_profiles
        .as_ref()
        .map(|entries| create_campaign_profiles(builder, entries));
    let command_events = delta
        .command_events
        .as_ref()
        .map(|entries| create_command_events(builder, entries));
    let pending_forks = delta
        .pending_forks
        .as_ref()
        .map(|entries| create_pending_forks(builder, entries));
    let stance_axes = delta
        .stance_axes
        .as_ref()
        .map(|entries| create_stance_axes(builder, entries));
    let voice_medium = delta
        .voice_medium
        .as_ref()
        .map(|entries| create_voice_medium(builder, entries));
    let opening_loadout = delta
        .opening_loadout
        .as_ref()
        .map(|state| create_opening_loadout(builder, state));
    let faction_policies = delta
        .faction_policies
        .as_ref()
        .map(|entries| create_faction_policies(builder, entries));
    let faction_names = delta
        .faction_names
        .as_ref()
        .map(|entries| create_faction_names(builder, entries));
    fb::CampaignSection::create(
        builder,
        &fb::CampaignSectionArgs {
            campaignProfiles: campaign_profiles,
            commandEvents: command_events,
            victory: victory_state,
            pendingForks: pending_forks,
            stanceAxes: stance_axes,
            voiceMedium: voice_medium,
            openingLoadout: opening_loadout,
            factionPolicies: faction_policies,
            factionNames: faction_names,
            // `0` IS the absent encoding — FlatBuffers omits a default-valued scalar, and a
            // zero-turn retention window is not a legal value, so the client reads 0 as "unchanged"
            // and keeps what it holds. The same shape `capabilityFlags` uses.
            commandEventsRetentionTurns: delta.command_events_retention_turns.unwrap_or(0),
            // `0` IS the absent encoding for both, as for the retention window: neither constant
            // is a legal live value at zero (`NonZeroU16` / `NonZeroU32` in the config).
            lineagePeoplePerLine: delta
                .lineage_constants
                .as_ref()
                .map_or(0, |c| c.people_per_line),
            lineageFreeBreedingAt: delta
                .lineage_constants
                .as_ref()
                .map_or(0, |c| c.free_breeding_at),
        },
    )
}

pub(crate) fn create_campaign_label<'a>(
    builder: &mut FbBuilder<'a>,
    label: &CampaignLabel,
) -> Option<WIPOffset<fb::CampaignLabel<'a>>> {
    let has_any = label.title.is_some()
        || label.title_loc_key.is_some()
        || label.subtitle.is_some()
        || label.subtitle_loc_key.is_some()
        || label.profile_id.is_some();
    if !has_any {
        return None;
    }

    let profile_id = label
        .profile_id
        .as_ref()
        .map(|value| builder.shared_string(value.as_str()));
    let title = label
        .title
        .as_ref()
        .map(|value| builder.shared_string(value.as_str()));
    let title_loc_key = label
        .title_loc_key
        .as_ref()
        .map(|value| builder.shared_string(value.as_str()));
    let subtitle = label
        .subtitle
        .as_ref()
        .map(|value| builder.shared_string(value.as_str()));
    let subtitle_loc_key = label
        .subtitle_loc_key
        .as_ref()
        .map(|value| builder.shared_string(value.as_str()));

    Some(fb::CampaignLabel::create(
        builder,
        &fb::CampaignLabelArgs {
            profileId: profile_id,
            title,
            titleLocKey: title_loc_key,
            subtitle,
            subtitleLocKey: subtitle_loc_key,
        },
    ))
}

fn create_campaign_profiles<'a>(
    builder: &mut FbBuilder<'a>,
    profiles: &[CampaignProfileState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::CampaignProfile<'a>>>> {
    let mut entries = Vec::with_capacity(profiles.len());
    for profile in profiles {
        let id = profile
            .id
            .as_ref()
            .map(|value| builder.shared_string(value.as_str()));
        let title = profile
            .title
            .as_ref()
            .map(|value| builder.shared_string(value.as_str()));
        let title_loc_key = profile
            .title_loc_key
            .as_ref()
            .map(|value| builder.shared_string(value.as_str()));
        let subtitle = profile
            .subtitle
            .as_ref()
            .map(|value| builder.shared_string(value.as_str()));
        let subtitle_loc_key = profile
            .subtitle_loc_key
            .as_ref()
            .map(|value| builder.shared_string(value.as_str()));
        let starting_units = if profile.starting_units.is_empty() {
            None
        } else {
            let mut offsets = Vec::with_capacity(profile.starting_units.len());
            for unit in &profile.starting_units {
                let kind = builder.shared_string(unit.kind.as_str());
                let tags = if unit.tags.is_empty() {
                    None
                } else {
                    let tag_offsets: Vec<_> = unit
                        .tags
                        .iter()
                        .map(|tag| builder.shared_string(tag.as_str()))
                        .collect();
                    Some(builder.create_vector(&tag_offsets))
                };
                let unit_entry = fb::CampaignStartingUnit::create(
                    builder,
                    &fb::CampaignStartingUnitArgs {
                        kind: Some(kind),
                        count: unit.count,
                        tags,
                    },
                );
                offsets.push(unit_entry);
            }
            Some(builder.create_vector(&offsets))
        };
        let inventory = if profile.inventory.is_empty() {
            None
        } else {
            let mut offsets = Vec::with_capacity(profile.inventory.len());
            for entry in &profile.inventory {
                let item = builder.shared_string(entry.item.as_str());
                let inv_entry = fb::CampaignInventoryEntry::create(
                    builder,
                    &fb::CampaignInventoryEntryArgs {
                        item: Some(item),
                        quantity: entry.quantity,
                    },
                );
                offsets.push(inv_entry);
            }
            Some(builder.create_vector(&offsets))
        };
        let knowledge_tags = if profile.knowledge_tags.is_empty() {
            None
        } else {
            let offsets: Vec<_> = profile
                .knowledge_tags
                .iter()
                .map(|tag| builder.shared_string(tag.as_str()))
                .collect();
            Some(builder.create_vector(&offsets))
        };
        let primary_food_module = profile
            .primary_food_module
            .as_ref()
            .map(|value| builder.shared_string(value.as_str()));
        let secondary_food_module = profile
            .secondary_food_module
            .as_ref()
            .map(|value| builder.shared_string(value.as_str()));
        let entry = fb::CampaignProfile::create(
            builder,
            &fb::CampaignProfileArgs {
                id,
                title,
                titleLocKey: title_loc_key,
                subtitle,
                subtitleLocKey: subtitle_loc_key,
                startingUnits: starting_units,
                inventory,
                knowledgeTags: knowledge_tags,
                primaryFoodModule: primary_food_module,
                secondaryFoodModule: secondary_food_module,
            },
        );
        entries.push(entry);
    }
    builder.create_vector(&entries)
}

fn create_voice_lines<'a>(
    builder: &mut FbBuilder<'a>,
    lines: &[VoiceLineState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::VoiceLine<'a>>>> {
    let mut entries = Vec::with_capacity(lines.len());
    for line in lines {
        let register = builder.shared_string(line.register.as_str());
        let text = builder.shared_string(line.text.as_str());
        entries.push(fb::VoiceLine::create(
            builder,
            &fb::VoiceLineArgs {
                register: Some(register),
                text: Some(text),
            },
        ));
    }
    builder.create_vector(&entries)
}

fn create_pending_forks<'a>(
    builder: &mut FbBuilder<'a>,
    states: &[PendingForksState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::PendingForksState<'a>>>> {
    let mut faction_entries = Vec::with_capacity(states.len());
    for state in states {
        let mut fork_entries = Vec::with_capacity(state.forks.len());
        for fork in &state.forks {
            let beat_id = builder.shared_string(fork.beat_id.as_str());
            let wardrobe_id = builder.shared_string(fork.wardrobe_id.as_str());
            let narration = create_voice_lines(builder, &fork.narration);
            let mut choice_entries = Vec::with_capacity(fork.choices.len());
            for choice in &fork.choices {
                let choice_id = builder.shared_string(choice.choice_id.as_str());
                let label = create_voice_lines(builder, &choice.label);
                choice_entries.push(fb::ForkChoiceState::create(
                    builder,
                    &fb::ForkChoiceStateArgs {
                        choiceId: Some(choice_id),
                        label: Some(label),
                        isDefer: choice.is_defer,
                    },
                ));
            }
            let choices = builder.create_vector(&choice_entries);
            let mut gloss_entries = Vec::with_capacity(fork.gloss.len());
            for entry in &fork.gloss {
                let signal = builder.shared_string(entry.signal.as_str());
                gloss_entries.push(fb::GlossEntry::create(
                    builder,
                    &fb::GlossEntryArgs {
                        signal: Some(signal),
                        value: entry.value,
                    },
                ));
            }
            let gloss = builder.create_vector(&gloss_entries);
            let answered_choice = builder.shared_string(fork.answered_choice.as_str());
            fork_entries.push(fb::PendingForkState::create(
                builder,
                &fb::PendingForkStateArgs {
                    beatId: Some(beat_id),
                    wardrobeId: Some(wardrobe_id),
                    postedTick: fork.posted_tick,
                    narration: Some(narration),
                    choices: Some(choices),
                    gloss: Some(gloss),
                    answeredChoice: Some(answered_choice),
                },
            ));
        }
        let forks = builder.create_vector(&fork_entries);
        faction_entries.push(fb::PendingForksState::create(
            builder,
            &fb::PendingForksStateArgs {
                faction: state.faction,
                forks: Some(forks),
            },
        ));
    }
    builder.create_vector(&faction_entries)
}

fn create_stance_axes<'a>(
    builder: &mut FbBuilder<'a>,
    states: &[StanceState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::StanceState<'a>>>> {
    let mut faction_entries = Vec::with_capacity(states.len());
    for state in states {
        let mut axis_entries = Vec::with_capacity(state.axes.len());
        for axis in &state.axes {
            let name = builder.shared_string(axis.axis.as_str());
            axis_entries.push(fb::StanceAxisState::create(
                builder,
                &fb::StanceAxisStateArgs {
                    axis: Some(name),
                    value: axis.value,
                },
            ));
        }
        let axes = builder.create_vector(&axis_entries);
        faction_entries.push(fb::StanceState::create(
            builder,
            &fb::StanceStateArgs {
                faction: state.faction,
                axes: Some(axes),
            },
        ));
    }
    builder.create_vector(&faction_entries)
}

/// The narrator's medium, per faction. `mediumId` rides as a string so a new rung on the ladder
/// needs no schema change.
fn create_voice_medium<'a>(
    builder: &mut FbBuilder<'a>,
    states: &[VoiceMediumState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::VoiceMediumState<'a>>>> {
    let mut entries = Vec::with_capacity(states.len());
    for state in states {
        let medium_id = builder.shared_string(state.medium_id.as_str());
        entries.push(fb::VoiceMediumState::create(
            builder,
            &fb::VoiceMediumStateArgs {
                faction: state.faction,
                mediumId: Some(medium_id),
                mediumIndex: state.medium_index,
            },
        ));
    }
    builder.create_vector(&entries)
}

/// The viewer's own faction policies (Open Borders).
fn create_faction_policies<'a>(
    builder: &mut FbBuilder<'a>,
    states: &[FactionPolicyState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::FactionPolicyState<'a>>>> {
    let entries: Vec<_> = states
        .iter()
        .map(|state| {
            let overrides: Vec<_> = state
                .border_overrides
                .iter()
                .map(|row| {
                    fb::BorderOverrideState::create(
                        builder,
                        &fb::BorderOverrideStateArgs {
                            otherFaction: row.other_faction,
                            open: row.open,
                        },
                    )
                })
                .collect();
            let border_overrides = builder.create_vector(&overrides);
            fb::FactionPolicyState::create(
                builder,
                &fb::FactionPolicyStateArgs {
                    faction: state.faction,
                    openBorders: state.open_borders,
                    acceptOwnGifts: state.accept_own_gifts,
                    borderOverrides: Some(border_overrides),
                    answerForMe: state.answer_for_me,
                },
            )
        })
        .collect();
    builder.create_vector(&entries)
}

/// Every faction's name, in id order.
fn create_faction_names<'a>(
    builder: &mut FbBuilder<'a>,
    states: &[FactionNameState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::FactionNameState<'a>>>> {
    let mut entries = Vec::with_capacity(states.len());
    for state in states {
        let name = builder.shared_string(state.name.as_str());
        entries.push(fb::FactionNameState::create(
            builder,
            &fb::FactionNameStateArgs {
                faction: state.faction,
                name: Some(name),
            },
        ));
    }
    builder.create_vector(&entries)
}

fn create_opening_loadout<'a>(
    builder: &mut FbBuilder<'a>,
    state: &OpeningLoadoutState,
) -> WIPOffset<fb::OpeningLoadoutState<'a>> {
    let pickable: Vec<_> = state
        .pickable_materials
        .iter()
        .map(|id| builder.shared_string(id.as_str()))
        .collect();
    let pickable = builder.create_vector(&pickable);
    let mut defaults = Vec::with_capacity(state.material_defaults.len());
    for entry in &state.material_defaults {
        let material_id = builder.shared_string(entry.material_id.as_str());
        defaults.push(fb::OpeningMaterialDefault::create(
            builder,
            &fb::OpeningMaterialDefaultArgs {
                materialId: Some(material_id),
                units: entry.units,
            },
        ));
    }
    let defaults = builder.create_vector(&defaults);
    let craftable: Vec<_> = state
        .craftable_recipe_ids
        .iter()
        .map(|id| builder.shared_string(id.as_str()))
        .collect();
    let craftable = builder.create_vector(&craftable);
    fb::OpeningLoadoutState::create(
        builder,
        &fb::OpeningLoadoutStateArgs {
            pickableMaterials: Some(pickable),
            materialDefaults: Some(defaults),
            craftableRecipeIds: Some(craftable),
            itemCarryWeight: state.item_carry_weight,
            materialCarryWeight: state.material_carry_weight,
        },
    )
}

fn create_command_events<'a>(
    builder: &mut FbBuilder<'a>,
    events: &[CommandEventState],
) -> WIPOffset<flatbuffers::Vector<'a, ForwardsUOffset<fb::CommandEventState<'a>>>> {
    let mut entries = Vec::with_capacity(events.len());
    for event in events {
        let kind = builder.shared_string(event.kind.as_str());
        let label = builder.shared_string(event.label.as_str());
        let detail = event
            .detail
            .as_ref()
            .map(|value| builder.shared_string(value.as_str()));
        let entry = fb::CommandEventState::create(
            builder,
            &fb::CommandEventStateArgs {
                tick: event.tick,
                kind: Some(kind),
                faction: event.faction,
                label: Some(label),
                detail,
                seq: event.seq,
                band: event.band,
            },
        );
        entries.push(entry);
    }
    builder.create_vector(&entries)
}

pub(crate) fn create_victory_state<'a>(
    builder: &mut FbBuilder<'a>,
    state: &VictorySnapshotState,
) -> WIPOffset<fb::VictoryState<'a>> {
    let mut mode_entries = Vec::with_capacity(state.modes.len());
    for mode in &state.modes {
        let id = builder.shared_string(mode.id.as_str());
        let kind = builder.shared_string(mode.kind.as_str());
        let entry = fb::VictoryModeState::create(
            builder,
            &fb::VictoryModeStateArgs {
                id: Some(id),
                kind: Some(kind),
                progress: mode.progress,
                threshold: mode.threshold,
                achieved: mode.achieved,
            },
        );
        mode_entries.push(entry);
    }
    let modes_vec = builder.create_vector(&mode_entries);

    let winner = state.winner.as_ref().map(|winner| {
        let mode = builder.shared_string(winner.mode.as_str());
        fb::VictoryResult::create(
            builder,
            &fb::VictoryResultArgs {
                mode: Some(mode),
                faction: winner.faction,
                tick: winner.tick,
            },
        )
    });

    fb::VictoryState::create(
        builder,
        &fb::VictoryStateArgs {
            modes: Some(modes_vec),
            winner,
        },
    )
}

// ---------------------------------------------------------------------------
// Decoders — the inverse of every `create_*` above, in the same order.
// ---------------------------------------------------------------------------

pub(crate) fn decode_campaign_section(
    section: fb::CampaignSection<'_>,
    snapshot: &mut WorldSnapshot,
) {
    snapshot.campaign_profiles = map_rows(section.campaignProfiles(), decode_campaign_profile);
    snapshot.command_events = map_rows(section.commandEvents(), decode_command_event);
    // The header carries the same `VictoryState` offset; one home is enough, and this is the
    // section whose serializer owns the table.
    snapshot.victory = section
        .victory()
        .map(decode_victory_state)
        .unwrap_or_default();
    snapshot.pending_forks = map_rows(section.pendingForks(), decode_pending_forks);
    snapshot.stance_axes = map_rows(section.stanceAxes(), decode_stance);
    snapshot.voice_medium = map_rows(section.voiceMedium(), decode_voice_medium);
    snapshot.command_events_retention_turns = section.commandEventsRetentionTurns();
    snapshot.lineage_constants = LineageConstantsState {
        people_per_line: section.lineagePeoplePerLine(),
        free_breeding_at: section.lineageFreeBreedingAt(),
    };
    snapshot.opening_loadout = section
        .openingLoadout()
        .map(decode_opening_loadout)
        .unwrap_or_default();
    snapshot.faction_policies = map_rows(section.factionPolicies(), decode_faction_policy);
    snapshot.faction_names = map_rows(section.factionNames(), decode_faction_name);
}

pub(crate) fn decode_campaign_section_delta(
    section: fb::CampaignSection<'_>,
    delta: &mut WorldDelta,
) {
    delta.campaign_profiles =
        map_rows_if_present(section.campaignProfiles(), decode_campaign_profile);
    delta.command_events = map_rows_if_present(section.commandEvents(), decode_command_event);
    delta.victory = section.victory().map(decode_victory_state);
    delta.pending_forks = map_rows_if_present(section.pendingForks(), decode_pending_forks);
    delta.stance_axes = map_rows_if_present(section.stanceAxes(), decode_stance);
    delta.voice_medium = map_rows_if_present(section.voiceMedium(), decode_voice_medium);
    delta.opening_loadout = section.openingLoadout().map(decode_opening_loadout);
    delta.faction_policies = map_rows_if_present(section.factionPolicies(), decode_faction_policy);
    delta.faction_names = map_rows_if_present(section.factionNames(), decode_faction_name);
    // `0` IS the absent encoding — see `serialize_campaign_section_delta`.
    delta.command_events_retention_turns = changed_scalar(section.commandEventsRetentionTurns());
    delta.lineage_constants =
        (section.lineagePeoplePerLine() != 0 || section.lineageFreeBreedingAt() != 0).then(|| {
            Box::new(LineageConstantsState {
                people_per_line: section.lineagePeoplePerLine(),
                free_breeding_at: section.lineageFreeBreedingAt(),
            })
        });
}

/// The inverse of [`create_campaign_label`]. A label with nothing in it is never written, so a
/// present table always has at least one field; the field-level `Option`s carry through as is.
pub(crate) fn decode_campaign_label(label: fb::CampaignLabel<'_>) -> CampaignLabel {
    CampaignLabel {
        profile_id: label.profileId().map(str::to_owned),
        title: label.title().map(str::to_owned),
        title_loc_key: label.titleLocKey().map(str::to_owned),
        subtitle: label.subtitle().map(str::to_owned),
        subtitle_loc_key: label.subtitleLocKey().map(str::to_owned),
    }
}

fn decode_campaign_profile(profile: fb::CampaignProfile<'_>) -> CampaignProfileState {
    CampaignProfileState {
        id: profile.id().map(str::to_owned),
        title: profile.title().map(str::to_owned),
        title_loc_key: profile.titleLocKey().map(str::to_owned),
        subtitle: profile.subtitle().map(str::to_owned),
        subtitle_loc_key: profile.subtitleLocKey().map(str::to_owned),
        // Empty vectors are left absent by the serializer; absent reads back as empty.
        starting_units: map_rows(profile.startingUnits(), |unit| CampaignStartingUnitState {
            kind: text(unit.kind()),
            count: unit.count(),
            tags: decode_strings(unit.tags()),
        }),
        inventory: map_rows(profile.inventory(), |entry| CampaignInventoryEntryState {
            item: text(entry.item()),
            quantity: entry.quantity(),
        }),
        knowledge_tags: decode_strings(profile.knowledgeTags()),
        primary_food_module: profile.primaryFoodModule().map(str::to_owned),
        secondary_food_module: profile.secondaryFoodModule().map(str::to_owned),
    }
}

fn decode_voice_lines(
    lines: Option<flatbuffers::Vector<'_, ForwardsUOffset<fb::VoiceLine<'_>>>>,
) -> Vec<VoiceLineState> {
    map_rows(lines, |line| VoiceLineState {
        register: text(line.register()),
        text: text(line.text()),
    })
}

fn decode_pending_forks(state: fb::PendingForksState<'_>) -> PendingForksState {
    PendingForksState {
        faction: state.faction(),
        forks: map_rows(state.forks(), |fork| PendingForkState {
            beat_id: text(fork.beatId()),
            wardrobe_id: text(fork.wardrobeId()),
            posted_tick: fork.postedTick(),
            narration: decode_voice_lines(fork.narration()),
            choices: map_rows(fork.choices(), |choice| ForkChoiceState {
                choice_id: text(choice.choiceId()),
                label: decode_voice_lines(choice.label()),
                is_defer: choice.isDefer(),
            }),
            gloss: map_rows(fork.gloss(), |entry| GlossEntryState {
                signal: text(entry.signal()),
                value: entry.value(),
            }),
            answered_choice: text(fork.answeredChoice()),
        }),
    }
}

fn decode_stance(state: fb::StanceState<'_>) -> StanceState {
    StanceState {
        faction: state.faction(),
        axes: map_rows(state.axes(), |axis| StanceAxisState {
            axis: text(axis.axis()),
            value: axis.value(),
        }),
    }
}

fn decode_voice_medium(state: fb::VoiceMediumState<'_>) -> VoiceMediumState {
    VoiceMediumState {
        faction: state.faction(),
        medium_id: text(state.mediumId()),
        medium_index: state.mediumIndex(),
    }
}

fn decode_faction_policy(state: fb::FactionPolicyState<'_>) -> FactionPolicyState {
    FactionPolicyState {
        faction: state.faction(),
        open_borders: state.openBorders(),
        accept_own_gifts: state.acceptOwnGifts(),
        border_overrides: map_rows(state.borderOverrides(), |row| BorderOverrideState {
            other_faction: row.otherFaction(),
            open: row.open(),
        }),
        answer_for_me: state.answerForMe(),
    }
}

fn decode_faction_name(state: fb::FactionNameState<'_>) -> FactionNameState {
    FactionNameState {
        faction: state.faction(),
        name: text(state.name()),
    }
}

fn decode_opening_loadout(state: fb::OpeningLoadoutState<'_>) -> OpeningLoadoutState {
    OpeningLoadoutState {
        pickable_materials: decode_strings(state.pickableMaterials()),
        material_defaults: map_rows(state.materialDefaults(), |entry| {
            OpeningMaterialDefaultState {
                material_id: text(entry.materialId()),
                units: entry.units(),
            }
        }),
        craftable_recipe_ids: decode_strings(state.craftableRecipeIds()),
        item_carry_weight: state.itemCarryWeight(),
        material_carry_weight: state.materialCarryWeight(),
    }
}

fn decode_command_event(event: fb::CommandEventState<'_>) -> CommandEventState {
    CommandEventState {
        tick: event.tick(),
        kind: text(event.kind()),
        faction: event.faction(),
        label: text(event.label()),
        detail: event.detail().map(str::to_owned),
        seq: event.seq(),
        band: event.band(),
    }
}

/// The inverse of [`create_victory_state`].
pub(crate) fn decode_victory_state(state: fb::VictoryState<'_>) -> VictorySnapshotState {
    VictorySnapshotState {
        modes: map_rows(state.modes(), |mode| VictoryModeSnapshotState {
            id: text(mode.id()),
            kind: text(mode.kind()),
            progress: mode.progress(),
            threshold: mode.threshold(),
            achieved: mode.achieved(),
        }),
        winner: state.winner().map(|winner| VictoryResultState {
            mode: text(winner.mode()),
            faction: winner.faction(),
            tick: winner.tick(),
        }),
    }
}
