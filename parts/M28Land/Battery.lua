-- A mobile battery may outrange a whole AA line by only a few map units.
-- Use a firing point rather than a move through the target. The land-zone
-- planner keeps command of all units for which we cannot secure an order.
do
    local policy = import('/mods/nemesis-ai/lua/AI/NemesisExperimental.lua')
    local guns = {url0304=true,uel0304=true,ual0304=true,xsl0304=true,brl0307=true}
    local AA = (categories.STRUCTURE + categories.LAND * categories.MOBILE) * categories.ANTIAIR
        - categories.EXPERIMENTAL - categories.AIR - categories.NAVAL - categories.UNTARGETABLE
    -- Include emplacements that can stop a push even without a SAM line.
    local positions = AA + M28UnitInfo.refCategoryPD
    local hazards = (categories.LAND + categories.STRUCTURE + categories.NAVAL) * (categories.DIRECTFIRE
        + categories.INDIRECTFIRE + categories.SHIELD + categories.ANTIAIR + categories.COMMAND)
        - categories.AIR - categories.WALL - categories.UNTARGETABLE
    local function distance(a,b) return M28Utilities.GetDistanceBetweenPositions(a,b) end
    local function order(u)
        local queue = u[M28Orders.reftiLastOrders]
        return queue and queue[1]
    end
    local function allowed(b,u)
        return not u.Dead and not u:BeenDestroyed() and u:GetAIBrain()==b
            and (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
            and not u[refoAssignedUnitToGuard] and not u[refiRaidingTargetZone]
            and not u[M28UnitInfo.refbSpecialMicroActive] and not u[M28UnitInfo.refbUnitStuckAlternating]
            and u:GetFractionComplete()==1 and u:GetHealth()>=u:GetMaxHealth()*0.65
            and not u:IsUnitState('Attached') and not u:IsUnitState('TransportLoading')
            and u:GetCurrentLayer()=='Land'
    end

    -- Cache immutable weapon data, never enemy unit state. Use the processed
    -- layer mask because some mod combinations let SAMs attack land units.
    local reach = {}
    local function groundRange(unit)
        local id = unit.UnitId
        if reach[id]==nil then
            local r = 0
            for _,w in unit:GetBlueprint().Weapon or {} do
                local mask = w.FireTargetLayerCapsTable and w.FireTargetLayerCapsTable.Land
                if mask and string.find(mask,'Land') and (w.Damage or 0)>0
                    and not w.ManualFire and not w.EnabledByEnhancement and w.WeaponCategory~='Death' then
                    r=math.max(r,w.MaxRadius or 0)
                end
            end
            reach[id]=r
        end
        return math.max(reach[id],unit[M28UnitInfo.refiDFRange] or 0)
    end

    local weapons={}
    local function cannon(u)
        if weapons[u.UnitId]==nil then
            weapons[u.UnitId]=false
            for _,w in u:GetBlueprint().Weapon or {} do
                -- BlackOps Hailfire uses a low-arc direct-fire rack. Its
                -- effective safe interval against ground-capable SAMs is narrow.
                local rocket=u.UnitId=='brl0307' and w.Label=='MissileRack'
                if (rocket or w.RangeCategory=='UWRC_IndirectFire') and (w.MaxRadius or 0)>=70 and not w.ManualFire then
                    weapons[u.UnitId]={max=w.MaxRadius,min=w.MinRadius or (rocket and 10 or 0),
                        splash=(w.DamageRadius or 0)+3,rocket=rocket}
                    break
                end
            end
        end
        return weapons[u.UnitId]
    end

    local function scan(brain,origin,now,old)
        local front={brain=brain,origin=origin,untilTime=now+3,targets={},danger={},count=0}
        local nearest,focus,stronghold=240
        local armor,static=0,0
        for _,v in brain:GetUnitsAroundPoint(positions,origin,198,'Enemy') do
            if policy.Seen(brain,v) and v:GetFractionComplete()>=0.8 and not v:IsUnitState('Attached') then
                local aa=EntityCategoryContains(AA,v.UnitId)
                if aa or groundRange(v)>=48 then
                    local p=v:GetPosition()
                    local d=distance(origin,p)
                    if v:GetBlueprint().CategoriesHash.MOBILE then d=d+28 end
                    if d<nearest then nearest,focus,stronghold=d,p,not aa end
                end
            end
        end
        if not focus then return front end
        front.focus=focus
        front.previous={}
        local stationary=0
        for _,v in brain:GetUnitsAroundPoint(hazards,origin,260,'Enemy') do
            if policy.Seen(brain,v) and not v:IsUnitState('Attached') and v:GetFractionComplete()>=0.8 then
                local p=v:GetPosition()
                local c=v:GetBlueprint().CategoriesHash
                local range=groundRange(v)
                local aa=EntityCategoryContains(AA,v.UnitId)
                local direct=not aa and c.MOBILE and c.DIRECTFIRE and (c.TECH3 or c.EXPERIMENTAL)
                    and distance(origin,p)<=145 and distance(p,focus)<96
                -- Local fire envelopes. Long-range strategic weapons are handled
                -- by the existing counterbattery and emergency micro.
                if range>0 and range<=165 and distance(origin,p)<range+160 then
                    table.insert(front.danger,{p=p,r=range+(c.MOBILE and 13 or 5)})
                end
                local fixed=aa and c.STRUCTURE
                local parked=false
                if direct or (aa and c.MOBILE and distance(p,focus)<=76) then
                    local id=v:GetEntityId()
                    local prev=old and old.brain==brain and old.previous and old.previous[id]
                    parked=prev and now-prev.when<=5 and now-prev.when>=2 and distance(prev.pos,p)<2
                    front.previous[id]={pos=p,when=now}
                    if direct and not parked then armor=armor+1 end
                    if aa and parked then stationary=stationary+1 end
                end
                if distance(p,focus)<=76 and (fixed or parked or (c.STRUCTURE and (c.SHIELD or range>=48))) then
                    if aa then
                        front.count=front.count+1
                        if c.STRUCTURE then static=static+1 end
                    end
                    local score=distance(origin,p)-(aa and 9 or 0)-(c.SHIELD and 12 or 0)
                    if c.STRUCTURE and c.DIRECTFIRE then score=score-30 end
                    table.insert(front.targets,{u=v,blip=v:GetBlip(brain:GetArmyIndex()),p=p,score=score,
                        aa=aa,mobile=c.MOBILE,id=v:GetEntityId()})
                end
            end
        end
        -- T3 armor running at the battery is a land battle first.
        -- Let the existing retreat/kite controller keep the column together.
        if not stronghold and static==0 and stationary<3 then return front end
        front.hold=armor>=3
        -- Favor the exposed face of a tight formation. A shell aimed just
        -- inside the edge can hit multiple launchers at once.
        for i=1,math.min(40,table.getn(front.targets)) do
            local t=front.targets[i]
            if t.aa and not t.mobile then
                local n,x,z=0,0,0
                for j=1,math.min(40,table.getn(front.targets)) do
                    local near=front.targets[j]
                    if near.aa and not near.mobile and distance(t.p,near.p)<=7.5 then
                        n,x,z=n+1,x+near.p[1],z+near.p[3]
                    end
                end
                if n>=3 then
                    t.score=t.score-math.min(n,6)
                    t.impact={x/n,GetTerrainHeight(x/n,z/n),z/n}
                end
            end
        end
        table.sort(front.targets,function(a,b)
            if a.score~=b.score then return a.score<b.score end
            return a.id<b.id
        end)
        -- Point defenses warrant a direct shot without marking the sector
        -- as an anti-air line for other units.
        if stronghold then
            front.active=true
        elseif front.count>=3 then
            brain.NemesisFlakLine={point=focus,expires=now+42}
            front.active=true
        else
            local prior=brain.NemesisFlakLine
            front.active=prior and now<prior.expires and distance(prior.point,focus)<88
        end
        return front
    end

    local function safe(front,p)
        for _,threat in front.danger do
            local dx,dz=threat.p[1]-p[1],threat.p[3]-p[3]
            if dx*dx+dz*dz<threat.r*threat.r then return false end
        end
        return true
    end
    local function usable(brain,p)
        if not M28Conditions.IsLocationInPlayableArea(p)
            or M28Conditions.IsTargetNearActiveNukeTarget(p,brain.M28Team,55) then return false end
        local area,state=M28Map.GetLandOrWaterZoneData(p,true,brain.M28Team)
        return area and state and not area[M28Map.subrefbPacifistArea] and not state[M28Map.subrefLZbSharedHumanBase]
    end
    local function clear(brain,p,weapon)
        -- Allow for scatter and allies moving into the footprint during flight.
        for _,ally in brain:GetUnitsAroundPoint(categories.ALLUNITS-categories.AIR,p,weapon.splash+15,'Ally') do
            if not ally.Dead and not ally:BeenDestroyed() then
                local pos=ally:GetPosition()
                if distance(pos,p)<weapon.splash+4 then return false end
                local vx,_,vz=ally:GetVelocity()
                if vx*(p[1]-pos[1])+vz*(p[3]-pos[3])>0.1 then return false end
            end
        end
        return true
    end

    -- The path must stay on the gun's own navigable land. Reject indirect
    -- routes that cross another defense line on the way to a safe endpoint.
    local function site(front,u,pos,target,d,weapon)
        local dx,dz=(pos[1]-target[1])/d,(pos[3]-target[3])/d
        local side=math.mod(u:GetEntityId(),5)-2
        local layer=M28UnitInfo.GetUnitPathingType(u)
        local attempts=0
        if (front.paths or 0)>=16 then return end
        for _,offset in {side*3,18,-18,32,-32} do
            local radius=weapon.max-(weapon.rocket and 3 or 11)
            local along=math.sqrt(radius*radius-offset*offset)
            local x,z=target[1]+along*dx-offset*dz,target[3]+along*dz+offset*dx
            local p={x,GetTerrainHeight(x,z),z}
            if p[2]>=GetSurfaceHeight(x,z) and usable(front.brain,p) and safe(front,p) and u:CanPathTo(p) then
                front.paths=(front.paths or 0)+1
                local path,n,length=NavUtils.PathTo(layer,pos,p)
                if path and n and n>0 and length and length<=distance(pos,p)*1.45+8 then
                    local ok,prior=true,pos
                    for i=1,n do
                        local q=path[i]
                        local steps=math.max(1,math.ceil(distance(prior,q)/14))
                        for k=1,steps do
                            local at={prior[1]+(q[1]-prior[1])*k/steps,0,prior[3]+(q[3]-prior[3])*k/steps}
                            if not safe(front,at) or not usable(front.brain,at) then ok=false break end
                        end
                        if not ok then break end
                        prior=q
                    end
                    if ok then return p end
                end
                attempts=attempts+1
                if attempts>=2 or front.paths>=16 then break end
            end
        end
    end

    -- Compare both the AI's order object and the engine command. A player,
    -- emergency controller or subsequent task may have replaced either.
    local function accepted(cmd,target,point,impact,aim)
        if not cmd then return false end
        -- FA engine command IDs differ from the M28 order IDs.
        if cmd.commandType~=(point and 2 or 10) then return false end
        if not point and not target.mobile and not impact then return cmd.targetId==target.id end
        local dest=point or aim
        return not cmd.targetId and cmd.x and cmd.z and math.abs(cmd.x-dest[1])<1 and math.abs(cmd.z-dest[3])<1
    end
    local function owns(u,job)
        if order(u)~=job.order or job.brain~=u:GetAIBrain() then return false end
        local list=u:GetCommandQueue()
        local cmd=list[1]
        if not cmd or list[2] or cmd.commandType~=job.kind or cmd.targetId~=job.id then return false end
        return cmd.targetId or (cmd.x and cmd.z and job.x and job.z and math.abs(cmd.x-job.x)<1 and math.abs(cmd.z-job.z)<1)
    end
    local function release(u)
        local job=u.NemesisBattery
        if job and not u.Dead and not u:BeenDestroyed() and not u[M28UnitInfo.refbSpecialMicroActive]
            and (M28Orders.bDontConsiderCombinedArmy or u.M28Active) and owns(u,job) then
            M28Orders.IssueTrackedClearCommands(u)
        end
        u.NemesisBattery=nil
    end

    -- A blocked shot is not permission for the default attack-move to
    -- carry a deployed gun through the line. Allow a short window to retarget.
    local function pause(u,now)
        return now<=(u.NemesisPauseUntil or 0) and not order(u) and not u:GetCommandQueue()[1]
    end

    local function handle(front,u,now)
        local b=front.brain
        if not allowed(b,u) then u.NemesisPauseUntil=nil release(u) return false end
        local job=u.NemesisBattery
        if job and not owns(u,job) then
            u.NemesisBattery=nil
            if u:GetCommandQueue()[1] then return false end
            job=nil
        end
        local weapon=cannon(u)
        if not weapon or (not job and now-(u[M28UnitInfo.refiTimeLastTriedRetreating] or -100)<4) then return false end
        if not job and u:GetCommandQueue()[2] then return false end
        local pos=u:GetPosition()
        if not safe(front,pos) or not usable(b,pos) then release(u) return false end
        if not job and now<(u.NemesisGunAfter or 0) then return not front.hold and pause(u,now) end
        if job then
            u.NemesisPauseUntil=now+16
            local target=job.target
            if policy.Seen(b,target.u,target.blip) and now<job.deadline then
                local aim=job.impact or target.u:GetPosition()
                local gap=distance(pos,aim)
                if gap>weapon.min+4 and distance(aim,target.p)<5 and usable(b,aim) and clear(b,aim,weapon) then
                    if job.point and not front.hold and safe(front,job.point) and usable(b,job.point) then
                        local left=distance(pos,job.point)
                        if left<job.best-2 then job.best,job.progress=left,now end
                        local approach=weapon.rocket and (gap>weapon.max-2 and left>1) or (gap>weapon.max-7 and left>4)
                        if approach and now-job.progress<9 and not u:IsIdleState() then return true end
                        if now-job.progress>=9 then
                            u.NemesisPauseUntil=nil
                            u.NemesisGunAfter=now+5
                            release(u)
                            return false
                        end
                    elseif not job.point and gap<=weapon.max-1 and not u:IsIdleState() then
                        return true
                    end
                end
            end
            release(u)
        end

        local attempts=0
        for i=1,math.min(14,table.getn(front.targets)) do
            local t=front.targets[i]
            if policy.Seen(b,t.u,t.blip) then
                local impact=weapon.splash>=8 and t.impact
                local aim=impact or t.u:GetPosition()
                local d=distance(pos,aim)
                local inRange=d<=weapon.max-(weapon.rocket and 2 or 3)
                if d>weapon.min+4 and d<=190 and (inRange or (attempts<3 and not front.hold))
                    and usable(b,aim) and clear(b,aim,weapon) then
                    local before=order(u)
                    local point
                    if inRange then
                        if t.mobile or impact then
                            M28Orders.IssueTrackedGroundAttack(u,aim,2,false,'NemSuppress',false)
                        else
                            M28Orders.IssueTrackedAttack(u,t.u,false,'NemSuppress',false)
                        end
                    else
                        attempts=attempts+1
                        point=site(front,u,pos,aim,d,weapon)
                        if point then M28Orders.IssueTrackedMove(u,point,2,false,'NemDeploy',false) end
                    end
                    local issued=order(u)
                    local cmd=issued and issued~=before and u:GetCommandQueue()[1]
                    if accepted(cmd,t,point,impact,aim) then
                        u.NemesisPauseUntil=now+16
                        u.NemesisBattery={order=issued,brain=b,kind=cmd.commandType,id=cmd.targetId,x=cmd.x,z=cmd.z,
                            point=point,target=t,impact=impact,best=point and distance(pos,point),
                            progress=now,deadline=now+(point and 65 or 32)}
                        return true
                    end
                end
            end
        end
        u.NemesisGunAfter=now+2
        return not front.hold and pause(u,now)
    end

    -- Keep only recent zone snapshots. A sector left behind by the
    -- battery must not retain enemy handles for the rest of the match.
    local function sector(brain,state,pos,now)
        local cache=brain.NemesisFireSectors
        if not cache then cache={} brain.NemesisFireSectors=cache end
        local front=cache[state]
        if front and now<front.untilTime and distance(front.origin,pos)<=45 then return front end
        for key,entry in cache do
            if entry.untilTime+2<now then cache[key]=nil end
        end
        front=scan(brain,pos,now,front)
        cache[state]=front
        return front
    end

    -- A Megalith outruns its screen when the two are in different zones.
    -- Draw a massed T3 counterattack away from the emplacement and back
    -- into our own tanks. Leave other members of the formation available.
    local function rallyPoint(brain,u,p,gun)
        local tanks=M28UnitInfo.refCategoryMobileDFLand * categories.TECH3 - categories.EXPERIMENTAL
        local incoming=0
        for _,v in brain:GetUnitsAroundPoint(tanks,p,72,'Enemy') do
            if policy.Seen(brain,v) and not v:IsUnitState('Attached') then incoming=incoming+1 end
        end
        if incoming<10 then return end
        local gap=distance(p,gun)
        local x,z,n,close=0,0,0,0
        for _,v in brain:GetUnitsAroundPoint(tanks,p,85,'Ally') do
            if not v.Dead and v:GetAIBrain()==brain and v:GetFractionComplete()==1 and not v:IsUnitState('Attached') then
                local pos=v:GetPosition()
                if distance(pos,p)<26 then close=close+1 end
                if distance(pos,gun)>gap+10 then
                    x,z,n=x+pos[1],z+pos[3],n+1
                end
            end
        end
        if n<4 or close>=incoming then return end
        x,z=x/n,z/n
        local goal={x,GetTerrainHeight(x,z),z}
        if distance(goal,gun)<=gap+8 or not usable(brain,goal)
            or goal[2]<GetSurfaceHeight(x,z) or not u:CanPathTo(goal) then return end
        local path,count,length=NavUtils.PathTo(M28UnitInfo.GetUnitPathingType(u),p,goal)
        if not path or not count or count<1 or not length or length>distance(p,goal)*1.4+5 then return end
        for i=1,count do
            if distance(path[i],gun)<gap-2 or not usable(brain,path[i]) then return end
        end
        return goal
    end

    local function regroup(u,team,now)
        if u.UnitId~='xrl0403' or u.Dead or u:BeenDestroyed() or u.NemesisRecovery then return false end
        local brain=u:GetAIBrain()
        if not policy.Allowed(brain,M28Team,M28Map,M28Overseer) or brain.M28Team~=team
            or not allowed(brain,u) or now-(u[M28UnitInfo.refiTimeLastTriedRetreating] or -100)<4 then return false end
        local current=order(u)
        if current and (current.NemesisRallyUntil or 0)>now and not u:IsIdleState() then
            local queue=u:GetCommandQueue()
            return not queue[2] and accepted(queue[1],nil,current.NemesisRallyPoint)
        end
        if now<(u.NemesisNextRally or 0) then return false end
        u.NemesisNextRally=now+2
        local pos=u:GetPosition()
        local gun,gap
        for _,v in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryT3PD,pos,86,'Enemy') do
            if policy.Seen(brain,v) and v:GetFractionComplete()>=0.8 and groundRange(v)>=60 then
                local p=v:GetPosition()
                local d=distance(pos,p)
                if not gap or d<gap then gun,gap=p,d end
            end
        end
        if not gun or u:GetCommandQueue()[2] then return false end
        local goal=rallyPoint(brain,u,pos,gun)
        if not goal then return false end
        M28Orders.IssueTrackedMove(u,goal,2,false,'NemRally',false)
        local issued=order(u)
        if issued and issued~=current and issued[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueMove
            and accepted(u:GetCommandQueue()[1],nil,goal) then
            issued.NemesisRallyUntil=now+14
            issued.NemesisRallyPoint=goal
            u.NemesisNextRally=now+35
            return true
        end
        return false
    end

    function NemesisScreenBattery(state,team,units,now)
        local lead,free
        for i,u in units do
            if not lead and guns[u.UnitId] and not u.Dead and not u:BeenDestroyed() then lead=u end
            if u.UnitId=='xrl0403' and regroup(u,team,now) then
                if not free then
                    free={}
                    for j=1,i-1 do free[j]=units[j] end
                end
            elseif free then table.insert(free,u) end
        end
        units=free or units
        if not lead then return units end
        local brain=lead:GetAIBrain()
        if not policy.Allowed(brain,M28Team,M28Map,M28Overseer) or brain.M28Team~=team then
            for _,u in units do
                if u.NemesisBattery then u.NemesisBattery=nil u.NemesisPauseUntil=nil end
            end
            return units
        end
        local front=sector(brain,state,lead:GetPosition(),now)
        if not front.active then
            for _,u in units do
                if u.NemesisBattery then release(u) end
                u.NemesisPauseUntil=nil
            end
            return units
        end
        local remaining
        for i,u in units do
            local managed=false
            if guns[u.UnitId] and not u.Dead and not u:BeenDestroyed() then
                if distance(u:GetPosition(),front.origin)<68 then
                    managed=handle(front,u,now)
                elseif u.NemesisBattery then
                    release(u)
                end
            end
            if managed then
                if not remaining then
                    remaining={}
                    for j=1,i-1 do remaining[j]=units[j] end
                end
            elseif remaining then table.insert(remaining,u) end
        end
        return remaining or units
    end
end
