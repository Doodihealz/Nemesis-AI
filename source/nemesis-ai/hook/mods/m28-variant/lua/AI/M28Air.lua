-- @NEMESIS PART Novax

-- Appended to the single active air manager. A mixed allied wing stays on
-- standard M28 orders so neither policy can issue competing orders.
do
    local function DedicatedWing(sub)
        local data = M28Team.tAirSubteamData[sub]
        local brains = data and data[M28Team.subreftoFriendlyM28Brains]
        if not brains or not brains[1] then return false end
        for _, brain in brains do
            if not brain.NemesisAI or brain.M28Easy or brain.Human then return false end
        end
        return true
    end

-- @NEMESIS GUNZONE

    local policy = import('/mods/nemesis-ai/lua/AI/NemesisAir.lua')
    local intercept, strike, sortie, flight, raid = policy.Bind(M28Utilities, M28UnitInfo, M28Team, M28Map, M28Orders,
        M28Logic, M28Conditions, M28Overseer, M28Profiler, function(u, t, d) return TargetUnitWithAirAA(u, t, d) end, AddAssignedAttacker,
        PlanAirSortie, AirSortieTarget, refiStrikeDamageAssigned, IsThereAAInZone, DoesEnemyHaveAAThreatAlongPath, AirScreenHazards, AirScreenClear)
    -- The stock manager sends shielded experimentals to air staging
    -- below 15% charge, including aircraft with no fuel tank. Recover
    -- only supported veterans with ample hull and a confirmed safe route.
    local availability = GetAvailableLowFuelAndInUseAirUnits
    local Strategy = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua')
-- @NEMESIS PART Czar
    GetAvailableLowFuelAndInUseAirUnits = function(team, sub, category, torps, snipe)
        local free, low, busy, special = availability(team, sub, category, torps, snipe)
        CzarDispatch(team,sub,category,free,busy)
        if low[2] and not M28Map.bIsCampaignMap and not M28Overseer.bNoRushActive
            and not M28Overseer.bPacifistModeActive and DedicatedWing(sub)
            and EntityCategoryContains(category, 'uaa0310') then
            local candidates = {}
            for _, unit in low do
                if unit.BVStarted and M28UnitInfo.IsUnitValid(unit) and EntityCategoryContains(categories.EXPERIMENTAL, unit.UnitId)
                    and unit:GetFuelRatio() < 0 and Strategy.Veteran(unit) >= 2
                    and M28UnitInfo.GetUnitHealthPercent(unit) >= 0.9 then
                    local charge, capacity = M28UnitInfo.GetCurrentAndMaximumShield(unit, false)
                    if capacity > 0 and charge <= 0.15 * capacity then table.insert(candidates, unit) end
                end
            end
            if candidates[2] then
                local rest = flight(team, sub, candidates)
                if rest ~= candidates then
                    local sent = {}
                    for _, u in candidates do sent[u] = true end
                    for _, u in rest do sent[u] = nil end
                    local waiting = {}
                    for _, u in low do
                        if sent[u] then table.insert(busy, u) else table.insert(waiting, u) end
                    end
                    low = waiting
                end
            end
        end
        -- The stock experimental bomber manager indexes its own zone even
        -- when an aircraft's turning arc took it beyond the map. Keep the
        -- current order and retry next pass. Only inspect a Nemesis wing.
        -- The reference hull is a cheap membership test for this category
        -- request. The actual flight can contain other experimental hulls.
        if free[1] and EntityCategoryContains(category, 'xsa0402') and DedicatedWing(sub) then
            for i = table.getn(free), 1, -1 do
                local unit = free[i]
                if M28UnitInfo.IsUnitValid(unit) and unit:GetAIBrain().NemesisAI
                    and EntityCategoryContains(categories.EXPERIMENTAL, unit.UnitId)
                    and EntityCategoryContains(M28UnitInfo.refCategoryBomber, unit.UnitId) then
                    local position = unit:GetPosition()
                    local plateau, zone
                    if position and M28Conditions.IsLocationInPlayableArea(position) then
                        plateau, zone = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(position)
                    end
                    if type(plateau) ~= 'number' or plateau < 0 or type(zone) ~= 'number' or zone <= 0 then
                        table.insert(busy, table.remove(free,i))
                    end
                end
            end
        end
        -- Keep the normal emergency pass, which watches the destination
        -- in M28Orders. The intermediate stop needs its own safety check.
        if free[1] and EntityCategoryContains(category,'ura0107') then
            for i=table.getn(free),1,-1 do
                local unit = free[i]
                local trip = unit.NemesisStops
                if trip then
                    local orders = unit:GetCommandQueue()
                    local current = orders[1] and orders[1].commandType
                    local brain = unit:GetAIBrain()
                    local first = current==25 and orders[2] and orders[2].commandType==24
                    if GetGameTimeSeconds()<trip.expires and brain==trip.owner and brain.NemesisAI
                        and (M28Orders.bDontConsiderCombinedArmy or unit.M28Active)
                        and not unit[refbCombatDrop] and not unit[M28UnitInfo.refbSpecialMicroActive]
                        and (first or current==24) and unit:GetCargo()[1] then
                        if current==24 and trip.nextSite and M28UnitInfo.IsUnitValid(trip.first) then
                            M28Orders.NemesisNextStop(unit,trip,orders)
                        elseif first then
                            local area,intel = M28Map.GetLandOrWaterZoneData(trip.stop,true,team)
                            -- Very small contact reports (up to 3 threat)
                            -- need not divert an aircraft. Keep the zone's
                            -- danger, strike and anti-air vetoes independent.
                            if not area or not intel or intel[M28Map.subrefbDangerousEnemiesInThisLZ]
                                or (intel[M28Map.subrefTThreatEnemyCombatTotal] or 0)>3
                                or (intel[M28Map.refiEnemyAirToGroundThreat] or 0)>0
                                or IsThereAAInZone(intel,false,30,60)
                                or M28Conditions.IsTargetNearActiveNukeTarget(trip.stop,team,65) then
                                -- Try the next safe stop even when no one disembarked.
                                trip.skipped=true
                                -- The normal emergency pass can still override it.
                                M28Orders.IssueTrackedTransportUnload(unit,trip.goal,nil,false,'NemSkip',false)
                            end
                        end
                        table.insert(busy,table.remove(free,i))
                    else
                        unit.NemesisStops=nil
                    end
                end
            end
        end
        return free, low, busy, special
    end
    local standardIntercept = AssignAirAATargets
    local standardStrike = AssignTorpOrBomberTargets
    local standardSortie = CommitIdleAirSortie

    -- The first T1 bomber bypasses idle sorties. Give it the same
    -- expansion targets without taking over an active base or naval run.
    local hunt = ApplyEngiHuntingBomberLogic
    ApplyEngiHuntingBomberLogic = function(bomber, sub, team)
        if not bomber[rebEarlyBomberTargetBase] and not bomber[refiBomberTargetNavalEngiWZ]
            and GetGameTimeSeconds() < 390 and DedicatedWing(sub) and raid(bomber, sub, team) then
            bomber[rebEarlyBomberTargetBase] = false
            M28Team.tAirSubteamData[sub][M28Team.reftiTimeOfLastEngiHunterBomberOrder] = GetGameTimeSeconds()
            return
        end
        return hunt(bomber, sub, team)
    end

    -- A nearby hostile aircraft is not necessarily a contact. The air
    -- manager can pass an entire enemy formation around a single sighting.
    local function detected(target, army)
        local contact = target and target.GetBlip and target:GetBlip(army)
        return contact and not contact:IsKnownFake(army)
            and (contact:IsSeenNow(army) or contact:IsOnRadar(army) or contact:IsOnOmni(army))
    end

    local function currentTargets(targets, sub)
        local brains = M28Team.tAirSubteamData[sub][M28Team.subreftoFriendlyM28Brains]
        local candidates
        for i, target in targets do
            local found = false
            if M28UnitInfo.IsUnitValid(target) then
                for _, brain in brains do
                    if detected(target, brain:GetArmyIndex()) then found = true break end
                end
            end
            if not found then
                if not candidates then
                    candidates = {}
                    for j=1,i-1 do candidates[j] = targets[j] end
                end
            elseif candidates then table.insert(candidates, target) end
        end
        return candidates or targets
    end

    AssignAirAATargets = function(fighters, targets, team, sub, assigned, last, sendAll)
        if not DedicatedWing(sub) then
            return standardIntercept(fighters, targets, team, sub, assigned, last, sendAll)
        end
        local contacts = currentTargets(targets, sub)
        if contacts[1] then return intercept(fighters, contacts, team, sub, assigned, last, sendAll) end
    end
    AssignTorpOrBomberTargets = function(wing, targets, sub, forceGround, priority, ignoreMicro, overkill)
        local fn = DedicatedWing(sub) and strike or standardStrike
        return fn(wing, targets, sub, forceGround, priority, ignoreMicro, overkill)
    end
    -- Count only aircraft left over after priority tasks and offensive
    -- sorties. Track each owner's reserve separately, even on allied teams.
    local function RecordTorpedoReserve(sub, rest)
        local counts = {}
        if rest and rest[24] then
            for _, unit in rest do
                local fuel = unit:GetFuelRatio()
                if (M28Orders.bDontConsiderCombinedArmy or unit.M28Active)
                    and not unit[M28UnitInfo.refbSpecialMicroActive]
                    and not unit[M28UnitInfo.refbProjectilesMeanShouldRefuel]
                    and (fuel < 0 or fuel >= 0.6) and M28UnitInfo.GetUnitHealthPercent(unit) > 0.85 then
                    local brain = unit:GetAIBrain()
                    counts[brain] = (counts[brain] or 0) + 1
                end
            end
        end
        local now = GetGameTimeSeconds()
        for _, brain in M28Team.tAirSubteamData[sub][M28Team.subreftoFriendlyM28Brains] do
            local idle = counts[brain] or 0
            local reserve = brain.NemesisTorpedoReserve
            if idle < 24 then
                brain.NemesisTorpedoReserve = nil
            else
                if not reserve or now - reserve.sample > 8 then
                    reserve = {since=now}
                    brain.NemesisTorpedoReserve = reserve
                end
                reserve.sample, reserve.idle = now, idle
            end
        end
    end

    CommitIdleAirSortie = function(team, sub, role, wing)
        if not DedicatedWing(sub) then return standardSortie(team, sub, role, wing) end
        local rest = sortie(team, sub, role, wing)
        if role == 'torpedo' then RecordTorpedoReserve(sub, rest) end
        return rest
    end
    local LandOwner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    -- A wreck can justify an engineer flight even when its zone has no
    -- vacant extractors. Keep the same transport through the loading pass.
    local function WreckFlight(brain, team, transport, now)
        local id = transport:GetEntityId()
        local data = M28Team.tTeamData[team]
        local best, value
        local pos = transport:GetPosition()
        local from, cell = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(pos)
        if not from or not cell or cell <= 0 then return end
        local empty = M28Utilities.IsTableEmpty(transport:GetCargo())
        local free = transport:IsIdleState() and empty
        local active = transport.NemesisCargo
        if active and empty then
            active.delivered = true
            transport.NemesisCargo = nil
        end
        for _, r in brain.NemesisObservedWrecks do
            local age = now - r.time
            if not r.delivered and r.dropZone and age < (r.flight and 60 or 35) and not r.collecting
                and (r.flight == id or (not r.flight and free and brain:GetEconomyStoredRatio('MASS') < 0.95)) then
                local p, z = r.dropPlateau, r.dropZone
                local zone, state = M28Engineer.NemesisSafeWreckZone(team, p, z, {r.x, 0, r.z})
                local island = zone and zone[M28Map.subrefLZIslandRef]
                local failures = data[M28Team.refiLastFailedIslandAndZoneDropTime]
                local recent = failures and failures[island]
                if island and now - (recent and recent[z] or -300) > 180
                    and (state[M28Map.subrefiThreatEnemyGroundAA] or 0) == 0
                    and (r.flight == id or (state[M28Map.refiTransportRecentUnloadCount] or 0) == 0)
                    and (not state.NemesisWreckFlight or state.NemesisWreckFlight <= now or r.flight == id)
                    and (r.flight == id or M28Utilities.IsTableEmpty(state[M28Map.subrefTEngineersTravelingHere]))
                    and not M28Conditions.IsTargetNearActiveNukeTarget(zone[M28Map.subrefMidpoint], team, 65) then
                    local dist = M28Utilities.GetDistanceBetweenPositions(pos, zone[M28Map.subrefMidpoint])
                    local score = r.mass * (60-age) / (100+dist)
                    if r.flight == id then score = 1000000 end
                    if (r.flight == id or dist >= 90) and (not value or score > value)
                        and not DoesEnemyHaveAAThreatAlongPath(team, from, cell, p, z, false, 60, nil, false,
                            brain.M28AirSubteam, true, nil, pos) then
                        best, value = r, score
                    end
                end
            end
        end
        if best then
            local p,z = best.dropPlateau,best.dropZone
            local zone = M28Map.tAllPlateaus[p][M28Map.subrefPlateauLandZones][z]
            zone[M28Map.subrefLZTeamData][team].NemesisWreckFlight = best.time + 60
            best.flight = id
            transport.NemesisPickupTick = now
            if not empty then transport.NemesisCargo = best end
            return zone[M28Map.subrefLZIslandRef], p, z
        end
    end

    -- Resource and salvage flights keep first claim. A spare T1 ferry
    -- can open one sheltered coastal airfield even without a mass marker.
    local function safeCoast(area, team)
        local state = area[M28Map.subrefLZTeamData] and area[M28Map.subrefLZTeamData][team]
        return state and not area[M28Map.subrefbPacifistArea] and not state[M28Map.subrefLZbCoreBase]
            and not state[M28Map.subrefLZbSharedHumanBase] and not state[M28Map.subrefbEnemiesInThisOrAdjacentLZ]
            and not state[M28Map.subrefbDangerousEnemiesInThisLZ] and (state[M28Map.refiModDistancePercent] or 1) < 0.6
            and (state[M28Map.refiEnemyAirToGroundThreat] or 0) == 0 and (state[M28Map.subrefiThreatEnemyGroundAA] or 0) == 0
            and (state[M28Map.refiTransportRecentUnloadCount] or 0) == 0
            and M28Utilities.IsTableEmpty(state[M28Map.subrefTEngineersTravelingHere])
            and not M28Conditions.IsTargetNearActiveNukeTarget(area[M28Map.subrefMidpoint], team, 65)
    end

    local function clearFlight(brain, ship, p, z)
        local pos = ship:GetPosition()
        local from, cell = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(pos)
        return from and cell and cell > 0 and not DoesEnemyHaveAAThreatAlongPath(brain.M28Team, from, cell,
            p, z, false, 30, nil, false, brain.M28AirSubteam, true, nil, pos)
    end

    local function outpostDrop(brain, ship, now)
        local team, plan = brain.M28Team, brain.NemesisIslandFlight
        if now < 270 or now > (plan and plan.untilTime or 900) or brain.NemesisPersonality ~= 'nemesisai'
            or brain.NemesisFallback or brain.NemesisOutpostOrdered or ship[refbCombatDrop] or ship.NemesisCargo
            or ship[M28UnitInfo.refbSpecialMicroActive] or not (M28Orders.bDontConsiderCombinedArmy or ship.M28Active)
            or not EntityCategoryContains(M28UnitInfo.refCategoryTransport * categories.TECH1, ship.UnitId)
            or LandOwner(team, M28Team, M28Map, M28Overseer) ~= brain then return end
        if plan then
            -- The transport manager asks again on loading and in flight.
            -- Keep the destination through transit, never through a second pickup.
            if plan.ship ~= ship:GetEntityId() then return end
            local cargo = ship:GetCargo()
            local empty = M28Utilities.IsTableEmpty(cargo)
            if plan.loaded and empty then
                plan.untilTime = 0
                return
            end
            if not empty and not plan.loaded then
                for _, unit in cargo do
                    if not EntityCategoryContains(M28UnitInfo.refCategoryEngineer - categories.COMMAND, unit.UnitId) then
                        plan.untilTime, plan.expires = 0, 0
                        return
                    end
                end
                local area = M28Map.tAllPlateaus[plan.plateau][M28Map.subrefPlateauLandZones][plan.zone]
                if not safeCoast(area, team) or not clearFlight(brain, ship, plan.plateau, plan.zone) then
                    plan.untilTime, plan.expires = 0, 0
                    return
                end
                plan.loaded = true
                plan.untilTime = now + 120
            end
            return plan.island, plan.plateau, plan.zone
        end
        if (M28Map.iMapSize or 0) < 512 or now < (brain.NemesisOutpostCheck or 0) or not ship:IsIdleState()
            or not M28Utilities.IsTableEmpty(ship:GetCargo()) then return end
        brain.NemesisOutpostCheck = now + 20
        local wing = M28Team.tAirSubteamData[brain.M28AirSubteam]
        local home = M28Map.GetPlayerStartPosition(brain)
        local distance = M28Utilities.GetDistanceBetweenPositions
        if not home or not wing or wing[M28Team.refbFarBehindOnAir] or brain[M28Overseer.refbCloseToUnitCap]
            or distance(ship:GetPosition(), home) > 100 or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) < 7
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryEngineer * categories.LAND - categories.COMMAND) < 8
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryAirFactory) < 1
            or brain:GetEconomyStored('MASS') < 100 or brain:GetEconomyStored('ENERGY') < 1200 then return end
        local main = NavUtils.GetLabel('Land', home)
        if not main or main <= 0 then return end
        local failed = M28Team.tTeamData[team][M28Team.refiLastFailedIslandAndZoneDropTime]
        local best, score
        for p, region in M28Map.tAllPlateaus do
            local deposits = region[M28Map.subrefPlateauIslandMexCount]
            for z, area in region[M28Map.subrefPlateauLandZones] or {} do
                local island, point = area[M28Map.subrefLZIslandRef], area[M28Map.subrefMidpoint]
                local size = area[M28Map.subrefLZTotalSegmentCount] or 0
                local last = failed and failed[island]
                if island and island > 0 and island ~= main and point and size >= 300
                    and deposits and deposits[island] == 0
                    and not M28Utilities.IsTableEmpty(area[M28Map.subrefAdjacentWaterZones])
                    and now - (last and last[z] or -300) > 180 and safeCoast(area, team) then
                    local dist = distance(home, point)
                    local value = math.min(size, 800) / (250 + dist)
                    if dist > 130 and dist < 850 and (not score or value > score)
                        and NavUtils.GetLabel('Land', point) == island and M28Conditions.IsLocationInPlayableArea(point)
                        and brain:GetNumUnitsAroundPoint(categories.FACTORY + categories.ENGINEER, point, 80, 'Ally') == 0
                        and clearFlight(brain, ship, p, z) then
                        best = {island=island, plateau=p, zone=z, ship=ship:GetEntityId(), untilTime=now+55, expires=now+240}
                        score = value
                    end
                end
            end
        end
        if best then
            brain.NemesisIslandFlight = best
            return best.island, best.plateau, best.zone
        end
    end

    local islandDrop = GetIslandPlateauAndLandZoneForTransportToTravelTo
    GetIslandPlateauAndLandZoneForTransportToTravelTo = function(team, transport)
        local brain = transport:GetAIBrain()
        local now = GetGameTimeSeconds()
        if brain.NemesisAI and now < (brain.NemesisRecoverUntil or 0)
            and LandOwner(team, M28Team, M28Map, M28Overseer)
            and not transport[refbCombatDrop] and not transport[M28UnitInfo.refbSpecialMicroActive] then
            local island, plateau, zone = WreckFlight(brain, team, transport, now)
            if island then return island, plateau, zone end
        end
        local island, plateau, zone = islandDrop(team, transport)
        if not island and brain.NemesisAI then
            island, plateau, zone = outpostDrop(brain, transport, now)
        end
        -- The caller may compare a small island with a farther land zone
        -- and then restore the island. Leave both alternatives uncapped.
        if brain.NemesisAI and island then transport.NemesisIslandTick = now end
        return island, plateau, zone
    end

    -- Reserve one seat only. Waiting for an expansion crew can cost the
    -- whole wreck. This affects only the current reclaim assignment.
    local capacity = GetTransportEngiCargoAndRemainingCapacity
    GetTransportEngiCargoAndRemainingCapacity = function(transport, tech)
        local count, room = capacity(transport, tech)
        if transport.NemesisPickupTick == GetGameTimeSeconds() then
            return count, math.min(room, math.max(0, 1-count))
        end
        if transport.NemesisShuttleTick == GetGameTimeSeconds() and not transport[refbCombatDrop]
            and transport.NemesisIslandTick ~= GetGameTimeSeconds() then
            return count, math.min(room,math.max(0,(transport.NemesisLift and 3 or 2)-count))
        end
        return count, room
    end
end

-- Rotate spare scouts across rival production areas. Stock priority
-- requests and commander survival keep first claim on the scout pool.
do
    local available=GetAvailableLowFuelAndInUseAirUnits
    local Intel=import('/mods/nemesis-ai/lua/AI/NemesisIntel.lua')
    local Strategy=import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua')
    local function ReconOwner(brain,team,data,now)
        if not brain or not brain.NemesisAI or brain.Human or brain.M28Easy or brain.NemesisRetired
            or brain.M28IsDefeated or brain.NemesisFallback or brain.M28Team~=team
            or (brain.IsDefeated and brain:IsDefeated())
            or not Strategy.LandOwner(team,M28Team,M28Map,M28Overseer)
            or data[M28Team.refbFarBehindOnAir] or now<(brain.NemesisScreenUntil or 0)
            or now<(brain.NemesisAirUntil or 0)
            or not M28Utilities.IsTableEmpty(data[M28Team.reftPriorityUnitsWantingAirScout]) then return false end
        local acu=brain:GetListOfUnits(categories.COMMAND,false,true)[1]
        if not M28UnitInfo.IsUnitValid(acu) or acu:GetAIBrain()~=brain
            or M28UnitInfo.GetUnitHealthPercent(acu)<0.7 then return false end
        local _,state=M28Map.GetLandOrWaterZoneData(acu:GetPosition(),true,team)
        return state and not state[M28Map.subrefbDangerousEnemiesInThisLZ]
            and (state[M28Map.refiEnemyAirToGroundThreat] or 0)==0
    end
    -- Destination safety is shared by the candidates for this one
    -- assignment. Flights already en route still recheck AA every pass.
    local function reconDestination(team,point,now)
        if not M28Conditions.IsLocationInPlayableArea(point)
            or M28Conditions.IsTargetNearActiveNukeTarget(point,team,65) then return end
        local area,state=M28Map.GetLandOrWaterZoneData(point,true,team)
        if not area or not state then return end
        local seen=state[M28Map.refiTimeLastHadVisual]
        if (now and seen and now-seen<45) or (state[M28Map.refiRecentlyFailedScoutAttempts] or 0)>=2
            or (state[M28Map.refiEnemyAirAAThreat] or 0)>0 or IsThereAAInZone(state,false,0,0) then return end
        local p,z=M28Map.GetClosestPlateauOrZeroAndZoneToPosition(point)
        if p and p>=0 and z and z>0 then return p,z end
    end
    local function reconRoute(team,sub,origin,from,cell,p,z)
        return from and from>=0 and cell and cell>0
            and not DoesEnemyHaveAAThreatAlongPath(team,from,cell,p,z,false,0,1,false,sub,false,nil,origin)
    end
    local function continueRecon(team,sub,origin,point)
        if M28Utilities.GetDistanceBetweenPositions(origin,point)<=20 then return false end
        local p,z=reconDestination(team,point)
        if not p then return false end
        local from,cell=M28Map.GetClosestPlateauOrZeroAndZoneToPosition(origin)
        return reconRoute(team,sub,origin,from,cell,p,z)
    end
    local function ReconReady(unit,brain)
        if not M28UnitInfo.IsUnitValid(unit) then return false end
        local fuel=unit:GetFuelRatio()
        return unit:GetAIBrain()==brain
            and (M28Orders.bDontConsiderCombinedArmy or unit.M28Active)
            and not unit[M28UnitInfo.refbSpecialMicroActive] and not unit:IsUnitState('Attached')
            and M28UnitInfo.GetUnitHealthPercent(unit)>=0.85 and (fuel<0 or fuel>=0.65)
    end
    local function nearestScout(free,brain,team,sub,point,plateau,zone)
        local choice,dist
        -- With detailed checks disabled, AA depends only on the two zones.
        -- Reuse the last origin only while choosing a scout for this target.
        local lastFrom,lastCell,safe
        for i,unit in free do
            if ReconReady(unit,brain) then
                local origin=unit:GetPosition()
                local d=M28Utilities.GetDistanceBetweenPositions(origin,point)
                -- Preserve the first safe scout on ties.
                if not dist or d<dist then
                    local from,cell=M28Map.GetClosestPlateauOrZeroAndZoneToPosition(origin)
                    if from~=lastFrom or cell~=lastCell then
                        safe=reconRoute(team,sub,origin,from,cell,plateau,zone)
                        lastFrom,lastCell=from,cell
                    end
                    if safe then choice,dist=i,d end
                end
            end
        end
        return choice
    end
    GetAvailableLowFuelAndInUseAirUnits=function(team,sub,category,torps,snipe)
        local free,low,busy,special=available(team,sub,category,torps,snipe)
        if category~=M28UnitInfo.refCategoryAirScout then return free,low,busy,special end
        local data=M28Team.tAirSubteamData[sub]
        local now=GetGameTimeSeconds()
        if not data then return free,low,busy,special end
        for i=table.getn(free),1,-1 do
            local unit=free[i]
            local trip=unit.NemesisReconTrip
            if trip then
                local brain=unit:GetAIBrain()
                local orders=unit[M28Orders.reftiLastOrders]
                local order=orders and orders[1]
                local point=order and order[M28Orders.subreftOrderPosition]
                if brain==trip.owner and now<trip.expires and ReconReady(unit,brain) and ReconOwner(brain,team,data,now)
                    and order and order[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueMove and point
                    and point[1]==trip.point[1] and point[3]==trip.point[3]
                    and continueRecon(team,sub,unit:GetPosition(),trip.point) then
                    table.insert(busy,table.remove(free,i))
                else unit.NemesisReconTrip=nil end
            end
        end
        if not free[2] then return free,low,busy,special end
        local roster = M28Team.tTeamData and M28Team.tTeamData[team]
        local many = roster and table.getn(roster[M28Team.subreftoEnemyBrains] or {})>=5
        if now<(many and 20 or 180) then return free,low,busy,special end
        for _,brain in data[M28Team.subreftoFriendlyM28Brains] or {} do
            if now>=(brain.NemesisReconUntil or 0) and ReconOwner(brain,team,data,now) then
                local targets=Intel.ReconTargets(brain,M28Map.PlayerStartPoints,now)
                local burst=many and free[6] and 2 or 1
                for _,target in targets do
                    local plateau,zone=reconDestination(team,target.point,now)
                    local choice=plateau and nearestScout(free,brain,team,sub,target.point,plateau,zone)
                    if choice then
                        local unit=free[choice]
                        M28Orders.IssueTrackedMove(unit,target.point,10,false,'NemRecon',false)
                        unit[reftScoutAssignedPlateauAndZoneRef]={plateau,zone}
                        unit.NemesisReconTrip={owner=brain,point=target.point,expires=now+45}
                        brain.NemesisReconUntil=now+45
                        Intel.ReconAssigned(brain,target.army,now,target.age)
                        table.insert(busy,table.remove(free,choice))
                        burst=burst-1
                        if burst==0 then break end
                    end
                end
            end
            if not free[2] then break end
        end
        return free,low,busy,special
    end
end

-- A wide connected front can have long walks even with no island drops.
-- Use public deposit markers and the team's AA estimate to decide if the
-- first transport is worth its cost. The regular flight planner owns it.
do
    local LandDuel = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandDuel
    function NemesisWideFront(brain)
        return (M28Map.iMapSize or 0) >= 768 and GetGameTimeSeconds() < 600
            and (brain[M28Overseer.refiDistanceToNearestEnemyBase] or 0) >= 450
            and not brain[M28Overseer.refbCloseToUnitCap] and LandDuel(brain,M28Team,M28Map,M28Overseer,true)
    end

    function NemesisLongWalk(brain)
        local home = M28Map.GetPlayerStartPosition(brain)
        local plateau, start = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(home)
        if not plateau or plateau <= 0 or not start or start <= 0 then return false end
        local region = M28Map.tAllPlateaus[plateau]
        local zones = region and region[M28Map.subrefPlateauLandZones]
        if not zones or not zones[start] then return false end
        local island = zones[start][M28Map.subrefLZIslandRef]
        if not island or island <= 0 then return false end
        local team = brain.M28Team
        local state = zones[start][M28Map.subrefLZTeamData][team]
        local goal = state and state[M28Map.reftClosestEnemyBase]
        if not goal then return false end
        -- Buy only for a live destination accepted by the regular planner.
        -- The shortlist accounts for local reclaim and nearby deposits.
        -- Check the actual markers for friendly occupancy, never query
        -- remote enemy units or test buildability under fog of war.
        local plans = M28Team.tTeamData[team]
        local choices = plans[M28Team.reftTransportFarAwaySameIslandPlateauLandZoneDropShortlist]
        local failed = plans[M28Team.refiLastFailedIslandAndZoneDropTime]
        local cooldown = failed and failed[island]
        local now = GetGameTimeSeconds()
        for _, entry in choices or {} do
            local z = entry[2]
            local area = entry[1] == plateau and zones[z]
            local state = area and area[M28Map.subrefLZTeamData][team]
            local point = area and area[M28Map.subrefMidpoint]
            if state and point and area[M28Map.subrefLZIslandRef] == island
                and not area[M28Map.subrefbPacifistArea] and not state[M28Map.subrefbDangerousEnemiesInThisLZ]
                and (not cooldown or now - (cooldown[z] or -300) > 180)
                and M28Utilities.IsTableEmpty(state[M28Map.subrefTEngineersTravelingHere]) then
                local dist = M28Utilities.GetDistanceBetweenPositions(home,point)
                if dist >= 260 and dist < M28Utilities.GetDistanceBetweenPositions(point,goal)
                    and not DoesEnemyHaveAAThreatAlongPath(team,plateau,start,plateau,z,false,30,nil,false,brain.M28AirSubteam,true,nil,home) then
                    for _,marker in area[M28Map.subrefLZOrWZMexLocations] or {} do
                        if not brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryMex,marker,2,'Ally')[1] then return true end
                    end
                end
            end
        end
        return false
    end

    local far = GetFarAwayLandZoneOnCurrentIslandForTransportToTravelTo
    GetFarAwayLandZoneOnCurrentIslandForTransportToTravelTo = function(team,unit)
        local island, plateau, zone = far(team,unit)
        if island and plateau and zone and unit.NemesisIslandTick ~= GetGameTimeSeconds()
            and not unit[refbCombatDrop] and not unit.NemesisCargo
            and not unit[M28UnitInfo.refbSpecialMicroActive] and (M28Orders.bDontConsiderCombinedArmy or unit.M28Active)
            and EntityCategoryContains(M28UnitInfo.refCategoryTransport * categories.TECH1,unit.UnitId)
            and NemesisWideFront(unit:GetAIBrain()) then
            -- Same-island drops only. A second worker can bring a forward
            -- factory online while the first engineer builds an extractor.
            unit.NemesisShuttleTick = GetGameTimeSeconds()
            unit.NemesisShuttlePlateau, unit.NemesisShuttleZone = plateau, zone
        end
        return island,plateau,zone
    end
end

-- Put currently available interceptors between the ACU and incoming
-- fighters before the normal manager allocates distant patrols.
do
    local available = GetAvailableLowFuelAndInUseAirUnits
    local cover = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').FighterCover
    local function ScreenOwner(brain, free, busy)
        local plan = cover(brain,M28Team,M28Map,M28Overseer,M28UnitInfo,M28Utilities)
        if plan and plan.risk and plan.acu then
            local cap = plan.alert and plan.goal or 4
            local blip = plan.target and M28UnitInfo.IsUnitValid(plan.target) and plan.target:GetBlip(brain:GetArmyIndex())
            local engage = blip and not IsDestroyed(blip) and blip:IsSeenNow(brain:GetArmyIndex())
                and not blip:IsKnownFake(brain:GetArmyIndex())
                and M28Utilities.GetDistanceBetweenPositions(plan.point,plan.target:GetPosition()) < 80
            for i=table.getn(free),1,-1 do
                local u = free[i]
                if cap <= 0 then break end
                if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain() == brain
                    and EntityCategoryContains(categories.TECH1,u.UnitId) and not u[M28UnitInfo.refbSpecialMicroActive]
                    and (M28Orders.bDontConsiderCombinedArmy or u.M28Active) and not u:IsUnitState('Attached')
                    and (u:GetFuelRatio() < 0 or u:GetFuelRatio() > 0.3) then
                    if engage and cap > (plan.goal - 4) then
                        TargetUnitWithAirAA(u,plan.target)
                    else
                        M28Orders.IssueTrackedAttackMove(u,plan.point,14,false,'NemCover',false)
                    end
                    table.insert(busy,table.remove(free,i))
                    cap = cap - 1
                end
            end
        end
    end
    GetAvailableLowFuelAndInUseAirUnits = function(team, sub, category, torps, snipe)
        local free, low, busy, special = available(team, sub, category, torps, snipe)
        if category == M28UnitInfo.refCategoryAirAA and free[1] then
            local data = M28Team.tAirSubteamData[sub]
            for _, brain in data and data[M28Team.subreftoFriendlyM28Brains] or {} do
                if brain.NemesisAI then ScreenOwner(brain, free, busy) end
            end
        end
        return free,low,busy,special
    end
end

-- @NEMESIS PART Expansion
