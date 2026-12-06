//! **THE KIT A BAND'S FOOD ROWS LACK, ORDERED AT THE BENCH** (`food:gear:<band>`).
//!
//! The sim funds a food row to its steady crew and a hand that is bare where a bare hand takes nothing
//! (a hunt with no spears) is not placed on it, so a leaderless band that never queues its kit works bare
//! (or not at all). A chief queues the gear his jobs lack; a band with no chief has nobody who does, so the
//! seat does what a player does: a `bench_enqueue` per missing item.
//!
//! **The count is the units the rows lack** - each food row's published `kitToe` line is `required` (the
//! kit units its steady crew's take hands want) against `filled` (what the band's gear covers), so
//! `required - filled` summed over the band's forage and hunt rows is the lack, in items. That is the number
//! `auto_craft::ensure_gear_order` queues (`lack` items; the sim then seats `lack x crafters_per_item`
//! crafters, the order's crew cap), never more than the band has hands to hold it. **No order is placed for an item while one for it is open**
//! (`made < count`): the open order already owes what the rows lack, and a second one would hold crafters for
//! kit nobody needs.
//!
//! **The recipe is the sim's own pick** (`food_orders::GearCrafters::of`): the first recipe in the book's
//! key order that makes the item and whose `requires_knowledge` crafts the people knows. The book is
//! restated here as a file include of `recipes.json`, the same way `bench/mod.rs` includes the shipped
//! simulation config - this crate never links the server.

use std::collections::BTreeMap;
use std::sync::OnceLock;

use serde::Deserialize;
use sim_runtime::{CommandPayload, PopulationCohortState};

use crate::view::SeatView;

/// The shipped recipe book, the file the server embeds.
const SHIPPED_RECIPES: &str = include_str!("../../../../core_sim/src/data/recipes.json");

/// A kit line with less than this lacking is not a lack (float noise on a covered row).
const LACK_EPSILON: f32 = 0.001;

/// The fewest items an order is for (`bench_enqueue` refuses a count below one).
const MIN_ORDER_COUNT: u32 = 1;

#[derive(Debug, Deserialize)]
struct Book {
    recipes: BTreeMap<String, Recipe>,
}

#[derive(Debug, Deserialize)]
struct Recipe {
    #[serde(default)]
    requires_knowledge: Vec<String>,
    #[serde(default)]
    outputs: Vec<Output>,
}

#[derive(Debug, Deserialize)]
struct Output {
    #[serde(default)]
    equipment: Option<String>,
}

impl Recipe {
    fn makes(&self, item: &str) -> bool {
        self.outputs
            .iter()
            .any(|output| output.equipment.as_deref() == Some(item))
    }
}

fn book() -> &'static Book {
    static BOOK: OnceLock<Book> = OnceLock::new();
    BOOK.get_or_init(|| {
        serde_json::from_str(SHIPPED_RECIPES).expect("the shipped recipe book parses")
    })
}

/// The recipe the sim would order `item` by: the first in key order that the people can make.
fn recipe_for<'a>(item: &str, knows: &dyn Fn(&str) -> bool) -> Option<&'a str> {
    book()
        .recipes
        .iter()
        .find(|(_, recipe)| {
            recipe.makes(item) && recipe.requires_knowledge.iter().all(|craft| knows(craft))
        })
        .map(|(id, _)| id.as_str())
}

/// Whether an order for `item` is open on the band's bench: some queued order's recipe makes it and has
/// items left to make.
fn order_is_open(band: &PopulationCohortState, item: &str) -> bool {
    band.bench.orders.iter().any(|order| {
        order.made < order.count
            && book()
                .recipes
                .get(&order.recipe_id)
                .is_some_and(|recipe| recipe.makes(item))
    })
}

/// **The bench orders the band's food rows call for**, one `bench_enqueue` per lacking item, in item order.
/// Empty for a band with a chief (the chief queues his jobs' gear), a travelling band, or a band whose rows
/// lack nothing.
pub(super) fn gear_orders(
    view: &SeatView,
    faction: u32,
    band: &PopulationCohortState,
) -> Vec<(CommandPayload, String)> {
    if band.leader_kind != 0 || band.is_traveling {
        return Vec::new();
    }
    let mut lacking: BTreeMap<&str, f32> = BTreeMap::new();
    for row in band
        .labor_assignments
        .iter()
        .filter(|row| matches!(row.kind.as_str(), super::ROLE_FORAGE | super::ROLE_HUNT))
    {
        for line in &row.kit_toe {
            let missing = line.required - line.filled;
            if missing > LACK_EPSILON {
                *lacking.entry(line.item_id.as_str()).or_insert(0.0) += missing;
            }
        }
    }
    let knows = |craft: &str| {
        view.snapshot
            .craft_knowledge
            .iter()
            .any(|known| known.faction == faction && known.craft_id == craft && known.known)
    };
    lacking
        .into_iter()
        .filter(|(item, _)| !order_is_open(band, item))
        .filter_map(|(item, missing)| {
            let recipe = recipe_for(item, &knows)?;
            // A kit unit arms the people who hold it, and the band has only so many: a land whose steady crew
            // outruns the band's hands asks for the hands it has.
            let count = (missing.ceil() as u32)
                .min(band.working_age)
                .max(MIN_ORDER_COUNT);
            Some((
                CommandPayload::BenchEnqueue {
                    faction_id: faction,
                    band_id: band.band_id,
                    recipe_id: recipe.to_string(),
                    count,
                },
                format!("{count} {item} ({recipe})"),
            ))
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_shipped_book_has_a_recipe_for_each_kit_item_a_food_row_wants() {
        let knows = |_: &str| true;
        for item in ["baskets", "spears", "sled"] {
            assert!(recipe_for(item, &knows).is_some(), "{item} has a recipe");
        }
    }

    #[test]
    fn a_recipe_gated_on_an_unknown_craft_is_not_the_pick() {
        let none_known = |_: &str| false;
        for (id, recipe) in &book().recipes {
            if !recipe.requires_knowledge.is_empty() {
                for output in recipe.outputs.iter().filter_map(|o| o.equipment.as_deref()) {
                    assert_ne!(recipe_for(output, &none_known), Some(id.as_str()));
                }
            }
        }
    }
}
