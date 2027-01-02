
-- Keep faction choices local to this army even with captured factories.
do
    local adjust = AdjustBlueprintForOverrides
    AdjustBlueprintForOverrides = function(brain, factory, id, state, tech)
        if id ~= 'uel0303' or not brain.NemesisAI or M28Utilities.bQuietModActive then
            return adjust(brain, factory, id, state, tech)
        end
        -- The shared parent clears the Loyalist instead of the Titan.
        -- Let it check buildability, tech switches and blacklists first.
        local priorities = brain[reftBlueprintPriorityOverride]
        local loyalist = priorities and priorities.url0303
        local choice = adjust(brain, factory, id, state, tech)
        if priorities and priorities.xel0305 == 1 and (choice == 'xel0305'
            or (loyalist ~= nil and priorities.url0303 == nil)) then
            priorities.url0303 = loyalist
            priorities.uel0303 = nil
        end
        return choice
    end

    -- The parent suppresses all Seraphim scout requests during a recent
    -- failed search, even if no other faction can cover an exposed ACU.
    -- Reopen just the normal support check for the commander's own zone.
    local LandOwner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    local function NeedsSeraphimScout(factory, team, state, plateau, target)
        local data = M28Team.tTeamData[team]
        if not data or data[M28Team.subrefbTeamHasOmniVision]
            or data[M28Team.refiConstructedExperimentalCount] ~= 0
            or (state[M28Map.refiSpareLandScouts] or 0) > 0
            or (state[M28Map.refiRadarCoverage] or 0) > M28UnitInfo.iT2RadarSize
            or not EntityCategoryContains(categories.SERAPHIM, factory.UnitId)
            or not factory:GetAIBrain().NemesisAI
            or not LandOwner(team, M28Team, M28Map, M28Overseer) then return false end
        for _, ally in data[M28Team.subreftoFriendlyActiveM28Brains] do
            if ally:GetFactionIndex() ~= M28UnitInfo.refFactionSeraphim then return false end
        end
        local start = factory:GetPosition()
        local island = NavUtils.GetLabel(M28Map.refPathingTypeLand, start)
        if not island then return false end
        for _, acu in data[M28Team.reftM28ACUs] or {} do
            local zones = acu[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam]
            local here = zones and zones[team]
            if here and here[1] == plateau and here[2] == target and not acu[M28Land.refoAssignedLandScout]
                and M28UnitInfo.IsUnitValid(acu) and M28Utilities.GetDistanceBetweenPositions(start, acu:GetPosition()) <= 200
                and NavUtils.GetLabel(M28Map.refPathingTypeLand, acu:GetPosition()) == island then
                return true
            end
        end
        return false
    end

    local support = GetLandZoneSupportCategoryWanted
    GetLandZoneSupportCategoryWanted = function(factory, team, state, plateau, base, target,
            skipAA, shields, stealth, absolvers, skipCombat, skipIndirect, skipScouts)
        if skipScouts and NeedsSeraphimScout(factory, team, state, plateau, target) then skipScouts = false end
        return support(factory, team, state, plateau, base, target, skipAA, shields, stealth,
            absolvers, skipCombat, skipIndirect, skipScouts)
    end
end

do
    local LandOwner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    local LandDuel = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandDuel
    -- A land-connected start can send a fighting pair alongside its first
    -- expansion engineers. Preserve factory overrides and established queues.
    local produce = GetBlueprintToBuildForLandFactory
    local line = M28UnitInfo.refCategoryMobileDFLand * categories.TECH1 - categories.ENGINEER
        - categories.ARTILLERY - M28UnitInfo.refCategoryMobileBomb
    GetBlueprintToBuildForLandFactory = function(brain, factory)
        local n = factory[refiTotalBuildCount]
        if (n == 3 or n == 4) and brain.NemesisAI and brain.NemesisPersonality == 'nemesisai'
            -- On an open 1v2 front the normal planner owns both slots.
            -- Against three rivals retain one guaranteed early escort.
            and not brain.NemesisCloseFront and (not brain.NemesisExpansionQueue or n == brain.NemesisOpeningEscort)
            and GetGameTimeSeconds() < 135 and brain[M28Map.refbCanPathToEnemyBaseWithLand]
            and not LandDuel(brain,M28Team,M28Map,M28Overseer,true)
            and brain:GetCurrentUnits(M28UnitInfo.refCategoryEngineer) >= 3 and brain:GetCurrentUnits(line) < 2
            and EntityCategoryContains(categories.TECH1, factory.UnitId)
            and LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) then
            local tank = GetBlueprintThatCanBuildOfCategory(brain, line, factory, true)
            if tank then return tank end
        end
        return produce(brain, factory)
    end
    local online = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').ParagonOnline
    local choose = DetermineWhatToBuild
    local lineUnit = M28UnitInfo.refCategoryMobileDFLand - M28UnitInfo.refCategorySniperBot
        - categories.ENGINEER - categories.ARTILLERY - categories.EXPERIMENTAL
    local canFund = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').CanFundOptionalBuild
    -- Fill only a genuinely unused production slot. Normal requests, upgrades,
    -- and the unit cap take priority. Limit extra starts across all factories.
    local function SpareProduction(brain, factory)
        local now = GetGameTimeSeconds()
        if now < 1200 or (M28Map.iMapSize or 0) < 1024 or not brain.NemesisAI
            or brain.NemesisPersonality == 'nemesisaiturtle' or brain[M28Overseer.refbCloseToUnitCap]
            or (brain[M28Overseer.refiExpectedRemainingCap] or 0) < 80
            or now < (brain.NemesisNextReserveBuild or 0)
            or not EntityCategoryContains(categories.TECH3 * categories.FACTORY * categories.STRUCTURE, factory.UnitId)
            or not LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) then return end
        local team = M28Team.tTeamData[brain.M28Team]
        if team[M28Team.subrefbTeamIsStallingMass] or team[M28Team.subrefbTeamIsStallingEnergy]
            or brain:GetEconomyStoredRatio('MASS') < 0.53 or brain:GetEconomyStored('MASS') < 1600
            or brain:GetEconomyStoredRatio('ENERGY') < 0.65 or brain:GetEconomyStored('ENERGY') < 8000 then return end
        local area, state = M28Map.GetLandOrWaterZoneData(factory:GetPosition(), true, brain.M28Team)
        if not state or area[M28Map.subrefbPacifistArea] or state[M28Map.subrefLZbSharedHumanBase] then return end
        local category
        if EntityCategoryContains(M28UnitInfo.refCategoryAirFactory, factory.UnitId) then
            local bombers = brain:GetCurrentUnits(M28UnitInfo.refCategoryBomber * categories.TECH3)
            local fighters = brain:GetCurrentUnits(M28UnitInfo.refCategoryAirAA * categories.TECH3)
            if fighters < math.min(30, 6 + 2 * bombers) then category = M28UnitInfo.refCategoryAirAA
            elseif bombers < 12 then category = M28UnitInfo.refCategoryBomber end
        elseif EntityCategoryContains(M28UnitInfo.refCategoryLandFactory, factory.UnitId)
            and brain[M28Map.refbCanPathToEnemyBaseWithLand] and state[M28Map.subrefLZbCoreBase]
            and state[M28Map.reftClosestEnemyBase] and not state[M28Map.subrefbDangerousEnemiesInThisLZ] then
            local count = brain:GetCurrentUnits(lineUnit * categories.TECH3)
            if count < 48 then
                category = brain:GetCurrentUnits(M28UnitInfo.refCategoryMAA * categories.TECH3) * 6 < count
                    and M28UnitInfo.refCategoryMAA or lineUnit
            end
        elseif EntityCategoryContains(M28UnitInfo.refCategoryNavalFactory, factory.UnitId)
            and (state[M28Map.subrefWZThreatEnemyVsSurface] or 0) > 0
            and (state[M28Map.subrefWZThreatEnemySubmersible] or 0) <= 0
            and brain:GetEconomyStored('MASS') >= 8000 and brain:GetCurrentUnits(M28UnitInfo.refCategoryBattleship) < 4 then
            category = M28UnitInfo.refCategoryBattleship
        end
        if not category then return end
        local bp = GetBlueprintThatCanBuildOfCategory(brain, category * categories.TECH3, factory)
        if bp then bp = AdjustBlueprintForOverrides(brain, factory, bp, state, 3) end
        if bp and factory:CanBuild(bp) and not M28UnitInfo.IsUnitRestricted(bp, brain:GetArmyIndex())
            and canFund(brain, factory, bp, 8, 500, 3000) then
            factory.NemesisReserveCandidate = {id=bp, tick=GetGameTick(), army=brain:GetArmyIndex()}
            return bp
        end
    end

    -- The planner can be queried without issuing an order. Charge the
    -- shared cooldown only for a matching tracked order on this tick.
    local track = UpdateLastBuiltTracker
    UpdateLastBuiltTracker = function(factory, bp)
        local pending = factory.NemesisReserveCandidate
        if pending then
            factory.NemesisReserveCandidate = nil
            local brain = factory:GetAIBrain()
            if pending.id == bp and pending.tick == GetGameTick() and pending.army == brain:GetArmyIndex() then
                brain.NemesisNextReserveBuild = GetGameTimeSeconds() + 8
            end
        end
        return track(factory, bp)
    end

    DetermineWhatToBuild = function(brain, factory)
        if factory.NemesisReserveCandidate then factory.NemesisReserveCandidate = nil end
        local id = factory.UnitId
        local slot = math.mod(factory[refiTotalBuildCount] or 0, 8)
        -- Leave a quarter of the slots and all explicit requests to the
        -- normal planner for utility, transport, scout and engineer needs.
        if slot ~= 3 and slot ~= 7 and not factory[refsFactoryNextBlueprintOverride]
            and EntityCategoryContains(categories.TECH3 * categories.FACTORY * categories.STRUCTURE, id)
            and online(brain, M28Team, M28Map, M28Overseer, M28UnitInfo) then
            local category
            if EntityCategoryContains(M28UnitInfo.refCategoryAirFactory, id) then
                category = (slot == 2 or slot == 5) and M28UnitInfo.refCategoryBomber or M28UnitInfo.refCategoryAirAA
            elseif EntityCategoryContains(M28UnitInfo.refCategoryNavalFactory, id) then
                category = (slot == 2 or slot == 5) and M28UnitInfo.refCategoryCruiser or M28UnitInfo.refCategoryBattleship
            elseif EntityCategoryContains(M28UnitInfo.refCategoryLandFactory, id) and brain[M28Map.refbCanPathToEnemyBaseWithLand] then
                if slot == 2 then category = M28UnitInfo.refCategoryMAA
                elseif slot == 5 then category = M28UnitInfo.refCategorySniperBot
                else category = lineUnit end
            end
            if category then
                local tech = category == M28UnitInfo.refCategoryCruiser and categories.TECH2 or categories.TECH3
                local bp = GetBlueprintThatCanBuildOfCategory(brain, category * tech, factory)
                if bp and factory:CanBuild(bp) then return bp, false end
            end
        end
        local bp, upgrade = choose(brain, factory)
        if not bp and not upgrade and brain.NemesisAI and not factory[refsFactoryNextBlueprintOverride] then
            local extra = SpareProduction(brain, factory)
            if extra then return extra, false end
        end
        return bp, upgrade
    end

    -- Protect an isolated starting factory without starving the opening
    -- of scouts or the recovery after a commander kill.
    local t1Engineers = M28UnitInfo.refCategoryEngineer * categories.TECH1
    local scouts = M28UnitInfo.refCategoryLandScout * categories.TECH1
    local bots = M28UnitInfo.refCategoryLightAttackBot

    local threats = M28UnitInfo.refCategoryLandCombat + categories.COMMAND
    local function groundContact(brain, factory)
        local army = brain:GetArmyIndex()
        for _, enemy in brain:GetUnitsAroundPoint(threats, factory:GetPosition(), 55, 'Enemy') do
            local blip = M28UnitInfo.IsUnitValid(enemy) and enemy:GetBlip(army)
            if blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army) then return true end
        end
        return false
    end

    local function screenFactory(brain, factory, bp, upgrade)
        if not bp or upgrade or factory[refsFactoryNextBlueprintOverride]
            or not EntityCategoryContains(categories.TECH1, factory.UnitId)
            or factory:GetHealth() >= factory:GetMaxHealth() * 0.92 then return bp, upgrade end

        local now = GetGameTimeSeconds()
        if EntityCategoryContains(t1Engineers, bp) then
            if brain:GetCurrentUnits(M28UnitInfo.refCategoryEngineer) == 0 then return bp, upgrade end
        elseif now < 120 or not EntityCategoryContains(scouts, bp) then
            return bp, upgrade
        end

        -- Count completed builds. Rechecking an order costs no slots,
        -- and losing a bot cannot restart the four-build window.
        local built = factory[refiTotalBuildCount] or 0
        if now >= 420 or now <= (brain.NemesisBreachUntil or 0)
            or (factory.NemesisScreenStart and built - factory.NemesisScreenStart >= 4)
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) ~= 1
            or brain:GetCurrentUnits(bots) >= 2
            or LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) ~= brain then return bp, upgrade end

        if not groundContact(brain, factory) then return bp, upgrade end
        local id = GetBlueprintThatCanBuildOfCategory(brain, bots, factory, true)
        if id and factory:CanBuild(id) then
            factory.NemesisScreenStart = factory.NemesisScreenStart or built
            return id, false
        end
        return bp, upgrade
    end

    -- Capitalize on a wider starting pocket. Once there are enough builders
    -- to keep expanding, break long engineer runs with a mobile screen.
    local lineOrder = GetBlueprintToBuildForLandFactory
    local armor = M28UnitInfo.refCategoryMobileDFLand * categories.TECH1 - categories.ENGINEER
        - categories.ARTILLERY - M28UnitInfo.refCategoryMobileBomb - M28UnitInfo.refCategoryLightAttackBot
    -- When outnumbered on land, use a lull after the opening to get the
    -- first HQ online. Only trade a Mantis slot, leaving two lines working.
    local function hopliteHQ(brain, factory)
        if not brain.NemesisAI or brain.NemesisCloseFront == nil or factory.UnitId ~= 'urb0101'
            or factory[refsFactoryNextBlueprintOverride] or brain.NemesisFallback or brain.NemesisLastLine
            or brain.NemesisSeaUntil or brain.NemesisHopliteHQ or brain[M28Economy.refiOurHighestLandFactoryTech] ~= 1
            or not brain[M28Map.refbCanPathToEnemyBaseWithLand] then return end
        local now = GetGameTimeSeconds()
        if now < 200 or now >= 520 or now < (brain.NemesisNextLandHQ or 0)
            or not __blueprints.drl0204 or not LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer)
            or brain:GetEconomyStored('MASS') < 150 or brain:GetEconomyStoredRatio('ENERGY') < 0.45
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) < 3 or brain:GetCurrentUnits(armor) < 9
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) < 5 or factory:GetHealth() < factory:GetMaxHealth() * 0.85
            or M28Team.DoesBrainHaveActiveHQUpgradesOfCategory(brain, M28UnitInfo.refCategoryLandFactory * categories.TECH1)
            or M28UnitInfo.IsUnitRestricted('drl0204', brain:GetArmyIndex()) then return end
        local id = M28UnitInfo.GetUnitUpgradeBlueprint(factory, false)
        if id == 'urb0201' and factory:CanBuild(id) and not M28UnitInfo.IsUnitRestricted(id, brain:GetArmyIndex()) then
            brain.NemesisHopliteHQ = true
            return id
        end
    end

    -- Bring the first two Hoplites forward only while a T1 screen exists.
    -- Keep the first T2 builder, scouts, flak, amphibious units and upgrades.
    local function firstHoplites(brain, factory, bp)
        if (bp ~= 'url0208' and bp ~= 'url0202') or not brain.NemesisAI
            or factory[refsFactoryNextBlueprintOverride] or not brain[M28Map.refbCanPathToEnemyBaseWithLand]
            or brain[M28Overseer.refbCloseToUnitCap] or brain.NemesisFallback
            or GetGameTimeSeconds() < (brain.NemesisSeaUntil or 0)
            or not EntityCategoryContains(categories.TECH2, factory.UnitId)
            or not EntityCategoryContains(categories.CYBRAN, factory.UnitId) then return false end
        local built = brain.M28LifetimeUnitCount
        if not built or (built.drl0204 or 0) >= 2 or (brain[M28Economy.refiOurHighestLandFactoryTech] or 0) >= 3
            or not __blueprints.drl0204 or not categories.drl0204 or brain:GetCurrentUnits(categories.drl0204) >= 2
            or brain:GetCurrentUnits(armor) < 4 or not LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) then return false end
        if bp == 'url0208' then
            -- Avoid delaying expansion if there are few workers per extractor.
            local reserve = math.max(12, brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) * 1.4)
            if brain:GetCurrentUnits(M28UnitInfo.refCategoryEngineer) < reserve
                or brain:GetCurrentUnits(categories.url0208) == 0 then return false end
        end
        return factory:CanBuild('drl0204') and not M28UnitInfo.IsUnitRestricted('drl0204', brain:GetArmyIndex())
    end

    -- Use a few mobile guns to cover the coast while the fleet rebuilds.
    -- Reserve the existing combat screen, utility units and factory upgrades.
    local mobileGuns = M28UnitInfo.refCategoryIndirect * categories.TECH1
    -- The blueprint picker rolls even for an empty selection. Check
    -- production capability first so a missing bot leaves the simulation
    -- and the existing anti-air queue untouched.
    local function hasLightBot(brain, factory)
        for _, id in EntityCategoryGetUnitList(bots) do
            if factory:CanBuild(id) and not M28UnitInfo.IsUnitRestricted(id, brain:GetArmyIndex()) then return true end
        end
        return false
    end

    local function shoreOrder(brain, factory, bp, slot)
        if EntityCategoryContains(armor, bp) and math.mod(slot or 0, 3) ~= 0
            and brain:GetCurrentUnits(armor) >= 9 and brain:GetCurrentUnits(mobileGuns) < 12 then
            local id = GetBlueprintThatCanBuildOfCategory(brain, mobileGuns, factory, true)
            if id and factory:CanBuild(id) then return id end
        end
        -- Spend accumulated mass on one land HQ before opening more lines.
        -- A short lock covers the gap before the upgrade appears in counts.
        local now = GetGameTimeSeconds()
        if EntityCategoryContains(categories.TECH1, factory.UnitId)
            and not EntityCategoryContains(categories.STRUCTURE, bp)
            and now >= (brain.NemesisNextLandHQ or 0)
            and brain:GetCurrentUnits(armor) >= 12
            and brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) >= 8
            and brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) >= 3
            and brain:GetEconomyStored('MASS') >= 250 and brain:GetEconomyStored('ENERGY') >= 1250
            and brain:GetCurrentUnits(M28UnitInfo.refCategoryLandHQ * (categories.TECH2 + categories.TECH3)) < 1 then
            local id = M28UnitInfo.GetUnitUpgradeBlueprint(factory, false)
            if id and factory:CanBuild(id) and not M28UnitInfo.IsUnitRestricted(id, brain:GetArmyIndex()) then
                brain.NemesisNextLandHQ = now + 200
                return id
            end
        end
    end

    -- An isolated pair of starts can race for the intervening mass
    -- points before the other team crosses the sea. Classify once,
    -- using only fixed starting positions and terrain.
    function NemesisIslandOpponent(brain)
        local options = ScenarioInfo.Options
        if brain.NemesisCloseFront == nil or not brain.NemesisAI or brain.Human or brain.M28Easy
            or brain.NemesisPersonality ~= 'nemesisai' or not options or options.TeamSpawn ~= 'fixed'
            or options.Victory ~= 'demoralization' or M28Overseer.bPacifistModeActive or M28Overseer.bNoRushActive then return end
        local team = M28Team.tTeamData[brain.M28Team]
        local rivals = team and team[M28Team.subreftoEnemyBrains]
        if not rivals or table.getn(rivals) < 3 then return end
        local home = M28Map.GetPlayerStartPosition(brain)
        local island = NavUtils.GetLabel('Land',home)
        if not island or island <= 0 then return end
        local opponent
        for _, rival in rivals do
            local start = M28Map.GetPlayerStartPosition(rival)
            if start and NavUtils.GetLabel('Land',start) == island then
                if opponent then return end
                opponent = start
            end
        end
        if not opponent then return end
        local span = M28Utilities.GetDistanceBetweenPositions(home, opponent)
        if span < 125 or span > 230 then return end
        return opponent, home, island, span
    end

    local function openingLane(brain)
        local opponent, home, island, span = NemesisIslandOpponent(brain)
        if not opponent then return end
        local direction = M28Utilities.GetAngleFromAToB(home, opponent)
        local point = M28Utilities.MoveInDirection(home, direction, math.min(60,span*0.4),true,true,false)
        if not point or NavUtils.GetLabel('Land',point) ~= island or not M28Conditions.IsLocationInPlayableArea(point) then return end
        local p = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(home)
        local region = M28Map.tAllPlateaus[p]
        if not region then return end
        for _, spot in region[M28Map.subrefPlateauMexes] or {} do
            if M28Utilities.GetDistanceBetweenPositions(spot,point) <= 23 and NavUtils.CanPathTo('Land',home,point) then
                return point
            end
        end
    end
    -- A factory's lifetime count includes dead engineers. Replenish the
    -- live workforce one slot at a time, leaving the opening and emergency
    -- orders intact. Drones cannot replace mobile ground engineers.
    local builders = M28UnitInfo.refCategoryEngineer * categories.LAND
        - categories.COMMAND - categories.SUBCOMMANDER - categories.EXPERIMENTAL
    local function replaceWorker(brain, factory)
        local now = GetGameTimeSeconds()
        if now < 240 or now < (brain.NemesisWorkerAfter or 0) or brain.NemesisFallback or (brain.NemesisLastLine and now < brain.NemesisLastLine.start + 47)
            or brain[M28Overseer.refbCloseToUnitCap] or factory:GetHealth() < factory:GetMaxHealth() * 0.85
            or brain:GetEconomyStored('ENERGY') < 240 then return end
        local live = brain:GetCurrentUnits(builders)
        -- The first replacement can use income just like the tank it
        -- replaces. Requiring a full bank here deadlocks a stalled base.
        if live >= 4 or (live > 0 and (brain:GetCurrentUnits(armor) < 2 or brain:GetEconomyStored('MASS') < 45)) then return end
        if not LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) then return end
        local pos = factory:GetPosition()
        local data, state = M28Map.GetLandOrWaterZoneData(pos, true, brain.M28Team)
        if not state or not state[M28Map.subrefLZbCoreBase] or state[M28Map.subrefLZbSharedHumanBase]
            or M28Conditions.IsTargetNearActiveNukeTarget(pos, brain.M28Team, 65)
            or M28Conditions.GetNumberOfUnitsMeetingCategoryUnderConstructionInLandOrWaterZone(state, builders) > 0 then return end
        if live >= 2 and ((data[M28Map.subrefTotalMassReclaim] or 0) < 100
            or brain:GetCurrentUnits(armor) < 6 or brain:GetEconomyStoredRatio('MASS') >= 0.85) then return end
        if M28Engineer.NemesisBuilderExposed(brain, pos, 32, 18, 3) then return end
        local id = GetBlueprintThatCanBuildOfCategory(brain, builders * categories.TECH1, factory, false, false, true)
        if id and factory:CanBuild(id) then
            brain.NemesisWorkerAfter = now + (live == 0 and 12 or 19)
            return id
        end
    end

    -- In a connected duel, reserve the first six workers and then
    -- allow a short screen before the next expansion wave. One factory
    -- owns at most two completed slots; casualties never reset the window.
    local function duelOpeningScreen(brain, factory, bp, upgrade)
        local now = GetGameTimeSeconds()
        if now < 120 or now >= 210 or not bp or upgrade or not brain.NemesisAI
            or factory:GetAIBrain() ~= brain or not (M28Orders.bDontConsiderCombinedArmy or factory.M28Active)
            or factory[refsFactoryNextBlueprintOverride]
            or not EntityCategoryContains(categories.TECH1, factory.UnitId)
            or not EntityCategoryContains(t1Engineers, bp)
            or brain[M28Overseer.refbCloseToUnitCap]
            or brain.NemesisLastLine or brain.NemesisReturnLine
            or not LandDuel(brain,M28Team,M28Map,M28Overseer,true)
            or brain:GetCurrentUnits(builders) < 6
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) < 4
            or brain:GetCurrentUnits(armor) >= 2
            or factory:GetHealth() < factory:GetMaxHealth() * 0.85 then return end
        local team = M28Team.tTeamData[brain.M28Team]
        if team[M28Team.subrefbTeamIsStallingMass] or team[M28Team.subrefbTeamIsStallingEnergy]
            or brain:GetEconomyStored('MASS') < 60
            or brain:GetEconomyStored('ENERGY') < 500 then return end
        -- A productive wreck field already pays for several early workers.
        -- Preserve their normal queue instead of slowing the reclaim race.
        if brain:GetArmyStat('Economy_Reclaimed_Mass', 0).Value >= 200 then return end
        local built = factory[refiTotalBuildCount]
        if not built then return end
        local screen = brain.NemesisDuelOpeningScreen
        if screen and (screen.factory ~= factory:GetEntityId()
            or built < screen.first or built - screen.first >= 2) then return end
        local id = GetBlueprintThatCanBuildOfCategory(brain, armor, factory, true)
        if not id or not factory:CanBuild(id)
            or M28UnitInfo.IsUnitRestricted(id, brain:GetArmyIndex()) then return end
        local cost = __blueprints[id] and __blueprints[id].Economy
        if not cost or not cost.BuildCostMass or not cost.BuildCostEnergy
            or brain:GetEconomyStored('MASS') < cost.BuildCostMass
            or brain:GetEconomyStored('ENERGY') < cost.BuildCostEnergy + 100 then return end
        if not screen then
            brain.NemesisDuelOpeningScreen = {factory=factory:GetEntityId(),first=built}
        end
        return id
    end

    -- The UEF lost its mobile screen in both mirrored rush starts.
    -- Keep its normal mix. Limit the new policy to known T1 factories.
    local batteryFactories = {uab0101=true, urb0101=true, xsb0101=true}

    -- Protect explicit orders, emergency production and the opening.
    -- Only the Cybran scout path can draw from a non-tank order.
    local function duelProduction(brain, factory, bp, upgrade)
        if not brain.NemesisAI or brain.NemesisPass or not bp or upgrade
            or not batteryFactories[factory.UnitId] or factory[refsFactoryNextBlueprintOverride]
            or brain.NemesisLastLine or brain.NemesisReturnLine
            or factory:GetAIBrain() ~= brain or not (M28Orders.bDontConsiderCombinedArmy or factory.M28Active) then return end
        local mole = factory.UnitId == 'urb0101' and bp == 'url0101'
        if not mole and not EntityCategoryContains(armor, bp) then return end
        local now = GetGameTimeSeconds()
        if mole then
            if now < 300 or now >= 900 or (now >= 420 and not brain.NemesisSupportOpening) then return end
        elseif now < 180 or now >= 780 then return end
        if not LandDuel(brain, M28Team, M28Map, M28Overseer)
            or factory:GetHealth() < factory:GetMaxHealth() * 0.88 then return end
        local tanks = brain:GetCurrentUnits(armor)
        if tanks < 4 then return end
        if mole then
            if brain:GetCurrentUnits(categories.url0101) < 8 then return end
            -- When the commander stops for an early upgrade on our side of
            -- a land duel, cover the expansion. Ignore later upgrades by a
            -- commander returning from the front.
            if not brain.NemesisSupportOpening then
                local span = brain[M28Overseer.refiDistanceToNearestEnemyBase] or 0
                if span < 320 or span >= 600 then return end
                local acu = brain:GetListOfUnits(categories.COMMAND, false, true)[1]
                if not M28UnitInfo.IsUnitValid(acu) or acu:GetAIBrain() ~= brain
                    or not acu:IsUnitState('Upgrading') then return end
                local home = M28Map.GetPlayerStartPosition(brain)
                if not home or M28Utilities.GetDistanceBetweenPositions(home, acu:GetPosition()) >= span / 3 then return end
                -- Cover our extractors and leave a construction team at home
                -- before converting cheap scouting orders into heavier units.
                if brain:GetCurrentUnits(builders) < math.max(20, brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) + 4) then return end
                brain.NemesisSupportOpening = true
            end
            -- Alternate by completed builds so repeated queue checks agree.
            -- Below the worker reserve, share spare scout slots with engineers.
            local id = 'url0103'
            if brain:GetCurrentUnits(builders) < 32 and math.mod(factory[refiTotalBuildCount] or 0, 2) == 0 then
                id = 'url0105'
            end
            if factory:CanBuild(id) and not M28UnitInfo.IsUnitRestricted(id, brain:GetArmyIndex()) then return id end
            return
        end
        if brain:GetCurrentUnits(mobileGuns) >= math.min(14, math.floor(tanks / 2)) then return end
        local id = GetBlueprintThatCanBuildOfCategory(brain, mobileGuns, factory, true)
        if id and factory:CanBuild(id) and not M28UnitInfo.IsUnitRestricted(id, brain:GetArmyIndex()) then return id end
    end

    GetBlueprintToBuildForLandFactory = function(brain, factory)
        local bp, upgrade = lineOrder(brain, factory)
        local replacement = duelProduction(brain, factory, bp, upgrade)
        if replacement then return replacement, false end
        if bp == 'url0107' and not upgrade then
            local hq = hopliteHQ(brain, factory)
            if hq then return hq, false end
        end
        if not upgrade and firstHoplites(brain, factory, bp) then return 'drl0204', false end
        local escort = duelOpeningScreen(brain, factory, bp, upgrade)
        if escort then return escort, false end
        -- A replacement factory landing in an ongoing attack needs a
        -- short combat screen before resuming the normal production mix.
        -- Only break a long queue of engineers. A factory already sending
        -- out its combat screen does not need a second opening plan.
        local slot = factory[refiTotalBuildCount]
        if brain.NemesisCloseFront ~= nil and slot and slot >= 4 and slot < 10 and bp and not upgrade
            and not factory[refsFactoryNextBlueprintOverride] and EntityCategoryContains(t1Engineers, bp)
            and EntityCategoryContains(categories.TECH1, factory.UnitId) and GetGameTimeSeconds() < 175 then
            if slot == 4 and brain.NemesisLane == nil and brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) == 1
                and brain:GetCurrentUnits(M28UnitInfo.refCategoryEngineer) >= 3
                and brain:GetCurrentUnits(armor) == 0 then
                brain.NemesisLane = openingLane(brain) or false
                if brain.NemesisLane then brain.NemesisLaneFactory = factory:GetEntityId() end
            end
            if brain.NemesisLane and brain.NemesisLaneFactory == factory:GetEntityId()
                and brain:GetCurrentUnits(M28UnitInfo.refCategoryEngineer) >= 3 then
                local id = GetBlueprintThatCanBuildOfCategory(brain, armor, factory, true)
                if id and factory:CanBuild(id) then return id, false end
            end
        end
        if brain.NemesisDocks and brain.NemesisSeaUntil and GetGameTimeSeconds() < brain.NemesisSeaUntil
            and bp and not upgrade and not factory[refsFactoryNextBlueprintOverride]
            and LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) == brain then
            local id = shoreOrder(brain, factory, bp, slot)
            if id then return id, false end
        end

        local recovery = brain.NemesisFallback
        if recovery and not recovery.worker and recovery.factory == factory
            and (factory[refiTotalBuildCount] or 0) < 4 and bp and not upgrade
            and not factory[refsFactoryNextBlueprintOverride] and GetGameTimeSeconds() < recovery.stop
            and brain:GetCurrentUnits(bots) < 2 and groundContact(brain, factory) then
            local id = GetBlueprintThatCanBuildOfCategory(brain, bots, factory, true)
            if id and factory:CanBuild(id) then return id, false end
        end
        -- Buy a short mobile screen while the wounded commander rebuilds.
        -- Count completed factory slots, never repeated planner calls.
        local line = brain.NemesisLastLine
        -- A factory assisting a returning commander can insert a short
        -- screen without blocking the normal recovery queue afterward.
        local rally = brain.NemesisReturnLine
        if not line and rally and rally.active and not brain.NemesisFallback and GetGameTimeSeconds() < rally.start + 47 then
            line = rally
        end
        if line and GetGameTimeSeconds() < line.start + 47 and not brain.NemesisSeaUntil
            and bp and not upgrade and not factory[refsFactoryNextBlueprintOverride]
            and EntityCategoryContains(categories.TECH1, factory.UnitId)
            and EntityCategoryContains(t1Engineers + scouts + armor + mobileGuns + bots, bp)
            and brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) == 1
            and LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) == brain then
            local built = slot or 0
            if not line.factory then line.factory, line.first = factory:GetEntityId(), built end
            if line.factory == factory:GetEntityId() and built - line.first < 6
                and (line ~= rally or hasLightBot(brain, factory)) then
                local id = GetBlueprintThatCanBuildOfCategory(brain, bots, factory, true)
                if id and factory:CanBuild(id) then return id, false end
            end
        end
        -- Keep the first mobile AA. A UEF factory can slip up to two
        -- Mech Marines in before the next AA request. Other factions
        -- keep their own unit mix and build timing.
        if brain.NemesisCloseFront and slot and slot >= 5 and slot <= 6 and bp and not upgrade
            and EntityCategoryContains(categories.UEF, factory.UnitId)
            and not factory[refsFactoryNextBlueprintOverride] and GetGameTimeSeconds() < 125
            and EntityCategoryContains(categories.TECH1, factory.UnitId)
            and EntityCategoryContains(M28UnitInfo.refCategoryMAA, bp)
            and brain:GetCurrentUnits(M28UnitInfo.refCategoryMAA) >= 1
            and brain:GetCurrentUnits(armor) == 0 and brain:GetCurrentUnits(bots) < 2 and hasLightBot(brain, factory)
            and brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) == 1
            and LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) == brain then
            local id = GetBlueprintThatCanBuildOfCategory(brain, bots, factory, true)
            if id and factory:CanBuild(id) then return id, false end
        end
        -- After breaking a rush, keep two engineers working and interrupt
        -- additional engineer orders until a small tank group is ready.
        if brain.NemesisCloseFront and brain.NemesisBreachUntil and not line and not brain.NemesisSeaUntil
            and GetGameTimeSeconds() < math.min(brain.NemesisBreachUntil, 360) and bp and not upgrade
            and not factory[refsFactoryNextBlueprintOverride] and EntityCategoryContains(t1Engineers, bp)
            and EntityCategoryContains(categories.TECH1, factory.UnitId)
            and brain:GetCurrentUnits(M28UnitInfo.refCategoryEngineer) >= 2
            and brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) >= 3 and brain:GetCurrentUnits(armor) < 4
            and LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) == brain then
            local id = GetBlueprintThatCanBuildOfCategory(brain, armor, factory, true)
            if id and factory:CanBuild(id) then return id, false end
        end
        if brain.NemesisAI and not upgrade and bp and not factory[refsFactoryNextBlueprintOverride]
            and EntityCategoryContains(categories.TECH1, factory.UnitId) and (EntityCategoryContains(armor, bp)
                or (brain.NemesisCloseFront and EntityCategoryContains(scouts + mobileGuns, bp)
                    and brain:GetCurrentUnits(builders) == 0)) then
            local worker = replaceWorker(brain, factory)
            if worker then return worker, false end
        end
        if brain.NemesisCloseFront then return screenFactory(brain, factory, bp, upgrade) end
        if brain.NemesisCloseFront ~= false or not brain.NemesisAI or not bp or upgrade
            or factory[refsFactoryNextBlueprintOverride] or not EntityCategoryContains(categories.TECH1, factory.UnitId)
            or not EntityCategoryContains(M28UnitInfo.refCategoryEngineer * categories.TECH1, bp)
            or GetGameTimeSeconds() > 1200 or not LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer) then
            return bp, upgrade
        end
        local previous = factory[refsLastBlueprintBuilt]
        if not previous or not EntityCategoryContains(M28UnitInfo.refCategoryEngineer, previous) then return bp, upgrade end
        local workers = brain:GetCurrentUnits(M28UnitInfo.refCategoryEngineer)
        if workers >= 10 and brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) >= 2
            and workers >= math.min(18,brain:GetCurrentUnits(M28UnitInfo.refCategoryMex)+3)
            and brain:GetCurrentUnits(armor) < workers * 2 then
            local tank = GetBlueprintThatCanBuildOfCategory(brain, armor, factory, true)
            if tank and factory:CanBuild(tank) then return tank, false end
        end
        return bp, upgrade
    end

    -- Use the first air line for a bounded raid even when the opening
    -- roll skipped engineer hunting. Never interrupt work on the ground.
    local lightBomber = M28UnitInfo.refCategoryBomber * categories.TECH1
    local function raidOrder(brain, factory, bp)
        if GetGameTimeSeconds() > 330 or brain.NemesisSeaUntil or brain.NemesisFallback
            or not EntityCategoryContains(categories.TECH1, factory.UnitId)
            or M28UnitInfo.GetUnitLifetimeCount(factory) ~= 1
            or LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) ~= brain then return end
        local team = M28Team.tTeamData[brain.M28Team]
        local wing = M28Team.tAirSubteamData[brain.M28AirSubteam]
        if not wing or brain[M28Overseer.refbCloseToUnitCap] or brain.NemesisCloseFront
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) < 1
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryEngineer) < 3
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) < 3
            or (brain[M28Economy.refiGrossEnergyBaseIncome] or 0) < 18
            or brain:GetEconomyStored('ENERGY') < 600 or brain:GetEconomyStored('MASS') < 35 then return end
        -- A transport can occupy the only runway for more than a minute.
        -- Keep expansion crews alive if the opponent has already sent bombers.
        local fighters = brain:GetCurrentUnits(M28UnitInfo.refCategoryAirAA)
        if (team[M28Team.refiEnemyAirToGroundThreat] or 0) > 0 and fighters < 2
            and brain[M28Map.refbCanPathToEnemyBaseWithLand]
            and (not bp or EntityCategoryContains(M28UnitInfo.refCategoryTransport + M28UnitInfo.refCategoryEngineer
                + lightBomber + M28UnitInfo.refCategoryAirScout, bp)) then
            local id = GetBlueprintThatCanBuildOfCategory(brain, M28UnitInfo.refCategoryAirAA * categories.TECH1, factory)
            if id and factory:CanBuild(id) then return id end
        end
        if not bp or wing[M28Team.refbFarBehindOnAir] then return end
        local built = M28Conditions.GetLifetimeBuildCount(brain, lightBomber)
        -- Only postpone a utility order for the very first raid. Keep the
        -- transport opening where engineers need a lift to reach the front.
        local utility = EntityCategoryContains(M28UnitInfo.refCategoryTransport + M28UnitInfo.refCategoryEngineer, bp)
        if utility then
            if built > 0 or not brain[M28Map.refbCanPathToEnemyBaseWithLand] or brain.NemesisCloseFront
                or brain:GetCurrentUnits(M28UnitInfo.refCategoryEngineer) < 5
                or brain:GetEconomyStored('MASS') < 100 or brain:GetEconomyStored('ENERGY') < 1600
                or (M28Map.iMapSize or 0) < 512 then return end
        elseif not EntityCategoryContains(M28UnitInfo.refCategoryAirAA + M28UnitInfo.refCategoryAirScout, bp) then
            return
        end
        if built >= 2 or (built == 1 and (fighters < 1
            or (team[M28Team.refiT1ToT3BomberKills] or 0) <= (team[M28Team.refiBomberLosses] or 0))) then return end
        -- Known hostile planes need fighter cover first. Keep the scout
        -- after a successful strike so we can find the next expansion.
        if ((team[M28Team.refiEnemyAirAAThreat] or 0) > 0 or (team[M28Team.refiEnemyAirToGroundThreat] or 0) > 0)
            and (fighters < 2 or not wing[M28Team.refbHaveAirControl]) then return end
        if built > 0 and EntityCategoryContains(M28UnitInfo.refCategoryAirScout, bp) then return end
        if groundContact(brain, factory) then return end
        local id = GetBlueprintThatCanBuildOfCategory(brain, lightBomber, factory, false, false, true)
        if id and factory:CanBuild(id) then return id end
    end

    -- Army-wide demand can strand extra engineers on a plateau they cannot
    -- walk off. Keep two builders for repairs and expansion. Replace only
    -- routine orders at a fully claimed outpost that can afford air cover.
    local function crewPlane(brain, factory, bp)
        if not bp or brain.NemesisPersonality ~= 'nemesisai' or brain.NemesisFallback
            or not EntityCategoryContains(M28UnitInfo.refCategoryEngineer * categories.TECH1, bp)
            or not EntityCategoryContains(categories.TECH1, factory.UnitId) then return end
        local pos = factory:GetPosition()
        local plateau, zone = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(pos)
        local region = M28Map.tAllPlateaus[plateau]
        local zones = region and region[M28Map.subrefPlateauLandZones]
        local area = zones and zones[zone]
        if not area or plateau <= 0 or table.getn(zones) ~= 1 or area[M28Map.subrefbPacifistArea] then return end

        local counts = region[M28Map.subrefPlateauIslandMexCount]
        local deposits = counts and counts[area[M28Map.subrefLZIslandRef]]
        local teams = area[M28Map.subrefLZTeamData]
        local state = teams and teams[brain.M28Team]
        if not state or not deposits or deposits < 1 or deposits > 2
            or state[M28Map.subrefLZbCoreBase] or state[M28Map.subrefLZbSharedHumanBase]
            or state[M28Map.subrefbDangerousEnemiesInThisLZ]
            or not M28Utilities.IsTableEmpty(area[M28Map.subrefMexUnbuiltLocations])
            or not M28Utilities.IsTableEmpty(area[M28Map.subrefHydroUnbuiltLocations])
            or LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) ~= brain
            or M28Map.GetClosestPlateauOrZeroAndZoneToPosition(M28Map.GetPlayerStartPosition(brain)) == plateau then return end

        -- Preserve work on rich wreck fields, as well as requests created
        -- during the factory's own upgrade check. Don't flood the air wing.
        if (area[M28Map.subrefTotalSignificantMassReclaim] or 0) >= 2000
            or factory[refbWantNextUnitToBeEngineer] or factory[refbWantMoreEngineersBeforeUpgrading]
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryAirAA) >= 8
            or brain:GetEconomyStored('ENERGY') < 900 then return end

        -- Verify ownership and completion as well as the planner's marker
        -- list. Neighbours below a cliff must not count towards this crew.
        local engineers = M28UnitInfo.refCategoryEngineer * categories.TECH1 * categories.LAND - categories.POD
        local workers, mexes = 0, 0
        for _, u in brain:GetUnitsAroundPoint(engineers + M28UnitInfo.refCategoryMex, pos, 55, 'Ally') do
            if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain() == brain and u:GetFractionComplete() == 1
                and not u:IsPaused() and not u:IsUnitState('Attached')
                and M28Map.GetClosestPlateauOrZeroAndZoneToPosition(u:GetPosition()) == plateau then
                if EntityCategoryContains(M28UnitInfo.refCategoryMex, u.UnitId) then
                    mexes = mexes + 1
                elseif not u[M28UnitInfo.refbSpecialMicroActive] then
                    workers = workers + 1
                end
                if workers >= 2 and mexes >= deposits then break end
            end
        end
        if workers < 2 or mexes < deposits then return end
        local id = GetBlueprintThatCanBuildOfCategory(brain, M28UnitInfo.refCategoryAirAA * categories.TECH1, factory)
        if id and factory:CanBuild(id) and not M28UnitInfo.IsUnitRestricted(id, brain:GetArmyIndex()) then
            return id
        end
    end

    -- A defended sea can signal demand while dozens of healthy bombers
    -- remain at rally. Pause just that order until the reserve is used.
    local function HoldTorpedoOrder(brain, factory, bp)
        local reserve = brain.NemesisTorpedoReserve
        if not reserve or not bp or brain.Human or brain.BrainType ~= 'AI' or brain.NemesisFallback
            or M28Map.bIsCampaignMap or M28Overseer.bPacifistModeActive or M28Overseer.bNoRushActive
            or not (M28Orders.bDontConsiderCombinedArmy or factory.M28Active)
            or factory:GetAIBrain() ~= brain or not EntityCategoryContains(categories.TECH2 + categories.TECH3, factory.UnitId)
            or not EntityCategoryContains(M28UnitInfo.refCategoryTorpBomber - M28UnitInfo.refCategoryGunship, bp) then return false end
        local now = GetGameTimeSeconds()
        if now - reserve.sample > 8 or now - reserve.since < 12 then return false end
        local owned = brain:GetCurrentUnits(M28UnitInfo.refCategoryTorpBomber - M28UnitInfo.refCategoryGunship)
        if owned < 24 then return false end
        local army = brain:GetArmyIndex()
        local cap = GetArmyUnitCap(army)
        local tight = brain[M28Overseer.refbCloseToUnitCap] or cap and cap > 0 and GetArmyUnitCostTotal(army) >= cap * 0.9
        if tight then return reserve.idle >= owned * 0.25 end
        -- With space available, allow a defended front to build up
        -- gradually even when multiple air factories ask on one tick.
        if owned < 80 or reserve.idle < owned * 0.5 then return false end
        if now < (reserve.nextOrder or 0) then return true end
        reserve.nextOrder = now + 15
        return false
    end

    -- A lone air factory must still supply engineers, scouts and transports.
    -- Scale up only after the island has a crew and a working fighter wing.
    -- Keep replacing losses for ten minutes beyond the island rebuild.
    local airOrder = GetBlueprintToBuildForAirFactory
    GetBlueprintToBuildForAirFactory = function(brain, factory)
        local sub = brain.NemesisAI and M28Team.tAirSubteamData[brain.M28AirSubteam]
        local oldAttempt = sub and sub[M28Team.refiTimeLastTriedBuildingTransport]
        -- The native selector consumes its priority flag when it chooses an engineer.
        local priority = factory[refbWantNextUnitToBeEngineer] or factory[refbWantMoreEngineersBeforeUpgrading]
        local bp, upgrade = airOrder(brain, factory)
        if brain.NemesisAI and not upgrade and not factory[refsFactoryNextBlueprintOverride] then
            if HoldTorpedoOrder(brain, factory, bp) then return nil, false end
            local plane = raidOrder(brain, factory, bp)
            if not plane and not priority then plane = crewPlane(brain, factory, bp) end
            if plane then
                if bp and sub and EntityCategoryContains(M28UnitInfo.refCategoryTransport, bp) then
                    sub[M28Team.refiTimeLastTriedBuildingTransport] = oldAttempt
                end
                return plane, false
            end
        end
        local untilTime = brain.NemesisSeaUntil
        if not untilTime or upgrade or factory[refsFactoryNextBlueprintOverride]
            or (bp and EntityCategoryContains(categories.STRUCTURE, bp)) then return bp, upgrade end
        local now = GetGameTimeSeconds()
        if now >= (brain.NemesisAirUntil or untilTime)
            or LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) ~= brain then return bp, upgrade end
        local engineers = brain:GetCurrentUnits(M28UnitInfo.refCategoryEngineer)
        if engineers < 5 then return bp, upgrade end
        local n = factory[refiTotalBuildCount] or 0
        local fighters = brain:GetCurrentUnits(M28UnitInfo.refCategoryAirAA)
        if not brain.NemesisAirUntil and fighters >= 8 and engineers >= 16
            and brain:GetCurrentUnits(M28UnitInfo.refCategoryAirFactory) >= 2 then
            brain.NemesisAirUntil = untilTime + 600
        end
        local need
        -- While the island is still establishing air cover, let a second
        -- air plant handle interceptors and put the T2 line on torpedoes.
        -- Preserve the normal rotation once the fighter wing has formed.
        local surge = not brain.NemesisAirUntil and fighters < 8 and engineers >= 10
            and EntityCategoryContains(categories.TECH2, factory.UnitId)
            and brain:GetCurrentUnits(M28UnitInfo.refCategoryAirFactory) >= 2
            and brain:GetCurrentUnits(M28UnitInfo.refCategoryTorpBomber) < 4
        if fighters >= 3 and (surge or math.mod(n,3) == 1) and EntityCategoryContains(categories.TECH2 + categories.TECH3, factory.UnitId)
            and brain:GetCurrentUnits(M28UnitInfo.refCategoryTorpBomber) < 7 then
            need = M28UnitInfo.refCategoryTorpBomber
        elseif fighters < (brain.NemesisAirUntil and 24 or 12)
            and (fighters < 3 or math.mod(n,4) ~= 3 or (brain.NemesisAirUntil and engineers >= 16)) then
            need = M28UnitInfo.refCategoryAirAA
        end
        if need then
            local id = GetBlueprintThatCanBuildOfCategory(brain, need, factory, true)
            if id and factory:CanBuild(id) then return id, false end
        end
        return bp, upgrade
    end
end

do
    -- The Thistle still has only the ANTIAIR category with HitEverything.
    -- Verify that each weapon can actually fire from land onto land.
    local LandOwner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    local ground = {}
    local function dualRole(id)
        if ground[id] ~= nil then return ground[id] end
        ground[id] = false
        for _, mod in (__active_mods or {}) do
            if mod.uid == '6b59d216-57bd-4332-ab08-323a0e459e04' and mod.enabled ~= false then
                local bp = __blueprints[id]
                for _, w in (bp and bp.Weapon or {}) do
                    local caps = w.FireTargetLayerCapsTable and w.FireTargetLayerCapsTable.Land
                    local allow = w.TargetRestrictOnlyAllow
                    if w.WeaponCategory == 'Anti Air' and (w.Damage or 0) > 0
                        and not w.DummyWeapon and not w.ManualFire and not w.FireOnDeath
                        and w.CannotAttackGround == false and caps and string.find('|'..caps..'|', '|Land|', 1, true)
                        and (not allow or allow == '' or allow == 'AIR,LAND,STRUCTURE')
                        and not string.find(w.TargetRestrictDisallow or '', 'LAND', 1, true) then
                        ground[id] = true
                        break
                    end
                end
                break
            end
        end
        return ground[id]
    end

    NemesisDualRole = dualRole
    local aa = M28UnitInfo.refCategoryMAA * categories.TECH1
    local obsidian = categories.ual0202
    local land = M28UnitInfo.refCategoryLandFactory
    local function hasTwoOtherLines(brain, factory)
        local count = 0
        for _, other in brain:GetListOfUnits(land, false, true) do
            if other ~= factory and M28UnitInfo.IsUnitValid(other) and other:GetFractionComplete() == 1
                and not other:IsUnitState('Upgrading') and not other:IsPaused() then
                count = count + 1
                if count == 2 then return true end
            end
        end
        return false
    end

    local choose = GetBlueprintToBuildForLandFactory
    GetBlueprintToBuildForLandFactory = function(brain, factory)
        -- Keep a small escort as the scout request can repeat every cycle.
        local bp, upgrade = choose(brain, factory)
        if bp=='ual0101' and not upgrade and brain.NemesisAI and brain.NemesisPass and brain.NemesisCloseFront
            and not brain.Human and not brain.M28Easy and not brain.NemesisFallback and not brain.NemesisSeaUntil
            and not factory[refsFactoryNextBlueprintOverride] and LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer)==brain then
            local escorts=brain:GetCurrentUnits(aa)
            local desired=math.min(10,3+math.floor(escorts/2))
            local army=brain:GetArmyIndex()
            if brain:GetCurrentUnits(categories.ual0103)<desired and factory:CanBuild('ual0103')
                and not M28UnitInfo.IsUnitRestricted('ual0103',army) then bp='ual0103'
            elseif dualRole('ual0104') and factory:CanBuild('ual0104') and not M28UnitInfo.IsUnitRestricted('ual0104',army) then
                -- This scout replacement also supplies the escort. Let
                -- the HQ build its T2 engineers and Obsidians as usual.
                brain.NemesisThistle=true
                bp='ual0104'
            end
        end
        if not brain.NemesisCloseFront or not brain.NemesisAI or brain.Human or brain.M28Easy
            or upgrade or not bp or factory[refsFactoryNextBlueprintOverride] or brain.NemesisFallback
            or brain.NemesisSeaUntil or brain[M28Overseer.refbCloseToUnitCap]
            or not ScenarioInfo.Options or ScenarioInfo.Options.Victory ~= 'eradication'
            or not EntityCategoryContains(categories.AEON, factory.UnitId)
            or LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) ~= brain
            or not dualRole('ual0104') then return bp, upgrade end
        local enemies = M28Team.tTeamData[brain.M28Team][M28Team.subreftoEnemyBrains]
        local now = GetGameTimeSeconds()
        if not enemies or table.getn(enemies) < 3 or now >= 1150 then return bp, upgrade end
        local army = brain:GetArmyIndex()
        -- Stagger the first land HQ behind an active gun enhancement.
        -- Use a home factory, leaving two production lines running.
        local line=brain.NemesisPass
        if line and line.goal and brain.NemesisSeeker and now>=250 and now<580 then
            -- Give the first factory a head start between orders, never
            -- interrupt a unit or take the last two lines offline.
            if factory.UnitId=='uab0101' and now>=(brain.NemesisFlakHQAfter or 0) and now>=(line.boost or 0)
                and (brain.NemesisGunReady or now>=(line.gunDue or 330))
                and (now>=295 or (M28UnitInfo.GetUnitLifetimeCount(factory)==1
                    and brain:GetEconomyStored('MASS')>=15 and brain:GetEconomyStored('ENERGY')>=1100))
                and brain[M28Economy.refiOurHighestLandFactoryTech]==1
                and brain:GetCurrentUnits(land)>=3 and brain:GetCurrentUnits(M28UnitInfo.refCategoryMex)>=5
                and brain:GetEconomyStored('ENERGY')>=480
                and M28Utilities.GetDistanceBetweenPositions(factory:GetPosition(),M28Map.GetPlayerStartPosition(brain))<55
                and not M28Team.DoesBrainHaveActiveHQUpgradesOfCategory(brain,land*categories.TECH1)
                and factory:CanBuild('uab0201') and not M28UnitInfo.IsUnitRestricted('uab0201',army)
                and not M28UnitInfo.IsUnitRestricted('ual0208',army) and hasTwoOtherLines(brain,factory) then
                brain.NemesisFlakHQAfter=now+56
                return 'uab0201',false
            end
            if now>=295 and factory.UnitId=='uab0201' and (factory[refiTotalBuildCount] or 0)<2
                and brain:GetCurrentUnits(categories.ual0208)<2 and not line.covered and now>=(line.builderDue or 0)
                and factory:CanBuild('ual0208') and not M28UnitInfo.IsUnitRestricted('ual0208',army) then
                brain.NemesisFirstWorker=true
                line.builderDue=now+8
                return 'ual0208',false
            end
        end
        -- The two combat lines share a quota. Preserve the Thistles
        -- needed for the outpost and leave upgrades and engineers alone.
        local function siegePair()
            local built=brain.M28LifetimeUnitCount
            local guns=built and built.ual0103 or brain:GetCurrentUnits(categories.ual0103)
            local screens=built and built.ual0201 or brain:GetCurrentUnits(categories.ual0201)
            if guns>screens and factory:CanBuild('ual0201') and not M28UnitInfo.IsUnitRestricted('ual0201',army) then
                return 'ual0201'
            end
            return 'ual0103'
        end
        if bp=='ual0103' and line and line.goal and brain.NemesisSeeker and now<770
            and factory.UnitId=='uab0101' then return siegePair(),false end
        if factory.UnitId == 'uab0101' and (bp == 'ual0201' or bp == 'ual0104') then
            -- Leave two production lines running while one upgrades.
            if brain.NemesisThistle and (not brain.NemesisSeeker or brain.NemesisGunReady or now > 455) and now >= (brain.NemesisFlakHQAfter or 205) and brain:GetCurrentUnits(aa) >= 6
                and brain:GetEconomyStored('MASS') >= 70 and brain:GetEconomyStoredRatio('ENERGY') >= 0.4
                and brain:GetCurrentUnits(land) >= 3 and brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) >= 6
                and brain[M28Economy.refiOurHighestLandFactoryTech] == 1
                and not M28Team.DoesBrainHaveActiveHQUpgradesOfCategory(brain, land * categories.TECH1)
                and not M28UnitInfo.IsUnitRestricted('ual0202', army)
                and factory:CanBuild('uab0201') and not M28UnitInfo.IsUnitRestricted('uab0201', army)
                and hasTwoOtherLines(brain, factory) then
                brain.NemesisFlakHQAfter = now + 60
                return 'uab0201', false
            end
            -- Maintain a small siege section, leaving escorts and the HQ upgrade intact.
            if line and line.bombard and now>=310 and now<line.bombard.stop and brain.NemesisSeeker
                and brain:GetCurrentUnits(aa)>=3 and brain:GetCurrentUnits(categories.ual0103)<9
                and factory:CanBuild('ual0103') and not M28UnitInfo.IsUnitRestricted('ual0103',army) then
                return siegePair(),false
            end
            if bp == 'ual0201' and now < 1000 and brain:GetCurrentUnits(aa) < 85
                and factory:CanBuild('ual0104') and not M28UnitInfo.IsUnitRestricted('ual0104', army) then
                brain.NemesisThistle = true
                brain.NemesisSeeker = dualRole('uab2104') and not M28UnitInfo.IsUnitRestricted('uab2104', army)
                return 'ual0104', false
            end
        elseif brain.NemesisThistle and EntityCategoryContains(categories.TECH2, factory.UnitId)
            and not EntityCategoryContains(categories.STRUCTURE + categories.SCOUT, bp)
            and (not EntityCategoryContains(categories.ENGINEER, bp)
                or (bp == 'ual0208' and brain:GetCurrentUnits(categories.ual0208) >= 2))
            and (bp == 'ual0205' or brain:GetCurrentUnits(obsidian) < 12) and factory:CanBuild('ual0202')
            and not M28UnitInfo.IsUnitRestricted('ual0202', army) then
            -- A new HQ needs a builder before it starts the Obsidian group.
            -- Keep the normal replacement logic after that first engineer.
            if factory.UnitId == 'uab0201' and now < 690 and not brain.NemesisFirstWorker
                and (not brain.M28LifetimeUnitCount or (brain.M28LifetimeUnitCount.ual0208 or 0) == 0)
                and brain:GetCurrentUnits(categories.ual0208) == 0 and not M28UnitInfo.IsUnitRestricted('ual0208', army)
                and factory:CanBuild('ual0208') then
                brain.NemesisFirstWorker = true
                return 'ual0208', false
            end
            return 'ual0202', false
        end
        return bp, upgrade
    end

    -- Switch the short Aeon land front over to Obsidian production.
    -- Start converting surplus lines while the HQ is still producing.
    -- The normal factory dispatcher resolves the support upgrade again.
    local dispatch=DetermineWhatToBuild
    DetermineWhatToBuild=function(brain,factory)
        local line=brain.NemesisPass
        if not line or not line.goal or not brain.NemesisAI or not brain.NemesisSeeker or not brain.NemesisCloseFront
            or brain.Human or brain.M28Easy or brain.NemesisFallback or brain.NemesisSeaUntil
            or not (M28Orders.bDontConsiderCombinedArmy or factory.M28Active)
            or brain.M28Team==nil or M28Overseer.bPacifistModeActive or M28Overseer.bNoRushActive
            or not EntityCategoryContains(categories.FACTORY*categories.STRUCTURE*categories.AEON,factory.UnitId)
            or factory:GetAIBrain()~=brain or LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer)~=brain then
            return dispatch(brain,factory)
        end
        local now=GetGameTimeSeconds()
        if now<475 then return dispatch(brain,factory) end
        local army=brain:GetArmyIndex()
        local function legal(bp)
            return factory:CanBuild(bp) and not M28UnitInfo.IsUnitRestricted(bp,army)
        end
        if not EntityCategoryContains(land,factory.UnitId) then
            -- Air factories can queue T1 engineers too. Do not let that
            -- bypass the switch or start a competing air HQ upgrade.
            local bp,upgrade=dispatch(brain,factory)
            if now>=575 and bp and not upgrade and EntityCategoryContains(categories.MOBILE*categories.TECH1,bp) then
                if EntityCategoryContains(categories.ENGINEER,bp) and brain:GetCurrentUnits(categories.ual0208)<2
                    and legal('ual0208') then return 'ual0208',false end
                return nil,false
            end
            return bp,upgrade
        end
        if factory.UnitId=='uab0101' then
            -- A support upgrade can last well over a minute during
            -- a stall. Serialize actual builds, not just order times.
            if now>=(line.nextSupport or 0) and legal('zab9501') then
                local busy=false
                for _,other in brain:GetListOfUnits(land,false,true) do
                    if other~=factory and M28UnitInfo.IsUnitValid(other) and other:IsUnitState('Upgrading') then
                        busy=true
                        break
                    end
                end
                local mass=brain:GetEconomyStored('MASS')
                local power=brain:GetEconomyStored('ENERGY')
                -- Keep two tank lines running. Budget the third conversion
                -- behind the first battery until the mass stall clears.
                if now<735 and mass<440 and brain:GetCurrentUnits(land*categories.TECH2)>=2
                    and brain:GetCurrentUnits(categories.uab2301)<4 then busy=true end
                if not busy and power>=800 and ((now<575 and mass>=100 and hasTwoOtherLines(brain,factory))
                    or (now>=575 and (mass>=55 or (mass>=20 and brain:GetEconomyTrend('MASS')>=0)))) then
                    line.nextSupport=now+45
                    return 'zab9501',false
                end
                line.nextSupport=now+3
            end
            if now>=575 then
                if not legal('zab9501') and legal('uab0201')
                    and (brain[M28Economy.refiOurHighestLandFactoryTech] or 1)<2
                    and not M28Team.DoesBrainHaveActiveHQUpgradesOfCategory(brain,land*categories.TECH1)
                    and now>=(line.nextHQ or 0) then
                    line.nextHQ=now+15
                    return 'uab0201',false
                end
                -- Waiting for a support upgrade is intentional. Renew
                -- the owner's scrap cooldown for one decision cycle so
                -- the idle-factory check cannot destroy the waiting line.
                -- Never wrap Kill or block combat damage / reclaim.
                if legal('zab9501') or legal('uab0201') then
                    brain[refiTimeLastDestroyedFactoryForMass]=now
                end
                return nil,false
            end
            return dispatch(brain,factory)
        end
        local bp,enhancement=dispatch(brain,factory)
        if now<575 or enhancement or (bp and EntityCategoryContains(categories.STRUCTURE,bp)) then return bp,enhancement end
        local t1=bp and EntityCategoryContains(categories.TECH1,bp)
        if brain[M28Overseer.refbCloseToUnitCap] then
            if t1 then return nil,false end
            return bp,enhancement
        end
        if bp and EntityCategoryContains(categories.ENGINEER,bp) and not t1 then return bp,enhancement end
        if (t1 and EntityCategoryContains(categories.ENGINEER,bp) or brain:GetCurrentUnits(categories.ual0208)<2)
            and brain:GetCurrentUnits(categories.ual0208)<3 and legal('ual0208') then return 'ual0208',false end
        if (t1 or ((factory.UnitId=='uab0201' or factory.UnitId=='zab9501') and now<1150))
            and legal('ual0202') then return 'ual0202',false end
        if t1 then return nil,false end
        return bp,enhancement
    end
end

do
    local select=DetermineWhatToBuild
    DetermineWhatToBuild=function(brain,factory)
        local bp,enhance=select(brain,factory)
        if bp and not enhance and brain.NemesisPass and brain.NemesisAI and __blueprints[bp]
            and EntityCategoryContains(categories.FACTORY,bp) and M28Orders.NemesisHoldTech3(factory,bp) then
            if factory:CanBuild('ual0202') and not M28UnitInfo.IsUnitRestricted('ual0202',brain:GetArmyIndex()) then
                return 'ual0202',false
            end
            return nil,false
        end
        return bp,enhance
    end
end

-- A shielded tank still has to close to 20. Task some of the same
-- production capacity with breaking static positions from behind it.
do
    local choose = DetermineWhatToBuild
    local LandOwner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    DetermineWhatToBuild = function(brain, factory)
        local bp, upgrade = choose(brain, factory)
        if bp ~= 'ual0202' or upgrade or not brain.NemesisPass or not brain.NemesisAI
            or not brain.NemesisCloseFront or not brain.NemesisSeeker or brain.Human or brain.M28Easy
            or brain.NemesisFallback or brain.NemesisSeaUntil or M28Map.bIsCampaignMap
            or M28Overseer.bPacifistModeActive or M28Overseer.bNoRushActive
            or brain[M28Overseer.refbCloseToUnitCap] or factory[refsFactoryNextBlueprintOverride]
            or not (M28Orders.bDontConsiderCombinedArmy or factory.M28Active)
            or factory:GetAIBrain() ~= brain or GetGameTimeSeconds() > 950
            or LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) ~= brain then return bp, upgrade end
        -- Keep the Obsidian screen while the contested battery is being built or rebuilt.
        local post = brain.NemesisOutpost
        if not post or not post.online or not post.centre or not post.flank
            or string.lower(ScenarioInfo.map or '') ~= '/maps/scmp_015/scmp_015.scmap' then return bp, upgrade end
        local cover = 0
        for _,gun in brain:GetUnitsAroundPoint(categories.uab2104,post.centre,21,'Ally') do
            if M28UnitInfo.IsUnitValid(gun) and gun:GetAIBrain()==brain and gun:GetFractionComplete()==1 then
                cover=cover+1
                if cover==3 then break end
            end
        end
        if cover<3 then return bp, upgrade end
        local tanks = brain:GetCurrentUnits(categories.ual0202)
        local launchers = brain:GetCurrentUnits(categories.ual0111)
        if tanks >= 1 and launchers < math.min(6, tanks + 1) and factory:CanBuild('ual0111')
            and not M28UnitInfo.IsUnitRestricted('ual0111', brain:GetArmyIndex()) then
            return 'ual0111', false
        end
        return bp, upgrade
    end
end

-- A single early transport on an open front. Keep existing utility, air defence and upgrade requests.
do
    local choose = DetermineWhatToBuild
    DetermineWhatToBuild = function(brain, factory)
        local bp, upgrade = choose(brain, factory)
        if upgrade or factory[refsFactoryNextBlueprintOverride]
            or not brain.NemesisAI or GetGameTimeSeconds() >= 600
            or not EntityCategoryContains(M28UnitInfo.refCategoryAirFactory * categories.TECH1, factory.UnitId)
            or factory:GetAIBrain() ~= brain or not (M28Orders.bDontConsiderCombinedArmy or factory.M28Active)
            or (bp and EntityCategoryContains(categories.STRUCTURE + M28UnitInfo.refCategoryEngineer, bp))
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryEngineer * categories.LAND - categories.COMMAND) < 5
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) < 3
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryTransport) > 0
            or M28Conditions.GetLifetimeBuildCount(brain, M28UnitInfo.refCategoryTransport) > 0
            or GetGameTimeSeconds() < (brain.NemesisExpansionRequestUntil or 0)
            or brain:GetEconomyStored('MASS') < 35 or brain:GetEconomyStored('ENERGY') < 900
            or (brain[M28Economy.refiGrossEnergyBaseIncome] or 0) < 16 then return bp, upgrade end
        local team = M28Team.tTeamData[brain.M28Team]
        local wing = M28Team.tAirSubteamData[brain.M28AirSubteam]
        -- Preserve interceptor responses and normal utility/upgrade ownership.
        if not team or not wing or wing[M28Team.refbFarBehindOnAir]
            or ((team[M28Team.refiEnemyAirToGroundThreat] or 0) > 0
                and brain:GetCurrentUnits(M28UnitInfo.refCategoryAirAA) < 2) then return bp, upgrade end
        local sites=M28Air.NemesisExpansionPlan(brain)
        if not sites and (brain:GetEconomyStored('MASS') < 80 or (brain[M28Economy.refiGrossEnergyBaseIncome] or 0)<24
            or not M28Air.NemesisWideFront(brain) or not M28Air.NemesisLongWalk(brain)) then return bp, upgrade end
        local id = GetBlueprintThatCanBuildOfCategory(brain, M28UnitInfo.refCategoryTransport * categories.TECH1, factory)
        if id and factory:CanBuild(id) and not M28UnitInfo.IsUnitRestricted(id, brain:GetArmyIndex()) then
            local now = GetGameTimeSeconds()
            -- One pending request across all factories. Ordinary build count
            -- and the live transport roster prevent duplicates/replacements.
            if sites then
                sites.owner=brain
                sites.expires=now+120
                -- Ground engineers can still contest the close approaches.
                -- Reserve only the long walks while the crew assembles.
                for i=1,3 do
                    if sites[i].walk>=200 then sites[i].state.NemesisLiftUntil=now+105 end
                end
                brain.NemesisLiftOrder=sites
                brain.NemesisLiftUsed=true
                brain.NemesisLiftSites=nil
            end
            brain.NemesisExpansionRequestUntil = now + 120
            wing[M28Team.refiTimeLastTriedBuildingTransport] = now
            return id, false
        end
        return bp, upgrade
    end
end

do
    local cover = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').FighterCover
    local standard = DetermineWhatToBuild
    DetermineWhatToBuild = function(brain, factory)
        local bp, upgrade = standard(brain, factory)
        if not brain.NemesisAI or upgrade or not bp or factory[refsFactoryNextBlueprintOverride]
            or factory:GetAIBrain() ~= brain or not (M28Orders.bDontConsiderCombinedArmy or factory.M28Active)
            or not EntityCategoryContains(categories.TECH1 * categories.FACTORY, factory.UnitId)
            or EntityCategoryContains(categories.STRUCTURE + categories.ENGINEER + categories.TRANSPORTATION + categories.SCOUT, bp)
            or factory:GetHealth() < factory:GetMaxHealth() * 0.88 then return bp, upgrade end
        local plan = cover(brain,M28Team,M28Map,M28Overseer,M28UnitInfo,M28Utilities)
        if not plan or not plan.acu then return bp, upgrade end
        local want
        if EntityCategoryContains(M28UnitInfo.refCategoryAirFactory,factory.UnitId) then
            -- Rally a strike reserve only for a sighted, reachable opportunity.
            -- One factory pass at a time, preserving upgrades and utility builds.
            local goal = plan.goal
            if not plan.risk and GetGameTimeSeconds() >= 270
                and brain:GetCurrentUnits(M28UnitInfo.refCategoryAirFactory) >= 2
                and brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) >= 6
                and brain:GetEconomyStored('MASS') >= 180 and brain:GetEconomyStoredRatio('ENERGY') >= 0.5 then
                local army = brain:GetArmyIndex()
                for _, target in brain:GetUnitsAroundPoint(categories.COMMAND,factory:GetPosition(),420,'Enemy') do
                    local blip = not IsDestroyed(target) and target:GetBlip(army)
                    if blip and not IsDestroyed(blip) and blip:IsSeenNow(army) and not blip:IsKnownFake(army)
                        and M28UnitInfo.IsUnitValid(target) and target:GetCurrentLayer() == 'Land'
                        and not target:IsUnitState('Attached') and not target.MyShield then
                        goal = 22
                        break
                    end
                end
            end
            if brain:GetCurrentUnits(M28UnitInfo.refCategoryAirAA) < goal then
                want = M28UnitInfo.refCategoryAirAA * categories.TECH1 - categories.SCOUT - categories.TRANSPORTATION
            end
        elseif plan.risk and EntityCategoryContains(M28UnitInfo.refCategoryLandFactory,factory.UnitId)
            and brain:GetCurrentUnits(M28UnitInfo.refCategoryMAA) < (plan.outnumbered and (plan.alert and 10 or 6) or (plan.alert and 5 or 3))
            and brain:GetCurrentUnits(M28UnitInfo.refCategoryEngineer * categories.LAND - categories.COMMAND) >= 5
            and M28Utilities.GetDistanceBetweenPositions(plan.point,factory:GetPosition()) < 80 then
            want = M28UnitInfo.refCategoryMAA * categories.TECH1
        end
        if want and not EntityCategoryContains(want,bp) then
            local id = GetBlueprintThatCanBuildOfCategory(brain,want,factory)
            if id and factory:CanBuild(id) and not M28UnitInfo.IsUnitRestricted(id,brain:GetArmyIndex()) then
                return id, false
            end
        end
        return bp, upgrade
    end
end

-- A solo land army with room to deploy can keep Medusas behind its
-- Mantis screen. Count surviving escorts so a rout restarts tank production.
do
    local owner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    local choose = DetermineWhatToBuild
    DetermineWhatToBuild = function(brain, factory)
        local id, upgrade = choose(brain, factory)
        if upgrade or (id ~= 'url0107' and id ~= 'brl0110' and id ~= 'url0101') or factory[refsFactoryNextBlueprintOverride]
            or not brain.NemesisAI or brain.NemesisCloseFront ~= false or brain.NemesisFallback
            or brain.NemesisSeaUntil or brain.NemesisPersonality ~= 'nemesisai' then return id, upgrade end
        local now = GetGameTimeSeconds()
        if now < 180 or now >= 900 or not brain[M28Map.refbCanPathToEnemyBaseWithLand]
            or owner(brain.M28Team, M28Team, M28Map, M28Overseer) ~= brain then return id, upgrade end
        -- Replace a surplus scout after the opening if the expansion crew
        -- is depleted. Share the timer so adjacent factories stay on combat duty.
        if id == 'url0101' then
            if factory.UnitId == 'urb0101' and now >= 540 and now >= (brain.NemesisCrewTime or 0)
                and brain:GetCurrentUnits(categories.url0101) >= 10
                and brain:GetCurrentUnits(categories.url0105) + brain:GetCurrentUnits(categories.url0208) < 8
                and brain:GetCurrentUnits(categories.url0107) >= 14
                and factory:CanBuild('url0105') and not M28UnitInfo.IsUnitRestricted('url0105',brain:GetArmyIndex()) then
                brain.NemesisCrewTime = now + 15
                return 'url0105', false
            end
            return id, upgrade
        end
        if now >= 780 or not categories.url0103 or not factory:CanBuild('url0103') then return id, upgrade end
        local screen = brain:GetCurrentUnits(M28UnitInfo.refCategoryMobileDFLand - M28UnitInfo.refCategoryLightAttackBot)
        local army = brain:GetArmyIndex()
        if screen >= 3 and brain:GetCurrentUnits(categories.url0103) < screen
            and not M28UnitInfo.IsUnitRestricted('url0103', army) then return 'url0103', false end
        -- The optional Hydra costs more mass and moves slower than a Mantis.
        if id == 'brl0110' and factory:CanBuild('url0107')
            and not M28UnitInfo.IsUnitRestricted('url0107', army) then return 'url0107', false end
        return id, upgrade
    end
end
