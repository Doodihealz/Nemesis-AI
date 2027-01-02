
-- Nemesis strategy, shared by standalone and mixed skirmishes.
do
    local Strategy = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua')
    local LandOwner = Strategy.LandOwner
    -- Adapted from maudlin27/M28AI 79db1754 (v331, CC BY-NC-SA 4.0).
    -- Keep the existing choice of water zone. Use the point in front
    -- of a functioning yard only when it remains in the same pond.
    local originalRally = GetNearestWaterRallyPoint
    GetNearestWaterRallyPoint = function(data, team, pond, zone)
        local mid = originalRally(data, team, pond, zone)
        if not mid or not LandOwner(team, M28Team, M28Map, M28Overseer) then return mid end
        local plateau, id = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(mid)
        if plateau ~= 0 or M28Map.tiPondByWaterZone[id] ~= pond then return mid end
        local area = M28Map.tPondDetails[pond][M28Map.subrefPondWaterZones][id]
        local state = area and area[M28Map.subrefWZTeamData][team]
        local friends = state and state[M28Map.subreftoLZOrWZAlliedUnits]
        if not friends then return mid end
        for _, yard in friends do
            if M28UnitInfo.IsUnitValid(yard) and EntityCategoryContains(M28UnitInfo.refCategoryAllHQFactories * categories.NAVAL, yard.UnitId)
                and yard:GetFractionComplete() == 1 and yard:GetAIBrain().NemesisAI then
                local pos = yard:GetPosition()
                local point = M28Utilities.MoveInDirection(pos,M28Utilities.GetAngleFromAToB(pos,mid),8,true,false,true)
                if point and point[1] and point[3] and M28Conditions.IsLocationInPlayableArea(point)
                    and GetTerrainHeight(point[1],point[3]) < GetSurfaceHeight(point[1],point[3]) then
                    local land, target = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(point)
                    if land == 0 and M28Map.tiPondByWaterZone[target] == pond
                        and not M28Conditions.IsTargetNearActiveNukeTarget(point,team,65) then return point end
                end
            end
        end
        return mid
    end

    -- Share only the current bombardment pass. A screen gets a point just
    -- ahead of its capital ship, and immediately yields on enemy contact.
    local travel = AdvanceWarship
    local capital = categories.NAVAL * categories.EXPERIMENTAL * categories.MOBILE
    local picket = M28UnitInfo.refCategoryFrigate + M28UnitInfo.refCategoryDestroyer
    -- Only replace a generic trip toward the enemy base. Look for an
    -- exposed port in sight, once per owner in this bombardment pass.
    local function PortTarget(data, pond, team, brain)
        local zones = M28Map.tPondDetails[pond][M28Map.subrefPondWaterZones]
        local army = brain:GetArmyIndex()
        local best, score
        for i, entry in data[M28Map.subrefWZOtherWaterZones] or {} do
            if i > 12 then break end
            local area = zones[entry[M28Map.subrefWZAWZRef]]
            local intel = area and area[M28Map.subrefWZTeamData][team]
            if intel and not area[M28Map.subrefbPacifistArea]
                and (intel[M28Map.subrefThreatEnemyStructureTotalMass] or 0) > 0
                and (intel[M28Map.subrefWZThreatEnemyVsSurface] or 0) <= 0
                and (intel[M28Map.subrefWZThreatEnemySubmersible] or 0) <= 0
                and (intel[M28Map.refiEnemyAirToGroundThreat] or 0) <= 0 then
                local checked = 0
                for _, building in intel[M28Map.subrefTEnemyUnits] or {} do
                    checked = checked + 1
                    if checked > 12 then break end
                    if M28UnitInfo.IsUnitValid(building) and EntityCategoryContains(M28UnitInfo.refCategoryStructure, building.UnitId) then
                        local blip = building:GetBlip(army)
                        if blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army)
                            and not M28UnitInfo.IsUnitUnderwater(building) and building:GetFractionComplete() == 1 then
                            local point = building:GetPosition()
                            local rating = (1 + math.min(3, Strategy.Reward(building) / 100))
                                / (1 + building:GetHealth() / 2000 + i * 0.25)
                            if (not score or rating > score) and M28Conditions.IsLocationInPlayableArea(point)
                                and not M28Conditions.IsTargetNearActiveNukeTarget(point, team, 65) then
                                best, score = point, rating
                            end
                        end
                    end
                end
            end
        end
        return best or false
    end

    AdvanceWarship = function(unit, ctx, data, pond, zone, team, target, torpedoes)
        local state = data[M28Map.subrefWZTeamData][team]
        if not torpedoes and target and (ctx.NemesisPickets or 0) < 3
            and EntityCategoryContains(picket, unit.UnitId) and CanAdvanceWarship(unit, team, zone, state)
            and unit:GetAIBrain().NemesisAI and GetGameTimeSeconds() - (unit[M28UnitInfo.refiLastWeaponEvent] or -100) > 6
            and M28Utilities.GetDistanceBetweenPositions(unit:GetPosition(), target) >
                math.max(unit[M28UnitInfo.refiDFRange] or 0, unit[M28UnitInfo.refiIndirectRange] or 0) then
            if ctx.NemesisLead == nil then
                ctx.NemesisLead = false
                if LandOwner(team, M28Team, M28Map, M28Overseer) then
                    local rank = 0
                    for _, ship in state[M28Map.subrefWZTAlliedSurfaceCombatUnits] or {} do
                        if not ship.Dead and (EntityCategoryContains(capital, ship.UnitId)
                            or (ship.BVStarted and math.max(ship[M28UnitInfo.refiDFRange] or 0, ship[M28UnitInfo.refiIndirectRange] or 0) >= 40))
                            and ship:GetAIBrain() == unit:GetAIBrain() and CanAdvanceWarship(ship, team, zone, state)
                            and M28UnitInfo.GetUnitHealthPercent(ship) >= 0.7 then
                            local strength = ship.BVStarted and Strategy.Veteran(ship) or 0
                            if strength > rank or (not ctx.NemesisLead and EntityCategoryContains(capital, ship.UnitId)) then
                                ctx.NemesisLead, rank = ship, strength
                                if not ship.BVStarted or strength >= 3 then break end
                            end
                        end
                    end
                end
            end
            local lead = ctx.NemesisLead
            if lead and lead ~= unit and lead:GetAIBrain() == unit:GetAIBrain() then
                local center = lead:GetPosition()
                local index = (ctx.NemesisPickets or 0) + 1
                local angle = M28Utilities.GetAngleFromAToB(center, target) + (index-2)*32
                local point = M28Utilities.MoveInDirection(center, angle, 22, true, false, true)
                if point and M28Conditions.IsLocationInPlayableArea(point)
                    and not M28Conditions.IsTargetNearActiveNukeTarget(point, team, 65)
                    and CanSailTo(unit:GetPosition(), point, pond) then
                    M28Orders.IssueTrackedAggressiveMove(unit, point, 9, false, 'NavalEscort', false)
                    ctx.NemesisPickets = index
                    return true
                end
            end
        end
        local base = state[M28Map.reftClosestEnemyBase]
        if unit.BVStarted and not torpedoes and base and target and not data[M28Map.subrefbPacifistArea]
            and CanAdvanceWarship(unit, team, zone, state) and unit:GetAIBrain().NemesisAI
            and M28Utilities.GetDistanceBetweenPositions(base, target) < 2
            and GetGameTimeSeconds() - (unit[M28UnitInfo.refiLastWeaponEvent] or -100) > 6
            and (state[M28Map.refiEnemyAirToGroundThreat] or 0) <= 0
            and Strategy.Veteran(unit) > 0 and LandOwner(team, M28Team, M28Map, M28Overseer) then
            local owner, origin = unit:GetAIBrain(), unit:GetPosition()
            local range = math.max(unit[M28UnitInfo.refiDFRange] or 0, unit[M28UnitInfo.refiIndirectRange] or 0)
            if range >= 40 and M28Utilities.GetDistanceBetweenPositions(origin, target) > range then
                ctx.NemesisPorts = ctx.NemesisPorts or {}
                if ctx.NemesisPorts[owner] == nil then ctx.NemesisPorts[owner] = PortTarget(data, pond, team, owner) end
                local port = ctx.NemesisPorts[owner]
                local gap = port and M28Utilities.GetDistanceBetweenPositions(origin, port)
                if gap and gap > range and gap < range + 65 then
                    local bearing = M28Utilities.GetAngleFromAToB(port, origin)
                    local point = M28Utilities.MoveInDirection(port, bearing, range * 0.87, true, false, true)
                    if point and M28Conditions.IsLocationInPlayableArea(point)
                        and not M28Conditions.IsTargetNearActiveNukeTarget(point, team, 65)
                        and CanSailTo(origin, point, pond) then
                        local p, z = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(point)
                        if p == 0 and z == zone then
                            M28Orders.IssueTrackedAggressiveMove(unit, point, 8, false, 'NemPort', false)
                            return true
                        end
                    end
                end
            end
        end
        return travel(unit, ctx, data, pond, zone, team, target, torpedoes)
    end
    -- Land weapons cannot contribute from a permanent deep-water rally.
    -- Let native threat gathering run first, then move prolonged consolidators
    -- to a safe shore. Active crossings keep their order, not a micro flag.
    local unassignedLand = MoveUnassignedLandUnits
    local shorePolicy = import('/mods/nemesis-ai/lua/AI/NemesisExperimental.lua')
    local shoreHulls = categories.LAND * categories.EXPERIMENTAL * categories.MOBILE
    -- A temporary anti-ship assignment can outlast every target in an
    -- isolated pond. Look across the entire pond, including adjoining zones.
    local walkers = M28UnitInfo.refCategoryAmphibiousCombat * categories.LAND
        - categories.EXPERIMENTAL - categories.COMMAND - categories.SUBCOMMANDER - categories.ENGINEER - categories.NAVAL
    local function quietPond(pond,team)
        local info = M28Map.tPondDetails[pond]
        local count = info and info[M28Map.subrefPondWZCount]
        if not count or count < 1 or count > 3 then return false end
        local checked = 0
        for _,area in info[M28Map.subrefPondWaterZones] or {} do
            local teams = area[M28Map.subrefWZTeamData]
            local state = teams and teams[team]
            if not state or area[M28Map.subrefbPacifistArea]
                or state[M28Map.subrefbEnemiesInThisOrAdjacentWZ]
                or not M28Utilities.IsTableEmpty(state[M28Map.subrefTEnemyUnits])
                or (state[M28Map.subrefWZThreatEnemyAntiNavy] or 0)>0
                or (state[M28Map.subrefTThreatEnemyCombatTotal] or 0)>0 then return false end
            checked = checked+1
        end
        return checked==count
    end

    -- Ignore stale requests for an entire land formation to reinforce
    -- empty water. Other brains retain the original support decision.
    function NemesisSkipPondSupport(pond,team)
        return quietPond(pond,team) and LandOwner(team,M28Team,M28Map,M28Overseer)
    end

    local function shoreOrder(u)
        local orders = u[M28Orders.reftiLastOrders]
        return orders and orders[1]
    end
    local function shoreEligible(u,team,quiet)
        return M28UnitInfo.IsUnitValid(u) and not u:BeenDestroyed()
            and ((EntityCategoryContains(shoreHulls,u.UnitId) and (u[M28UnitInfo.refiAntiNavyRange] or 0)==0)
                or (quiet and EntityCategoryContains(walkers,u.UnitId)))
            and EntityCategoryContains(M28UnitInfo.refCategoryAmphibious,u.UnitId)
            and u:GetAIBrain().M28Team == team
            and shorePolicy.Allowed(u:GetAIBrain(),M28Team,M28Map,M28Overseer)
            and (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
            and u:GetFractionComplete() == 1 and u:GetHealth() > u:GetMaxHealth()*0.25
            and not u.NemesisRecovery and not u[M28UnitInfo.refbSpecialMicroActive]
            and not u[M28UnitInfo.refbUnitStuckAlternating]
            and not u:IsUnitState('Attached') and not u:IsUnitState('TransportLoading')
            and not u:IsUnitState('Building') and not u:IsUnitState('Upgrading')
            and u:GetCurrentLayer() ~= 'Land'
    end
    local function waitingInWater(u,zone)
        -- A factory-search patrol writes a queue of aggressive moves every
        -- cycle. It can circle forever without ever entering the idle state.
        if u:IsIdleState() then return true end
        if u[refbPrevCyclePatrollingForEnemyFactory] and shoreOrder(u) then
            for _,cmd in u[M28Orders.reftiLastOrders] do
                local kind=cmd[M28Orders.subrefiOrderType]
                if kind~=M28Orders.refiOrderIssueAggressiveMove and kind~=M28Orders.refiOrderIssueMove then
                    return false
                end
                local p=cmd[M28Orders.subreftOrderPosition]
                local dest=p and M28Map.GetWaterZoneFromPosition(p)
                if not dest or M28Map.tiPondByWaterZone[dest]~=M28Map.tiPondByWaterZone[zone] then return false end
            end
            return true
        end
        local order = shoreOrder(u)
        local target = order and order[M28Orders.subreftOrderPosition]
        return target and order[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueMove
            and not u[M28Orders.reftiLastOrders][2]
            and M28Map.GetWaterZoneFromPosition(target)==zone
    end

    local function stranded(u,team,pond,zone,now)
        if not u[M28UnitInfo.refbTreatAmphibiousUnitAsSubmarine]
            or u[refiCurrentAssignmentWaterZone]~=zone or not EntityCategoryContains(walkers,u.UnitId)
            or not shoreEligible(u,team,true) or not waitingInWater(u,zone) then
            if u.NemesisPondWait then u.NemesisPondWait=nil end
            return false
        end
        local pos=u:GetPosition()
        local wait=u.NemesisPondWait
        if not wait or wait.brain~=u:GetAIBrain() or wait.pond~=pond or now-wait.seen>6
            or (not u[refbPrevCyclePatrollingForEnemyFactory]
                and M28Utilities.GetDistanceBetweenPositions(pos,wait.pos)>8) then
            u.NemesisPondWait={brain=u:GetAIBrain(),pond=pond,pos={pos[1],0,pos[3]},since=now,seen=now}
            return false
        end
        wait.seen=now
        return now-wait.since>=8
    end

    -- Let the native combat planner take first pick. Return stalled walkers
    -- through its existing land handoff, without changing spatial membership.
    local noTarget=ConsiderOrdersForUnitsWithNoTarget
    ConsiderOrdersForUnitsWithNoTarget=function(data,pond,zone,team,subs,surface,missiles)
        if not subs or not subs[1] or not quietPond(pond,team) then
            for _,u in subs or {} do
                if u.NemesisPondWait then u.NemesisPondWait=nil end
            end
            return noTarget(data,pond,zone,team,subs,surface,missiles)
        end
        local released,keep
        local now=GetGameTimeSeconds()
        for index,u in subs do
            if M28UnitInfo.IsUnitValid(u) and stranded(u,team,pond,zone,now) then
                if not released then
                    released,keep={},{}
                    for i=1,index-1 do table.insert(keep,subs[i]) end
                end
                u[M28UnitInfo.refbTreatAmphibiousUnitAsSubmarine]=false
                u.NemesisPondWait=nil
                table.insert(released,u)
            elseif keep then
                table.insert(keep,u)
            end
        end
        local land=noTarget(data,pond,zone,team,keep or subs,surface,missiles)
        if not released then return land end
        if not land then return released end
        for _,u in released do table.insert(land,u) end
        return land
    end
    local function shoreSafe(p,team)
        if not M28Conditions.IsLocationInPlayableArea(p)
            or GetTerrainHeight(p[1],p[3]) < GetSurfaceHeight(p[1],p[3])
            or M28Conditions.IsTargetNearActiveNukeTarget(p,team,65) then return false end
        local area,intel = M28Map.GetLandOrWaterZoneData(p,true,team)
        return area and intel and not area[M28Map.subrefbPacifistArea]
            and not intel[M28Map.subrefLZbSharedHumanBase]
            and not intel[M28Map.subrefbDangerousEnemiesInThisLZ]
            and (intel[M28Map.subrefThreatEnemyDFStructures] or 0) <= 0
            and (intel[M28Map.refiEnemyAirToGroundThreat] or 0) <= 0
    end
    local function shorePoint(u,data,state,pond,team)
        local origin = u:GetPosition()
        local layer = M28UnitInfo.GetUnitPathingType(u)
        local label = NavUtils.GetLabel(layer,origin)
        if not label or label <= 0 then return end
        local candidates,seen = {},{}
        local enemy = state[M28Map.reftClosestEnemyBase]
        local function add(area)
            if not area then return end
            for _,entry in area[M28Map.subrefAdjacentLandZones] or {} do
                local ref = entry[M28Map.subrefWPlatAndLZNumber]
                local plateau = ref and M28Map.tAllPlateaus[ref[1]]
                local zones = plateau and plateau[M28Map.subrefPlateauLandZones]
                local land = zones and zones[ref[2]]
                local p = land and land[M28Map.subrefMidpoint]
                if p and not seen[land] then
                    seen[land] = true
                    if shoreSafe(p,team) and NavUtils.GetLabel(layer,p) == label then
                        local gap = M28Utilities.GetDistanceBetweenPositions(origin,p)
                        table.insert(candidates,{p=p,gap=gap,score=gap + (enemy and
                            M28Utilities.GetDistanceBetweenPositions(p,enemy)*0.2 or 0)})
                    end
                end
            end
        end
        add(data)
        local pondData = M28Map.tPondDetails[pond]
        local waters = pondData and pondData[M28Map.subrefPondWaterZones] or {}
        for i,entry in data[M28Map.subrefWZOtherWaterZones] or {} do
            if i > 12 then break end
            add(waters[entry[M28Map.subrefWZAWZRef]])
        end
        table.sort(candidates,function(a,b)
            if a.score ~= b.score then return a.score < b.score end
            if a.p[1] ~= b.p[1] then return a.p[1] < b.p[1] end
            return a.p[3] < b.p[3]
        end)
        for i=1,math.min(3,table.getn(candidates)) do
            local choice = candidates[i]
            if u:CanPathTo(choice.p) then
                local path,count,length = NavUtils.PathTo(layer,origin,choice.p)
                if path and count and count > 0 and length and length <= choice.gap*1.65+30 then
                    local safe = true
                    for j=1,count,math.max(1,math.floor(count/12)) do
                        local p = path[j]
                        if M28Conditions.IsTargetNearActiveNukeTarget(p,team,65) then safe=false break end
                        if GetTerrainHeight(p[1],p[3]) >= GetSurfaceHeight(p[1],p[3])
                            and not shoreSafe(p,team) then safe=false break end
                    end
                    if safe then return choice.p,choice.gap end
                end
            end
        end
    end
    MoveUnassignedLandUnits = function(data,state,pond,zone,team,units)
        local relevant = false
        for _,u in units do
            if u.NemesisShore or (M28UnitInfo.IsUnitValid(u) and u:GetAIBrain().NemesisAI
                and u:GetAIBrain().M28Team == team
                and (EntityCategoryContains(shoreHulls,u.UnitId) or EntityCategoryContains(walkers,u.UnitId))
                and EntityCategoryContains(M28UnitInfo.refCategoryAmphibious,u.UnitId)) then
                relevant = true
                break
            end
        end
        if not relevant then return unassignedLand(data,state,pond,zone,team,units) end
        local now = GetGameTimeSeconds()
        local quiet = quietPond(pond,team)
        local remaining,available = {},{}
        for _,u in units do
            local job = u.NemesisShore
            local current = shoreOrder(u)
            local eligible = shoreEligible(u,team,quiet) and not data[M28Map.subrefbPacifistArea]
                and (state[M28Map.subrefWZThreatEnemyAntiNavy] or 0) <= 0
            local keep = eligible and job and job.brain == u:GetAIBrain() and current == job.order
                and now < job.expires and now-job.seen <= 12 and shoreSafe(job.point,team)
            if keep then
                local gap = M28Utilities.GetDistanceBetweenPositions(u:GetPosition(),job.point)
                if gap < job.best-2 then job.best,job.progress=gap,now end
                keep = now-job.progress <= 18
                job.seen = now
                if keep and u:IsIdleState() then
                    M28Orders.IssueTrackedMove(u,job.point,2,false,'NemShore',false)
                    job.order = shoreOrder(u)
                end
            end
            if not keep then
                if job then u.NemesisShore=nil u.NemesisShoreAfter=now+45 end
                if not eligible then u.NemesisWaterWait=nil end
                table.insert(remaining,u)
                available[u]=eligible
            end
        end
        if remaining[1] then unassignedLand(data,state,pond,zone,team,remaining) end
        local consolidating = {}
        for _,u in state[M28Map.subreftoAmphibiousConsolInWater] or {} do consolidating[u]=true end
        local routes=3
        for _,u in remaining do
            if available[u] and consolidating[u] then
                local wait = u.NemesisWaterWait
                if not wait or wait.brain~=u:GetAIBrain() or wait.pond~=pond or now-wait.seen > 12 then
                    wait={since=now,brain=u:GetAIBrain(),pond=pond}
                    u.NemesisWaterWait=wait
                end
                wait.seen=now
                local walker=EntityCategoryContains(walkers,u.UnitId)
                if (not walker or routes>0) and now-wait.since >= (walker and 18 or 30)
                    and now >= (u.NemesisShoreAfter or 0) then
                    if walker then routes=routes-1 end
                    u.NemesisShoreAfter=now+15
                    local p,gap = shorePoint(u,data,state,pond,team)
                    if p then
                        M28Orders.IssueTrackedMove(u,p,2,false,'NemShore',false)
                        local issued = shoreOrder(u)
                        local target = issued and issued[M28Orders.subreftOrderPosition]
                        if issued and issued[M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueMove
                            and target and M28Utilities.GetDistanceBetweenPositions(target,p)<3 then
                            u.NemesisShore={brain=u:GetAIBrain(),point=p,order=issued,best=gap,
                                progress=now,seen=now,expires=now+math.min(540,65+gap*1.8/
                                    math.max(1,u:GetBlueprint().Physics.MaxSpeed or 1))}
                            u.NemesisWaterWait=nil
                        end
                    end
                end
            else
                u.NemesisWaterWait=nil
            end
        end
    end

    -- The stock quiet-water branch collects land raiders but never sends
    -- them onward. Resume only empty queues after its combat logic runs.
    local waterRaid = ManageLandRaidersInWaterZone
    ManageLandRaidersInWaterZone = function(data, state, team, pond, zone, raiders)
        waterRaid(data, state, team, pond, zone, raiders)
        if data[M28Map.subrefbPacifistArea] or state[M28Map.subrefbEnemiesInThisOrAdjacentWZ]
            or (state[M28Map.refiEnemyAirToGroundThreat] or 0) > 0
            or not LandOwner(team, M28Team, M28Map, M28Overseer) then return end
        local now = GetGameTimeSeconds()
        for _, unit in raiders do
            if M28UnitInfo.IsUnitValid(unit) and unit[M28Land.refiRaidingTargetZone]
                and not unit[M28UnitInfo.refbSpecialMicroActive] and not unit[M28UnitInfo.refbUnitStuckAlternating]
                and (M28Orders.bDontConsiderCombinedArmy or unit.M28Active)
                and now - (unit[M28UnitInfo.refiTimeLastTriedRetreating] or -100) > 10
                and unit:GetAIBrain().NemesisAI and unit:IsIdleState() then
                local point = M28Land.NemesisRaidDestination(unit, team, unit[M28Land.refiRaidingBasePlateau],
                    unit[M28Land.refiRaidingTargetZone])
                if point then
                    M28Orders.IssueTrackedAttackMove(unit, point, 3, false, 'RaidCrossing', false)
                else
                    M28Land.ClearUnitRaiderStatus(unit, team)
                end
            end
        end
    end
end

-- Reselect at batch entry and again for jobs dispatched after a yield.
do
    local batch, dispatch = ManageAllWaterZones, ManageSpecificWaterZone
    ManageAllWaterZones = function(brain, team)
        local owner = M28Team.NemesisZoneManager(brain,team)
        if owner then return batch(owner,team) end
    end
    ManageSpecificWaterZone = function(brain, team, region, zone)
        local owner = M28Team.NemesisZoneManager(brain,team)
        if owner then return dispatch(owner,team,region,zone) end
    end
end
