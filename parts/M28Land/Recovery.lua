
-- Damaged assault experimentals leave the attack pool until they have a
-- usable hull again. This owns no global micro flags or permanent unit lists.
do
    local policy = import('/mods/nemesis-ai/lua/AI/NemesisExperimental.lua')
    local function distance(a,b) return M28Utilities.GetDistanceBetweenPositions(a,b) end
    local function valid(unit)
        return M28UnitInfo.IsUnitValid(unit) and not unit:BeenDestroyed()
    end

    local function controlled(brain,unit)
        return valid(unit) and unit:GetAIBrain() == brain
            and (M28Orders.bDontConsiderCombinedArmy or unit.M28Active)
            and policy.Allowed(brain,M28Team,M28Map,M28Overseer)
            and not unit:IsUnitState('Attached') and not unit:IsUnitState('TransportLoading')
            and (unit.UnitId ~= 'uel0401' or M28Utilities.IsTableEmpty(unit:GetCargo()))
            and not unit:IsUnitState('Building') and not unit:IsUnitState('Upgrading')
    end

    local function quiet(brain,p)
        if M28Conditions.IsTargetNearActiveNukeTarget(p,brain.M28Team,65) then return false end
        local zone,intel = M28Map.GetLandOrWaterZoneData(p,true,brain.M28Team)
        if not zone or not intel or zone[M28Map.subrefbPacifistArea] or intel[M28Map.subrefLZbSharedHumanBase]
            or intel[M28Map.subrefbDangerousEnemiesInThisLZ] or (intel[M28Map.refiEnemyAirToGroundThreat] or 0)>0
            or (intel[M28Map.subrefThreatEnemyDFStructures] or 0)>0 then return false end
        for _, enemy in brain:GetUnitsAroundPoint(categories.ALLUNITS - categories.SCOUT,p,70,'Enemy') do
            if policy.Seen(brain,enemy) then return false end
        end
        return true
    end

    -- Even conventional death weapons are friendly-fire hazards. The
    -- Monkeylord detonates off-center and the Colossus falls forward.
    local function clear(brain,u,p)
        for _, ally in brain:GetUnitsAroundPoint(categories.STRUCTURE + categories.COMMAND
                + categories.EXPERIMENTAL,p,21,'Ally') do
            if ally ~= u and valid(ally) then return false end
        end
        return true
    end

    local function destination(brain,u)
        local start = u:GetPosition()
        local home = M28Map.GetPlayerStartPosition(brain,false)
        if not home then return end
        local length = distance(home,start)
        if length <= 72 and u:GetCurrentLayer() == 'Land' and quiet(brain,start) and clear(brain,u,start) then
            return {start[1],start[2],start[3]}
        end
        if length < 38 then return end
        local dx,dz = (start[1]-home[1])/length,(start[3]-home[3])/length
        local layer = M28UnitInfo.GetUnitPathingType(u)
        local label = NavUtils.GetLabel(layer,start)
        if not label or label <= 0 then return end
        local tries = 0
        for _,offset in {{48,0},{42,32},{42,-32},{64,0},{35,48},{35,-48},{16,54},{16,-54}} do
            local x = home[1]+dx*offset[1]-dz*offset[2]
            local z = home[3]+dz*offset[1]+dx*offset[2]
            local p = {x,0,z}
            if M28Conditions.IsLocationInPlayableArea(p) then
                p[2] = GetTerrainHeight(x,z)
                if p[2] >= GetSurfaceHeight(x,z) and NavUtils.GetLabel(layer,p)==label
                    and clear(brain,u,p) and quiet(brain,p) then
                    tries = tries+1
                    if u:CanPathTo(p) then
                        local path,count,travel = NavUtils.PathTo(layer,start,p)
                        if path and count and count > 0 and travel and travel <= distance(start,p)*1.65+24 then
                            local safe = true
                            for i=1,count,math.max(1,math.floor(count/10)) do
                                local node = path[i]
                                if M28Conditions.IsTargetNearActiveNukeTarget(node,brain.M28Team,55) then safe=false break end
                                if distance(node,start)>58 then
                                    local area,state = M28Map.GetLandOrWaterZoneData(node,true,brain.M28Team)
                                    if not area or not state or area[M28Map.subrefbPacifistArea] or state[M28Map.subrefbDangerousEnemiesInThisLZ]
                                        or (state[M28Map.subrefThreatEnemyDFStructures] or 0)>0 then safe=false break end
                                end
                            end
                            if safe then return p end
                        end
                    end
                    if tries>=3 then break end
                end
            end
        end
    end

    local function returnHome(brain,u,job)
        local now = GetGameTimeSeconds()
        local started,progress,best = now,now,distance(u:GetPosition(),job.point)
        local expiry = now + math.min(540,65 + 1.8*best/math.max(1,u:GetBlueprint().Physics.MaxSpeed or 1))
        while u.NemesisRecovery == job and controlled(brain,u) and now < expiry do
            local pos = u:GetPosition()
            local gap = distance(pos,job.point)
            local micro = u[M28UnitInfo.refbSpecialMicroActive]
            if u:GetHealth() >= u:GetMaxHealth()*0.55 or not M28Engineer.NemesisCrewSafe(brain,u,job,now) then break end
            u[M28UnitInfo.refiTimeLastTriedRetreating] = now
            if gap > 7 then
                if job.phase ~= 'return' or now-progress > 14 then break end
                if gap < best-2 then best,progress=gap,now end
                if not micro and now >= (job.nextOrder or 0) then
                    local orders = u[M28Orders.reftiLastOrders]
                    local first = orders and orders[1]
                    if not first or first[M28Orders.subrefiOrderType] ~= M28Orders.refiOrderIssueMove
                        or not first[M28Orders.subreftOrderPosition]
                        or distance(first[M28Orders.subreftOrderPosition],job.point)>3 or u:IsIdleState() then
                        M28Orders.IssueTrackedMove(u,job.point,2,false,'NemReturn',false)
                    end
                    job.nextOrder = now+2
                end
                if now > started+3 and M28Conditions.IsTargetNearActiveNukeTarget(job.point,brain.M28Team,65) then break end
            else
                if not quiet(brain,pos) or not clear(brain,u,pos) or u:GetCurrentLayer() ~= 'Land' then break end
                if job.phase == 'return' then
                    job.phase,job.arrived,expiry = 'recover',now,now+140
                    if not micro and not u:IsIdleState() then M28Orders.IssueTrackedClearCommands(u) end
                end
                if now >= (job.nextCrew or 0) and not micro then
                    job.nextCrew = now+5
                    M28Engineer.NemesisServiceExperimental(brain,u,job,now)
                end
            end
            WaitTicks(11)
            now = GetGameTimeSeconds()
        end
        if u.NemesisRecovery == job then
            -- On successful native reclaim the last engineer keeps harvesting
            -- the new wreck. Never cancel that continuation or another task.
            if job.phase~='salvage' or valid(u) then M28Engineer.NemesisReleaseCrew(brain,job) end
            u.NemesisRecovery = nil
            u.NemesisRecoveryAfter = now+12
        end
    end

    local function inDanger(brain,u,health)
        if health <= 0.11 then return true end
        local now=GetGameTimeSeconds()
        if now<(u.NemesisHeavyCheck or 0) then return false end
        u.NemesisHeavyCheck=now+2
        -- Do not cut short a winning push because of chip damage. A larger
        -- reserve is warranted against a healthier experimental still within striking distance.
        for _,enemy in brain:GetUnitsAroundPoint(categories.MOBILE * categories.EXPERIMENTAL
                * categories.LAND,u:GetPosition(),70,'Enemy') do
            if policy.Seen(brain,enemy) and enemy:GetFractionComplete() == 1
                and enemy:GetHealth() > u:GetHealth() then return true end
        end
        return false
    end

    function NemesisTriage(u)
        if u.NemesisRecovery then return controlled(u.NemesisRecovery.brain,u) end
        if not policy.RecoveryHull[u.UnitId] or not valid(u) or u:GetFractionComplete()<1
            or u:GetHealth() <= 0 or u:GetHealth() > u:GetMaxHealth()*0.25
            or GetGameTimeSeconds() < (u.NemesisRecoveryAfter or 0) then return end
        local brain = u:GetAIBrain()
        if not controlled(brain,u) then return end
        if not inDanger(brain,u,u:GetHealth()/u:GetMaxHealth()) or not policy.Conventional(u) then return end
        u.NemesisRecoveryAfter = GetGameTimeSeconds()+6
        local point = destination(brain,u)
        if not point then return end
        local job = {brain=brain,point=point,phase='return'}
        u.NemesisRecovery = job
        ForkThread(returnHome,brain,u,job)
        return u.NemesisRecovery == job
    end

    function NemesisScreenRecovery(units)
        local remaining
        for i,u in units do
            if policy.RecoveryHull[u.UnitId] and NemesisTriage(u) then
                if not remaining then
                    remaining = {}
                    for j=1,i-1 do remaining[j]=units[j] end
                end
            elseif remaining then table.insert(remaining,u) end
        end
        return remaining or units
    end
end
