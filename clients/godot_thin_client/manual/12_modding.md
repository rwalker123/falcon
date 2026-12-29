# Modding

Almost every number in the simulation is set in configuration files, and you can change them. This chapter covers three ways to change the game: the **Workbench** tuning panel, editing **configuration files**, and authoring **scenarios**.

These are designer tools. They are powerful, rough at the edges, and can make a run unplayable. Keep a copy of anything you change.

## The Workbench

Press **`** (backquote) to open the Workbench. It docks on the left edge, and its rail lists the pages.

| Page | What it does |
|---|---|
| ⚙ Config Tuning | Change tuning values, then start a new game with them |
| ▣ Equipment | Read the live equipment configuration (read-only) |
| ◧ Kits | Read the kit roster and each job's default kit (read-only) |
| ✎ Scenario | Write, save and load scenarios |

Other pages on the rail (Turn Control, World, Terrain, Fauna, Logs, Profiling) are not built yet and show a placeholder.

Workbench messages appear in the event dock's **System** channel (press **R**).

## Tuning variables

The **Config Tuning** page lists about a hundred tuning values, grouped by what they govern:

- World & Climate
- Labor & Foraging
- Population
- Expeditions
- Wellbeing
- Fauna
- Combat
- Mobility
- Leadership
- Turn pipeline
- Sharing food
- Staying in touch
- Messengers

Each row shows the value, the allowed range, a short explanation, and the default. An amber dot marks a value you have changed.

- **Apply & New Game** sends your changes and starts a new game with them.
- **Revert all** puts every value back to its default.

Things to know:

- **Changes apply only to the next new game.** The world you are playing is not retuned.
- Only the values you changed are sent. Applying again adds to earlier changes instead of starting over.
- The server checks every change before using it. **The panel cannot yet tell you when a change was refused.** If a new game does not seem to reflect your tuning, the value was probably out of bounds or in conflict with another setting.
- Tuning lasts until the server stops. Restarting the game starts again from the shipped values.
- Tuning applies to everyone in the world, including the computer-controlled peoples.

## Configuration files

The full configuration lives in JSON files in `core_sim/src/data/` in the game's source. Each file governs one part of the simulation. The ones most worth knowing:

| File | Governs |
|---|---|
| `simulation_config.json` | World size, climate, rivers, growth, autosave, fog |
| `labor_config.json` | Work range, how much hunting and foraging yield |
| `demographics_config.json` | Births, how much people eat, starting food |
| `movement_config.json` | How fast people walk, river crossings, ground nobody can cross |
| `expedition_config.json` | Parties, carrying, scouting, settling |
| `fauna_config.json` | Wild herds and hunting |
| `flora_config.json` | Wild plants and regrowth |
| `combat_config.json` | How deadly fights are |
| `wellbeing_config.json` | Cohesion, breaking away, the strain on leaders |
| `leadership_config.json` | Chiefs, tribes and cities |
| `settlement_stage_config.json` | People and stores needed for each settlement stage |
| `intensification_ladder.json` | Improvements: fields, pens, storage, roads |
| `equipment.json`, `materials.json`, `recipes.json` | Kits, materials and crafting |
| `start_profiles.json` | What each people starts with |
| `map_presets.json` | World presets |
| `victory_config.json` | Which victories are on, and whether play continues after a win |
| `diplomacy_config.json`, `connections_config.json` | Treaties, contact and ties between peoples |
| `band_names.json`, `faction_names.json`, `leader_names.json` | Name pools |

There are two ways to use a changed file:

- **From the source:** edit the file in `core_sim/src/data/` and restart the server. No rebuild is needed.
- **In a packaged build:** the files are built into the game. Put your copy anywhere and point the matching environment variable at it before starting the game, for example `LABOR_CONFIG_PATH`, `FAUNA_CONFIG_PATH`, `VICTORY_CONFIG_PATH` or `MAP_PRESETS_PATH`. Each file has its own variable, named after it.

A file that is missing or malformed **stops the server at start-up**, so check your JSON. A file that leaves keys out uses the defaults for them.

A new world preset added to `map_presets.json` does not appear in the New Game screen yet, which lists only the two shipped presets. It can be used from a scenario.

## Example tweaks

| File | Key | Shipped value | Effect |
|---|---|---|---|
| `labor_config.json` | `forage.per_worker_biomass_capacity` | 1.6 | Food a bare-handed forager gathers each turn. Raise it for an easier start |
| `demographics_config.json` | `births.birth_rate` | 0.03 | How fast your people grow |
| `demographics_config.json` | `consumption.per_capita_draw` | 0.16 | How much each person eats |
| `combat_config.json` | `lethality` | 1.0 | How deadly fights with animals are |
| `leadership_config.json` | `practice_threshold` | 10 | Practice a band needs before a leader emerges |
| `leadership_config.json` | `tribe_score_threshold` | 100 | What it takes to form a tribe |
| `simulation_config.json` | `climate.equator_temp` | 30 | A hotter or colder world |
| `simulation_config.json` | `hydrology.river_density` | 1.0 | More or fewer rivers |
| `simulation_config.json` | `autosave_interval_turns` | 10 | Turns between autosaves; 0 turns autosave off |

Most of these can also be set on the Config Tuning page.

## Scenarios

A **scenario** is a recipe for a starting situation, not a save. It names a seed, and lists what to set up on the new world: bands, their work, herds, pens, improvements, roads, deposits, and what is on the bench. It can also carry its own tuning in a `config` section, which applies only to that scenario.

To write one, open the Workbench's **Scenario** page:

1. Choose an existing scenario or press **New**.
2. Fill in the form. **Pick** buttons let you click a tile, band or herd on the map. **Esc** cancels a pick.
3. **Save**. The game builds the scenario once as a trial and saves it only if it works.
4. **Load** builds the world from it.

Scenarios are saved in `core_sim/scenarios/`, next to the ones that ship with the game (for example `city_playtest.json`, which lowers the town and city thresholds). Scenario files are checked strictly: an unknown or misspelled key is rejected, and every problem is listed at once.

## Scripts

The game can run small JavaScript scripts in a sandbox. Scripts live in folders with a `manifest.json`, under the game's `user://scripts` directory. They are managed from the **Scripts** tab of the inspector (press **I**). A script can listen to what happens in the game, keep its own data in saves, raise alerts, and issue game commands. An example ships in `addons/shared_scripts/demo_logger/`.

Scripting is early. Scripts have no resource limits, and a runaway script can hang. Only run scripts you trust.

## Caveats

- **Saves do not store tuning.** A saved game loads exactly as it was saved, but plays on with whatever tuning is current. The game warns you when the configuration has changed since the save.
- **Saves from older versions of the game do not load.** Scenarios survive updates better than saves do.
- **Tuning is shared by everyone in the world.** Any connected player can change it for all.
- **Changing material or recipe names** can stop the server at the next new game.

## Coming later

*To do: these are designed but not yet in the game.*

- **More Workbench pages.** Turn Control, World, Terrain, Fauna, Logs and Profiling. *Not built:* they show placeholders.
- **Saving and sharing tuning.** Export and import tuned values, and keep them across restarts. *Not built.*
- **Colour themes.** A Workbench page for making your own colour schemes. *Not built.* (#569)
- **Script mods.** Scripts that add interface panels, safer sandbox limits, and packaged, shareable mods. *Not built.* (#239, #235, #250)
