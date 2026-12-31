
-- Rapid reassignment can leave a blacklist timer watching an empty
-- order. Cancel only that stale check, never the replacement command.
do
    local pending = HaveSameTargetAndNotStartedBuilding
    HaveSameTargetAndNotStartedBuilding = function(unit, action, queue, id, pos)
        if (not pos or not pos[1] or not pos[3]) and M28UnitInfo.IsUnitValid(unit)
            and unit:GetAIBrain().NemesisAI then return false end
        return pending(unit, action, queue, id, pos)
    end
end

-- Separate live Paragons, foundations and unstarted orders. These scans run
-- only for a Paragon decision. Reservations belong to the native order queue.
do
    local owner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    local spacing = 72

    -- In a mixed team a private Nemesis base can still fund its own
    -- project. Never choose projects for an allied M28 or a player.
    local function privateBase(brain, team)
        if M28Map.bIsCampaignMap or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive
            or brain.M28IsDefeated or brain.NemesisRetired then return false end
        local member = false
        for _, ally in team[M28Team.subreftoFriendlyActiveM28Brains] or {} do
            if ally == brain then member = true
            elseif not ally.M28IsDefeated and not ally.NemesisRetired
                and (not ally.NemesisAI or ally.Human or ally.M28Easy) then return false end
        end
        return member
    end

    local function reservedSites(team, builder, retry, firstOnly)
        local sites = {}
        for _, ally in team[M28Team.subreftoFriendlyActiveM28Brains] do
            if not ally.M28IsDefeated and not ally.NemesisRetired then
                for _, structure in ally:GetListOfUnits(categories.xab1401, false, false) do
                    if M28UnitInfo.IsUnitValid(structure) then
                        table.insert(sites,structure:GetPosition())
                        if firstOnly then return sites end
                    end
                end
                for _, worker in ally:GetListOfUnits(categories.ENGINEER, false, true) do
                    for _, order in worker[reftQueuedBuildings] or {} do
                        local pos = order[subrefBuildingLocation]
                        if order[subrefBuildingID] == 'xab1401' and pos and M28UnitInfo.IsUnitValid(worker)
                            and not (retry and worker == builder and pos[1] == retry[1] and pos[3] == retry[3]) then
                            table.insert(sites,pos)
                            if firstOnly then return sites end
                        end
                    end
                end
            end
        end
        return sites
    end

    local function projects(builder, retry)
        if not M28UnitInfo.IsUnitValid(builder) then return end
        local brain = builder:GetAIBrain()
        if not brain or not brain.NemesisAI or not (M28Orders.bDontConsiderCombinedArmy or builder.M28Active)
            or not owner(brain.M28Team, M28Team, M28Map, M28Overseer) then return end
        return reservedSites(M28Team.tTeamData[brain.M28Team], builder, retry)
    end

    -- Reserve part of a thriving large-map economy for the first Paragon.
    -- Use measured per-second production and the loaded blueprint's costs.
    function NemesisParagonBudget(action, data, state, team, engineers)
        -- A 20 km side spans 1,024 map units. Check both playable dimensions.
        local area = M28Map.rMapPlayableArea
        if not area or area[3]-area[1] < 1024 or area[4]-area[2] < 1024
            or state[M28Map.subrefLZbSharedHumanBase] or data[M28Map.subrefbPacifistArea]
            or M28Utilities.bLoudModActive or M28Utilities.bQuietModActive
            or action == refActionBuildSecondPower or action == refActionBuildThirdPower
            or action == refActionBuildTMD or action == refActionBuildSecondTMD
            or action == refActionRepairUnit or action == refActionHasNearbyEnemies
            or action == refActionBuildEmergencyArti then return end
        local now = GetGameTimeSeconds()
        if now < (state.NemesisNextParagon or 0) then return end
        local lead = engineers[table.getn(engineers)]
        if not M28UnitInfo.IsUnitValid(lead) then return end
        local b = lead:GetAIBrain()
        if not b or not b.NemesisAI or b.NemesisFallback or b.Human or b.M28Easy
            or b.NemesisPersonality~='nemesisai' or b:GetFactionIndex()~=M28UnitInfo.refFactionAeon
            or b.M28Team~=team or ArmyBrains[state[M28Map.reftiClosestFriendlyM28BrainIndex]]~=b then return end
        state.NemesisNextParagon = now+5
        -- A brief reclaim spike cannot finance a multi-minute build.
        local mass = 10*math.min(b:GetEconomyIncome('MASS'),b[M28Economy.refiGrossMassBaseIncome] or 0)
        local energy = 10*b:GetEconomyIncome('ENERGY')
        local defense = b.NemesisSMDPlan
        local economy = M28Team.tTeamData[team]
        if mass<250 or energy<11000 or now<(b.NemesisScreenUntil or 0)
            or b[M28Overseer.refbCloseToUnitCap] or b[M28Economy.refbBuiltParagon]
            or state[M28Map.subrefbEnemiesInThisOrAdjacentLZ]
            or (state[M28Map.refiEnemyAirToGroundThreat] or 0)>0
            or economy[M28Team.refbUnableToBuildArtiOrGameEnders]
            or economy[M28Team.subrefbTeamIsStallingMass] or economy[M28Team.subrefbTeamIsStallingEnergy]
            or b:GetEconomyStoredRatio('MASS')<0.25 or b:GetEconomyStoredRatio('ENERGY')<0.5
            or (defense and defense.threat>0 and defense.ready<defense.threat)
            or not privateBase(b,economy) then return end
        if not lead:CanBuild('xab1401') or M28UnitInfo.IsUnitRestricted('xab1401',b:GetArmyIndex())
            or M28UnitInfo.GetUnitFaction(lead)~=M28UnitInfo.refFactionAeon then return end
        for _,u in engineers do
            if not M28UnitInfo.IsUnitValid(u) or u:GetAIBrain()~=b
                or not (M28Orders.bDontConsiderCombinedArmy or u.M28Active) then return end
        end
        local cost = __blueprints.xab1401 and __blueprints.xab1401.Economy
        if not cost then return end
        local freeMass = mass-10*b:GetEconomyRequested('MASS')
        local freePower = energy-10*b:GetEconomyRequested('ENERGY')
        if freeMass<30 or freePower<1500 then return end
        -- Leave slack for demand between economy samples. The allocator
        -- subtracts engineers already assigned to this action.
        local spendMass = math.min(0.45*mass,0.8*freeMass)
        local spendPower = math.min(0.40*energy,0.8*freePower)
        local bp = math.floor(math.min(650,spendMass*cost.BuildTime/cost.BuildCostMass,
            spendPower*cost.BuildTime/cost.BuildCostEnergy))
        local project
        for _,u in b:GetListOfUnits(categories.xab1401,false,true) do
            if M28UnitInfo.IsUnitValid(u) then
                if project or u:GetFractionComplete()>=1 or u:IsPaused() then return end
                project = u
            end
        end
        if project then
            local _,zone = M28Map.GetLandOrWaterZoneData(project:GetPosition(),true,team)
            if zone==state then return bp,project end
            return
        end
        -- Fabrication can consume most of a seemingly large grid.
        if freePower<5500
            or not M28Utilities.IsTableEmpty(economy[M28Team.subreftTeamEngineersBuildingExperimentals])
            or M28Conditions.HaveActiveGameEnderTemplateLogic(state) then return end
        if reservedSites(economy,lead,nil,true)[1] then return end
        return bp
    end

    local function clear(sites, p)
        for _, other in sites do
            local dx,dz = p[1]-other[1],p[3]-other[3]
            if dx*dx + dz*dz < spacing*spacing then return false end
        end
        return true
    end

    -- Check again immediately before both kinds of tracked build. Another
    -- engineer can claim a pad after the template was originally planned.
    function NemesisParagonSite(builder, point)
        local sites = projects(builder, point)
        return not sites or clear(sites, point)
    end

    -- The 24-wide Czar often no longer fits in a mature core. Try
    -- nearby pads on the same plateau, still using the native validator.
    local function czarPad(brain, unit, data, state, radius)
        local now = GetGameTimeSeconds()
        if now < (state.NemesisNextCzarPad or 0) then return end
        state.NemesisNextCzarPad = now+10
        local origin = unit:GetPosition()
        local team = brain.M28Team
        local pl = M28Map.GetPlateauAndLandZoneReferenceFromPosition(origin)
        if not pl or pl <= 0 then return end
        local lands = M28Map.tAllPlateaus[pl][M28Map.subrefPlateauLandZones]
        local limit = math.min(radius or 100,100)
        local size = M28UnitInfo.GetBuildingSize('uaa0310')
        local options = {}
        for _,z in data[M28Map.subrefLZAdjacentLandZones] or {} do
            local area = lands[z]
            local intel = area and area[M28Map.subrefLZTeamData] and area[M28Map.subrefLZTeamData][team]
            if intel and not area[M28Map.subrefbPacifistArea] and not intel[M28Map.subrefLZbSharedHumanBase]
                and not intel[M28Map.subrefbEnemiesInThisOrAdjacentLZ] and not intel[M28Map.subrefbLZWantsDFSupport]
                and (intel[M28Map.refiEnemyAirToGroundThreat] or 0)==0 then
                local pads = GetPotentialBuildLocationsNearLocation(brain,area,pl,z,size,4)
                for _,pos in pads or {} do
                    if M28Utilities.GetDistanceBetweenPositions(origin,pos) <= limit
                        and not IsBuildLocationBlockedByResources(area,size*0.5,pos,true) then
                        table.insert(options,pos)
                    end
                end
            end
        end
        if not options[1] then return end
        local pad = GetBestBuildLocationForTarget(unit,'uaa0310',origin,options,limit,true,false,true)
        if not pad or not brain:CanBuildStructureAt('uaa0310',pad)
            or M28Conditions.IsTargetNearActiveNukeTarget(pad,team,65)
            or NemesisBuilderExposed(brain,pad,48,16,3) then return end
        if unit:CanPathTo(pad) then return pad end
        -- A builder only needs to reach construction range. Pass no skirt
        -- bonus and stay one unit inside the engineer's own build radius.
        local approach = GetLocationToMoveForConstruction(unit,pad,nil,-1,false)
        if approach and unit:CanPathTo(approach)
            and not M28Conditions.IsTargetNearActiveNukeTarget(approach,team,65)
            and not NemesisBuilderExposed(brain,approach,48,16,3) then return pad end
    end

    local locate = GetBlueprintAndLocationToBuild
    GetBlueprintAndLocationToBuild = function(brain, unit, action, category, radius, adjacency,
            origin, queued, neighbour, buildable, cheapest, zone, state, nested, blueprint)
        local id,point = locate(brain,unit,action,category,radius,adjacency,origin,queued,
            neighbour,buildable,cheapest,zone,state,nested,blueprint)
        if not point and id == 'uaa0310' and not nested and not origin and zone and state
            and state[M28Map.subrefLZbCoreBase] and action == refActionBuildAirExperimental
            and brain.NemesisAI and brain[M28Economy.refbBuiltParagon] and unit:GetAIBrain()==brain
            and owner(brain.M28Team,M28Team,M28Map,M28Overseer) then
            point = czarPad(brain,unit,zone,state,radius)
        end
        if id ~= 'xab1401' or not point then return id,point end
        local sites = projects(unit,point)
        if not sites or clear(sites,point) then return id,point end
        if nested or neighbour or blueprint then return nil,nil end
        local pl,cell = M28Map.GetPlateauAndLandZoneReferenceFromPosition(point)
        local data,intel = M28Map.GetLandOrWaterZoneData(point,true,brain.M28Team)
        if not pl or pl <= 0 or not cell or cell <= 0 or not data or not intel
            or intel[M28Map.subrefLZbSharedHumanBase] or intel[M28Map.subrefbDangerousEnemiesInThisLZ]
            or (state and state ~= intel) then return nil,nil end
        local size = M28UnitInfo.GetBuildingSize(id)
        local anchor,limit = origin or unit:GetPosition(), radius or 100
        local options = GetPotentialBuildLocationsNearLocation(brain,data,pl,cell,size,4)
        local eligible = {}
        for _,p in options or {} do
            if clear(sites,p) and M28Utilities.GetDistanceBetweenPositions(anchor,p) <= limit
                and not IsBuildLocationBlockedByResources(data,size*0.5,p,true) then
                table.insert(eligible,p)
            end
        end
        if eligible[1] then
            local spot = GetBestBuildLocationForTarget(unit,id,anchor,eligible,limit,true,false,true)
            if spot and clear(sites,spot) and brain:CanBuildStructureAt(id,spot) and unit:CanPathTo(spot)
                and not M28Conditions.IsTargetNearActiveNukeTarget(spot,brain.M28Team,65)
                and not NemesisBuilderExposed(brain,spot,48,16,3) then return id,spot end
        end
        return nil,nil
    end

    -- Shield templates have fixed pads. Never move a backup out from under
    -- its cover. Let the allocator use the pad for siege if none are safe.
    local start = GETemplateStartBuildingArtiOrGameEnder
    GETemplateStartBuildingArtiOrGameEnder = function(available, byFaction, data, state, plateau, zone,
            team, template, index, aeon, sera, uef, cybran, first)
        local key,pads = M28Map.refiLastGameEnderTemplateCategory,M28Map.subrefGEArtiLocations
        local plan,original = state[key],template[pads]
        local builder = aeon or first
        local sites = plan and original and EntityCategoryContains(plan,'xab1401') and projects(builder)
        local alternative,allowed
        if sites and sites[1] then
            local brain = builder:GetAIBrain()
            allowed = {}
            for _,p in original do
                if clear(sites,p) and brain:CanBuildStructureAt('xab1401',p)
                    and not M28Conditions.IsTargetNearActiveNukeTarget(p,team,65) then table.insert(allowed,p) end
            end
            if allowed[1] then
                template[pads] = allowed
            else
                local id = M28Factory.GetBlueprintThatCanBuildOfCategory(brain,
                    M28UnitInfo.refCategoryExperimentalArti * categories.STRUCTURE, builder,
                    nil,nil,nil,nil,nil,template[M28Map.subrefiMaxArtiSkirtSize])
                if not id or not categories[id] then return false end
                alternative = categories[id]
                state[key] = alternative
            end
        end
        local result = start(available, byFaction, data, state, plateau, zone,
            team, template, index, aeon, sera, uef, cybran, first)
        if alternative and state[key] == alternative then state[key] = plan end
        if allowed and template[pads] == allowed then template[pads] = original end
        return result
    end
end

-- NemesisCapRecovery417: a finite recovery budget, never a power cull loop.
do
    local owner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    local function safe(brain, state, team)
        if not brain or not brain.NemesisAI or brain.Human or brain.M28Easy or brain.NemesisFallback
            or (brain.NemesisScreenUntil or 0) > GetGameTimeSeconds()
            or brain:GetFactionIndex() ~= M28UnitInfo.refFactionAeon or brain.M28Team ~= team
            or owner(team, M28Team, M28Map, M28Overseer) ~= brain
            or not state[M28Map.subrefLZbCoreBase] or state[M28Map.subrefLZbSharedHumanBase]
            or state[M28Map.subrefbDangerousEnemiesInThisLZ] or state[M28Map.subrefbEnemiesInThisOrAdjacentLZ]
            or state[M28Map.subrefbLZWantsDFSupport] or (state[M28Map.refiEnemyAirToGroundThreat] or 0) > 0
            or brain:GetEconomyStoredRatio('ENERGY') < 0.95 or brain:GetEconomyTrend('ENERGY') < 0
            or not M28Utilities.IsTableEmpty(state[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]) then return false end
        local eco = M28Team.tTeamData[team]
        if eco[M28Team.subrefbTeamIsStallingEnergy] then return false end
        for _, paragon in ipairs(brain:GetListOfUnits(M28UnitInfo.refCategoryParagon, false, true)) do
            if M28UnitInfo.IsUnitValid(paragon) and paragon:GetAIBrain() == brain
                and paragon:GetFractionComplete() == 1 and not paragon:IsPaused()
                and paragon:GetHealth() >= paragon:GetMaxHealth() * 0.99
                and not paragon:IsUnitState('Upgrading') then return true end
        end
        return false
    end
    -- An upgrade can be queued behind the reclaim on the next tick.
    -- Stop supervising as soon as another action replaces the head order.
    local function current(worker)
        local orders = worker[M28Orders.reftiLastOrders]
        return orders and orders[1]
    end
    local function reserve(brain)
        local count, power = 0, 0
        for _, unit in ipairs(brain:GetListOfUnits(M28UnitInfo.refCategoryT3Power, false, true)) do
            if M28UnitInfo.IsUnitValid(unit) and unit:GetAIBrain() == brain
                and unit:GetFractionComplete() == 1 and not unit:IsPaused()
                and unit:GetHealth() >= unit:GetMaxHealth() * 0.99 then
                count = count + 1
                power = power + (unit:GetBlueprint().Economy.ProductionPerSecondEnergy or 0)
            end
        end
        -- Retain a real reserve independent of experimental generation.
        return count >= 8 and power >= math.max(20000, brain:GetEconomyRequested('ENERGY') * 12)
    end
    local function isolated(brain, target)
        local pos = target:GetPosition()
        if M28Conditions.IsTargetNearActiveNukeTarget(pos, brain.M28Team, 65) then return false end
        -- A geometric exclusion also protects delayed/missing adjacency caches,
        -- foreign allies and factories still under construction.
        for _, structure in ipairs(brain:GetUnitsAroundPoint(categories.STRUCTURE, pos, 9, 'Ally')) do
            if structure ~= target and M28UnitInfo.IsUnitValid(structure) then return false end
        end
        return M28Utilities.IsTableEmpty(target.AdjacentUnits)
            and M28Utilities.IsTableEmpty(target:GetGuards())
    end
    local function monitor(brain, worker, target, record, state, team)
        local deadline = GetGameTimeSeconds() + 30
        while M28UnitInfo.IsUnitValid(worker) and M28UnitInfo.IsUnitValid(target)
            and not worker:BeenDestroyed() and not target:BeenDestroyed() and current(worker) == record do
            if worker:GetAIBrain() ~= brain or worker[refiAssignedAction] ~= refActionReclaimFriendlyUnit then break end
            if target:GetAIBrain() ~= brain or not safe(brain, state, team) or not reserve(brain)
                or not isolated(brain, target) or worker:GetHealth() < worker:GetMaxHealth() * 0.99
                or GetGameTimeSeconds() >= deadline then
                M28Orders.IssueTrackedClearCommands(worker)
                ClearEngineerTracking(worker)
                break
            end
            WaitSeconds(1)
        end
        brain.NemesisCapBusy417 = nil
    end
    local function eligible(worker,brain)
        return M28UnitInfo.IsUnitValid(worker) and worker:GetAIBrain() == brain
            and (M28Orders.bDontConsiderCombinedArmy or worker.M28Active)
            and EntityCategoryContains(categories.ENGINEER * categories.LAND * (categories.TECH1 + categories.TECH2)
                - categories.COMMAND - categories.SUBCOMMANDER,worker.UnitId)
            and worker:IsIdleState() and not worker:IsPaused() and not worker:IsUnitState('Attached')
            and not worker[refbPrimaryBuilder] and not worker[M28UnitInfo.refbSpecialMicroActive]
            and M28Utilities.IsTableEmpty(worker[reftQueuedBuildings])
            and worker:GetHealth() >= worker:GetMaxHealth() * 0.99
    end
    local function nearby(worker,brain)
        local reach = worker:GetBlueprint().Economy.MaxBuildDistance or 5
        local pos = worker:GetPosition()
        for _, target in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryT1Power,pos,reach+10,'Ally') do
            if M28UnitInfo.IsUnitValid(target) and target:GetAIBrain() == brain
                and target:GetFractionComplete() == 1 and target:GetHealth() >= target:GetMaxHealth() * 0.99
                and not target:IsPaused() and not target:IsUnitState('Upgrading')
                and M28Utilities.IsTableEmpty(target[reftUnitsReclaimingUs])
                and isolated(brain,target) and worker:GetReclaimCosts(target) <= 20
                and (M28Utilities.GetDistanceBetweenPositions(pos,target:GetPosition()) <= reach
                    or worker:CanPathTo(target:GetPosition())) then return target end
        end
    end
    local function recover(priority,state,team,available,assigned)
        local first = available[2][1] or available[1][1]
        local brain = M28UnitInfo.IsUnitValid(first) and first:GetAIBrain()
        local now = GetGameTimeSeconds()
        if not brain or not brain.NemesisAI or brain.NemesisCapBusy417 or now < (brain.NemesisCapAfter417 or 0)
            or (brain.NemesisCapBudget417 or 0) >= 8 or brain:GetFactionIndex() ~= M28UnitInfo.refFactionAeon then return end
        brain.NemesisCapAfter417 = now + 10
        local army = brain:GetArmyIndex()
        local cap,used = GetArmyUnitCap(army),GetArmyUnitCostTotal(army)
        if not cap or cap <= 0 or used < cap - math.min(65,cap*0.04) or used > cap + 1
            or not safe(brain,state,team) or not reserve(brain) then return end
        -- Bound local queries even if the idle pool is large. T2 gets first
        -- choice because the reference T1 generator takes it under six seconds.
        for level=2,1,-1 do
            local pool = available[level]
            for i=1,math.min(3,table.getn(pool)) do
                local worker = pool[i]
                local target = eligible(worker,brain) and nearby(worker,brain)
                if target then
                    local before = current(worker)
                    M28Orders.IssueTrackedReclaim(worker,target,false,'NemCap',false,true)
                    local record = current(worker)
                    if not record or record == before or record[M28Orders.subrefiOrderType] ~= M28Orders.refiOrderIssueReclaim
                        or record[M28Orders.subrefoOrderUnitTarget] ~= target then return end
                    TrackEngineerAction(worker,refActionReclaimFriendlyUnit,false,priority)
                    table.remove(pool,i)
                    table.insert(assigned,worker)
                    brain.NemesisCapBudget417 = (brain.NemesisCapBudget417 or 0) + 1
                    brain.NemesisCapAfter417 = now + 60
                    brain.NemesisCapBusy417 = true
                    ForkThread(monitor,brain,worker,target,record,state,team)
                    return true
                end
            end
        end
    end
    local previous = ConsiderActionToAssign
    ConsiderActionToAssign = function(action, tech, bp, extra, skipDemand, additive, priority,
            data, state, team, plateau, zone, available, assigned, water, faction, noAssist, spare)
        if spare and not water and plateau and plateau > 0 and state[M28Map.subrefLZbCoreBase]
            and available and available[1] and available[2] and available[3] and assigned
            and recover(priority,state,team,available,assigned)
            and not available[1][1] and not available[2][1] and not available[3][1] then return end
        return previous(action, tech, bp, extra, skipDemand, additive, priority,
            data, state, team, plateau, zone, available, assigned, water, faction, noAssist, spare)
    end
end
