# Nemesis v447 performance

[Back to the README](../README.md#performance) · [Tested release](https://github.com/Doodihealz/Nemesis-AI/releases/tag/v447)

The historical test compared v447 and the original v207 on the same starts. In 140 new 1v1 games, v447 faced M28 Adaptive or M28 AIx Rush. All measurements stop at ten minutes. They cannot establish a win rate or predict results against other M28 builds.

![Enemy mass destroyed per 100 mass lost, with exact values in the table below](performance.svg)

## How to read the graph

**Combat efficiency** is the enemy mass value destroyed divided by the AI’s own mass value lost, multiplied by 100. A score of 120 means that the AI destroyed 120 mass worth of enemy units and structures for every 100 mass it lost. We sum the engine counters across a sample before dividing. This gives more weight to games with more fighting.

Read the bars in pairs. Each row uses a different set of games. The percentage on the right is the change relative to that row’s comparison AI, calculated before rounding.

| Sample | AI | Enemy mass destroyed | Own mass lost | Destroyed per 100 lost | Completed extractors | Mass produced | Mass reclaimed |
|:---|:---|---:|---:|---:|---:|---:|---:|
| 15 matched starts | Nemesis v447 | 68,518 | 40,112 | 170.8 | 242 | 369,384 | 105,298 |
| 15 matched starts | Nemesis v207 | 69,627 | 61,992 | 112.3 | 184 | 345,706 | 101,824 |
| 94 1v1 games | Nemesis v447 | 196,348 | 207,675 | 94.5 | 2,169 | 2,469,602 | 702,387 |
| 94 1v1 games | M28 Adaptive | 175,583 | 230,044 | 76.3 | 2,255 | 2,559,983 | 773,459 |
| 46 1v1 games | Nemesis v447 | 100,054 | 96,393 | 103.8 | 1,067 | 1,230,308 | 374,082 |
| 46 1v1 games | M28 AIx Rush | 79,853 | 115,854 | 68.9 | 1,053 | 1,257,961 | 432,008 |

Each row shows totals except for the ratio. The game records destruction and losses separately. A loss does not always count as an enemy kill. Extractors count completed structures still held at ten minutes. Production, reclaim, destruction and losses are cumulative.

## How often did v447 lead?

A lead means higher combat efficiency at the cutoff. A historical pair compares the same start once per build. Each M28 pair combines two games with the starting positions reversed.

| Compared with | Efficiency change | Starts or games ahead | Pairs ahead | 95% bootstrap interval |
|:---|---:|---:|---:|---:|
| Original v207 | +52.1% | 11/15 | 11/15 | +15.4% to +91.9% |
| M28 Adaptive | +23.9% | 58/94 | 30/47 | +5.2% to +45.3% |
| M28 AIx Rush | +50.6% | 31/46 | 16/23 | +22.1% to +83.3% |

The intervals show sensitivity to the test sample. We resampled whole matched starts or two-game pairs with replacement 10,000 times and took the 2.5th and 97.5th percentiles of the relative change. The maps were deliberately selected. These intervals do not cover the full range of maps, mods or strategies.

**Adaptive repeat.** The first 48 games showed a +22.4% difference with a bootstrap interval from −2.9% to +55.7%. Because that interval included zero, we scheduled one more set of 48 games with fresh seeds. The 46 eligible games in that set showed a +25.4% difference (+0.7% to +55.6%). The graph combines both sets. Treat the combined interval as descriptive because the first result prompted the repeat.

## Results by map

The table shows the change in combat efficiency for v447. Positive values favor Nemesis. Counts in parentheses are matched starts for v207 and individual games for M28. A dash means there was no eligible comparison. A single start provides very little evidence about a map.

| Map | vs v207 | vs M28 Adaptive | vs M28 AIx Rush |
|:---|---:|---:|---:|
| Badlands | +80.3% (2) | +2.2% (16) | +10.9% (8) |
| Comet Catcher | −9.3% (1) | +34.4% (16) | +157.1% (8) |
| Fields of Isis | +163.9% (3) | — | — |
| Icelands | +11.6% (3) | +24.9% (16) | +51.1% (8) |
| Painted Desert | +11.8% (3) | +56.4% (14) | −18.4% (8) |
| Passage | +22.6% (3) | −6.5% (16) | +5.9% (6) |
| Theta Passage 2 | — | +56.3% (16) | +86.9% (8) |

## Direct comparisons by faction

Both AIs played the faction shown. Counts are individual games across the six maps.

| Faction | vs M28 Adaptive | vs M28 AIx Rush |
|:---|---:|---:|
| UEF | +4.3% (24) | +69.6% (10) |
| Aeon | +20.0% (24) | +21.3% (12) |
| Cybran | +34.3% (22) | +58.4% (12) |
| Seraphim | +40.8% (24) | +53.9% (12) |

## Test design

**Original Nemesis.** The historical benchmark ran v207, v248 and v447 against M28 AIx Rush with matching maps, factions, starts, settings and seeds. We kept 15 of 19 starts with complete, error-free observations for all three builds. Four starts had AI errors in at least one run. The retained sample included three 1v1s, five 1v2s and seven 1v3s. Only Nemesis’s own results from v207 and v447 enter this comparison. Longer replays of the same starts are excluded.

**Direct M28 games.** Each test set had 24 planned pairs, one for each combination of six maps and four factions. Both players used the same faction. The second game reversed their starting spots with the same seed. We checked the map, seats, teams, factions, AI settings, active mods and all 20 half-minute observations per side. An error or missing checkpoint in either game excluded the whole pair.

- **M28 Adaptive** contributed 48 games in 24 pairs. All pairs passed.
- **M28 Adaptive repeat** contributed 46 games in 23 pairs. We excluded Cybran on Painted Desert after a simulation error.
- **M28 AIx Rush** contributed 46 games in 23 pairs. We excluded UEF on Passage after a simulation error.

The first Adaptive set and the Rush set used the same start slots and seeds. The Adaptive repeat added 1,000 to each seed. Within each range, the order is UEF, Aeon, Cybran and Seraphim.

| Map | Start slots | Seeds |
|:---|:---|:---|
| Theta Passage 2 | 1 and 2 | 4470001–4470004 |
| Comet Catcher | 1 and 2 | 4470101–4470104 |
| Painted Desert | 5 and 6 | 4470201–4470204 |
| Badlands | 1 and 2 | 4470301–4470304 |
| Passage | 1 and 2 | 4470401–4470404 |
| Icelands | 1 and 4 | 4470501–4470504 |

**Environment.** These headless FA Remastered simulations used the FA Remastered variant of M28AI v326, Eradication, fog of war off, a 1,500-unit cap and 1.0× income and build multipliers, including for AIx Rush. The 1v1 sessions also loaded SmartEngineerStations, BlackOps FAF Unleashed and its Remastered fixes and carrier drones, BetterVeterency, Passive Health Regeneration, Anti-Air ACU, Resource Vampirism and HitEverything. Results apply to this mod set. The observer issued no orders and added no units.
