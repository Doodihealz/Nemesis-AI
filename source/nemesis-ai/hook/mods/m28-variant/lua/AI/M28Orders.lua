
do
    local LandOwner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    -- Adjust only the approved engineer flight's normal unload, leaving
    -- emergency drops, combat cargo and player orders untouched.
    local unload = IssueTrackedTransportUnload
    IssueTrackedTransportUnload = function(transport, point, dist, queue, desc, override)
        local r = transport.NemesisCargo
        if r and transport.NemesisPickupTick == GetGameTimeSeconds() and desc and string.sub(desc,1,8) == 'TRLZUnlP'
            and r.dropZone == transport[M28Air.refiTargetZoneForDrop] and r.dropPlateau == transport[M28Air.refiTargetPlateauForDrop] then
            -- The wreck's original position has a checked land label.
            point = {r.x, GetSurfaceHeight(r.x,r.z), r.z}
        end
        return unload(transport, point, dist, queue, desc, override)
    end
end

do
    -- Only adjust routine follow orders. Pre-emptive bomber intercepts,
    -- dedicated micro and queued waypoints keep their original targets.
    -- A commander can fire while backing up. Give a fresh withdrawal
    -- a few steps before a routine in-range chase can turn it around.
    -- A dodge, a new order or arrival immediately ends the hold.
    local function reversing(unit, point, queue, override)
        if queue or override or not (bDontConsiderCombinedArmy or unit.M28Active)
            or unit[M28UnitInfo.refbSpecialMicroActive] or unit[refiOrderCount] ~= 1 then return end
        local order = unit[reftiLastOrders] and unit[reftiLastOrders][1]
        if not order or not order.NemesisKiteUntil or GetGameTimeSeconds() >= order.NemesisKiteUntil
            or not unit:IsUnitState('Moving') then return end
        local brain = unit:GetAIBrain()
        if not brain.NemesisAI or brain.Human or brain.M28Easy then return end
        local pos, dest = unit:GetPosition(), order[subreftOrderPosition]
        local dx, dz = dest[1] - pos[1], dest[3] - pos[3]
        return dx*dx + dz*dz > 4 and dx*(point[1]-pos[1]) + dz*(point[3]-pos[3]) < 0
            and M28Utilities.GetDistanceBetweenPositions(pos, point) <= (unit[M28UnitInfo.refiDFRange] or 22) + 3
    end
    -- The normal combat controller also issues its own chases in the
    -- gap between completing a Seeker and starting the gun enhancement.
    local function waitForGun(unit,point)
        if not point or unit.UnitId~='ual0001' then return false end
        local brain=unit:GetAIBrain()
        local line=brain.NemesisPass
        if not line or not line.goal or not brain.NemesisAI or not brain.NemesisSeeker or not brain.NemesisCloseFront
            or brain.Human or brain.M28Easy or brain.NemesisFallback or unit.NemesisEvacuation
            or not (bDontConsiderCombinedArmy or unit.M28Active) then return false end
        if not unit.NemesisEngineering and not brain.NemesisWithdraw and GetGameTimeSeconds()>=(line.withdrawToCover or 0) and unit:HasEnhancement('HeatSink') then return false end
        local d=M28Utilities.GetDistanceBetweenPositions
        return d(point,line.goal)<d(unit:GetPosition(),line.goal) and d(point,line.goal)<d(line.node,line.goal)-18
    end
    local attack=IssueTrackedAttack
    IssueTrackedAttack=function(unit,target,queue,desc,override)
        -- M28 can retain a boolean in its nearest-enemy slot after a failed
        -- search. Do not clear or record orders for that invalid target.
        if type(target) == 'boolean' and unit and unit.GetAIBrain then
            local brain = unit:GetAIBrain()
            if brain and brain.NemesisAI and not brain.Human and not brain.M28Easy
                and (bDontConsiderCombinedArmy or unit.M28Active) then return end
        end
        if not queue and not override and unit.UnitId=='ual0001' and M28UnitInfo.IsUnitValid(target)
            and waitForGun(unit,target:GetPosition()) then return end
        return attack(unit,target,queue,desc,override)
    end

    local attackMove=IssueTrackedAttackMove
    IssueTrackedAttackMove=function(unit,point,distance,queue,desc,override)
        if not queue and not override and (desc=='ACUAT' or desc=='EarlyEnAM' or desc=='RebuildEnAM')
            and waitForGun(unit,point) then return end
        return attackMove(unit,point,distance,queue,desc,override)
    end
    local advance = IssueTrackedAggressiveMove
    IssueTrackedAggressiveMove = function(unit, point, distance, queue, desc, override)
        if not queue and not override and waitForGun(unit,point) then return end
        if (desc == 'ACUAtcM' or desc == 'ACUAtM') and reversing(unit, point, queue, override) then return end
        if desc == 'ACUAtcM' and not queue and not override and GetGameTimeSeconds() >= 270 then
            local dest = NemesisStrafe(unit, point)
            if dest then return IssueTrackedMove(unit, dest, 3, false, 'NemStrafe', false) end
        end
        return advance(unit, point, distance, queue, desc, override)
    end

    -- Adapted from maudlin27/M28AI 517bc6fc (v332, CC BY-NC-SA 4.0).
    -- A zero threshold in Remastered accepts any active move. Keep the
    -- heading on a small correction, but follow a turn by the target.
    local function pursuitTolerance(unit, point)
        local brain = unit:GetAIBrain()
        if not brain.NemesisAI or brain.Human or brain.M28Easy or M28Map.bIsCampaignMap
            or (unit.M28ACUUpgradeCount or 0) < 1 or EntityCategoryContains(categories.UEF, unit.UnitId)
            or unit[M28UnitInfo.refbSpecialMicroActive] or not (bDontConsiderCombinedArmy or unit.M28Active) then return 0 end
        UpdateRecordedOrders(unit)
        local orders = unit[reftiLastOrders]
        local previous = orders and orders[1]
        if not previous or orders[2] or previous[subrefiOrderType] ~= refiOrderIssueMove then return 0 end
        local dest = previous[subreftOrderPosition]
        if not dest or not dest[1] or not dest[3] then return 0 end
        local pos = unit:GetPosition()
        local angle = M28Utilities.GetAngleFromAToB
        if M28Utilities.GetAngleDifference(angle(pos,point), angle(pos,dest)) <= 4 then return 10 end
        local vision = unit:GetBlueprint().Intel.VisionRadius or 20
        local range = M28Utilities.GetDistanceBetweenPositions(pos, point)
        if range < vision - 5 then return 5 end
        if range < vision - 2 then return 3 end
        return 1
    end

    local move = IssueTrackedMove
    IssueTrackedMove = function(unit, point, distance, queue, desc, override)
        if desc == 'ACUMacu' and point and distance == 0 and not queue and not override then
            distance = pursuitTolerance(unit, point)
        end
        if not queue and not override and (desc=='ACUAM' or desc=='ACUAShlM' or desc=='ACUBl'
            or desc=='EarlyEnBlM' or desc=='RebuildEnM' or desc=='NemLeadBattery' or desc=='NemStrafe') and waitForGun(unit,point) then return end
        if unit.UnitId=='ual0202' and not queue and not override and point
            and (desc=='OtRet' or (type(desc)=='string' and string.sub(desc,1,7)=='GenRetr')) then
            local brain=unit:GetAIBrain()
            local line=brain.NemesisPass
            local pad,press
            if line and line.tankRally then pad,press=line.tankRally(brain,line,unit,point) end
            if press then return advance(unit,pad,6,false,'NemStand',false) end
            if pad then return move(unit,pad,4,false,'NemRegroup',false) end
        end
        if (desc == 'ACUAM' or desc == 'ACUAShlM') and reversing(unit, point, queue, override) then return end
        if (desc == 'ACUKit' or desc == 'RunRP' or desc == 'RunNrEcb')
            and not queue and not override and (bDontConsiderCombinedArmy or unit.M28Active)
            and not unit[M28UnitInfo.refbSpecialMicroActive] then
            local brain = unit:GetAIBrain()
            if brain.NemesisAI and brain.NemesisCloseFront and not brain.Human and not brain.M28Easy
                and not M28Map.bIsCampaignMap and GetGameTimeSeconds() >= 270 then
                local prior = unit[reftiLastOrders] and unit[reftiLastOrders][1]
                move(unit, point, distance, queue, desc, override)
                local order = unit[reftiLastOrders] and unit[reftiLastOrders][1]
                if order and order ~= prior and order[subrefiOrderType] == refiOrderIssueMove
                    and M28Utilities.GetDistanceBetweenPositions(unit:GetPosition(), M28Map.GetPlayerStartPosition(brain)) <= 55 then
                    order.NemesisKiteUntil = GetGameTimeSeconds() + 3.5
                    if EntityCategoryContains(categories.COMMAND,unit.UnitId) then
                        unit.NemesisKiteDodgeUntil = order.NemesisKiteUntil
                        unit.NemesisKiteDodgePoint = order[subreftOrderPosition]
                    end
                end
                return
            end
        end
        if desc == 'MiDod1' and override and not queue and unit.NemesisKiteDodgeUntil
            and GetGameTimeSeconds() < unit.NemesisKiteDodgeUntil then
            point = NemesisDodgeSide(unit, point) or point
        elseif desc == 'NukeDodge' and override and not queue and unit.NemesisEvacuation then
            point = NemesisEdgeExit(unit, point) or point
        end
        -- Only bound a routine forward chase during a home incursion.
        -- Kiting, emergency retreats and finish orders keep their targets.
        if desc == 'ACUAM' and not queue and not override then
            local rush = unit:GetAIBrain().NemesisIncursion
            if rush and rush.hold and rush.untilTime > GetGameTimeSeconds() then
                local edge = rush.anchor(unit, rush, point)
                if edge then return move(unit, edge, 3, false, 'NemAnchor', false) end
            end
        end
        if (desc == 'SpecG' or desc == 'SpecH') and not queue and not override then
            local target, tolerance = NemesisEscortPoint(unit, point)
            if target == false then
                UpdateRecordedOrders(unit)
                return
            end
            if target then point, distance = target, tolerance end
        elseif distance == 10 and not queue and not override and type(desc) == 'string'
            and string.sub(desc,1,5) == 'MVELZ' and unit:GetAIBrain().NemesisAI then
            -- Tag only the newly issued single AA transfer. The marker
            -- is discarded automatically when another order replaces it.
            local orders = unit[reftiLastOrders]
            local previous = orders and orders[1]
            move(unit,point,distance,queue,desc,override)
            orders = unit[reftiLastOrders]
            local current = orders and orders[1]
            if current and current ~= previous and current[subrefiOrderType] == refiOrderIssueMove then
                current.NemesisTransfer = true
            end
            return
        end
        return move(unit, point, distance, queue, desc, override)
    end
end

-- The short Aeon pass needs T2 production through the first sustained waves.
-- Test the destination, so T2 support conversions and the gun remain legal.
do
    function NemesisHoldTech3(unit,id)
        if not unit or not unit.GetAIBrain or unit.Dead or GetGameTimeSeconds()>=1200 then return false end
        local brain=unit:GetAIBrain()
        if not brain or not brain.NemesisAI or not brain.NemesisPass or not brain.NemesisCloseFront
            or brain.Human or brain.M28Easy or brain.NemesisSeaUntil or brain.NemesisFallback
            or not (bDontConsiderCombinedArmy or unit.M28Active) then return false end
        if id=='T3Engineering' then return true end
        if not id then
            if not EntityCategoryContains(categories.STRUCTURE,unit.UnitId) then return false end
            id=M28UnitInfo.GetUnitUpgradeBlueprint(unit,true) or (unit:GetBlueprint().General or {}).UpgradesTo
        end
        return id and __blueprints[id] and EntityCategoryContains(categories.TECH3,id) or false
    end

    local upgrade=IssueTrackedUpgrade
    IssueTrackedUpgrade=function(unit,id,queue,reason)
        if not NemesisHoldTech3(unit,id) then return upgrade(unit,id,queue,reason) end
    end
    local enhance=IssueTrackedEnhancement
    IssueTrackedEnhancement=function(unit,id,queue,reason)
        -- A script command can disappear from the queue while the ACU
        -- still enhances. A second immediate order would clear that work.
        local retry = unit and unit.NemesisT3Retry
        if retry and not unit.Dead and (bDontConsiderCombinedArmy or unit.M28Active) then
            local brain = unit:GetAIBrain()
            if brain == retry.owner and brain.NemesisAI and not brain.Human and not brain.M28Easy
                and not brain.NemesisFallback and not M28Map.bIsCampaignMap then
                if id == 'T3Engineering' and GetGameTimeSeconds() < (retry.retryUntil or 0) then return end
                if not queue and retry.started and unit:IsUnitState('Enhancing')
                    and unit[M28UnitInfo.refsLastEnhancementStarted] == 'T3Engineering' then return end
            end
        end
        if id~='T3Engineering' or not NemesisHoldTech3(unit,id) then return enhance(unit,id,queue,reason) end
    end
end

do
    -- An economy pause can predate a temporary reclaim assignment.
    local reclaim=IssueTrackedReclaim
    IssueTrackedReclaim=function(u,target,queue,reason,override,force)
        local result=reclaim(u,target,queue,reason,override,force)
        if u and u[M28UnitInfo.refbPaused] then M28Engineer.NemesisResumeCollector(u) end
        return result
    end
end

-- A long build in range of a land factory can stop an engineer on the
-- roll-off point. Clear that spot before starting work, using the usual
-- tracked move-and-build so the AI still sees one site reservation.
do
    local LandDuel = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandDuel
    local M28Overseer = import('/mods/m28-variant/lua/AI/M28Overseer.lua')
    local M28Conditions = import('/mods/m28-variant/lua/AI/M28Conditions.lua')
    local workers = categories.TECH1 * categories.LAND * M28UnitInfo.refCategoryEngineer
    local BuildReach = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').BuildReach
    local function clearApron(unit, site, id)
        local brain = unit:GetAIBrain()
        if not LandDuel(brain, M28Team, M28Map, M28Overseer,true) then return end
        local pos = unit:GetPosition()
        local path = M28UnitInfo.GetUnitPathingType(unit)
        local reach = BuildReach(unit,id)
        if not reach or M28Utilities.GetDistanceBetweenPositions(pos,site) > reach then return end
        for _,f in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryLandFactory,pos,7,'Ally') do
            local exit = f.RollOffPoint
            if not f.Dead and f:GetAIBrain() == brain and exit and exit[1] and exit[3] and f:IsUnitState('Building')
                and M28Utilities.GetDistanceBetweenPositions(pos,exit) < 1.9 then
                local center = f:GetPosition()
                local dx,dz = exit[1]-center[1],exit[3]-center[3]
                local length = math.sqrt(dx*dx+dz*dz)
                if length < 1 then return end
                dx,dz = dx/length,dz/length
                local side = (dx*(site[3]-pos[3])-dz*(site[1]-pos[1])>0) and 1 or -1
                local x,z = pos[1]-3*side*dz,pos[3]+3*side*dx
                local point = {x,GetSurfaceHeight(x,z),z}
                if M28Conditions.IsLocationInPlayableArea(point)
                    and M28Utilities.GetDistanceBetweenPositions(point,site) < reach
                    and not brain:GetUnitsAroundPoint(categories.STRUCTURE+workers,point,1.9,'Ally')[1]
                    and M28Utilities.NavUtils.CanPathTo(path,pos,point) then return point end
            end
        end
    end
    local build = IssueTrackedBuild
    IssueTrackedBuild = function(unit,site,id,queue,desc,override)
        if not queue and not override and id and site and GetGameTimeSeconds() < 240
            and (bDontConsiderCombinedArmy or unit.M28Active)
            and not unit[M28UnitInfo.refbSpecialMicroActive] and EntityCategoryContains(workers,unit.UnitId)
            and EntityCategoryContains(M28UnitInfo.refCategoryHydro,id)
            and not unit:IsUnitState('Attached') and not unit:IsUnitState('Building') and not unit:IsUnitState('Repairing') then
            local point = clearApron(unit,site,id)
            if point then return IssueTrackedMoveAndBuild(unit,site,id,point,1,false,desc,false) end
        end
        return build(unit,site,id,queue,desc,override)
    end
end

-- An engineer shuttle can seed additional expansions on its way to
-- the normal destination. Only the original stop owns the flight.
do
    local crew = categories.LAND * categories.TECH1 * M28UnitInfo.refCategoryEngineer
        - categories.COMMAND - categories.SUBCOMMANDER - categories.POD
    local M28Conditions = import('/mods/m28-variant/lua/AI/M28Conditions.lua')
    local function extraStop(brain, origin, goal, plateau, finish, island)
        local dist = M28Utilities.GetDistanceBetweenPositions
        local direct = dist(origin, goal)
        if direct < 255 then return end
        local p, start = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(origin)
        if p ~= plateau or not start or start <= 0 then return end
        local team = brain.M28Team
        local home = M28Map.GetPlayerStartPosition(brain)
        local _, base = M28Map.GetLandOrWaterZoneData(home,true,team)
        local enemy = base and base[M28Map.reftClosestEnemyBase]
        if not enemy then return end
        local best, cost
        for _, point in M28Map.tMassPoints do
            local first, second = dist(origin,point), dist(point,goal)
            local extra = first+second-direct
            local score = extra + 0.15*math.abs(first-second)
            if first >= 145 and second >= 104 and extra < 80 and (not cost or score < cost)
                and dist(home,point) < dist(enemy,point) and M28Conditions.IsLocationInPlayableArea(point)
                and GetTerrainHeight(point[1],point[3]) >= GetSurfaceHeight(point[1],point[3]) then
                local r,z = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(point)
                local area,intel = M28Map.GetLandOrWaterZoneData(point,true,team)
                if r==p and z and z>0 and z~=start and z~=finish and area and intel
                    and area[M28Map.subrefLZIslandRef]==island and not area[M28Map.subrefbPacifistArea]
                    and not intel[M28Map.subrefbDangerousEnemiesInThisLZ] and not intel[M28Map.subrefLZbSharedHumanBase]
                    and (intel[M28Map.subrefTThreatEnemyCombatTotal] or 0)<=0
                    and (intel[M28Map.refiEnemyAirToGroundThreat] or 0)<=0
                    and M28Utilities.IsTableEmpty(intel[M28Map.subrefTEngineersTravelingHere])
                    and not brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryMex,point,4,'Ally')[1]
                    and not brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryEngineer,point,44,'Ally')[1]
                    and not M28Conditions.IsTargetNearActiveNukeTarget(point,team,65)
                    and not M28Air.DoesEnemyHaveAAThreatAlongPath(team,p,start,p,z,false,30,60,false,brain.M28AirSubteam,true,nil,origin,nil,point)
                    and not M28Air.DoesEnemyHaveAAThreatAlongPath(team,p,z,p,finish,false,30,60,false,brain.M28AirSubteam,true,nil,point,nil,goal) then
                    best, cost = point, score
                end
            end
        end
        return best
    end
    -- The carrier snapshots its passengers when it starts unloading.
    -- Remove the passenger copy only after that snapshot. An engineer
    -- cannot execute this order itself once it is on the ground.
    local function releasePassenger(transport, worker, brain)
        for attempt = 1, 6 do
            WaitTicks(1)
            if not M28UnitInfo.IsUnitValid(worker) or worker:GetAIBrain()~=brain
                or not (bDontConsiderCombinedArmy or worker.M28Active)
                or worker[M28UnitInfo.refbSpecialMicroActive] or not worker:IsUnitState('Attached')
                or not M28UnitInfo.IsUnitValid(transport) or transport:GetAIBrain()~=brain then return end
            local queue = worker:GetCommandQueue()
            if not queue[1] or queue[2] or queue[1].commandType~=25 then return end
            if transport:IsUnitState('TransportUnloading') then
                IssueClearCommands({worker})
                return
            end
        end
    end
    local function eligibleCrew(cargo,brain)
        for _,u in cargo do
            if u.Dead or u:GetAIBrain()~=brain or not EntityCategoryContains(crew,u.UnitId)
                or not u:IsUnitState('Attached') or u[M28UnitInfo.refbSpecialMicroActive]
                or u:GetCommandQueue()[1] or not (bDontConsiderCombinedArmy or u.M28Active) then return false end
        end
        return true
    end

    -- The engine shares this order across every matching passenger. Leave
    -- just one on it before dispatch, then release its copy after the snapshot.
    local function single(unit,cargo,brain,point)
        if not IssueTransportUnloadSpecific({unit},crew,point) then return false end
        for i=2,table.getn(cargo) do IssueClearCommands({cargo[i]}) end
        ForkThread(releasePassenger,unit,cargo[1],brain)
        return true
    end

    -- Insert the second selective order only once the first passenger is
    -- down. Clearing a passenger from two queued orders would cancel both.
    function NemesisNextStop(unit,trip,orders)
        local second=trip.nextSite
        local cargo=unit:GetCargo()
        if not second or orders[2] or not orders[1] then return end
        if not trip.skipped and (table.getn(cargo)~=2 or trip.first:IsUnitState('Attached')) then return end
        if not cargo[2] or cargo[4] then return end
        trip.nextSite=nil
        local endOrder=orders[1]
        if endOrder.commandType~=24 or not endOrder.x or math.abs(endOrder.x-trip.goal[1])>1
            or not endOrder.z or math.abs(endOrder.z-trip.goal[3])>1
            or not eligibleCrew(cargo,trip.owner)
            or not M28Air.NemesisClearLeg(trip.owner,unit:GetPosition(),second)
            or not M28Air.NemesisClearLeg(trip.owner,second.point,trip.finish) then return end
        -- The final tracked destination is unchanged. Requeue its engine
        -- order even when the extra stop is refused.
        IssueClearCommands({unit})
        if single(unit,cargo,trip.owner,second.point) then trip.stop=second.point end
        IssueTransportUnload({unit},trip.goal)
    end

    local unload=IssueTrackedTransportUnload
    IssueTrackedTransportUnload=function(unit,goal,delta,queue,reason,override)
        local now=GetGameTimeSeconds()
        if unit.NemesisShuttleTick==now and reason and string.sub(reason,1,8)=='TRLZUnlP' and not queue and not override and not unit.NemesisCargo
            and not unit[M28Air.refbCombatDrop] and not unit[M28UnitInfo.refbSpecialMicroActive]
            and (bDontConsiderCombinedArmy or unit.M28Active)
            and unit[M28Air.refiTargetZoneForDrop]==unit.NemesisShuttleZone
            and unit[M28Air.refiTargetPlateauForDrop]==unit.NemesisShuttlePlateau
            and unit[M28Air.refiTargetIslandForDrop] and unit.NemesisIslandTick~=now then
            local cargo,brain=unit:GetCargo(),unit:GetAIBrain()
            local plan=unit.NemesisLift
            local stop,second,finish
            if plan and plan.ship==unit and plan==brain.NemesisLiftOrder then
                unit.NemesisLift,brain.NemesisLiftOrder=nil,nil
                if now<plan.expires and cargo[1] and not cargo[4] and eligibleCrew(cargo,brain) then
                    -- Revalidate each leg after loading. A contested first
                    -- stop must not collapse the remaining route.
                    local origin=unit:GetPosition()
                    local stops={}
                    for i=1,3 do
                        local site=plan[i]
                        if M28Air.NemesisClearLeg(brain,origin,site) then
                            table.insert(stops,site)
                            origin=site.point
                            if not cargo[table.getn(stops)+1] then break end
                        end
                    end
                    if cargo[3] and stops[2] and not stops[3] then
                        local reserve=M28Air.NemesisReserveStop(brain,stops[1],stops[2])
                        if reserve then table.insert(stops,reserve) end
                    end
                    finish=stops[3] or stops[2] or stops[1]
                    if not finish then
                        unit[M28Air.refiTargetIslandForDrop],unit[M28Air.refiTargetPlateauForDrop],unit[M28Air.refiTargetZoneForDrop]=nil,nil,nil
                        return unload(unit,M28Map.GetPlayerStartPosition(brain),delta,false,'NemReturn',false)
                    end
                    goal=finish.point
                    unit[M28Air.refiTargetIslandForDrop]=finish.island
                    unit[M28Air.refiTargetPlateauForDrop],unit[M28Air.refiTargetZoneForDrop]=finish.p,finish.z
                    unit.NemesisShuttlePlateau,unit.NemesisShuttleZone=finish.p,finish.z
                    if stops[2] then stop=stops[1].point end
                    if stops[3] then second=stops[2] end
                end
            elseif table.getn(cargo)==2 and eligibleCrew(cargo,brain) and M28Air.NemesisWideFront(brain) then
                stop=extraStop(brain,unit:GetPosition(),goal,unit.NemesisShuttlePlateau,unit.NemesisShuttleZone,unit[M28Air.refiTargetIslandForDrop])
            end
            if stop then
                IssueTrackedClearCommands(unit)
                if single(unit,cargo,brain,stop) then
                    unit.NemesisStops={expires=now+(second and 120 or 80),owner=brain,stop=stop,goal=goal,
                        first=cargo[1],nextSite=second,finish=finish,route=plan}
                    return unload(unit,goal,delta,true,reason,override)
                end
            end
        end
        return unload(unit,goal,delta,queue,reason,override)
    end
end

do
    local build, moveBuild = IssueTrackedBuild, IssueTrackedMoveAndBuild
    IssueTrackedBuild = function(unit,site,id,queue,desc,override)
        if id == 'xab1401' and site and not M28Engineer.NemesisParagonSite(unit,site) then return end
        return build(unit,site,id,queue,desc,override)
    end
    IssueTrackedMoveAndBuild = function(unit,site,id,move,distance,queue,desc,override)
        if id == 'xab1401' and site and not M28Engineer.NemesisParagonSite(unit,site) then return end
        return moveBuild(unit,site,id,move,distance,queue,desc,override)
    end
end

-- Starting a mex capture makes the engineer unavailable to nearby-enemy
-- checks until the capture ends. Give an immediate reclaim duel priority.
do
    local capture = IssueTrackedCapture
    local visible = import('/mods/nemesis-ai/lua/AI/NemesisIntel.lua').Visible
    local workers = categories.MOBILE * categories.LAND * categories.TECH1 * categories.ENGINEER
        - categories.COMMAND - categories.SUBCOMMANDER
    local function competingWorker(u)
        local brain = u:GetAIBrain()
        if not brain or not brain.NemesisOutnumbered or brain.NemesisFallback or brain.NemesisSeaUntil
            or GetGameTimeSeconds() > 720 or not (bDontConsiderCombinedArmy or u.M28Active)
            or u[M28UnitInfo.refbSpecialMicroActive] or u:IsUnitState('Attached')
            or not EntityCategoryContains(workers, u.UnitId) then return end

        -- Allow a short approach. Check beam timing only
        -- when the competing builder is outside immediate beam range.
        local p = u:GetPosition()
        local range = u:GetBlueprint().Economy.MaxBuildDistance
        if not range or range <= 0 then return end
        local best, chosen = range + 3
        for _, enemy in brain:GetUnitsAroundPoint(workers, p, best, 'Enemy') do
            if visible(brain, enemy) and not enemy:IsUnitState('Attached')
                and EntityCategoryContains(M28UnitInfo.refCategoryReclaimable, enemy.UnitId) then
                local d = M28Utilities.GetDistanceBetweenPositions(p, enemy:GetPosition())
                if d <= best then chosen, best = enemy, d end
            end
        end
        return chosen, best, range + 0.5
    end

    -- One short retry while closing. Keep the exact order identity so a
    -- new assignment, lost contact or active beam ends this job immediately.
    local function timeBeam(u, enemy, reach, order)
        local brain = u:GetAIBrain()
        for i = 1, 9 do
            WaitTicks(1)
            if not M28UnitInfo.IsUnitValid(u) or u:GetAIBrain() ~= brain or u[M28UnitInfo.refbSpecialMicroActive]
                or not (bDontConsiderCombinedArmy or u.M28Active) or u:IsUnitState('Reclaiming')
                or u:IsUnitState('Attached') or not visible(brain, enemy) or enemy:IsUnitState('Attached') then return end
            local orders = u[reftiLastOrders]
            if not orders or orders[1] ~= order or orders[2] or order[subrefiOrderType] ~= refiOrderIssueReclaim
                or order[subrefoOrderUnitTarget] ~= enemy then return end
            local p, q = u:GetPosition(), enemy:GetPosition()
            local d = M28Utilities.GetDistanceBetweenPositions(p, q)
            if d <= reach or (d <= reach + 0.5 and u:IsUnitState('Moving') and enemy:IsUnitState('Moving')
                and M28Utilities.GetAngleDifference(M28Utilities.GetAngleFromAToB(q, p), M28UnitInfo.GetUnitFacingAngle(enemy)) <= 35) then
                IssueTrackedReclaim(u, enemy, false, 'NemMexBeam', false, true)
                return
            end
        end
    end

    IssueTrackedCapture = function(u, target, queued, reason, override)
        if reason == 'CapT1Mx' and not queued and not override and M28UnitInfo.IsUnitValid(u) then
            local enemy, distance, reach = competingWorker(u)
            if enemy then
                local force = distance <= reach and not u:IsUnitState('Reclaiming')
                local result = IssueTrackedReclaim(u, enemy, false, 'NemMexRival', false, force)
                local orders = u[reftiLastOrders]
                local order = orders and orders[1]
                if distance > reach and order and not orders[2] and order[subrefiOrderType] == refiOrderIssueReclaim
                    and order[subrefoOrderUnitTarget] == enemy then
                    ForkThread(timeBeam, u, enemy, reach, order)
                end
                return result
            end
        end
        return capture(u, target, queued, reason, override)
    end
end
