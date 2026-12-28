//! Noun resolvers + template rendering — **where emergent dressing enters** the narration.
//!
//! The freshness pillar only works if a line can say "ash-elk" *because this world generated an
//! ash-elk*, so every expression is a template and `nouns` binds each slot to live sim state
//! before rendering (`docs/plan_the_telling.md` §2b).
//!
//! Resolvers ship as a registry alongside signals: content composes them, and a `from`/`fallback`
//! naming an unregistered resolver fails at **load**, not at render. Rendering itself is
//! infallible — every placeholder and field is validated when the catalog loads.

use std::collections::{BTreeMap, BTreeSet};

use sim_schema::TerrainType;

use crate::{
    band_names::suffixed_name,
    components::{LaborTarget, PopulationCohort},
    fauna::{EcologyPhase, HerdRegistry},
    fauna_config::FaunaConfig,
    intensification::LadderConfig,
    leader_names::LeaderNameCatalog,
    leadership::LeaderKind,
    orders::FactionId,
    sites::DiscoveredSiteRecord,
    sites_config::SitesConfig,
};

use super::{
    memory::{self, Thread},
    signals::BandView,
};

/// A resolved noun slot. `Named` carries the three forms copy needs so lines read naturally;
/// `Scalar` is a bare number the template renders as a rounded integer.
#[derive(Debug, Clone, PartialEq)]
pub enum Noun {
    Named {
        name: String,
        plural: String,
        adjective: String,
    },
    Scalar(f64),
}

impl Noun {
    pub(crate) fn named(
        name: impl Into<String>,
        plural: impl Into<String>,
        adjective: impl Into<String>,
    ) -> Self {
        Noun::Named {
            name: name.into(),
            plural: plural.into(),
            adjective: adjective.into(),
        }
    }

    /// Bare `{slot}` rendering: a number rounds to an integer, a named thing gives its name.
    fn render_bare(&self) -> String {
        match self {
            Noun::Named { name, .. } => name.clone(),
            Noun::Scalar(value) => format!("{}", value.round() as i64),
        }
    }

    fn render_field(&self, field: NounField) -> String {
        match self {
            Noun::Named {
                name,
                plural,
                adjective,
            } => match field {
                NounField::Name => name.clone(),
                NounField::Plural => plural.clone(),
                NounField::Adjective => adjective.clone(),
            },
            // A scalar has no word forms; every field reads as the number itself rather than
            // rendering an empty hole into player-facing copy.
            Noun::Scalar(_) => self.render_bare(),
        }
    }
}

/// The addressable fields of a `{slot.field}` placeholder.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NounField {
    Name,
    Plural,
    Adjective,
}

impl NounField {
    pub fn as_str(self) -> &'static str {
        match self {
            NounField::Name => "name",
            NounField::Plural => "plural",
            NounField::Adjective => "adjective",
        }
    }

    fn from_key(key: &str) -> Option<Self> {
        match key {
            "name" => Some(NounField::Name),
            "plural" => Some(NounField::Plural),
            "adjective" => Some(NounField::Adjective),
            _ => None,
        }
    }
}

/// Every noun resolver content may bind a slot to.
const NOUN_RESOLVERS: [&str; 8] = [
    "band.count",
    "biome.current_dominant",
    "site.last_discovered",
    "leadership.newest_chief",
    "leadership.newest_council",
    "fauna.most_hunted",
    "fauna.most_domesticated",
    "fauna.most_collapsed",
];

/// Is `resolver` one of the **static** noun resolvers? The `thread.*` family is
/// content-declared, so it is checked separately — see [`is_registered_resolver_for`].
pub fn is_registered_resolver(resolver: &str) -> bool {
    NOUN_RESOLVERS.contains(&resolver)
}

/// Is `resolver` bindable, given the thread kinds the catalog's `remembers` entries declare?
///
/// The thread family is registered **generically over kind** rather than from a hardcoded
/// `place`/`beast` list: a modder who adds a `remembers` kind gets `thread.<kind>.oldest` /
/// `.recent` for free, which is exactly the engine/content boundary `docs/plan_the_telling.md` §1b
/// draws. A `thread.*` resolver naming a kind nothing ever *writes* is still a load-time failure —
/// it could only ever resolve to nothing.
pub fn is_registered_resolver_for(resolver: &str, thread_kinds: &BTreeSet<String>) -> bool {
    if is_registered_resolver(resolver) {
        return true;
    }
    memory::parse_thread_resolver(resolver).is_some_and(|(kind, _)| thread_kinds.contains(kind))
}

pub fn registered_resolvers() -> &'static [&'static str] {
    &NOUN_RESOLVERS
}

// --- enumeration ---------------------------------------------------------------------------
//
// Every noun a resolver can EVER produce, so that every line the Telling can speak can be listed
// ahead of time (`telling::spoken`). A resolver added above needs an arm in [`every_noun`].

/// The largest `band.count` listed. The scalar is spoken only by the once-only turn-0 opening,
/// and a new game's band is far smaller than this.
pub const MAX_SPOKEN_BAND_COUNT: u32 = 500;

/// How many passes over the leader-name pool are listed: the bare names, then `II` to `VIII`.
///
/// A leader's name is picked by the band's `BandId`, which is numbered across the whole world
/// (every faction's bands and every party). So this bounds world-wide band ids, not a count of
/// leaders: ids below this many times the pool size (512 with 64 names) are listed. A name past
/// that is shown but not spoken.
pub const SPOKEN_LEADER_NAME_PASSES: usize = 8;

/// The content the static resolvers draw their words from.
pub struct NounUniverse<'a> {
    pub sites: &'a SitesConfig,
    pub fauna: &'a FaunaConfig,
    pub leaders: &'a LeaderNameCatalog,
}

/// Every noun `resolver` can produce. `None` for a resolver with no enumeration, which includes
/// the `thread.*` family: a thread's nouns are whatever the catalog writes into it.
pub fn every_noun(resolver: &str, universe: &NounUniverse<'_>) -> Option<Vec<Noun>> {
    let nouns = match resolver {
        "band.count" => (1..=MAX_SPOKEN_BAND_COUNT)
            .map(|count| Noun::Scalar(f64::from(count)))
            .collect(),
        "biome.current_dominant" => TerrainType::VALUES.into_iter().map(biome_noun).collect(),
        "site.last_discovered" => universe
            .sites
            .catalog
            .values()
            .map(|def| plain_noun(&def.display_name))
            .collect(),
        "leadership.newest_chief" | "leadership.newest_council" => universe
            .leaders
            .names()
            .iter()
            .flat_map(|name| {
                (0..SPOKEN_LEADER_NAME_PASSES)
                    .map(move |cycle| plain_noun(&suffixed_name(name, cycle)))
            })
            .collect(),
        "fauna.most_hunted" | "fauna.most_domesticated" | "fauna.most_collapsed" => universe
            .fauna
            .species
            .values()
            .map(|def| species_noun(&def.display_name, universe.fauna))
            .collect(),
        _ => return None,
    };
    Some(nouns)
}

/// Does `resolver` fill its slot in every world? The others can come up empty, and a slot that
/// is optional then renders as nothing.
pub fn always_resolves(resolver: &str) -> bool {
    resolver == "band.count"
}

/// A noun whose three word forms are all the one word.
fn plain_noun(word: &str) -> Noun {
    Noun::named(word, word, word)
}

fn biome_noun(terrain: TerrainType) -> Noun {
    plain_noun(terrain.as_adjective())
}

// --- biome fit tags ------------------------------------------------------------------------
//
// A wardrobe entry's `fit.biome` is a **hard** gate against the ground the band is standing on.
// The vocabulary is narrative, not mechanical (one biome reads as several words a writer would
// reach for), so it lives here rather than on `TerrainType`.

/// Narrative biome tags for a terrain, as a wardrobe entry's `fit.biome` may name them.
fn biome_tags(terrain: TerrainType) -> &'static [&'static str] {
    match terrain {
        TerrainType::AlluvialPlain => &["alluvial", "lowland", "fertile"],
        TerrainType::Floodplain => &["floodplain", "lowland", "fertile", "river"],
        TerrainType::RiverDelta => &["delta", "lowland", "fertile", "river"],
        TerrainType::NavigableRiver => &["river", "water"],
        TerrainType::PrairieSteppe => &["grassland", "savanna", "steppe", "open"],
        TerrainType::HighPlateau => &["grassland", "highland", "open"],
        TerrainType::PeriglacialSteppe => &["steppe", "cold", "open"],
        TerrainType::MixedWoodland => &["woodland", "forest"],
        TerrainType::BorealTaiga => &["forest", "cold"],
        TerrainType::PeatHeath => &["heath", "wetland"],
        TerrainType::FreshwaterMarsh | TerrainType::MangroveSwamp => &["wetland", "marsh"],
        TerrainType::TidalFlat => &["coast", "wetland"],
        TerrainType::SemiAridScrub => &["scrub", "arid", "open"],
        TerrainType::HotDesertErg | TerrainType::RockyReg | TerrainType::SaltFlat => {
            &["desert", "arid"]
        }
        TerrainType::OasisBasin => &["oasis", "arid", "fertile"],
        TerrainType::Tundra => &["tundra", "cold", "open"],
        TerrainType::Glacier | TerrainType::SeasonalSnowfield => &["ice", "cold"],
        TerrainType::RollingHills => &["hills", "upland"],
        TerrainType::AlpineMountain | TerrainType::KarstHighland => &["mountain", "highland"],
        TerrainType::CanyonBadlands => &["badlands", "arid", "upland"],
        TerrainType::ActiveVolcanoSlope
        | TerrainType::BasalticLavaField
        | TerrainType::AshPlain
        | TerrainType::FumaroleBasin => &["volcanic"],
        TerrainType::ImpactCraterField
        | TerrainType::KarstCavernMouth
        | TerrainType::SinkholeField
        | TerrainType::AquiferCeiling => &["strange"],
        TerrainType::DeepOcean
        | TerrainType::ContinentalShelf
        | TerrainType::InlandSea
        | TerrainType::CoralShelf
        | TerrainType::HydrothermalVentField => &["water", "coast"],
    }
}

/// Every biome tag any terrain can carry, for load-time validation of `fit.biome`.
pub fn is_known_biome_tag(tag: &str) -> bool {
    TerrainType::VALUES
        .into_iter()
        .any(|terrain| biome_tags(terrain).contains(&tag))
}

/// Does the ground the band stands on carry `tag`? An unknown current terrain matches nothing,
/// so a biome-gated entry is simply excluded rather than rendering against the wrong ground.
pub fn terrain_has_biome_tag(terrain: Option<TerrainType>, tag: &str) -> bool {
    terrain
        .map(|t| biome_tags(t).contains(&tag))
        .unwrap_or(false)
}

// --- resolution ----------------------------------------------------------------------------

/// Everything the noun resolvers read. Assembled once per turn beside the signal sample, so each
/// source is walked once and every slot in the turn sees consistent state.
pub struct NounContext<'a> {
    pub faction: FactionId,
    /// Total people across the faction's resident bands (the `band.count` scalar).
    pub band_people: f64,
    /// The terrain the player's band is standing on, if resolvable.
    pub current_terrain: Option<TerrainType>,
    /// The faction's most recently discovered site.
    pub last_discovered_site: Option<&'a DiscoveredSiteRecord>,
    pub sites: &'a SitesConfig,
    pub bands: &'a [BandView<'a>],
    pub herds: &'a HerdRegistry,
    pub fauna: &'a FaunaConfig,
    /// The rung prices [`most_domesticated_species`] normalises a herd's position against — a raw
    /// position is not comparable across species (see [`crate::fauna::Herd::ladder_fraction`]).
    pub ladder: &'a LadderConfig,
    /// The memory threads, by kind. **Read straight out of the ledger and never re-resolved
    /// against the live world** — that is the whole point of a thread (see `telling::memory`).
    pub threads: &'a BTreeMap<String, Vec<Thread>>,
}

/// Resolve one noun slot. `None` is normal early-game (nothing hunted yet, no site found); a
/// wardrobe entry that *requires* an unresolved slot is excluded from selection.
pub fn resolve(resolver: &str, ctx: &NounContext<'_>) -> Option<Noun> {
    match resolver {
        "band.count" => Some(Noun::Scalar(ctx.band_people)),
        "biome.current_dominant" => ctx.current_terrain.map(biome_noun),
        "site.last_discovered" => ctx.last_discovered_site.map(|record| {
            let name = ctx
                .sites
                .site(&record.site_id)
                .map(|def| def.display_name.clone())
                .unwrap_or_else(|| record.site_id.clone());
            plain_noun(&name)
        }),
        "leadership.newest_chief" => {
            newest_leader_name(ctx.bands, LeaderKind::Chief).map(|name| plain_noun(&name))
        }
        "leadership.newest_council" => {
            newest_leader_name(ctx.bands, LeaderKind::ElderCouncil).map(|name| plain_noun(&name))
        }
        "fauna.most_hunted" => {
            most_hunted_species(ctx).map(|species| species_noun(&species, ctx.fauna))
        }
        "fauna.most_domesticated" => {
            most_domesticated_species(ctx).map(|species| species_noun(&species, ctx.fauna))
        }
        "fauna.most_collapsed" => {
            most_collapsed_species(ctx).map(|species| species_noun(&species, ctx.fauna))
        }
        // `thread.<kind>.<selector>` — the callback family. An empty kind resolves to `None`,
        // which the existing machinery already handles (a wardrobe entry requiring the slot is
        // excluded, and a `fallback` chain moves on). Otherwise: an unknown resolver simply
        // resolves to nothing, unreachable through validated content.
        _ => memory::resolve_thread_noun(ctx.threads, resolver),
    }
}

/// Build a `Named` noun from a species display name, using the data-driven `plural`/`adjective`
/// forms where the species table supplies them (both default to the name — see the note on
/// `SpeciesDef::plural`: naive English pluralisation would produce "deers").
fn species_noun(species: &str, fauna: &FaunaConfig) -> Noun {
    match fauna.species_by_display(species) {
        Some(def) => Noun::named(species, def.plural_or_name(), def.adjective_or_name()),
        None => plain_noun(species),
    }
}

/// The name of the newest leader of `kind` among the faction's bands -- the one that emerged last,
/// ties broken by the lower band id so the answer does not depend on query order. Scoped by kind so
/// a chief and a council emerging on the same turn each name their own leader.
fn newest_leader_name(bands: &[BandView<'_>], kind: LeaderKind) -> Option<String> {
    bands
        .iter()
        .filter_map(|view| {
            view.leadership
                .and_then(|l| l.leader.as_ref())
                .filter(|leader| leader.kind == kind)
                .map(|leader| {
                    (
                        leader.since_turn,
                        std::cmp::Reverse(view.band),
                        &leader.name,
                    )
                })
        })
        .max()
        .map(|(_, _, name)| name.clone())
}

/// The species most assigned as a `LaborTarget::Hunt` target, ties broken by species name
/// ascending so the result is independent of assignment order.
fn most_hunted_species(ctx: &NounContext<'_>) -> Option<String> {
    let mut tally: BTreeMap<String, u32> = BTreeMap::new();
    for band in ctx.bands {
        let Some(labor) = band.labor else { continue };
        for assignment in &labor.assignments {
            let LaborTarget::Hunt { fauna_id, .. } = &assignment.target else {
                continue;
            };
            if assignment.workers == 0 {
                continue;
            }
            if let Some(herd) = ctx.herds.find(fauna_id) {
                *tally.entry(herd.species.clone()).or_insert(0) += assignment.workers;
            }
        }
    }
    // `BTreeMap` iterates by species name ascending, so `max_by_key` on the count alone would
    // keep the *last* of a tie; compare the negated name ordering explicitly instead.
    tally
        .into_iter()
        .max_by(|(a_name, a_count), (b_name, b_count)| {
            a_count.cmp(b_count).then(b_name.cmp(a_name))
        })
        .map(|(species, _)| species)
}

/// The species this faction has sunk the most work into — the herd standing **furthest up its own
/// ladder** ([`crate::fauna::Herd::ladder_fraction`]), ties broken by species name so the answer does
/// not depend on registry order.
///
/// # ⛔ THE RANKING IS NORMALISED, BECAUSE RAW POSITIONS ARE NOT COMPARABLE ACROSS SPECIES
///
/// And across species is the only case a species-*picking* noun ever sees. `taming_cost_multiplier`
/// scales `animal:pastoral` alone, so a **fully penned rabbit** stands at `125` work units and a
/// **merely tamed Steppe Runner** at `250`: an ordering on the raw position hands back the un-penned
/// steppe runner and calls it the most domesticated animal these people keep. Each herd's fraction of
/// its **own** branch total is the apples-to-apples reading, and it is what makes the documented
/// sentence — *a penned herd ranks above a merely tamed one* — actually true.
fn most_domesticated_species(ctx: &NounContext<'_>) -> Option<String> {
    ctx.herds
        .entries()
        .iter()
        .filter(|herd| herd.owner == Some(ctx.faction))
        .max_by(|a, b| {
            a.ladder_fraction(ctx.ladder)
                .total_cmp(&b.ladder_fraction(ctx.ladder))
                .then(b.species.cmp(&a.species))
        })
        .map(|herd| herd.species.clone())
}

/// The species of the largest herd currently in `EcologyPhase::Collapsing`.
fn most_collapsed_species(ctx: &NounContext<'_>) -> Option<String> {
    ctx.herds
        .entries()
        .iter()
        .filter(|herd| herd.ecology_phase == EcologyPhase::Collapsing)
        .max_by(|a, b| {
            a.biomass
                .total_cmp(&b.biomass)
                .then(b.species.cmp(&a.species))
        })
        .map(|herd| herd.species.clone())
}

/// The band whose tile answers `biome.current_dominant` — the faction's first resident band in a
/// stable order, so the "ground we are standing on" is the same one every turn.
pub fn primary_band<'a>(bands: &'a [BandView<'a>]) -> Option<&'a PopulationCohort> {
    bands.first().map(|band| band.cohort)
}

// --- templates -----------------------------------------------------------------------------

/// One `{slot}` / `{slot.field}` reference inside a template.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Placeholder {
    pub slot: String,
    pub field: Option<NounField>,
}

/// Parse every placeholder in `template`. An unknown *field* is an error here — at **load** —
/// which is what makes rendering infallible.
pub fn template_placeholders(template: &str) -> Result<Vec<Placeholder>, String> {
    let mut out = Vec::new();
    let mut rest = template;
    while let Some(open) = rest.find('{') {
        let after = &rest[open + 1..];
        let close = after
            .find('}')
            .ok_or_else(|| format!("unterminated `{{` in template {template:?}"))?;
        let body = &after[..close];
        let (slot, field) = match body.split_once('.') {
            Some((slot, field)) => {
                let parsed = NounField::from_key(field).ok_or_else(|| {
                    format!(
                        "template {template:?} references unknown noun field {field:?} \
                         (expected one of name/plural/adjective)"
                    )
                })?;
                (slot, Some(parsed))
            }
            None => (body, None),
        };
        if slot.is_empty() {
            return Err(format!(
                "template {template:?} has an empty `{{}}` placeholder"
            ));
        }
        out.push(Placeholder {
            slot: slot.to_string(),
            field,
        });
        rest = &after[close + 1..];
    }
    Ok(out)
}

/// Render a template against resolved nouns. Infallible by construction: the catalog's
/// `validate()` proved every placeholder names a declared slot with a legal field, and the
/// selection stage proved every *required* slot resolved. A slot that is declared, optional and
/// unresolved renders as an empty string rather than leaving braces in player-facing copy.
pub fn render(template: &str, nouns: &BTreeMap<String, Noun>) -> String {
    let mut out = String::with_capacity(template.len());
    let mut rest = template;
    while let Some(open) = rest.find('{') {
        out.push_str(&rest[..open]);
        let after = &rest[open + 1..];
        let Some(close) = after.find('}') else {
            // Unterminated brace: validated away at load, so just emit the remainder verbatim.
            out.push('{');
            rest = after;
            continue;
        };
        let body = &after[..close];
        let (slot, field) = match body.split_once('.') {
            Some((slot, field)) => (slot, NounField::from_key(field)),
            None => (body, None),
        };
        if let Some(noun) = nouns.get(slot) {
            out.push_str(&match field {
                Some(field) => noun.render_field(field),
                None => noun.render_bare(),
            });
        }
        rest = &after[close + 1..];
    }
    out.push_str(rest);
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ladder_ids::shipped;

    fn nouns() -> BTreeMap<String, Noun> {
        BTreeMap::from([
            ("beast".to_string(), Noun::named("Red Deer", "deer", "deer")),
            ("count".to_string(), Noun::Scalar(31.4)),
        ])
    }

    #[test]
    fn renders_bare_named_plural_and_scalar_slots() {
        assert_eq!(render("The {beast.plural} ran", &nouns()), "The deer ran");
        assert_eq!(render("{beast} watched", &nouns()), "Red Deer watched");
        assert_eq!(render("{beast.adjective} bones", &nouns()), "deer bones");
        // A scalar renders as a rounded integer.
        assert_eq!(render("We are {count}.", &nouns()), "We are 31.");
    }

    #[test]
    fn renders_repeated_and_adjacent_placeholders() {
        assert_eq!(
            render("{beast.plural}, {beast.plural}!", &nouns()),
            "deer, deer!"
        );
        assert_eq!(render("no placeholders", &nouns()), "no placeholders");
    }

    #[test]
    fn placeholders_parse_slots_and_fields() {
        let parsed = template_placeholders("We are {count}. The {beast.plural} stayed.").unwrap();
        assert_eq!(
            parsed,
            vec![
                Placeholder {
                    slot: "count".to_string(),
                    field: None
                },
                Placeholder {
                    slot: "beast".to_string(),
                    field: Some(NounField::Plural)
                },
            ]
        );
    }

    #[test]
    fn unknown_placeholder_field_is_a_load_time_error() {
        let err = template_placeholders("{beast.colour}").unwrap_err();
        assert!(err.contains("unknown noun field"), "{err}");
    }

    #[test]
    fn unterminated_placeholder_is_a_load_time_error() {
        assert!(template_placeholders("the {beast").is_err());
    }

    #[test]
    fn resolvers_and_biome_tags_are_registered() {
        for resolver in registered_resolvers() {
            assert!(is_registered_resolver(resolver));
        }
        assert!(!is_registered_resolver("fauna.dominant_local"));
        // The tags the shipped catalog uses must be in the vocabulary.
        for tag in ["alluvial", "grassland", "savanna"] {
            assert!(is_known_biome_tag(tag), "{tag} should be a known biome tag");
        }
        assert!(!is_known_biome_tag("moonscape"));
    }

    /// The people whose herds these are.
    const KEEPER: FactionId = FactionId(0);
    /// **A `pen`-ceiling species at the CHEAP end of the taming price list** — `taming_cost_multiplier
    /// 1.0`, so its whole ladder is `50 + 75 = 125` work units.
    const RABBIT: &str = "Rabbit Warren";
    /// **A `pastoral`-ceiling species at the DEAR end** — `taming_cost_multiplier 5.0`, so its
    /// pastoral rung alone costs `250` and its raw position out-numbers a finished rabbit pen.
    const STEPPE_RUNNER: &str = "Steppe Runners";

    /// **A flock with animals in it** — any positive stock; this noun ranks on ladder position, so
    /// the size is inert and only has to be non-zero for the herd to be a herd.
    const A_STANDING_FLOCK: f32 = 100.0;

    /// A herd of `species`, seated on the ladder by the **real** accruals: tamed, and penned too
    /// where `penned` asks for it and the species allows it.
    fn kept_herd(
        id: &str,
        species: &str,
        penned: bool,
        fauna: &FaunaConfig,
        ladder: &LadderConfig,
    ) -> crate::fauna::Herd {
        let def = fauna
            .species_by_display(species)
            .expect("the fixture names a shipped species");
        let mut herd = crate::fauna::Herd::new(
            id.to_string(),
            species.to_string(),
            def.size_class,
            vec![bevy::math::UVec2::new(1, 1)],
            A_STANDING_FLOCK,
            A_STANDING_FLOCK,
            def.fodder_per_biomass,
            def.regrowth_rate.unwrap_or_default(),
            def.body_mass,
            shipped::root_standing(shipped::animal()),
        );
        herd.husbandry_ceiling = def.husbandry_ceiling;
        herd.taming_cost_multiplier = fauna.taming_cost_multiplier_for(species);
        assert!(
            herd.tame_outright(KEEPER, ladder),
            "fixture: {species} must tame"
        );
        if penned {
            assert!(
                herd.corral_at(bevy::math::UVec2::new(1, 1), ladder),
                "fixture: {species} must pen"
            );
        }
        herd
    }

    /// **⛔ "MOST DOMESTICATED" IS A FRACTION OF EACH SPECIES' OWN LADDER, NOT A RAW POSITION.**
    ///
    /// `taming_cost_multiplier` scales `animal:pastoral` and nothing else, so a **fully penned
    /// rabbit** stands at `125` work units and a **merely tamed Steppe Runner** at `250`. Ranking on
    /// the raw position therefore answers *steppe runner* — the un-penned herd — for a noun whose
    /// documented reading is that a penned herd outranks a tamed one. Across species is the only
    /// case this noun ever sees, so that is not an edge.
    #[test]
    fn the_most_domesticated_species_is_the_one_furthest_up_its_own_ladder() {
        let fauna = FaunaConfig::builtin();
        let ladder = LadderConfig::builtin();
        let mut herds = HerdRegistry::default();
        herds
            .herds
            .push(kept_herd("pen_rabbit", RABBIT, true, &fauna, &ladder));
        herds.herds.push(kept_herd(
            "tame_runner",
            STEPPE_RUNNER,
            false,
            &fauna,
            &ladder,
        ));

        // **THE PRECONDITION** — the raw positions really are inverted, or this passes on a fixture
        // where both readings agree.
        let penned = herds.find("pen_rabbit").expect("seeded");
        let tamed = herds.find("tame_runner").expect("seeded");
        assert!(
            tamed.ladder_position() > penned.ladder_position(),
            "fixture: the merely tamed herd must carry the LARGER raw position ({} against {}), or \
             the normalisation is untested",
            tamed.ladder_position(),
            penned.ladder_position()
        );

        let sites = SitesConfig::builtin();
        let threads = BTreeMap::new();
        let ctx = NounContext {
            faction: KEEPER,
            band_people: 0.0,
            current_terrain: None,
            last_discovered_site: None,
            sites: &sites,
            bands: &[],
            herds: &herds,
            fauna: &fauna,
            ladder: &ladder,
            threads: &threads,
        };

        assert_eq!(
            most_domesticated_species(&ctx).as_deref(),
            Some(RABBIT),
            "the finished pen outranks the bare tame — which is what this noun has always claimed \
             and what a raw-position ranking got backwards"
        );
    }

    #[test]
    fn every_registered_resolver_can_be_enumerated() {
        let universe = NounUniverse {
            sites: &SitesConfig::builtin(),
            fauna: &FaunaConfig::builtin(),
            leaders: &LeaderNameCatalog::builtin(),
        };
        for resolver in registered_resolvers() {
            assert!(
                every_noun(resolver, &universe).is_some_and(|nouns| !nouns.is_empty()),
                "{resolver} has no enumeration: add an arm to `every_noun`"
            );
        }
    }

    #[test]
    fn biome_tag_matching_needs_a_resolved_terrain() {
        assert!(terrain_has_biome_tag(
            Some(TerrainType::PrairieSteppe),
            "savanna"
        ));
        assert!(!terrain_has_biome_tag(
            Some(TerrainType::AlpineMountain),
            "savanna"
        ));
        assert!(!terrain_has_biome_tag(None, "savanna"));
    }
}
