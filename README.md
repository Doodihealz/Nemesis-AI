# Nemesis AI

A skirmish opponent for Supreme Commander: Forged Alliance with FA Remastered. Nemesis uses standard income, build speed and vision. It manages expansion, raids, combined arms and siege warfare. It can play on its own or alongside the FA Remastered M28 variant.

[Install Nemesis](#install) · [Delegate your army](#delegate-your-units) · [Build and test](#build-and-test)

## Faction and opening fixes in v466

Engineers on an unmapped shoreline can search from a reachable resource marker in their assigned zone. Nemesis rechecks the selected site against the original radius, zone and path before giving the order. The commander waits for timed dodges to finish before resuming the opening. A high-mass, low-power opening also has a defined extractor search radius.

UEF factories switching to Percivals now retire the Titan preference and preserve the Cybran Loyalist preference, including in captured factories. Seraphim-only teams can reconsider a pending priority scout request for a nearby uncovered commander on the same island. In standalone games the high-income economic gateway check uses faction instead of starting slot. In mixed games the active M28 parent still owns that particular inline check.

| Controlled High Noon checks | v465 | v466 |
|---|---:|---:|
| Faction-specific extractor search found a reachable shoreline site | 0/8 | 8/8 |
| Out-of-range site rejected | 8/8 | 8/8 |
| Titan switch preserved Loyalist priority and retired Titan priority | 0/8 | 8/8 |
| Pending Seraphim scout request accepted with uncovered ACU | 0/2 | 2/2 |
| Same request withheld with an escort already assigned | 2/2 | 2/2 |

The probes used each faction in both standalone and mixed games. They counted decisions, including failed v465 searches that logged an error. A separate commander stress case reproduced a rejected build order during a dodge. The corrected run completed without that error.

In 19 valid paired openings against M28 AIx Rush, extractor counts, reclaim, land forces, mass killed and commander survival matched v465. Twelve pairs ran for eight minutes on Gates to Paradise, Badlands and Icelands. Seven ran for twelve minutes on Painted Desert and Frozen Isis. Both versions hit an M28 opponent scout-tracking error in two additional UEF Painted Desert pairs, which were excluded.

Twelve experimental torpedo policies failed to preserve ship kills across their paired screening scenarios. The released strike policy stays at v465. All 28 paired naval controls matched on losses, kills and damage. These results measure reliability and short engagements. Full-match win rates remain unmeasured.

## Cruiser formations in v465

The torpedo planner used to judge fleet strength using the remaining hull alone. That undervalued how many aircraft could take part in suppressing cruiser anti-air fire. A force could receive attack orders and turn back without a drop.

When the normal planner has no route, Nemesis now favors the near edge of a screened formation. It weighs distance against visible damage so a badly damaged ship can still come first. With at least 24 ready bombers after reserves and multiple targets, a cruiser can receive twice its normal strike allocation. The route check accounts for that allocation using unassigned hull. Flights share one target budget. Existing fuel, fighter, route and nuclear safety checks still apply.

### High Noon results against M28 AIx Rush

The three original Aeon encounters used 136 or 175 bombers against UEF fleets. Repeating them with the release build reduced bomber losses from 170 to 91 and increased ships sunk from 8 to 19. These encounters helped select the strategy.

In 83 paired mixed-fleet tests across four factions, v464 lost 2,959 bombers and sank 266 ships. The new policy lost 2,617 and sank 304. Both damaged ships in 80 of those fights. One other pair was excluded for a baseline commander build error. Five longer Aeon mirror encounters went against the trend, with 218 versus 270 bombers lost for 22 kills apiece.

A separate check ran the packaged build with Aeon bombers against 24 Aeon and 24 UEF fleets. Each pair shared its starting conditions and seed. The 125-second tests varied the approach and cruiser positions and used wings of 32–180 bombers.

| Independent Aeon tests | v464 | v465 |
|---|---:|---:|
| Fleets damaged | 48/48 | 48/48 |
| Mean first damage, scenario seconds | 40.25 | 40.29 |
| Torpedo bombers lost | 1,879 | 1,682 |
| Cruisers sunk | 88 | 106 |
| All ships sunk | 135 | 159 |
| Ship mass sunk less bomber mass lost | +128,670 | +275,860 |

The smallest independent mixed-fleet group (32–64 bombers) lost 196 aircraft versus 187 but sank 22 ships versus 18. In a separate 16-pair cruiser-only test with 30–96 aircraft, v464 did no damage. The new wing attacked in all 16, sinking 41 cruisers at a cost of 210 bombers for a net gain of 25,300 mass. Counting both independent tests together, bomber losses rose from 1,879 to 1,892 and ships sunk rose from 135 to 200.

These were short, seeded headless engagements with full visibility. The results measure naval strikes. They do not establish full-match win rates.

## Torpedo bomber commitment in v464

Large torpedo wings could start a strike and then turn back when the air manager refreshed its risk estimate. The shared planner stops increasing its surface anti-air allowance at 4,500. When the standard sortie has no destination, a dedicated Nemesis wing can now reassess a fleet using ready aircraft, remaining target hull and already assigned damage. It revisits the same fleet while the approach is viable, prioritizes anti-air ships and checks for nearby cruisers across zone boundaries.

After 12 seconds with at least 24 healthy spare torpedo bombers, air factories can pause redundant torpedo orders near the unit cap. With more space and a large unused reserve, production can still grow by one aircraft per 15 seconds. The check expires when reserve reports stop. Nemesis also omits its random unit-cap complaint.

### High Noon tests

The main comparison used 36 paired 84-second headless scenarios across all four factions against M28 AIx Rush. Each side received the same starting forces in both versions. The test added aircraft and ships shortly after initialization. Most scenarios used a 3,000-unit limit. Pressure cases scaled the limit down to reproduce high utilization. Separate factory checks used 2,877 of 3,000 slots.

| Battleship and mixed fleets, 16 pairs | v463 | v464 |
|---|---:|---:|
| Scenarios with ship damage at the last sample | 0 | 16 |
| Ships sunk | 0 | 44 |
| Torpedo bombers lost | 0 | 308 |
| Mass value of ships sunk less bombers lost | 0 | +196,840 |

Destroyer and submarine controls had identical kill totals. Empty seas and unseen docks drew no strikes. In 12 additional mixed-fleet pairs with 136 or 175 aircraft, the mass trade improved in eight and worsened in four, including all three Aeon pairs. These results measure short engagements. Full-match win rates and long-term production savings remain unmeasured.

## Early expansion in v463

Nemesis can bring its first air factory forward when it finds three worthwhile expansion zones. One T1 transport picks up three T1 engineers. It drops one at a time, waiting for each engineer to detach before assigning the next stop. Nearby ground expansion can continue during pickup.

The route uses mass deposits, travel distance and team intelligence. It works across island boundaries and has no map names or fixed spawn coordinates. If a landing becomes unsafe or occupied, the flight can skip it or use another nearby deposit. The normal emergency response remains active. Short routes, hostile airspace and weak openings can still favor ground expansion.

### Paired opening tests

All 24 paired eight-minute openings passed validation against M28 AIx Rush at 1.0 economy and build multipliers in Eradication. The five maps were Gates to Paradise, Icelands, Badlands, Frozen Isis and Painted Desert. The tests covered all four factions. Eight pairs started in the northwest on Gates to Paradise.

| Metric | v462 | v463 |
|---|---:|---:|
| First flights with three engineers | 0 | 17 |
| First flights reaching three distinct sites | 0 | 14 |
| First-flight sites with a new nearby extractor within 65 seconds | 11 | 45 |
| Mean distant extractors at six minutes | 4.75 | 5.17 |
| Mean completed extractors at eight minutes | 18.96 | 19.67 |
| Total T2 extractors at eight minutes | 15 | 14 |
| Gates first flights reaching three sites | 0 | 6 |
| Gates total completed extractors at eight minutes | 96 | 97 |

On Gates, all eight first flights carried three T1 engineers. Four reached the center and both flanks, two used an alternate third site and two reached only two distinct sites. Both versions held 18 distant extractors in total at six minutes. Badlands and Icelands accounted for most of the overall gain. Painted Desert fell from 78 to 76 completed extractors at eight minutes.

The monitor counted separate landings at least 55 map units apart on one flight. It counted new completed extractors within 24 units of those landings regardless of which engineer finished them. Distant extractors were at least 120 units from the start. These are opening measurements. Full-match win rates remain unmeasured.

## Point defense and commander pursuit in v462

When an emergency point-defense search starts outside the intended land zone, Nemesis checks the actual points along a route back toward the zone center. It retains a valid search origin and respects existing artillery and long-range threat adjustments. If the navigation system reports connected land without giving a detailed route, Nemesis checks points toward the center for dry ground and a usable path.

Tanks pursuing an isolated commander can keep the same accepted move for up to three seconds. Nemesis still checks visibility, escorts, firing range, pathing and allied commander blast safety each update. An idle tank can receive a new order immediately.

| Paired checks | v461 | v462 |
|---|---:|---:|
| Search origins inside the requested plateau and zone | 1,477 / 1,634 | 1,634 / 1,634 |
| Reachable origins with a nearby buildable defense site | 1,431 / 1,634 | 1,572 / 1,634 |
| Frozen Isis subset with a usable site | 112 / 124 | 124 / 124 |
| Enemy commanders killed within 45 seconds | 24 / 48 | 26 / 48 |
| Interception move requests | 2,115 | 820 |

The placement tests sampled 1,634 approaches in 14 paired headless sessions on Frozen Isis, Badlands, Painted Desert, Icelands and Valley Passage. They tested up to nine nearby build positions in the intended zone. The final 575 checks used a separate set of approaches and improved from 499 to 545 usable origins. Actual construction and damage dealt by a completed turret were outside the test.

The combat tests placed six to eight tanks near a wounded M28 AIx Rush commander. The 32 confirmation pairs produced 17 and 18 kills respectively. Average enemy health lost at 20 seconds fell 0.4% across all 48 pairs. The friendly commander survived every case, and the 16 additional safety scenarios produced the same outcomes for both versions. Tank losses remained high. These figures measure a specific maneuver and cannot establish a match win rate.

Three ordinary ten-minute openings produced identical end scores. Valley Passage hit the same M28 observer error on both versions and was excluded.

## Runtime fixes in v461

In Eradication, losing a commander can leave a functioning army with very little mass storage. Nemesis now checks current capacity before treating a small full bank as surplus. Engineers keep reclaiming in that situation. When an army is actually defeated, land and naval control pass to an active teammate if one remains.

The patch also checks for missing map zones before recording extractor, commander and shield data. Combat orders now skip invalid targets and unreachable commanders. Missile defense can use a recorded launch position if the launcher dies in flight.

| Headless engine checks | v460 | v461 |
|---|---:|---:|
| Low storage after commander loss, reproduced errors | 12 | 0 |
| Zone controllers running after defeat, reproduced errors | 4 | 0 |
| Ordinary openings with clean logs | 23/25 | 23/25 |

The comparison covered 45 paired scenarios across all four factions on Valley Passage, Painted Desert and Icelands. Four additional ally cases exercised commander loss and team handoff. One v460 ally run failed a validation check because it retained engineers and a factory but no extractors. It had no script error and is excluded from the error reduction.

Two longer runs still failed on both builds. One involved M28 tracking a Nemesis scout outside a valid land zone. The other involved a destroyed BlackOps BEL0109 weapon. The results measure these scripted events and openings, with no estimate of full-match win rate.

## Intercepting isolated commanders in v460

During the first 15 minutes, six to eight T1 tanks with clear shots can move across a wounded enemy commander's escape route. The tanks keep firing while they move. They alternate sides and lead the target by up to 3.2 seconds or six map units. The plan requires enough direct fire to overcome estimated regeneration and remove the remaining health in 11 seconds.

The tanks return to ordinary control if they lose vision, see nearby combat support, lose a route, or put an allied commander inside the estimated death blast. A smaller group can continue an existing run while it still has the firepower. Each target has a 16-second limit and a 12-second cooldown. The existing two-commander focus rule and Nemesis's own ACU upgrade and pursuit decisions stay in place.

| Enemy ACUs killed within 45 seconds | v459 | v460 |
|---|---:|---:|
| Painted Desert | 29/64 | 34/64 |
| Icelands | 10/16 | 13/16 |
| Valley Passage | 13/16 | 13/16 |
| Total | 52/96 | 60/96 |

Each pair used the same seed and starting fight against M28 AIx Rush in the headless engine. The test placed a wounded commander near five to eight tanks. Painted Desert covered every faction pairing. The other two maps used all four Nemesis factions against UEF. Ten outcomes improved and two declined. All friendly commanders survived. Both builds lost every tank in these close fights, costing 35,200 mass each across the 96 cases.

By Nemesis faction, Cybran improved from 13 to 18 kills, Seraphim from 15 to 18 and Aeon from 4 to 5. UEF fell from 20 to 19. Each faction had 24 pairs. In 32 additional UEF pairs both versions scored 24 kills. The new rule activated in only one of the first 16 follow-ups and all 16 on open ground.

The new maneuver stayed off in 24 paired safety tests and four ordinary ten-minute openings. The openings showed identical extractor counts, reclaim and combat mass trades. The tests measure the ability to finish a staged encounter. How often this happens in regular matches and how it affects win rates remain open questions.

## Recovering raided extractors in v459

After a T1 land extractor falls, Nemesis can use a patrol already in sight of the pad to confirm a safe rebuild. It checks for nearby threats, visible enemy engineers, blocked terrain and construction reservations before assigning a local worker. With more than three pending losses the search radius falls from 72 to 46 map units. Each review can start at most three jobs. The opening escort plan still handles outnumbered starts for the first 12 minutes. New local recovery requests stop at minute 20 and expire after 150 seconds.

Two fixes address simulation errors seen during testing. When the usual land lookup fails for a last-known contact, Nemesis can use the nearest reachable zone on the same plateau. This fallback leaves the shared map alone. UEF Kennel drones now decline generator requests when they cannot start any of the proposed blueprints.

| Paired headless tests | v458 | v459 |
|---|---:|---:|
| Sites held after escorted raids | 304/629 | 310/629 |
| Seconds of completed ownership across those sites | 31,516 | 31,695 |
| Sites held continuously for all 90 samples | 225 | 225 |
| Sites held against engineers alone | 119/129 | 119/129 |
| Completed extractors in M28 opening tests | 338 | 337 |
| Mass lost in those openings | 44,915 | 44,023 |
| Enemy mass destroyed | 34,789 | 35,312 |
| Mass reclaimed | 411,240 | 408,843 |

The Painted Desert tests sent one Cybran engineer to each eligible expansion, with a Mantis escort in 18 paired waves and without one in four. Attacks began at 9:20 or 11:20 and ran for 90 seconds. With escorts, seven pairs improved, nine tied and two declined. The gain came from recovering lost positions. Continuous ownership was unchanged. Sites in each wave share defenders and economy. Two more waves ended around the attack trigger on both builds and were excluded.

The M28 rows sum 11 valid pairs of 11:30 openings against Cybran M28 AIx Rush on Painted Desert and Icelands. Nemesis completed 14 of 16 runs cleanly, up from 11. Three v458 land-zone failures finished cleanly in v459. Two other seeds still failed on both builds. Only runs with valid scores on both builds contribute to the totals.

The six pairs used to choose the search radius went from 184 to 187 completed extractors. The five fresh pairs went from 154 to 150, with two declines on Icelands and three ties. Combat trades improved in aggregate, but the extra territory seen in scripted raids did not carry over consistently to M28 openings. These tests ended before match outcomes were known.

## Targeting and engineer fixes in v458

Two silos could overwrite each other's targeting helpers during a wait. Each launcher now keeps its calculations local. In an interleaved test, both launchers fired at their own targets, up from one of two. Defensive strikes now use the selected plateau and zone to refine their aim, including over water.

Nemesis checks the defender's shield and orders when deciding whether to dodge. Fighters use blueprint threat estimates for radar-only contacts and need sight to inspect cargo or current health. At high unit counts, engineer retirement now compares the local low-tech headcount with 60. The old comparison could retire engineers below that threshold. Standalone Nemesis keeps the selected order interval as armies grow. Mixed games retain the host scheduler.

| Controlled measurement | v457 | v458 |
|---|---:|---:|
| Spatial queries to pick an aim point against 99 visible generators and a shield, Remastered engine | 1,578 | 111 |
| Spatial queries for nine scores with 96 targets, FA Lua fixture | 873 | 18 |
| Bomber blueprint lookups to assign 128 aircraft to one target | 8,256 | 128 |
| Threat queries for 100 unreachable reclaim candidates | 201 | 13 |
| Visibility checks in the artillery detector for 10,000 ordinary hits | 10,000 | 0 |

A blast score shares one shield search across nearby victims and still checks coverage at each victim. Four paired engine scenarios tested a bare base, a fixed shield, overlapping defenses with nearby friendly units, and an unseen base. All aim points and scores matched, including zero for unseen targets. The counts above measure individual operations. They do not measure overall game speed.

Five matched ten-minute openings against M28 AIx Rush on Valley Passage and Icelands finished cleanly. Three tied on the recorded economy and combat totals. Across all five, enemy mass destroyed increased 3.7% and own mass lost decreased 1.6%. Two additional Valley Passage pairs produced the same scout land-zone errors on both builds and were excluded. These short runs cannot establish a win rate.

## Isolated Aeon engineers in v457

On Icelands, a spare T1 engineer needed 12 seconds to start helping its air factory. The old assist allowed ten. In the original opening, v456 sent the engineer at 11:15 and it did no observed work on that order. In v457 it left at 9:35, began assisting at 9:47 and helped for five observed seconds.

At a fully claimed outpost with one zone and one or two mass deposits, Aeon still gives expansion, repairs and reclaim first choice. Two spare T1 engineers must be within 48 map units of the factory, including one within 28. A worker within 16 units can help after 24 seconds of observed idleness. A worker farther out, up to 32 units away, can leave after 14 seconds and gets up to 20 seconds to travel and help. That longer trip requires an aircraft at most half built. An open mass point, local threat, change of aircraft or low reserves can end the assist early. A new assignment takes precedence.

| Icelands versus M28 AIx Rush, 16 minutes | v456 | v457 |
|---|---:|---:|
| Longest idle streak in the original Aeon opening | 139 s | 86 s |
| Idle time from the 30th consecutive second in that opening | 390 s | 155 s |
| Idle time from the 30th consecutive second across seven Aeon openings | 2,617 s | 2,054 s |
| Share of engineer time idle across those seven | 5.860% | 5.815% |
| Time holding completed extractors across those seven | 110,825 s | 111,950 s |
| Completed extractors at cutoff across those seven | 165 | 162 |

The 12 matched openings used ordinary starts with no scripted reinforcements. Prolonged idleness fell in four Aeon pairs and tied in three. The other five pairs covered UEF, Cybran and Seraphim. All five matched v456. An earlier trial raised prolonged idleness from 377 to 480 seconds in one UEF opening, so only Aeon uses the earlier dispatch. All four additional checks tied, including two Aeon starts. Across the Aeon pairs, mass lost rose from 77,674 to 79,753 and enemy mass destroyed rose from 68,438 to 71,360. A different Aeon opening still had a 234-second stall. These results measure worker use on one map. No game reached a victory decision.

## Amphibious patrols and late construction in v456

Bricks assigned to hunt submarines could spend two minutes circling an empty pool. The naval planner kept issuing search orders, so the units looked busy. Nemesis now checks all water zones in small ponds before sending reinforcements. After eight quiet seconds, it returns stranded amphibious combat units to land command. It preserves real naval engagements, queued landings and ordinary crossings. For units still waiting to regroup in the water, it also checks a limited number of routes to safe, reachable shore.

| Thawing Glacier scenario | v455 | v456 |
|---|---:|---:|
| Bricks on dry ground at 100 seconds, two empty patrols | 0/128 | 128/128 |
| Enemy shore generators destroyed at 100 seconds | 0/12 | 12/12 |
| Enemy submarines destroyed at 100 seconds | 12/12 | 12/12 |
| Bricks back on land after fighting submarines | 0/48 | 48/48 |
| Bricks completing an ordinary crossing | 48/48 | 48/48 |
| Average time in water per Brick over a 155-second patrol | 143.5 s | 29.9 s |

Six paired engine scenarios used four central pools, Cybran versus Cybran and M28 AIx Rush. Each started the Bricks in the water. Five pairs recreated the temporary submarine assignment. The sixth ordered a normal crossing, which took the same total time in water in both builds. The longer patrol shows why timing matters. Both groups eventually left the water, but only one of 64 Bricks in v455 had advanced 50 map units east at cutoff. All 64 had done so in v456.

After 20 minutes, spare T2 and T3 engineers can help finish an experimental, strategic launcher or fixed T3 artillery already within build range. This requires at least 90% unit cap, both stores at least 90% full, stable or rising resources and a funded 12-second forecast. Nemesis checks for threats, gives normal jobs and reclaim first choice, and adds at most one assistant every four seconds with a limit of four active helpers per project.

Six more pairs tested Monkeylord construction over 54 game seconds. The fixture supplied late-game time, high income and reported cap usage to isolate the decision. At 2,879/3,000, the share built rose from 6.41% to 12.78% with engineers reserved for the test. With competing assignments it rose only to 6.44%. At 2,300/3,000 it stayed at 6.41%. Each condition repeated across two seeds. This is a way to use spare build power when it exists. The tests do not measure total overflow in a full match or predict a win rate.

## Expansion defense in v455

After five minutes, a free T1 engineer can build one point defense near a completed land extractor more than 75 map units from home. Nemesis prioritizes upgraded extractors and clusters. An isolated T1 needs at least 800 stored mass and 75% full mass storage. The local zone must be safe and fully claimed, with no unfinished extractor. Nemesis checks the build cost and reserves, avoids existing or queued protection, and leaves the four storage positions open. The army can start one of these optional guns per minute.

A T1 gun costs 250 mass and 2,000 energy, compared with 36 mass for a T1 extractor. A lone T1 engineer needs about 50 seconds to finish the gun at full power. Twelve controlled Painted Desert simulations rotated zero, one and two prebuilt guns across all four factions. After 60 seconds, one gun held all 16 engineer-only raids and all 24 light tank or mixed raids. Two guns gave the same results. Bare extractors fell in all 40. Artillery destroyed the extractor in all eight tests for each layout.

| Actual construction costs, paired tests | v454 | v455 |
|---|---:|---:|
| Sites held after 90 seconds against scripted engineers | 119/134 | 122/134 |
| Sites held with a Mantis escort | 102/177 | 99/177 |
| Completed extractors at 11:30 against M28 AIx Rush | 147 | 151 |
| Mass reclaimed | 168,091 | 168,654 |
| Mass lost | 23,881 | 19,341 |
| Enemy mass destroyed | 15,969 | 14,943 |

The scripted waves at 11:20 hit many Painted Desert sites at once. Three engineer-only pairs and four escorted pairs passed validation. Sites in the same game share resources and mobile defenders. The results include rebuilds. Among sites that gained a completed gun, total time held went from 1,139 to 1,245 seconds across both attacks. Across the whole map, the small gain against lone engineers was offset by losses against escorts.

The M28 rows sum five separate paired openings across Painted Desert and Icelands. Ten of 14 optional gun orders had a completed gun at cutoff. Three openings ended with more extractors, one tied and UEF finished one behind. Four other opening pairs failed land-zone or blueprint checks. Three additional scripted engineer pairs failed mass-overflow checks. These short tests measure local defense and opening costs. They do not establish a win rate.

## Outpost assistance in v454

At a small, fully claimed outpost, two engineers can have no local jobs even while their factory is building aircraft. Nemesis now checks spare T1 engineers after ordinary assignments and reclaim. It offers the longest waiting eligible worker a short assist after 30 seconds of repeated idle observations. This requires at least two spare workers within 48 map units of the factory, including one within 16. The selected worker must be within 32 units, have a clear path and be able to help without exhausting reserves.

The assist covers one aircraft for up to ten seconds. A fresh extractor job, a change of product, low reserves or a local threat can end it sooner. The monitor leaves replacement orders alone and gives temporary combat maneuvers up to ten extra seconds to finish before it stops checking.

| Six paired 16-minute Icelands openings | v452 | v453 | v454 |
|---|---:|---:|---:|
| Idle engineer-seconds | 23,339 | 22,605 | 22,170 |
| Idle from the 30th consecutive second | 2,901 | 2,181 | 1,826 |
| Stationary without active work from the 30th second, including queued orders | 2,731 | 2,200 | 1,694 |
| Working engineer-seconds | 61,966 | 63,566 | 63,024 |
| Extractor-seconds | 96,180 | 97,815 | 97,370 |
| Completed extractors at cutoff | 159 | 177 | 185 |
| Mass reclaimed | 149,176 | 151,552 | 154,011 |

These are the same starts and seeds used for the v453 comparison below. The stationary check counts movement below 0.2 map units per second. It overlaps idle time. These openings informed tuning and ended before victory or defeat.

The original Aeon opening's longest idle stretch fell from 180 to 139 seconds. Another Aeon seed added 217 idle engineer-seconds and three extractors. On two additional Aeon seeds, idle time from the 30th second fell from 828 to 797 seconds combined. Both versions finished with 62 extractors. Total idle time fell from 7,199 to 7,112 seconds, but the idle share increased from 5.629% to 5.644% because the army had fewer engineer-seconds.

Across all eight pairs against Aeon M28 AIx Rush, prolonged idle time fell 12.8% versus v453. Four pairs improved, three were unchanged and one worsened. Mass reclaimed rose 1.3% and completed extractors rose from 239 to 247. Total working time fell 0.9% and extractor-seconds fell 0.4%. These tests measure the opening on one map.

## Outpost crews in v453

A T1 air factory can receive requests for engineers who cannot walk off its plateau. Nemesis now checks the local crew and completed extractors before filling routine orders. On a fully claimed, single-zone outpost with one or two mass deposits and at least two nearby T1 engineers, the factory can substitute an interceptor. Unclaimed resources, large reclaim fields, active ground threats, low energy, eight or more fighters and priority engineer requests keep the normal production choice. The check leaves existing orders alone.

On the Aeon opening that exposed the problem, the outpost had four idle engineers in v452 and two in v453. Total idle time across the army fell from 3,600 to 3,285 engineer-seconds. The longest individual idle stretch increased from 161 to 180 seconds.

| Six 16-minute openings on Icelands | v452 | v453 |
|---|---:|---:|
| Idle engineer-seconds | 23,339 | 22,605 |
| Idle seconds from the 10th consecutive second onward | 4,527 | 3,708 |
| Working engineer-seconds | 61,966 | 63,566 |
| Extractor-seconds (sampled every 5 seconds) | 96,180 | 97,815 |
| Completed extractors at cutoff | 159 | 177 |
| Mass reclaimed | 149,176 | 151,552 |

These paired skirmishes used regular starts against Aeon M28 AIx Rush. Three pairs used Aeon Nemesis, including the tuning case and two fresh seeds. UEF, Cybran and Seraphim each supplied one additional pair using seeds also seen in shorter tests. Idle means a finished, unpaused land engineer with an empty queue, no focus and no active work. Commanders, support commanders, pods, experimentals and attached units were excluded. The idle share fell in three pairs, was unchanged in two and rose slightly in the UEF pair, which ended with two fewer extractors. Totals describe these openings only.

## Commander upgrade retries in v452

After an interrupted T3 engineering upgrade, Nemesis gives the commander 60 seconds to recover. Another interruption within five minutes extends the wait to 120 seconds. The timer starts after two seconds of confirmed interruption. A queued order, an economy pause or a completed upgrade does not start the timer.

The ordinary commander planner and the engineering role share this check. A competing immediate enhancement cannot clear an active T3 upgrade just because the command queue briefly appears empty. Emergency movement and cancellation remain available. This applies to Nemesis skirmish commanders.

## Engineer routing in v451

Nemesis checks the destination and active movement order before treating another engineer as incoming. For routine transfers to outposts, it avoids sending a worker straight back to the zone it left for 90 seconds after dispatch. The worker remains available for local jobs. Specific extractor requests, specialist work, core bases and evacuations bypass that restriction. When five or more T1 workers are available, routine dispatches request up to 10 build power at a time.

In **14 paired Painted Desert tests** against M28 AIx Rush, UEF crews started near nine northeastern mass sites. These tests staged 10 to 70 engineers to reproduce congestion. Counts below cover those crews except for the army-wide extractor count.

| Across the 14 scenarios | v450 | v451 |
|---|---:|---:|
| Same-zone transfer orders | 257 | 0 |
| Orders back to the previous origin within 110 seconds | 80 | 18 |
| Idle engineer-seconds | 1,271 | 1,189 |
| Working engineer-seconds | 16,971 | 17,036 |
| Engineer-seconds on transfer orders | 61,387 | 62,166 |
| Army extractors at cutoff, summed across scenarios | 168 | 173 |

Fewer reversals still left a 1.3% increase in time on transfer orders. The eight cases that measured reclaim recorded 1,066 mass versus 1,134 in v450. These tests informed the tuning.

Four paired ten-minute openings against M28 AIx Rush used ordinary starts on Painted Desert and Icelands, one per Nemesis faction. Across the four games, orders back to the previous zone fell from 76 to 17. Extractors at ten minutes totaled 96 versus 95, and reclaimed mass rose from 69,962 to 71,435. Seraphim gained three extractors. Aeon lost two. Neither UEF nor Cybran changed its count. This small sample cannot establish a win rate.

## Defending the base and finishing construction in v450

When visible artillery fires into the main base, Nemesis can send one healthy close-range land experimental and up to 16 T2 or T3 combat units toward the firing position. The group checks for reachable ground, enemy cover and nuclear danger. It releases its orders when the threat moves away or the defense becomes unsafe. Damaged experimentals keep their recovery orders.

An available engineer can now finish an abandoned land structure before taking a new job. Nemesis checks for active builders, pending orders, upgrade work and nearby threats. It keeps the last available T1 engineer free when the zone has open mass points. A substantial project can get an immediate replacement when its builder dies or stops. Smaller projects get a grace period, and passive decay no longer counts as construction progress.

In 23 paired headless siege tests against M28 AIx Rush, **35 of 115 factories survived**, up from 23 in v449. Tanks remaining increased from 253 to 263, while guns destroyed fell from 158 to 156. Across 12 fixed-position waves, both versions cleared all 105 guns. Average clearance time dropped from 66.25 to 58.25 seconds. A UEF pair failed simulation validation and was excluded.

In ten paired construction tests, **nine projects finished**, up from three. One longer walk still failed. These controlled Icelands tests used staged forces and interrupted builds. They measure individual decisions and cannot establish a match win rate. After final work limits and cleanup changes, four siege and four construction cases were checked again. The installed build also repeated the artillery and single-engineer shield checks.

## Home expansion and reclaim in v449

After the opening build, idle T1 engineers check nearby mass points across zone boundaries. A lone builder handles short trips near the starting base. With another builder available, Nemesis also checks the next ring. It keeps the regular expansion plan for longer routes.

Spare engineers can pick up abandoned reclaim orders. They check for danger before choosing a target and before adding nearby trees, rocks or wrecks to the queue. When reclaim income is low, a spare builder can collect close to home once the opening economy has enough engineers.

Across 12 paired ten-minute openings against M28 Adaptive and AIx Rush, v449 finished with **275 extractors vs 269** and reclaimed **88,103 mass vs 87,243** in v448. Six fresh eight-minute pairs also gained three extractors and 276 reclaimed mass in total. In that smaller sample, extractor time within 100 units of spawn fell 0.8% and enemy mass destroyed per mass lost fell 3.4%. These headless 1v1 checks used six maps, all four factions, full vision and 1.0 multipliers. They measure openings only.

## Defense changes in v448

Nemesis now checks whether a new fixed shield would share incoming damage with nearby domes. It favors a site with fewer overlaps when it can still cover the same priority buildings. Ordinary shield requests move on to exposed targets. Critical structures can still request a second dome.

On crowded fronts, a Cybran commander under heavy pressure can place the first Cerberus closer to home. A spare engineer can collect nearby wrecks on the protected side of a healthy T2 gun after higher-priority work is assigned.

In 40 paired, one-minute engine scenarios covering T2 and T3 shields from all four factions, the protected building spent **54.9%** of the time under an active dome, up from **52.0%** in v447. Nine scenarios improved and 31 tied. The tests used scripted hits and included power interruptions. These figures measure shield coverage. Full-match reclaim gains remain unproven.

## Opening performance in v447

**Nemesis v447** destroyed more enemy mass per unit of mass lost than the original v207 and both FA Remastered M28AI v326 opponents in these tests. Each row uses a separate sample. The ten-minute cutoff measures opening performance and cannot establish a win rate.

![Ten-minute combat efficiency of Nemesis v447. +52.1% vs Original v207, +23.9% vs M28 Adaptive, +50.6% vs M28 AIx Rush.](docs/performance.svg)

| v447 at ten minutes | vs v207 | vs M28 Adaptive | vs M28 AIx Rush |
|:---|---:|---:|---:|
| Enemy mass destroyed per mass lost | +52.1% | +23.9% | +50.6% |
| Enemy mass destroyed | −1.6% | +11.8% | +25.3% |
| Own mass lost ↓ | −35.3% | −9.7% | −16.8% |
| Completed mass extractors | +31.5% | −3.8% | +1.3% |
| Mass produced | +6.8% | −3.5% | −2.2% |
| Mass reclaimed | +3.4% | −9.2% | −13.4% |

The gain over v207 came from losing **35.3% less mass** while destroying 1.6% less. Against M28, Nemesis destroyed more and lost less on average. Both M28 opponents reclaimed more mass, and Rush traded better on Painted Desert.

[See the totals, results by map and faction, and test settings](docs/performance.md)

## Install

1. [Download Nemesis-AI.zip](https://github.com/Doodihealz/Nemesis-AI/releases/latest/download/Nemesis-AI.zip) from the [latest release](https://github.com/Doodihealz/Nemesis-AI/releases/latest).
2. Extract it into the game's `mods` directory. Check that `mods/nemesis-ai/mod_info.lua` exists without a second nested folder.
3. Enable **Nemesis AI** in the mod manager, select **AI: Nemesis AI** for a skirmish slot and start a new match.

The release ZIP contains the ready-to-play mod. The source tree has build markers that the assembler expands for standalone and mixed games. Release tags track the AI revision. The lobby compatibility number stays stable across compatible updates.

## Delegate your units

In campaign, choose **Delegate entire army** once. Nemesis also picks up completed units, reinforcements, captures and units unlocked by the mission. **Take back selection** keeps those units manual until you delegate them again or start a fresh army handoff. **Return to manual** stops delegation and factory AUTO.

For skirmishes, set **Combined AI-Human armies** to **Yes (toggle for all units)**. With Nemesis enabled, the shared order slots send commands to Nemesis, including when the M28 variant is loaded. **Nemesis AI Control** delegates selected units. **AUTO** delegates future combat units from a factory and leaves its queue to you.

The player controller handles idle units and respects queued orders. It keeps your human army and mission ownership intact. It does not turn you into a skirmish opponent.

## Build and test

With Python 3.10 or newer, run these from the repository root to test the assembler and create a readable build in a fresh directory.

```sh
python3 -B test_build.py
python3 -B assemble.py preview
```

The playable folder is `preview/ai/nemesis-ai/`. To make an optimized release on Linux, set `O` to the FA Remastered installation containing `tools/lean_mod.py` and `VM` to the FA Lua interpreter executable.

```sh
python3 -B assemble.py build --release
python3 -B ui-test/verify.py build/mods/nemesis-ai
```

The release command checks both builds and writes `build/Nemesis-Runtime.zip`. The separate UI test requires the game assets, the FA Remastered UI executable and the bundled M28 variant. Each build requires a fresh output directory. The commands leave the installed mod untouched.

## Where to edit

Edit `source/nemesis-ai/` and `parts/`. The assembler verifies the shipped files against `runtime-files.txt`.

| Concern | Editable owner |
|---|---|
| Lobby and brain startup | `source/nemesis-ai/lua/AI/CustomAIs_v2/NemesisAI.lua` and `source/nemesis-ai/hook/lua/aibrains/index.lua` |
| Standalone parent and bindings | `source/nemesis-ai/lua/AI/M28*.lua`. The loader uses the active M28 variant as parent in mixed games. |
| Shared decisions | `source/nemesis-ai/hook/mods/m28-variant/lua/AI/` inside **Nemesis**. The build also includes these policies in standalone modules. Never apply these edits to the original M28 directory. |
| Tactical micro | `parts/M28Micro/` owns DodgeBomb, AllIn and Tactics. Each is inserted once into each layout at the original lexical position. |
| Land and missiles | `parts/M28Land/ZoneCombat.lua`, `Battery.lua`, `Recovery.lua` and `parts/M28Building/MissileLaunch.lua` hold the large adapted functions. Their hook files own the surrounding strategy and selection rules. |
| Engineering | `parts/M28Engineer/Construction.lua` owns placement, immediate wreck response and assistance. The engineer hook owns the later harvest, fortification and pass controllers. |
| Contact, strategy and damage | `source/nemesis-ai/lua/AI/NemesisIntel.lua`, `NemesisStrategy.lua`, `NemesisAir.lua` and `NemesisBlast.lua` |
| Player delegation | `NemesisControl.lua` owns unit handoffs and `NemesisPlayerOrders.lua` handles idle orders. The hooks in `source/nemesis-ai/hook/lua/` connect the UI, simulation callbacks and factories. |

## Credits and license

Nemesis builds on [maudlin27's M28AI](https://github.com/maudlin27/M28AI) v326 and its FA Remastered variant. Nemesis changes are distributed under [CC BY-NC-SA 4.0](source/nemesis-ai/LICENSE). Third-party code retains its original notices and terms.
