-- A battery firing into home can make every land zone withdraw at once.
-- Commit a bounded local group to the firing position, never to a chase.
do
    local Strategy = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua')
    local assault = {ual0401=true, url0402=true, xrl0403=true, xsl0401=true}
    local armor = M28UnitInfo.refCategoryMobileDFLand * (categories.TECH2 + categories.TECH3)
        - categories.COMMAND - categories.SUBCOMMANDER - categories.ENGINEER
        - categories.ARTILLERY - categories.EXPERIMENTAL - M28UnitInfo.refCategorySkirmisher
    local defenders = armor + categories.LAND * categories.EXPERIMENTAL
    local obstacles = M28UnitInfo.refCategoryMobileDFLand + M28UnitInfo.refCategoryPD + categories.COMMAND
    local function distance(a,b) return M28Utilities.GetDistanceBetweenPositions(a,b) end

    local function manageable(u,brain,now)
        if not M28UnitInfo.IsUnitValid(u) or u:GetAIBrain()~=brain
            or not (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
            or u[M28UnitInfo.refbSpecialMicroActive] or u:IsUnitState('Attached')
            or u.NemesisRecovery or u.NemesisBattery or u[refoAssignedUnitToGuard] or u[refiRaidingTargetZone]
            or u:GetFractionComplete()<1 then return false end
        local q=u[M28Orders.reftiLastOrders]
        local first=q and q[1]
        if not first then return true end
        local kind=first[M28Orders.subrefiOrderType]
        return not q[2] and (first.iM28AdvanceUntil or 0)<=now and (first.NemesisEscortUntil or 0)<=now
            and (kind==M28Orders.refiOrderIssueMove or kind==M28Orders.refiOrderIssueAggressiveMove)
    end

    local function available(u,brain,now)
        return manageable(u,brain,now) and u:GetHealth()>=u:GetMaxHealth()*0.5
    end

    -- Release only an exact command we still own. A replacement, a queue
    -- or a handoff to emergency micro belongs to its new controller.
    local function release(u,brain,now)
        local order=u.NemesisReliefOrder
        if not order then return end
        u.NemesisReliefOrder=nil
        if manageable(u,brain,now) then
            local q=u[M28Orders.reftiLastOrders]
            if q and q[1]==order then M28Orders.IssueTrackedClearCommands(u) end
        end
    end

    local function plan(brain,now)
        local home=M28Map.GetPlayerStartPosition(brain,false)
        local gun=Strategy.BatteryTarget(brain,function(u,entry)
            return (entry.homeUntil or 0)>now and distance(home,u:GetPosition())<=140
                and (not entry.firedFrom or distance(entry.firedFrom,u:GetPosition())<=24)
                and EntityCategoryContains(categories.LAND + categories.STRUCTURE,u.UnitId)
        end)
        if not gun then return end
        local point=gun:GetPosition()
        local x,z=point[1],point[3]
        if GetTerrainHeight(x,z)<GetSurfaceHeight(x,z)
            or M28Conditions.IsTargetNearActiveNukeTarget(point,brain.M28Team,65) then return end
        local opposition=0
        for _,v in brain:GetUnitsAroundPoint(obstacles,point,65,'Enemy') do
            if Strategy.BatteryContact(brain,v) and v:GetFractionComplete()>=0.8 and not v:IsUnitState('Attached') then
                if EntityCategoryContains(categories.EXPERIMENTAL + categories.COMMAND,v.UnitId) then return end
                local weight=EntityCategoryContains(categories.STRUCTURE,v.UnitId) and 3 or 1
                opposition=opposition+weight*(v:GetBlueprint().Economy.BuildCostMass or 0)
            end
        end
        -- Do not send a Colossus through a whole enemy army. A second
        -- check below also scales the limit for smaller defending groups.
        if opposition>26000 then return end
        local group,heavy,count,strength={},false,0,0
        for _,u in brain:GetUnitsAroundPoint(defenders,home,145,'Ally') do
            local exp=assault[u.UnitId]
            if ((exp and not heavy) or (count<16 and EntityCategoryContains(armor,u.UnitId)))
                and available(u,brain,now) and distance(u:GetPosition(),point)<=190 and u:CanPathTo(point) then
                if exp then heavy=true else count=count+1 end
                group[u]=true
                strength=strength+(u:GetBlueprint().Economy.BuildCostMass or 0)*u:GetHealth()/u:GetMaxHealth()
            end
        end
        if (heavy or count>=5) and strength>=opposition*1.25 then
            return {group=group,point=point}
        end
    end

    local function direct(u,point)
        local q=u[M28Orders.reftiLastOrders]
        local old=q and q[1]
        if old and u.NemesisReliefOrder==old and distance(point,old[M28Orders.subreftOrderPosition])<=16 then return true end
        M28Orders.IssueTrackedAggressiveMove(u,point,3,false,'NemRelief',false)
        q=u[M28Orders.reftiLastOrders]
        local new=q and q[1]
        if new and new~=old and not q[2] and new[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueAggressiveMove
            and distance(new[M28Orders.subreftOrderPosition],point)<=3 then
            u.NemesisReliefOrder=new
            return true
        end
    end

    function NemesisScreenRelief(team,units,now)
        local brain=units[1]:GetAIBrain()
        if not brain.NemesisHomeFireUntil then return units end
        local previous=brain.NemesisRelief
        if now>=brain.NemesisHomeFireUntil or brain.NemesisFallback
            or Strategy.LandOwner(team,M28Team,M28Map,M28Overseer)~=brain then
            brain.NemesisHomeFireUntil=nil
            brain.NemesisRelief=nil
        elseif (brain.NemesisReliefCheck or 0)<=now then
            brain.NemesisReliefCheck=now+2
            brain.NemesisRelief=plan(brain,now)
        end
        local job=brain.NemesisRelief
        if previous and previous~=job then
            for unit,_ in previous.group do
                if not job or not job.group[unit] then release(unit,brain,now) end
            end
        end
        if not job then return units end
        local remaining
        for i,u in units do
            if job.group[u] and available(u,brain,now) and direct(u,job.point) then
                if not remaining then
                    remaining={}
                    for j=1,i-1 do remaining[j]=units[j] end
                end
            else
                release(u,brain,now)
                if remaining then table.insert(remaining,u) end
            end
        end
        return remaining or units
    end
end
