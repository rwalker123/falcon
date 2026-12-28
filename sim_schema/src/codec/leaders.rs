//! `LeaderSection`: the viewer's people's leaders.

use flatbuffers::WIPOffset;

use crate::codec::{map_rows, map_rows_if_present, text, FbBuilder};
use crate::state::leaders::{LeaderExperienceState, LeaderState};
use crate::world::{WorldDelta, WorldSnapshot};
use shadow_scale_flatbuffers::generated::shadow_scale::sim as fb;

fn create_leaders<'a>(
    builder: &mut FbBuilder<'a>,
    leaders: &[LeaderState],
) -> WIPOffset<flatbuffers::Vector<'a, flatbuffers::ForwardsUOffset<fb::LeaderState<'a>>>> {
    let offsets: Vec<_> = leaders
        .iter()
        .map(|leader| {
            let name = builder.shared_string(&leader.name);
            let specialty = builder.shared_string(&leader.specialty);
            let specialty_word = builder.shared_string(&leader.specialty_word);
            let home_name = builder.shared_string(&leader.home_name);
            let post_name = builder.shared_string(&leader.post_name);
            let experience_rows: Vec<_> = leader
                .experience_by_kind
                .iter()
                .map(|row| {
                    let specialty = builder.shared_string(&row.specialty);
                    let specialty_word = builder.shared_string(&row.specialty_word);
                    fb::LeaderExperienceState::create(
                        builder,
                        &fb::LeaderExperienceStateArgs {
                            specialty: Some(specialty),
                            specialtyWord: Some(specialty_word),
                            points: row.points,
                            help: row.help,
                            helpAtHome: row.help_at_home,
                        },
                    )
                })
                .collect();
            let experience_by_kind = builder.create_vector(&experience_rows);
            fb::LeaderState::create(
                builder,
                &fb::LeaderStateArgs {
                    id: leader.id,
                    name: Some(name),
                    specialty: Some(specialty),
                    specialtyWord: Some(specialty_word),
                    experience: leader.experience,
                    experienceByKind: Some(experience_by_kind),
                    homeKind: leader.home_kind,
                    homeId: leader.home_id,
                    homeName: Some(home_name),
                    postKind: leader.post_kind,
                    postId: leader.post_id,
                    postName: Some(post_name),
                    earnedTurn: leader.earned_turn,
                    sinceTurn: leader.since_turn,
                    bornTurn: leader.born_turn,
                    old: leader.old,
                },
            )
        })
        .collect();
    builder.create_vector(&offsets)
}

fn decode_leader(row: fb::LeaderState<'_>) -> LeaderState {
    LeaderState {
        id: row.id(),
        name: text(row.name()),
        specialty: text(row.specialty()),
        specialty_word: text(row.specialtyWord()),
        experience: row.experience(),
        experience_by_kind: row
            .experienceByKind()
            .map(|rows| {
                rows.iter()
                    .map(|kind| LeaderExperienceState {
                        specialty: text(kind.specialty()),
                        specialty_word: text(kind.specialtyWord()),
                        points: kind.points(),
                        help: kind.help(),
                        help_at_home: kind.helpAtHome(),
                    })
                    .collect()
            })
            .unwrap_or_default(),
        home_kind: row.homeKind(),
        home_id: row.homeId(),
        home_name: text(row.homeName()),
        post_kind: row.postKind(),
        post_id: row.postId(),
        post_name: text(row.postName()),
        earned_turn: row.earnedTurn(),
        since_turn: row.sinceTurn(),
        born_turn: row.bornTurn(),
        old: row.old(),
    }
}

pub(crate) fn serialize_leader_section<'a>(
    builder: &mut FbBuilder<'a>,
    snapshot: &WorldSnapshot,
) -> WIPOffset<fb::LeaderSection<'a>> {
    let leaders = create_leaders(builder, &snapshot.leaders);
    fb::LeaderSection::create(
        builder,
        &fb::LeaderSectionArgs {
            leaders: Some(leaders),
        },
    )
}

pub(crate) fn serialize_leader_section_delta<'a>(
    builder: &mut FbBuilder<'a>,
    delta: &WorldDelta,
) -> WIPOffset<fb::LeaderSection<'a>> {
    let leaders = delta
        .leaders
        .as_ref()
        .map(|rows| create_leaders(builder, rows));
    fb::LeaderSection::create(builder, &fb::LeaderSectionArgs { leaders })
}

pub(crate) fn decode_leader_section(section: fb::LeaderSection<'_>, snapshot: &mut WorldSnapshot) {
    snapshot.leaders = map_rows(section.leaders(), decode_leader);
}

pub(crate) fn decode_leader_section_delta(section: fb::LeaderSection<'_>, delta: &mut WorldDelta) {
    // Absent is "unchanged this frame", exactly as the serializer left it.
    delta.leaders = map_rows_if_present(section.leaders(), decode_leader);
}
