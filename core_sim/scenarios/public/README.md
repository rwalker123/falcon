# Public scenarios

Scenario files (`*.json`) in this folder ship in every build: `core_sim/build.rs` builds them into the server, so a shipped server (which has no repo on disk) lists and loads them as `public:<file>.json`. Dev and test fixtures belong in the parent folder, `core_sim/scenarios/`, which only a server run from the repo can see.
