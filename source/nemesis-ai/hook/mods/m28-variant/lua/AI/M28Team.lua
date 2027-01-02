
do
    -- A scout can cross a silo between engineer reviews. Use the existing
    -- detection callback and require the observer's own live blip.
    local detected = ConsiderAssigningUnitToZoneForBrain
    ConsiderAssigningUnitToZoneForBrain = function(brain,u)
        if brain and brain.NemesisAI and not brain.Human and not brain.NemesisFallback
            and brain.NemesisPersonality=='nemesisai' and not brain.NemesisRetired and not brain.M28IsDefeated
            and not M28Map.bIsCampaignMap and u and not IsDestroyed(u)
            and EntityCategoryContains(M28UnitInfo.refCategorySMD + M28UnitInfo.refCategorySML,u.UnitId) then
            M28Conditions.NemesisSighting(brain,u,GetGameTimeSeconds())
        end
        return detected(brain,u)
    end
end

do
    -- Check the full roster once. A free-for-all or a shared army needs
    -- its usual opening even when two opposing starts are nearby.
    local function facingTeam(players, enemies)
        for index in players do
            if index ~= 1 then return false end
        end
        local first = enemies[1]
        if not first or not enemies[2] or enemies[3] == enemies[2] then return false end
        local army = first:GetArmyIndex()
        for index, enemy in enemies do
            if index ~= 1 then
                if index ~= 2 and index ~= 3 then return false end
                local other = enemy:GetArmyIndex()
                if army == other or not IsAlly(army, other) then return false end
                if index == 3 and not IsAlly(enemies[2]:GetArmyIndex(), other) then return false end
            end
        end
        return true
    end

    -- This is the existing start-of-game strategy thread. On a reachable
    -- land front a lone adaptive player cannot trade its only factory for
    -- one early bomber. Keep explicit Air, Navy and other styles intact.
    local choose = ConsiderSpecialStrategyAssignment
    ConsiderSpecialStrategyAssignment = function(team)
        choose(team)
        local data = tTeamData[team]
        if not data or M28Map.bIsCampaignMap or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive then return end
        local players = data[subreftoFriendlyHumanAndAIBrains]
        if not players or not players[1] or players[2] or table.getn(data[subreftoEnemyBrains]) < 2 then return end
        local brain = players[1]
        if not brain.NemesisAI or brain.NemesisPersonality ~= 'nemesisai' or brain.Human
            or not brain[M28Map.refbCanPathToEnemyBaseWithLand]
            or M28UnitInfo.IsUnitRestricted('ueb0101', brain:GetArmyIndex()) then return end
        -- Measure both playable axes. On a long map even nearby rivals
        -- can have a large, open flank that needs the normal expansion plan.
        local area = M28Map.rMapPlayableArea
        local width = area and area[3] - area[1] or ScenarioInfo.size[1]
        local depth = area and area[4] - area[2] or ScenarioInfo.size[2]
        local compact = width > 0 and depth > 0 and math.max(width, depth) <= 512
        local nearest = brain[M28Overseer.refiDistanceToNearestEnemyBase]
        brain.NemesisCloseFront = compact and (nearest or 9999) < 180
        -- Check distance independently of map size. On open fronts
        -- builders can reach more deposits before the first attack.
        local enemies = data[subreftoEnemyBrains]
        -- With a third opponent, keep both escorts unless the nearest
        -- enemy also has a long approach. Unknown distances keep the screen.
        brain.NemesisOutnumbered = not brain.M28Easy and facingTeam(players, enemies)
        local clearance = enemies[3] and 300 or 180
        local room = math.min(width, depth) > 256 and (nearest or 0) >= clearance
        brain.NemesisExpansionQueue = room and brain.NemesisOutnumbered
        -- Aeon lost outer mex after dropping the second escort on
        -- water-dominated 1v3 fronts. Preserve the existing queue there.
        if brain.NemesisExpansionQueue and enemies[3] and brain:GetFactionIndex() == M28UnitInfo.refFactionAeon
            and brain:GetMapWaterRatio() > 0.5 then
            brain.NemesisExpansionQueue = false
        end
        brain.NemesisOpeningEscort = brain.NemesisExpansionQueue and enemies[3] and 3
        if not compact then return end
        brain[M28Overseer.refbFirstBomber] = false
        local land, rush = M28Overseer.refbPrioritiseLand, M28Overseer.refbPrioritiseLowTech
        local oldLand, oldRush = brain[land], brain[rush]
        brain[land], brain[rush] = true, true
        -- Release the opening bias once initial land production is established.
        WaitTicks(1500)
        if not brain:IsDefeated() then brain[land], brain[rush] = oldLand, oldRush end
    end
end

-- Defeat settlement is the sole caller. A living army keeps its entire reserve.
-- Debit first. Remastered credits the recipient on the next economy tick.
do
    local inherited=GiveAllResourcesToAllies
    local pending, atTick = {}, -1
    local function room(b,key,stat)
        local capacity=b:GetArmyStat(stat,0).Value
        local committed=pending[b]
        return math.max(0,capacity-b:GetEconomyStored(key)-(committed and committed[key] or 0))
    end
    local function distribute(donor, roster, key, stat)
        local available=donor:GetEconomyStored(key)
        for _,slot in roster do
            if available<=0 then return end
            local recipient,capacity=nil,0
            for _,ally in roster do
                if ally~=donor and not ally.M28IsDefeated and not (ally.IsDefeated and ally:IsDefeated())
                    and (ally.M28AI or ScenarioInfo.Options.M28Teammate==1) then
                    local space=room(ally,key,stat)
                    if space>capacity then recipient,capacity=ally,space end
                end
            end
            if not recipient then return end
            local take=math.min(available,capacity)
            local paid=donor:TakeResource(key,take)
            if not paid or paid<=0 then return end
            recipient:GiveResource(key,paid)
            pending[recipient]=pending[recipient] or {}
            pending[recipient][key]=(pending[recipient][key] or 0)+paid
            if paid<take or paid>=available then return end
            available=math.min(available-paid,donor:GetEconomyStored(key))
        end
    end
    GiveAllResourcesToAllies=function(donor)
        if not donor.NemesisAI or donor.Human then return inherited(donor) end
        if not donor.M28IsDefeated then return end
        local data=tTeamData[donor.M28Team]
        local allies=data and data[subreftoFriendlyHumanAndAIBrains]
        if not allies then return end
        local tick=GetGameTick()
        if tick~=atTick then atTick,pending=tick,{} end
        distribute(donor,allies,'MASS','Economy_MaxStorage_Mass')
        distribute(donor,allies,'ENERGY','Economy_MaxStorage_Energy')
    end
end

-- A shore crossing can combine a new plateau with an old zone for
-- a Nemesis engineer. Reconcile only an invalid pair, using the observing
-- team's recorded position so this cannot expose a hidden unit.
do
    local register = AddUnitToLandZoneForBrain
    AddUnitToLandZoneForBrain = function(brain, unit, plateau, zone, air)
        if plateau and plateau > 0 and not M28Map.NemesisZoneTeam(brain.M28Team,plateau,zone) then
            if not M28UnitInfo.IsUnitValid(unit) or IsDestroyed(unit) then return end
            local owner = unit:GetAIBrain()
            if brain.NemesisAI or (not air and owner and owner.NemesisAI) then
                local known = unit[M28UnitInfo.reftLastKnownPositionByTeam]
                local pos = known and known[brain.M28Team]
                if not pos and owner == brain then pos = unit:GetPosition() end
                if not pos then
                    if not brain.NemesisAI then return register(brain,unit,plateau,zone,air) end
                    return
                end
                local p,z = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(pos)
                if not M28Map.NemesisZoneTeam(brain.M28Team,p,z) then return end
                if air and p == 0 then
                    local now = GetGameTimeSeconds()
                    if now - (unit.BackupZoneAssignmentTime or -1) >= 1 then
                        unit.BackupZoneAssignmentTime = now
                        return AddUnitToWaterZoneForBrain(brain,unit,z,true)
                    end
                    return
                end
                if not air and p ~= plateau then return end
                plateau,zone = p,z
            end
        end
        return register(brain, unit, plateau, zone, air)
    end
end

-- Eradication keeps the army alive after the commander and its storage
-- disappear. Sample ratios and capacity from the same contributing armies.
do
    local inherited = rawget(getfenv(1), 'TeamEconomyRefresh')

    local function sample(data, players, includeHumans)
        local grossE, grossM, netE, netM = 0, 0, 0, 0
        local storesE, storesM, ratioE, ratioM = 0, 0, 0, 0
        local countE, countM, lowest = 0, 0, 100
        local storage = M28UnitInfo.refCategoryEnergyStorage + M28UnitInfo.refCategoryParagon + M28UnitInfo.refCategoryQuantumOptics
        for _, brain in players do
            if not brain.M28IsDefeated and (includeHumans or brain.BrainType == 'AI') then
                grossE = grossE + (brain[M28Economy.refiGrossEnergyBaseIncome] or 0)
                grossM = grossM + (brain[M28Economy.refiGrossMassBaseIncome] or 0)
                netE = netE + (brain[M28Economy.refiNetEnergyBaseIncome] or 0)
                netM = netM + (brain[M28Economy.refiNetMassBaseIncome] or 0)
                local energy, mass = brain:GetEconomyStored('ENERGY'), brain:GetEconomyStored('MASS')
                if energy > 0 then
                    storesE, countE = storesE + energy, countE + 1
                    ratioE = ratioE + brain:GetEconomyStoredRatio('ENERGY')
                end
                if mass > 0 then
                    storesM, countM = storesM + mass, countM + 1
                    ratioM = ratioM + brain:GetEconomyStoredRatio('MASS')
                end
                lowest = math.min(lowest, brain:GetCurrentUnits(storage))
            end
        end
        data[subrefiTeamGrossEnergy], data[subrefiTeamGrossMass] = grossE, grossM
        data[subrefiTeamNetEnergy], data[subrefiTeamNetMass] = netE, netM
        data[subrefiTeamEnergyStored], data[subrefiTeamMassStored] = storesE, storesM
        data[subrefiTeamAverageEnergyPercentStored] = ratioE / math.max(1,countE)
        data[subrefiTeamAverageMassPercentStored] = ratioM / math.max(1,countM)
        data[subrefiLowestEnergyStorageCount] = lowest

        if ratioM >= 0.9 * math.max(1,countM) and storesM < 200 then
            local capacity = 0
            for _, brain in players do
                if not brain.M28IsDefeated and (includeHumans or brain.BrainType == 'AI')
                    and brain:GetEconomyStored('MASS') > 0 then
                    capacity = capacity + M28Economy.GetMassStorageMaximum(brain,true)
                end
            end
            -- A tiny full bank cannot finance normal overflow spending.
            -- Keep reclaim orders and the existing small-bank estimates.
            if capacity < 200 then
                data[subrefiTeamAverageMassPercentStored] = netM < 0 and 0.2 or 0.5
            end
        end
    end

    TeamEconomyRefresh = function(team)
        local data = tTeamData[team]
        local players = data and data[subreftoFriendlyActiveM28Brains]
        local active, hasAI, nemesis = false, false, false
        for _, brain in players or {} do
            if not brain.M28IsDefeated then
                active = true
                if brain.BrainType == 'AI' then hasAI = true end
                if brain.NemesisAI then nemesis = true end
            end
        end
        if not active then return end
        if not nemesis and inherited then return inherited(team) end
        if not M28Map.bMapLandSetupComplete or not M28Map.bWaterZoneInitialCreation
            or not data[subrefiActiveM28BrainCount] or not data[subreftiPrevTeamNetMass] then return end
        M28Profiler.FunctionProfiler('TeamEconomyRefresh', M28Profiler.refProfilerStart)
        sample(data,players,M28Orders.bDontConsiderCombinedArmy or not hasAI)
        local energy = data[subrefiTeamAverageEnergyPercentStored]
        if energy <= 0.05 and (GetGameTimeSeconds() >= 120 or energy <= 0.001) then
            data[subrefbTeamIsStallingEnergy] = true
        end
        if data[subrefiTeamAverageMassPercentStored] == 0 and data[subrefiTeamMassStored] < data[subrefiActiveM28BrainCount]*25 then
            if not data[subrefbTeamIsStallingMass] then data[subrefbStallingMassFlaggedFromTeamEconomy] = true end
            data[subrefbTeamIsStallingMass] = true
            data[refiTimeOfLastMassStall] = GetGameTimeSeconds()
        end
        local history = data[subreftiPrevTeamNetMass]
        for i = 5, 2, -1 do history[i] = history[i-1] or 0 end
        history[1] = data[subrefiTeamNetMass]
        ForkThread(ConsiderGettingUpgrades,team)
        ForkThread(M28Economy.ManageEnergyStalls,team)
        if data[subrefiTeamAverageMassPercentStored] >= 0.9 then
            ForkThread(M28Economy.ManageMassOverflow,team)
        end
        M28Profiler.FunctionProfiler('TeamEconomyRefresh', M28Profiler.refProfilerEnd)
    end
end

-- Team workers may wake up after their original representative dies.
-- Preserve a surviving teammate's controller across the handoff.
function NemesisZoneManager(brain,team)
    if not brain or not brain.NemesisAI then return brain end
    if not brain.M28IsDefeated and not brain.NemesisRetired and not brain:IsDefeated() then return brain end
    local data = tTeamData[team]
    for _, ally in (data and data[subreftoFriendlyActiveM28Brains]) or {} do
        if ally ~= brain and not ally.M28IsDefeated and not ally.NemesisRetired and not ally:IsDefeated() then
            return ally
        end
    end
end
