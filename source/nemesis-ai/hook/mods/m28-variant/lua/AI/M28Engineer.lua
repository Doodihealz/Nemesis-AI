-- @NEMESIS ENGINEER_COUNTS
-- @NEMESIS PART Construction
-- @NEMESIS PART Adjacency
-- @NEMESIS PART Paragon

do
    local LandOwner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    local groundEngineers = M28UnitInfo.refCategoryEngineer * categories.LAND
        - categories.COMMAND - categories.SUBCOMMANDER - categories.EXPERIMENTAL

    -- Check the engine state and the actual order. Travel reclaim can have
    -- a move action, or no assignment at all, during the economy review.
    function NemesisHarvesting(u)
        if not M28UnitInfo.IsUnitValid(u) or not EntityCategoryContains(groundEngineers,u.UnitId) then return false end
        local brain=u:GetAIBrain()
        if not brain.NemesisAI or brain.Human or brain.M28Easy or brain.NemesisFallback or M28Map.bIsCampaignMap
            or not (M28Orders.bDontConsiderCombinedArmy or u.M28Active) or u:IsUnitState('Attached')
            or u:IsUnitState('Building') or u:IsUnitState('Repairing') then return false end
        if u:IsUnitState('Reclaiming') then return true end
        local q=u[M28Orders.reftiLastOrders]
        local first=q and q[1]
        local p=first and first[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueReclaim and first[M28Orders.subrefoOrderUnitTarget]
        -- Include temporary reclaim during micro and live enemy targets.
        -- Do not change the order, its owner or any movement override.
        return p and not p:BeenDestroyed() and (p.ReclaimLeft or 1)>0 or false
    end

    function NemesisResumeCollector(u)
        if u and u[M28UnitInfo.refbPaused] and NemesisHarvesting(u) and u:IsPaused() then
            M28UnitInfo.PauseOrUnpauseMassUsage(u,false,u:GetAIBrain().M28Team)
        end
    end

    local function working(unit)
        -- An expired target can leave a stale Reclaiming state.
        if unit[refiAssignedAction] ~= refActionReclaimArea then return unit:IsUnitState('Reclaiming') end
        if unit:IsIdleState() then return false end
        for _, prop in unit[reftUnitsWeAreReclaiming] or {} do
            if not prop.Dead and (not prop.BeenDestroyed or not prop:BeenDestroyed()) then return true end
        end
        return false
    end

    -- A small map can have a single contested zone for most of a game.
    -- Only take wrecks in build range, without moving into the fight.
    local function salvage(unit, state, data, team, spare)
        local brain = unit:GetAIBrain()
        if not brain.NemesisAI or brain.M28Team ~= team or not M28Map.bReclaimManagerActive then return end
        local now = GetGameTimeSeconds()
        -- Only use an unassigned engineer already in reach of a prop
        -- during the pass opening. Do not walk the expansion crew off route.
        local early=now<240
        if early and (now<134 or not brain.NemesisPass or not brain.NemesisPass.goal
            or not brain.NemesisCloseFront or not brain.NemesisSeeker or brain.Human or brain.M28Easy
            or brain.NemesisSeaUntil or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive
            or unit.UnitId~='ual0105' or brain:GetCurrentUnits(groundEngineers)<7
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex)<5
            or LandOwner(team,M28Team,M28Map,M28Overseer)~=brain) then return end
        if now < (brain.NemesisSalvageAfter or 0)
            or state[M28Map.subrefLZbSharedHumanBase] or data[M28Map.subrefbPacifistArea]
            or (data[M28Map.subrefTotalMassReclaim] or 0) < 10 or brain:GetEconomyStoredRatio('MASS') >= 0.88
            or brain:GetEconomyStored('ENERGY') < 160 or brain.NemesisFallback or (brain.NemesisLastLine and now < brain.NemesisLastLine.start + 47)
            or not EntityCategoryContains(groundEngineers, unit.UnitId)
            or now - (unit[M28UnitInfo.refiTimeLastTriedRetreating] or -100) < 5
            or unit[refbPrimaryBuilder] or unit[M28UnitInfo.refbSpecialMicroActive] or unit:IsPaused() or unit:IsUnitState('Attached')
            or not (M28Orders.bDontConsiderCombinedArmy or unit.M28Active)
            or not LandOwner(team, M28Team, M28Map, M28Overseer) then return end
        if not unit:IsIdleState() then
            -- The factory gives new workers a short rally move. Only
            -- divert a free worker after it has cleared the factory.
            local queue = unit:GetCommandQueue()
            local cmd = queue[1]
            if not cmd or queue[2] or cmd.commandType ~= 2 or cmd.targetId or not cmd.x
                or M28Utilities.GetDistanceBetweenPositions(unit:GetPosition(), {cmd.x,0,cmd.z}) > 5 then return end
        end
        local workers = brain:GetCurrentUnits(groundEngineers)
        -- At twelve workers the ordinary planner already has a full
        -- three-worker quota. Avoid a second full roster scan.
        if workers >= 12 then return end
        if not spare then
            if now < (unit.NemesisNextSalvage or 0) or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) < 1 then return end
            local home = M28Map.GetPlayerStartPosition(brain)
            for _, spot in data[M28Map.subrefMexUnbuiltLocations] or {} do
                if M28Utilities.GetDistanceBetweenPositions(home, spot) < 30 then return end
            end
        end
        brain.NemesisSalvageAfter = now + 2
        local wanted = math.min(3, math.max(1, math.floor(workers / 4)))
        for _, worker in brain:GetListOfUnits(groundEngineers, false, true) do
            if M28UnitInfo.IsUnitValid(worker) and working(worker) then
                wanted = wanted - 1
                if wanted <= 0 then return end
            end
        end
        local pos = unit:GetPosition()
        if M28Conditions.IsTargetNearActiveNukeTarget(pos, team, 65)
            or NemesisBuilderExposed(brain, pos, 32, 18, 4) then return end
        local reach = (unit:GetBlueprint().Economy.MaxBuildDistance or 5) - 0.25
        local best, value = nil, 0
        for _, prop in M28Map.GetReclaimInRectangle(4, M28Utilities.GetRectAroundLocation(pos, reach)) or {} do
            local mass = (prop.MaxMassReclaim or 0) * (prop.ReclaimLeft or 1)
            if mass > value and prop.CachePosition and not prop:BeenDestroyed() and not prop[M28Map.refbUnreachableReclaim]
                and M28Utilities.IsTableEmpty(prop[reftUnitsReclaimingUs])
                and M28Utilities.GetDistanceBetweenPositions(pos, prop.CachePosition) <= reach then
                best, value = prop, mass
            end
        end
        if not best or (early and value<4) then return end
        M28Orders.IssueTrackedReclaim(unit, best, false, 'NemSalvage', false, true)
        local orders = unit[M28Orders.reftiLastOrders]
        if orders and orders[1] and orders[1][M28Orders.subrefoOrderUnitTarget] == best then
            if early then brain.NemesisSalvageAfter=now+8 end
            if not spare then unit.NemesisNextSalvage = now + 9 end
            unit[refiLastReclaimTargetValue] = value
            local x,z = M28Map.GetReclaimSegmentsFromLocation(best.CachePosition)
            TrackEngineerAction(unit, refActionReclaimArea, false, 1, nil, {x,z})
            return true
        end
    end

    -- Fields of Isis separates the old expansion from the mouth of the
    -- enemy lane. Use only observed static defenses to check the new shelf.
    local function inTurretRange(brain,point,margin)
        local army=brain:GetArmyIndex()
        for _,v in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryPD+M28UnitInfo.refCategoryStructureAA,point,130,'Enemy') do
            local blip=M28UnitInfo.IsUnitValid(v) and v:GetBlip(army)
            if blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army) then
                local reach=v[M28UnitInfo.refiCombatRange] or 0
                for _,w in v:GetBlueprint().Weapon or {} do
                    local ground=w.FireTargetLayerCapsTable and w.FireTargetLayerCapsTable.Land
                    if ground and string.find(ground,'Land') and not w.ManualFire and not w.EnabledByEnhancement
                        and (w.Damage or 0)>0 and w.WeaponCategory~='Death' then
                        reach=math.max(reach,(w.MaxRadius or 0)+(w.DamageRadius or 0))
                    end
                end
                if reach>0 and M28Utilities.GetDistanceBetweenPositions(point,v:GetPosition())<=reach+margin then return true end
            end
        end
        return false
    end

    local function flankSite(brain,unit,home,marker,team)
        local line=brain.NemesisPass
        if not line or not line.goal or string.lower(ScenarioInfo.map or '')~='/maps/scmp_015/scmp_015.scmap'
            or math.abs(line.goal[1]-home[1])>50 or math.abs(line.goal[3]-home[3])<90 then return end
        local function mirrored(x,z)
            if home[1]>256 then x=512-x end
            if home[3]>256 then z=512-z end
            return {x,GetTerrainHeight(x,z),z}
        end
        for _,offset in {{130,251},{135,247},{127,246},{137,253},{132,242}} do
            local centre=mirrored(offset[1],offset[2])
            local x=centre[1]+0.5
            local z=centre[3]+(home[3]<256 and -9 or 9)+0.5
            local seed={x,GetTerrainHeight(x,z),z}
            -- The widest ring extends fifteen units plus the surrounding walls.
            if not inTurretRange(brain,centre,21) and not NemesisBuilderExposed(brain,centre,46,32,7)
                and not M28Conditions.IsTargetNearActiveNukeTarget(centre,team,65)
                and brain:CanBuildStructureAt('uab2104',seed) and unit:CanPathTo(seed)
                and NemesisFiringLane(brain,seed,marker) and NemesisFiringLane(brain,centre,line.goal) then
                local good=true
                for dx=-1,1 do for dz=-1,1 do
                    if (dx~=0 or dz~=0) and not brain:CanBuildStructureAt('uab5101',{x+dx,GetTerrainHeight(x+dx,z+dz),z+dz}) then good=false end
                end end
                if good then return seed,centre end
            end
        end
    end

    -- Secure one unclaimed flank with a ground-capable Seeker. Use a
    -- worker already passing through, leaving the next one for extraction.
    local function expand(unit, state, data, team)
        if unit.UnitId ~= 'ual0105' then return end
        local brain = unit:GetAIBrain()
        if not brain.NemesisSeeker or not brain.NemesisCloseFront or not brain.NemesisAI or brain.M28Team ~= team or brain.Human or brain.M28Easy
            or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive or M28Map.bIsCampaignMap
            or brain.NemesisFallback or brain.NemesisSeaUntil or brain[M28Overseer.refbCloseToUnitCap] then return end
        local now = GetGameTimeSeconds()
        local post = brain.NemesisOutpost
        if now < 125 or now > 460 or (post and post.claim)
            or now < (brain.NemesisPostCheck or 0)
            or state[M28Map.subrefLZbSharedHumanBase] or data[M28Map.subrefbPacifistArea]
            or unit[refbPrimaryBuilder] or unit[M28UnitInfo.refbSpecialMicroActive] or unit:IsPaused() or unit:IsUnitState('Attached')
            or now - (unit[M28UnitInfo.refiTimeLastTriedRetreating] or -100) < 6
            or not (M28Orders.bDontConsiderCombinedArmy or unit.M28Active) then return end
        local pos = unit:GetPosition()
        local home = M28Map.GetPlayerStartPosition(brain)
        local dist = M28Utilities.GetDistanceBetweenPositions
        local away = dist(pos, home)
        if away < 85 or away > 185 or (post and dist(pos,post.gun) > 42) then return end
        if LandOwner(team, M28Team, M28Map, M28Overseer) ~= brain then return end
        if post and not post.claim and now < post.start + 42 and dist(pos,post.mex) <= 58
            and brain:CanBuildStructureAt('uab1103',post.mex) and unit:CanBuild('uab1103')
            and not M28UnitInfo.IsUnitRestricted('uab1103',brain:GetArmyIndex()) and unit:CanPathTo(post.mex)
            and not M28Conditions.IsTargetNearActiveNukeTarget(post.mex,team,65)
            and not NemesisMexUnsafe(brain,post.mex) and not NemesisBuilderExposed(brain,post.mex,35,17,4) then
            local move = GetLocationToMoveForConstruction(unit,post.mex,'uab1103',0,true)
            if move then
                M28Orders.IssueTrackedMoveAndBuild(unit,post.mex,'uab1103',move,1,false,'NemClaim',false)
                TrackEngineerAction(unit,refActionBuildMex,true,1)
                post.claim = now
                return true
            end
        end
        if post or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) < (brain.NemesisPass and 1 or 2)
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) < 5
            or brain:GetEconomyStored('MASS') < 38 or brain:GetEconomyStored('ENERGY') < 250 then return end
        local id = 'uab2104'
        if not unit:CanBuild(id) or M28UnitInfo.IsUnitRestricted(id,brain:GetArmyIndex()) then return end
        brain.NemesisPostCheck = now + 4
        local marker, target
        local best = 58
        for _, p in data[M28Map.subrefMexUnbuiltLocations] or {} do
            local d = dist(pos,p)
            if d < best and dist(home,p) >= 105 and GetTerrainHeight(p[1],p[3]) >= GetSurfaceHeight(p[1],p[3]) then
                marker, best = p, d
            end
        end
        if not marker or not unit:CanPathTo(marker) or not M28Utilities.IsTableEmpty(brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryStructureAA,marker,35,'Ally')) then return end
        target = M28Utilities.MoveInDirection(marker,M28Utilities.GetAngleFromAToB(marker,home),26,true,true,false)
        if not target or not M28Conditions.IsLocationInPlayableArea(target)
            or not M28Utilities.IsTableEmpty(brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryLandFactory,target,50,'Ally')) then return end
        local skirt = __blueprints[id].Physics
        local dx, dz = math.mod(skirt.SkirtSizeX,2)/2, math.mod(skirt.SkirtSizeZ,2)/2
        local x, z = math.floor(target[1]+0.5-dx)+dx, math.floor(target[3]+0.5-dz)+dz
        local site = GetBestBuildLocationForTarget(unit,id,{x,GetTerrainHeight(x,z),z},{},6,false,true,true)
        if not site or not M28Conditions.IsLocationInPlayableArea(site) or not brain:CanBuildStructureAt(id,site)
            or dist(site,marker) > 35 or not NemesisFiringLane(brain,site,marker)
            or M28Conditions.IsTargetNearActiveNukeTarget(site,team,65) or NemesisBuilderExposed(brain,site,38,20,4) then return end
        local original=site
        local seed,centre=flankSite(brain,unit,home,marker,team)
        if seed then site=seed end
        if not seed and brain.NemesisPass and inTurretRange(brain,site,5) then return end
        local group = NavUtils.GetLabel('Land',site)
        if not group or group <= 0 or group ~= NavUtils.GetLabel('Land',pos) then return end
        local move = GetLocationToMoveForConstruction(unit,site,id,0,true)
        if not move then return end
        M28Orders.IssueTrackedMoveAndBuild(unit,site,id,move,1,false,'NemOutpost',false)
        if (unit[M28Orders.refiOrderCount] or 0) == 0 then return end
        unit[refiPlateauAndZoneTravelingBeforeTempReclaimOrder] = nil
        TrackEngineerAction(unit,refActionBuildAA,true,1)
        -- Offset the battery into the pass. Its centre is a rally point,
        -- independent of the factories supplying it from home.
        local p = M28Utilities.MoveInDirection(original,M28Utilities.GetAngleFromAToB(original,home)-95,10,true,true,false)
        local cx,cz = math.floor(p[1]+0.5),math.floor(p[3]+0.5)
        local anchor={cx,GetTerrainHeight(cx,cz),cz}
        brain.NemesisOutpost = {gun=site,mex=marker,start=now,centre=centre or anchor,resourceAnchor=anchor,flank=centre and true,
            lead=unit,crew={},orders=0,deadline=now+135}
        state.NemesisPostJob = {unit=unit, stop=now+64, check=now+1,
            action=unit[refiAssignedAction], site=site, gun=brain.NemesisOutpost.gun}
        return true
    end

    -- Close the entire ring. Build the threatened edge first so even
    -- a partial queue gives cover while the engineer finishes the back.
    local wallThreats = M28UnitInfo.refCategoryMobileDFLand + M28UnitInfo.refCategoryPD + categories.COMMAND
    local wallRing = {{1,0},{1,1},{1,-1},{0,1},{0,-1},{-1,0},{-1,1},{-1,-1}}
    local ringSize = table.getn(wallRing)
    local function enclosed(brain,centre)
        local count=0
        for _,wall in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryWall,centre,1.6,'Ally') do
            if M28UnitInfo.IsUnitValid(wall) and wall:GetFractionComplete()==1 then count=count+1 end
        end
        return count>=ringSize
    end
    local function fortify(unit, state, data, team, battery)
        if unit.UnitId ~= 'ual0105' then return end
        local brain = unit:GetAIBrain()
        if not brain.NemesisSeeker or not brain.NemesisCloseFront or not brain.NemesisAI or brain.M28Team ~= team
            or brain.Human or brain.M28Easy or brain.NemesisFallback or brain.NemesisSeaUntil
            or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive or brain[M28Overseer.refbCloseToUnitCap] then return end
        local now = GetGameTimeSeconds()
        if now < 180 or now > 690 or (not battery and now < (state.NemesisWallAfter or 0))
            or state[M28Map.subrefLZbSharedHumanBase] or data[M28Map.subrefbPacifistArea]
            or unit[refbPrimaryBuilder] or unit[M28UnitInfo.refbSpecialMicroActive] or unit:IsPaused() or unit:IsUnitState('Attached')
            or now - (unit[M28UnitInfo.refiTimeLastTriedRetreating] or -100) < 5
            or not (M28Orders.bDontConsiderCombinedArmy or unit.M28Active)
            or (not battery and (brain:GetEconomyStored('MASS') < 18 or brain:GetEconomyStored('ENERGY') < 180))
            or not unit:CanBuild('uab5101') or M28UnitInfo.IsUnitRestricted('uab5101',brain:GetArmyIndex())
            or LandOwner(team,M28Team,M28Map,M28Overseer) ~= brain then return end
        state.NemesisWallAfter = now + 2
        local pos = unit:GetPosition()
        local distance = M28Utilities.GetDistanceBetweenPositions
        local group = NavUtils.GetLabel('Land',pos)
        if not group or group <= 0 then return end
        local gun, best = nil, 29
        for _, u in brain:GetUnitsAroundPoint(categories.uab2104,pos,best,'Ally') do
            if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain() == brain and u:GetFractionComplete() == 1
                and now >= (u.NemesisWallCheck or 0)
                and (not u.NemesisWall or (now >= u.NemesisWall.retry and u.NemesisWall.tries < 4)) then
                local p = u:GetPosition()
                local d = distance(pos,p)
                if d < best and (not battery or distance(p,battery.centre)<=20) and group == NavUtils.GetLabel('Land',p)
                    and not M28Conditions.IsTargetNearActiveNukeTarget(p,team,65)
                    and not brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryLandFactory,p,7,'Ally')[1] then
                    gun,best = u,d
                end
            end
        end
        if not gun or (not battery and NemesisBuilderExposed(brain,pos,32,16,3)) then return end
        gun.NemesisWallCheck = now+8
        local centre = gun:GetPosition()
        local work = gun.NemesisWall
        if enclosed(brain,centre) then
            gun.NemesisWallCheck=now+24
            gun.NemesisWall=nil
            return
        end
        local target = state[M28Map.reftClosestEnemyBase]
        local army = brain:GetArmyIndex()
        local range = 65
        for _, enemy in brain:GetUnitsAroundPoint(wallThreats,centre,range,'Enemy') do
            local blip = M28UnitInfo.IsUnitValid(enemy) and enemy:GetBlip(army)
            if blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army) then
                local p = enemy:GetPosition()
                local d = distance(centre,p)
                if d < range then target,range=p,d end
            end
        end
        target = target or centre
        local vx,vz = target[1]-centre[1], target[3]-centre[3]
        local dx,dz = 0,0
        if work then dx,dz=work.dx,work.dz
        elseif math.abs(vx) > math.abs(vz) then dx = vx < 0 and -1 or 1
        else dz = vz < 0 and -1 or 1 end
        local count = 0
        for _,offset in wallRing do
            local x = centre[1]+dx*offset[1]-dz*offset[2]
            local z = centre[3]+dz*offset[1]+dx*offset[2]
            local site = {x, GetSurfaceHeight(x,z), z}
            local pl,zone = M28Map.GetPlateauAndLandZoneReferenceFromPosition(site)
            if pl and pl>0 and zone and zone>0 and M28Conditions.IsLocationInPlayableArea(site)
                and CanBuildAtLocation(brain,'uab5101',site,pl,zone,nil,false,true,false,true,false) then
                M28Orders.IssueTrackedBuild(unit,site,'uab5101',count>0,'NemWall',false)
                count=count+1
            end
        end
        if count == 0 then
            gun.NemesisWallCheck=now+15
            return
        end
        TrackEngineerAction(unit,refActionBuildWall,true,1)
        gun.NemesisWall = {dx=dx,dz=dz,tries=work and work.tries+1 or 1,retry=now+38}
        local post = brain.NemesisOutpost
        if post and not battery and not state.NemesisPostJob then
            state.NemesisPostJob = {unit=unit,stop=now+43,check=now+1,action=refActionBuildWall,
                site=centre,gun=post.gun,wall=gun}
        end
        state.NemesisWallAfter = now+9
        return true
    end

    -- The inherited energy search can reject every energy candidate.
    -- Look locally first for energy jobs and for idle workers between tasks.
    local nearby = import('/mods/nemesis-ai/lua/AI/NemesisReclaim.lua').Nearby
    -- Cancelled prop orders can leave the worker on the prop's list.
    -- Check both directions for our workers. Never change shared lists.
    local function reserved(brain,prop)
        for _,u in prop[reftUnitsReclaimingUs] or {} do
            if M28UnitInfo.IsUnitValid(u) then
                if u:GetAIBrain()~=brain then return true end
                for _,target in u[reftUnitsWeAreReclaiming] or {} do
                    if target==prop then return true end
                end
            end
        end
        return false
    end

    local function patchWorker(unit,state,team,energy,radius,priority,shortJob)
        local brain=unit:GetAIBrain()
        local now=GetGameTimeSeconds()
        if not brain.NemesisAI or brain.Human or brain.M28Easy or brain.NemesisFallback
            or brain.M28Team~=team or not M28Map.bReclaimManagerActive
            or state[M28Map.subrefLZbSharedHumanBase] or state[M28Map.subrefbDangerousEnemiesInThisLZ]
            or unit[refbPrimaryBuilder] or not EntityCategoryContains(groundEngineers,unit.UnitId)
            or not (M28Orders.bDontConsiderCombinedArmy or unit.M28Active) or unit[M28UnitInfo.refbSpecialMicroActive]
            or unit:IsPaused() or not unit:IsIdleState() or unit:IsUnitState('Attached') or unit:GetCommandQueue()[1]
            or now-(unit[M28UnitInfo.refiTimeLastTriedRetreating] or -100)<8
            or not LandOwner(team,M28Team,M28Map,M28Overseer)
            or NemesisBuilderExposed(brain,unit:GetPosition(),36,22,5) then return end
        local dist=M28Utilities.GetDistanceBetweenPositions
        local pos=unit:GetPosition()
        local function safe(p)
            return not NemesisBuilderExposed(brain,p,38,26,7) and not M28Conditions.IsTargetNearActiveNukeTarget(p,team,65)
        end
        local function available(prop,point)
            -- A builder who could otherwise expand may sweep a nearby
            -- cluster, but only walk for a substantial mass return.
            if shortJob and (prop.MaxMassReclaim or 0)*(prop.ReclaimLeft or 1)
                < math.max(0.1,dist(pos,point)-5) then return false end
            if not prop.CachePosition or prop[M28Map.refbUnreachableReclaim]
                or reserved(brain,prop) or not M28Conditions.IsLocationInPlayableArea(point) or not safe(point) then return false end
            return dist(pos,point)<=12 or safe({(pos[1]+point[1])*0.5,0,(pos[3]+point[3])*0.5})
        end
        local best,props=nearby(brain,unit,radius,available,energy)
        if not best then return end
        local p=best.CachePosition
        M28Orders.IssueTrackedReclaim(unit,best,false,'NemPatch',false,true)
        local q=unit[M28Orders.reftiLastOrders]
        if not q or not q[1] or q[1][M28Orders.subrefoOrderUnitTarget]~=best then return end
        local count=1
        local massRoom=not energy and brain:GetEconomyStoredRatio('MASS')<0.97
        local energyRoom=brain:GetEconomyStoredRatio('ENERGY')<0.97
        for _,prop in props do
            if prop~=best and not prop:BeenDestroyed() and (prop.ReclaimLeft or 1)>0
                and ((energyRoom and (prop.MaxEnergyReclaim or 0)>0) or (massRoom and (prop.MaxMassReclaim or 0)>0))
                and prop.CachePosition and dist(p,prop.CachePosition)<6 and dist(pos,prop.CachePosition)<=radius
                and available(prop,prop.CachePosition) and unit:CanPathTo(prop.CachePosition) then
                M28Orders.IssueTrackedReclaim(unit,prop,true,'NemPatch',false,true)
                count=count+1
                if count>=5 then break end
            end
        end
        unit[refiLastReclaimTargetValue]=(best.MaxMassReclaim or 0)*(best.ReclaimLeft or 1)
        local x,z=M28Map.GetReclaimSegmentsFromLocation(p)
        TrackEngineerAction(unit,refActionReclaimArea,false,priority or 1,nil,{x,z})
        return true
    end

    -- Cache only the static home ring. Check the live zone and build
    -- queue again even if the same site was free on the last pass.
    local function homePoints(brain,home)
        if brain.NemesisHomeMass then return brain.NemesisHomeMass end
        local points={}
        for _,p in M28Map.tMassPoints do
            local depth=M28Utilities.GetDistanceBetweenPositions(home,p)
            if depth<=60 and M28Conditions.IsLocationInPlayableArea(p) then
                points[table.getn(points)+1]={p,depth}
            end
        end
        brain.NemesisHomeMass=points
        return points
    end

    local function openPoint(p,team)
        local area,intel=M28Map.GetLandOrWaterZoneData(p,true,team)
        if not area or not intel or area[M28Map.subrefbPacifistArea] or intel[M28Map.subrefLZbSharedHumanBase]
            or intel[M28Map.subrefbDangerousEnemiesInThisLZ] or (intel[M28Map.refiEnemyAirToGroundThreat] or 0)>0 then return end
        for _,marker in area[M28Map.subrefMexUnbuiltLocations] or {} do
            if M28Utilities.GetDistanceBetweenPositions(p,marker)<0.5 then return true end
        end
    end

    local function claimNearby(u,brain,team,now,spare)
        if now<(brain.NemesisClaimAfter or 0) or brain:GetEconomyStored('ENERGY')<180
            or M28Team.tTeamData[team][M28Team.subrefbTeamIsStallingEnergy] then return end
        local dist=M28Utilities.GetDistanceBetweenPositions
        local pos,home=u:GetPosition(),M28Map.GetPlayerStartPosition(brain)
        if dist(pos,home)>96 then return end
        local function danger(p)
            return M28Conditions.IsTargetNearActiveNukeTarget(p,team,65) or NemesisBuilderExposed(brain,p,48,24,7)
        end
        -- A sole builder can fill a short gap in the core. With spare
        -- capacity also consider the next ring, including adjacent zones.
        local range=spare and 36 or 24
        local best,cost,id
        for _,entry in homePoints(brain,home) do
            local p,depth=entry[1],entry[2]
            local travel=dist(pos,p)
            local score=travel+depth*0.5
            if (spare or depth<=40) and travel<=range and (not cost or score<cost) and openPoint(p,team) then
                if not id then
                    id=M28Factory.GetBlueprintThatCanBuildOfCategory(brain,M28UnitInfo.refCategoryT1Mex,u)
                    if not id or not u:CanBuild(id) or M28UnitInfo.IsUnitRestricted(id,brain:GetArmyIndex()) or danger(pos) then return end
                end
                local pl,z=M28Map.GetPlateauAndLandZoneReferenceFromPosition(p)
                if (pl or 0)>0 and (z or 0)>0 and brain:CanBuildStructureAt(id,p)
                    and CanBuildAtLocation(brain,id,p,pl,z,nil,false,true,false,false,true)
                    and not NemesisMexUnsafe(brain,p) and not danger(p) and u:CanPathTo(p)
                    and not danger({(pos[1]+p[1])*0.5,0,(pos[3]+p[3])*0.5}) then
                    best,cost=p,score
                end
            end
        end
        if not best then return end
        M28Orders.IssueTrackedBuild(u,best,id,false,'NemHomeMex',false)
        local q=u[M28Orders.reftiLastOrders]
        local last=q and q[u[M28Orders.refiOrderCount]]
        if not last or last[M28Orders.subrefiOrderType]~=M28Orders.refiOrderIssueBuild
            or last[M28Orders.subrefsOrderBlueprint]~=id or dist(best,last[M28Orders.subreftOrderPosition])>0.5 then return end
        TrackEngineerAction(u,refActionBuildMex,true,1)
        brain.NemesisClaimAfter=now+12
        return true
    end

    local function localEconomy(first,state,data,team,spare)
        local brain=first[1]:GetAIBrain()
        local now=GetGameTimeSeconds()
        if not brain.NemesisAI or brain.M28Team~=team or brain.NemesisFallback or brain.Human or brain.M28Easy
            or brain.NemesisPersonality~='nemesisai' or now<(state.NemesisLocalCheck or 0) or now<95
            or data[M28Map.subrefbPacifistArea] or state[M28Map.subrefLZbSharedHumanBase]
            or state[M28Map.subrefbDangerousEnemiesInThisLZ] or (state[M28Map.refiEnemyAirToGroundThreat] or 0)>0
            or LandOwner(team,M28Team,M28Map,M28Overseer)~=brain then return end
        state.NemesisLocalCheck=now+3
        local index=math.mod(state.NemesisHomeIndex or 0,table.getn(first))+1
        state.NemesisHomeIndex=index
        local u=first[index]
        if u:GetAIBrain()~=brain or EntityCategoryContains(categories.POD,u.UnitId)
            or not u:IsIdleState() or u[refiAssignedAction] or u:GetFractionComplete()<1
            or u[refiPlateauAndZoneTravelingBeforeTempReclaimOrder] or u:GetFocusUnit() then return end
        if brain.NemesisSeaUntil or not EntityCategoryContains(groundEngineers,u.UnitId)
            or u[refbPrimaryBuilder] or u[M28UnitInfo.refbSpecialMicroActive] or u:IsPaused()
            or u:IsUnitState('Attached') or u:GetCommandQueue()[1]
            or not (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
            or now-(u[M28UnitInfo.refiTimeLastTriedRetreating] or -100)<8 then return end
        if claimNearby(u,brain,team,now,spare) then return index end

        -- Keep one collector on short jobs while the other builders expand.
        if not spare or now<120 or now<(brain.NemesisPatchDue or 0)
            or brain:GetEconomyStoredRatio('MASS')>=0.75 or brain:GetEconomyStored('ENERGY')<160
            or brain:GetCurrentUnits(groundEngineers)<8
            or M28Utilities.GetDistanceBetweenPositions(u:GetPosition(),M28Map.GetPlayerStartPosition(brain))>80
            or not M28Utilities.IsTableEmpty(data[M28Map.subrefMexUnbuiltLocations]) then return end
        -- A zone boundary can split the opening resource cluster.
        -- Leave a builder free to expand while the next zone still needs it.
        if now<240 then
            for _,entry in homePoints(brain,M28Map.GetPlayerStartPosition(brain)) do
                if openPoint(entry[1],team) then return end
            end
        end
        -- Keep builders on the normal economy plan while salvage is
        -- already flowing. Sample income again after a quiet period.
        local total=brain:GetArmyStat('Economy_Reclaimed_Mass',0).Value
        local sample=brain.NemesisReclaimSample
        if not sample or now>=sample.at+30 then
            local rate=sample and (total-sample.total)/(now-sample.at) or total/now
            sample={at=now,total=total,active=rate>=2}
            brain.NemesisReclaimSample=sample
        end
        if sample.active then return end
        local worker=brain.NemesisHomeCollector
        if M28UnitInfo.IsUnitValid(worker) and working(worker) then return end
        if patchWorker(u,state,team,false,now<240 and 12 or 20,1,true) then
            brain.NemesisHomeCollector=u
            brain.NemesisPatchDue=now+5
            return index
        end
    end

    -- Keep the existing pass opening. Everywhere else the regular
    -- expansion planner gets first choice before spare-worker cleanup.
    local function passPatch(unit,state,data,team)
        local brain=unit:GetAIBrain()
        local now=GetGameTimeSeconds()
        if not brain.NemesisAI or not brain.NemesisPass or not brain.NemesisCloseFront or now<135
            or now<(brain.NemesisPatchDue or 0) or brain.NemesisSeaUntil or unit.UnitId~='ual0105'
            or data[M28Map.subrefbPacifistArea] or not unit:IsIdleState() then return end
        brain.NemesisPatchDue=now+3
        return patchWorker(unit,state,team,false,30)
    end

    local areaOrder=GetEngineerToReclaimNearbyArea
    GetEngineerToReclaimNearbyArea=function(u,priority,state,plateau,zone,energy,inReach,minimum,water,answer)
        if energy and not water and not minimum and state and u and u:GetAIBrain().NemesisAI
            and not M28Map.tAllPlateaus[plateau][M28Map.subrefPlateauLandZones][zone][M28Map.subrefbPacifistArea]
            and patchWorker(u,state,u:GetAIBrain().M28Team,true,inReach and (u:GetBlueprint().Economy.MaxBuildDistance or 5) or 38,priority) then
            return true
        end
        return areaOrder(u,priority,state,plateau,zone,energy,inReach,minimum,water,answer)
    end

    function NemesisSweepSpare(unit,state,team,now)
        -- Short opening jobs leave the expansion lane available. Later on,
        -- let idle engineers walk farther for scattered wrecks and rocks.
        return patchWorker(unit,state,team,false,now<90 and 12 or now<240 and 30 or 48)
    end

    -- Keep collecting between mass stalls. Only use a spare T1 worker in a
    -- safe, already claimed zone. Leave a builder for expansion and repairs.
    local function collect(unit, state, data, team, plateau, zone)
        local brain = unit:GetAIBrain()
        if not brain.NemesisAI or brain.M28Team ~= team or not M28Map.bReclaimManagerActive then return end
        local now = GetGameTimeSeconds()
        -- During the opening, let the zone planner finish the local
        -- production line and dispatch expansion teams before topping up.
        if now < 90 or now < (brain.NemesisReclaimCheck or 0)
            or (now < 270 and (brain.NemesisCloseFront or (M28Map.iMapSize or 0) <= 256
                or (state[M28Map.subrefLZbCoreBase] and brain:GetCurrentUnits(M28UnitInfo.refCategoryAirFactory) == 0)))
            or now - (data[M28Map.subrefiTimeFailedToGetReclaim] or 0) < 5
            or now - (state[M28Map.refiTimeLastRunFromEnemyLand] or 0) < 30
            or state[M28Map.subrefLZbSharedHumanBase] or state[M28Map.subrefbEnemiesInThisOrAdjacentLZ]
            or state[M28Map.subrefbLZWantsDFSupport]
            or not M28Utilities.IsTableEmpty(data[M28Map.subrefMexUnbuiltLocations]) then return end
        local mass = data[M28Map.subrefTotalMassReclaim] or 0
        local significant = data[M28Map.subrefTotalSignificantMassReclaim] or 0
        if mass < 35 or (significant < 35 and mass < 140)
            or (now < 270 and significant < 90)
            or not EntityCategoryContains(groundEngineers, unit.UnitId)
            or unit[M28UnitInfo.refbSpecialMicroActive] or unit:IsPaused() or unit:IsUnitState('Attached')
            or not LandOwner(team, M28Team, M28Map, M28Overseer)
            or not NemesisSafeWreckZone(team, plateau, zone, data[M28Map.subrefMidpoint]) then return end

        -- Count the normal allocator's jobs, including engineers travelling
        -- to wrecks. The cap applies only to this extra source of orders.
        brain.NemesisReclaimCheck = now + 3
        local economy = M28Team.tTeamData[team]
        if economy[M28Team.subrefbTeamIsStallingEnergy] or economy[M28Team.subrefiTeamAverageMassPercentStored] >= 0.85
            or brain:GetEconomyStoredRatio('MASS') >= 0.85 or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) < 3 then return end
        local workers = brain:GetListOfUnits(groundEngineers, false, true)
        local wanted = math.min(3, math.floor(table.getn(workers) / 4))
        if wanted < 1 then return end
        for _, worker in workers do
            if (brain.NemesisCloseFront ~= nil and working(worker))
                or (brain.NemesisCloseFront == nil and (worker[refiAssignedAction] == refActionReclaimArea or worker:IsUnitState('Reclaiming'))) then
                wanted = wanted - 1
                if wanted < 1 then return end
            end
        end
        -- The native search reserves the target, verifies reachability,
        -- issues a tracked order and releases the worker when it finishes.
        return GetEngineerToReclaimNearbyArea(unit, 20, state, plateau, zone, false, false, nil, false, true)
    end

    -- Two staggered rows covering the approaches. Keep the middle clear
    -- for reinforcements and reserve the entire wall ring.
    local positions = {{9,0},{8,8},{9,-8},{0,9},{-8,8},{-9,0},{-8,-8},
        {0,0},{14,5},{14,-5},{-14,5},{-14,-5},{6,14},{-6,14},{6,-14},{-6,-14}}
    local function nextSeeker(brain, post, unit, guns, team)
        local dist = M28Utilities.GetDistanceBetweenPositions
        local occupied = {}
        for _, gun in guns do table.insert(occupied,gun:GetPosition()) end
        for _, job in post.crew do
            if job.site then
                local seen = false
                for _,p in occupied do if dist(p,job.site)<1 then seen=true break end end
                if not seen then table.insert(occupied,job.site) end
            end
        end
        -- Resume the most advanced abandoned foundation first. An air
        -- dodge may have cleared a perfectly good build order.
        local resume
        for _, gun in guns do
            if gun:GetAIBrain()==brain and gun:GetFractionComplete()<1 and (not resume or gun:GetFractionComplete()>resume:GetFractionComplete()) then
                local busy=false
                for _,job in post.crew do
                    if job.site and dist(job.site,gun:GetPosition())<1 then busy=true break end
                end
                if not busy and unit:CanPathTo(gun:GetPosition()) then resume=gun end
            end
        end
        if resume and (not post.flank or not inTurretRange(brain,resume:GetPosition(),5)) then return resume:GetPosition(),resume end
        local extra=table.getn(occupied)>=8
        if extra and (table.getn(occupied)>=9 or brain:GetEconomyStored('MASS')<95
            or brain:GetEconomyStored('ENERGY')<420 or GetGameTimeSeconds()>480) then return end
        if post.orders>=15 or not unit:CanBuild('uab2104')
            or M28UnitInfo.IsUnitRestricted('uab2104',brain:GetArmyIndex()) then return end
        local f = post.centre
        for _, offset in positions do
            local x,z = f[1]+offset[1]+0.5, f[3]+offset[2]+0.5
            local site = {x,GetTerrainHeight(x,z),z}
            local clear = dist(site,post.mex)>5
            for _,p in occupied do if dist(site,p)<5 then clear=false break end end
            if clear and M28Conditions.IsLocationInPlayableArea(site) and brain:CanBuildStructureAt('uab2104',site)
                and not M28Conditions.IsTargetNearActiveNukeTarget(site,team,65)
                and unit:CanPathTo(site) then
                local slots = 0
                for dx=-1,1 do
                    for dz=-1,1 do
                        if (dx~=0 or dz~=0) and brain:CanBuildStructureAt('uab5101',{x+dx,GetTerrainHeight(x+dx,z+dz),z+dz}) then
                            slots=slots+1
                        end
                    end
                end
                if slots==ringSize and (not post.flank or not inTurretRange(brain,site,5))
                    and NemesisFiringLane(brain,site,post.mex) then return site end
            end
        end
    end

    -- Find a pair behind the flank, away from the nearest enemy base.
    -- Only cache the markers. Recheck ownership, orders and danger on dispatch.
    local function sideSites(home,anchor,goal)
        local plateau=M28Map.GetClosestPlateauOrZeroAndZoneToPosition(anchor)
        local area=plateau and M28Map.tAllPlateaus[plateau]
        if not area then return end
        local dist=M28Utilities.GetDistanceBetweenPositions
        local minimum=dist(anchor,goal)+12
        local candidates,sites,best={},{},115
        for _,p in area[M28Map.subrefPlateauMexes] or {} do
            local d=dist(anchor,p)
            if d>38 and d<=115 and dist(home,p)>80 and dist(p,goal)>minimum
                and M28Conditions.IsLocationInPlayableArea(p) and NavUtils.CanPathTo('Land',anchor,p) then
                for _,q in candidates do
                    if dist(p,q)<28 and math.min(d,dist(anchor,q))<best then
                        best=math.min(d,dist(anchor,q))
                        sites=d<dist(anchor,q) and {q,p} or {p,q}
                    end
                end
                table.insert(candidates,p)
            end
        end
        return sites
    end

    local function sidePair(engineers,team,water)
        if water or not engineers or not M28UnitInfo.IsUnitValid(engineers[1]) then return end
        local brain=engineers[1]:GetAIBrain()
        local post,line=brain.NemesisOutpost,brain.NemesisPass
        if not post or not post.centre or not line or not line.goal
            or not brain.NemesisAI or not brain.NemesisSeeker or not brain.NemesisCloseFront
            or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive or brain.M28Team~=team or brain.Human or brain.M28Easy or brain.NemesisFallback or brain.NemesisSeaUntil
            or LandOwner(team,M28Team,M28Map,M28Overseer)~=brain then return end
        local now=GetGameTimeSeconds()
        local job=post.runner
        local function unsafe(p)
            return M28Conditions.IsTargetNearActiveNukeTarget(p,team,65) or NemesisBuilderExposed(brain,p,37,23,4)
        end
        if job then
            local u=job.unit
            local orders=M28UnitInfo.IsUnitValid(u) and u[M28Orders.reftiLastOrders]
            local last=orders and orders[u[M28Orders.refiOrderCount]]
            if not last or not last.NemesisSide or now>=job.stop or u:GetAIBrain()~=brain
                or u[refiAssignedAction]~=refActionBuildMex or (u:IsIdleState() and not u:IsPaused()) or u:IsUnitState('Attached')
                or not (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
                or (now>=job.check and unsafe(u:GetPosition())) then
                post.runner=nil
                post.sideRetry=now+10
                return
            end
            if not u[M28UnitInfo.refbSpecialMicroActive] and u:IsPaused() and u[M28UnitInfo.refbPaused] and brain:GetEconomyStored('MASS')>28
                and brain:GetEconomyStored('ENERGY')>200 then M28UnitInfo.PauseOrUnpauseMassUsage(u,false,team) end
            if now>=job.check then job.check=now+2 end
        else
            if now<post.start+10 or now>680 or now<(post.sideRetry or 0) or (post.sideTrips or 0)>=5
                or brain[M28Overseer.refbCloseToUnitCap] then return end
            local home=M28Map.GetPlayerStartPosition(brain)
            post.sideSites=post.sideSites or sideSites(home,post.resourceAnchor or post.centre,line.goal) or {}
            if not post.sideSites or not post.sideSites[1] then return end
            local dist=M28Utilities.GetDistanceBetweenPositions
            local worker,best=nil,240
            for _,u in engineers do
                if M28UnitInfo.IsUnitValid(u) and u.UnitId=='ual0105' and u:GetAIBrain()==brain and u:GetFractionComplete()==1
                    and not (post.crew and post.crew[u]) and not u[M28UnitInfo.refbSpecialMicroActive]
                    and not u:IsPaused() and not u:IsUnitState('Attached') and not u:IsUnitState('Capturing')
                    and (M28Orders.bDontConsiderCombinedArmy or u.M28Active) and M28UnitInfo.GetUnitHealthPercent(u)>=0.8
                    and now-(u[M28UnitInfo.refiTimeLastTriedRetreating] or -100)>=6 then
                    local pos,action=u:GetPosition(),u[refiAssignedAction]
                    local idle=u:IsIdleState()
                    if (dist(pos,home)<50 or dist(pos,post.centre)<32 or dist(pos,post.sideSites[1])<43)
                        and (idle or (not u[refbPrimaryBuilder] and (not action or action==refActionAssistLandFactory
                            or action==refActionMoveToLandZone or (action==refActionReclaimArea and not u:IsUnitState('Reclaiming'))))) then
                        local score=dist(pos,post.sideSites[1])+(idle and 0 or 50)
                        if score<best and u:CanBuild('uab1103') and not unsafe(pos) then worker,best=u,score end
                    end
                end
            end
            if not worker then return end
            post.sideRetry=now+9
            if M28UnitInfo.IsUnitRestricted('uab1103',brain:GetArmyIndex()) or unsafe(post.centre) then return end
            local first,second
            for _,p in post.sideSites do
                local pl,zone=M28Map.GetClosestPlateauOrZeroAndZoneToPosition(p)
                local data,state=M28Map.GetLandOrWaterZoneData(p,true,team)
                if data and state and not data[M28Map.subrefbPacifistArea] and not state[M28Map.subrefLZbSharedHumanBase]
                    and brain:CanBuildStructureAt('uab1103',p)
                    and CanBuildAtLocation(brain,'uab1103',p,pl,zone,nil,false,true,false,false,true)
                    and not NemesisMexUnsafe(brain,p) and not unsafe(p) and worker:CanPathTo(p) then
                    if first then second=p else first=p end
                end
            end
            if not first then return end
            local move=GetLocationToMoveForConstruction(worker,first,'uab1103',0,true)
            if not move then return end
            if worker[refiAssignedAction] then ClearEngineerTracking(worker) end
            M28Orders.IssueTrackedMoveAndBuild(worker,first,'uab1103',move,1,false,'NemSideMex',false)
            if second then M28Orders.IssueTrackedBuild(worker,second,'uab1103',true,'NemSidePair',false) end
            local orders=worker[M28Orders.reftiLastOrders]
            local last=orders and orders[worker[M28Orders.refiOrderCount]]
            if not last or last[M28Orders.subrefsOrderBlueprint]~='uab1103' then return end
            last.NemesisSide=true
            worker[refiPlateauAndZoneTravelingBeforeTempReclaimOrder]=nil
            TrackEngineerAction(worker,refActionBuildMex,true,1)
            job={unit=worker,stop=now+165,check=now+2}
            post.runner=job
            post.sideTrips=(post.sideTrips or 0)+1
        end
        local rest,found={},false
        for _,u in engineers do
            if u==job.unit then found=true else table.insert(rest,u) end
        end
        if found then return rest,job.unit end
    end

    -- Keep the battery staffed across zone reviews, even if its
    -- original builder is killed. No exposed production is required.
    local function muster(engineers, state, data, team, water)
        if water or not engineers or not M28UnitInfo.IsUnitValid(engineers[1]) then return end
        local brain = engineers[1]:GetAIBrain()
        local post = brain.NemesisOutpost
        if not post or not post.crew or not brain.NemesisAI or not brain.NemesisCloseFront or not brain.NemesisSeeker
            or brain.Human or brain.M28Easy or brain.M28Team~=team or brain.NemesisFallback or brain.NemesisSeaUntil
            or state[M28Map.subrefLZbSharedHumanBase] or data[M28Map.subrefbPacifistArea]
            or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive or brain[M28Overseer.refbCloseToUnitCap] then return end
        local now = GetGameTimeSeconds()
        if now > post.deadline then post.crew=nil return end
        if now < (post.review or 0) then return end
        local dist = M28Utilities.GetDistanceBetweenPositions
        local centre = post.centre
        -- A newly online battery needs the two builders that previously
        -- rolled off its own factory. Give them actual gun foundations to
        -- reserve so they do not get pulled off their route for assists.
        -- Count distinct arrivals and workers actually still en route.
        -- Refill an interrupted slot, but bound retries and travel time.
        local send=post.online and now<post.online+115 and (post.attempts or 0)<5 and now>=(post.sendBuilder or 0)
            and brain:GetCurrentUnits(groundEngineers)>=10 and brain:GetCurrentUnits(M28UnitInfo.refCategoryMex)>=6
        -- If the first builder died or was reassigned across zones, the
        -- normal reinforcement code cannot start until one gun is online.
        local seed=post.flank and not post.online and now>=post.start+22 and now>=(post.rescueAt or 0)
            and (post.rescues or 0)<2 and brain:GetCurrentUnits(groundEngineers)>=7
        if seed and M28UnitInfo.IsUnitValid(post.lead) and post.lead:GetAIBrain()==brain
            and post.lead[refiAssignedAction]==refActionBuildAA and not post.lead:IsIdleState()
            and now<post.start+70 then seed=false end
        if seed then send=true end
        local nearby = send
        for _, u in engineers do
            if M28UnitInfo.IsUnitValid(u) and u.UnitId=='ual0105' and (post.crew[u] or dist(u:GetPosition(),centre)<32) then nearby=true break end
        end
        if not nearby or LandOwner(team,M28Team,M28Map,M28Overseer)~=brain
            or M28Conditions.IsTargetNearActiveNukeTarget(centre,team,65) then return end
        -- The economy manager can pause the lead engineer on arrival,
        -- before the gun exists. Resume this job once power has recovered.
        local lead=post.lead
        if lead and not post.online and now<post.start+75 and M28UnitInfo.IsUnitValid(lead)
            and lead:GetAIBrain()==brain and lead[refiAssignedAction]==refActionBuildAA
            and lead[M28UnitInfo.refbPaused] and lead:IsPaused() and not lead[M28UnitInfo.refbSpecialMicroActive]
            and (M28Orders.bDontConsiderCombinedArmy or lead.M28Active)
            and brain:GetEconomyStored('ENERGY')>260 and brain:GetEconomyStored('MASS')>24
            and not NemesisBuilderExposed(brain,lead:GetPosition(),27,15,1) then
            M28UnitInfo.PauseOrUnpauseMassUsage(lead,false,team)
        end
        local guns = brain:GetUnitsAroundPoint(categories.uab2104,centre,20,'Ally')
        if not post.online then
            for _,gun in guns do
                if M28UnitInfo.IsUnitValid(gun) and gun:GetAIBrain()==brain and gun:GetFractionComplete()==1 then
                    post.lead=nil
                    post.online=now
                    post.deadline=now+400
                    break
                end
            end
            if post.online then seed=false end
            if not post.online and (not seed or inTurretRange(brain,centre,21)
                or NemesisBuilderExposed(brain,centre,41,26,6)) then return end
        end
        local count=0
        for worker,job in post.crew do
            if not M28UnitInfo.IsUnitValid(worker) or worker:GetAIBrain()~=brain or (not job.travel and dist(worker:GetPosition(),centre)>34)
                or now>=job.stop or worker[refiAssignedAction]~=job.action or (worker:IsIdleState() and not worker:IsPaused()) then
                post.crew[worker]=nil
            else
                if job.travel and dist(worker:GetPosition(),centre)<30 then job.travel=nil end
                count=count+1
            end
        end
        if send then
            local expected=0
            for u,_ in post.reinforcements or {} do
                if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain()==brain
                    and (post.crew[u] or dist(u:GetPosition(),centre)<32) then expected=expected+1 end
            end
            send=expected<2 and count<5 and table.getn(guns)<8
        end
        -- Once the perimeter is complete, release everyone. Recheck only
        -- occasionally for losses while the initial expansion is active.
        if count==0 and table.getn(guns)>=9 then
            local complete = 0
            for _,gun in guns do
                if gun:GetAIBrain()==brain and gun:GetFractionComplete()==1
                    and enclosed(brain,gun:GetPosition()) then
                    complete=complete+1
                end
            end
            if complete>=9 then post.review=now+12 return end
        end
        local function assign(u)
            if not M28UnitInfo.IsUnitValid(u) or u.UnitId~='ual0105' or u:GetAIBrain()~=brain or u:GetFractionComplete()<1
                or u[M28UnitInfo.refbSpecialMicroActive] or u:IsUnitState('Attached')
                or not (M28Orders.bDontConsiderCombinedArmy or u.M28Active) or M28UnitInfo.GetUnitHealthPercent(u)<0.65
                or NemesisBuilderExposed(brain,u:GetPosition(),18,12,0) then return end
            local far=dist(u:GetPosition(),centre)>31
            if post.crew[u] then
                if u:IsPaused() and u[M28UnitInfo.refbPaused] and brain:GetEconomyStored('MASS')>18
                    and brain:GetEconomyStored('ENERGY')>260 then M28UnitInfo.PauseOrUnpauseMassUsage(u,false,team) end
                return true
            end
            if not post.online and (not seed or count>0) then return end
            if far and (not send or (post.reinforcements and post.reinforcements[u]) or dist(u:GetPosition(),M28Map.GetPlayerStartPosition(brain))>53
                or u[refbPrimaryBuilder] or u:IsUnitState('Building') or u:IsUnitState('Repairing') or u:IsUnitState('Reclaiming')
                or NemesisBuilderExposed(brain,centre,35,20,4)) then return end
            local action=u[refiAssignedAction]
            if u:IsUnitState('Capturing') or action==refActionSpecialShieldDefence or action==refActionManageGameEnderTemplate
                or u:IsPaused() or count >= 5
                or (not u:IsIdleState() and action and action~=refActionReclaimArea and action~=refActionMoveToLandZone)
                or now-(u[M28UnitInfo.refiTimeLastTriedRetreating] or -100)<4 then return end
            local site, foundation
            if u:IsIdleState() and action then ClearEngineerTracking(u) end
            site,foundation=nextSeeker(brain,post,u,guns,team)
            if foundation then
                M28Orders.IssueTrackedRepair(u,foundation,false,'NemResumeGun',false)
                TrackEngineerAction(u,refActionRepairUnit,false,1)
            elseif site then
                if far then
                    local move=GetLocationToMoveForConstruction(u,site,'uab2104',0,true)
                    if not move then return end
                    M28Orders.IssueTrackedMoveAndBuild(u,site,'uab2104',move,1,false,'NemBatteryCrew',false)
                else M28Orders.IssueTrackedBuild(u,site,'uab2104',false,'NemBattery',false) end
                TrackEngineerAction(u,refActionBuildAA,true,1)
                post.orders=post.orders+1
            elseif seed or far or not fortify(u,state,data,team,post) then return end
            if seed then
                post.rescues=(post.rescues or 0)+1
                post.rescueAt=now+47
                post.lead=u
            end
            if far then
                post.reinforcements=post.reinforcements or {}
                post.reinforcements[u]=true
                post.attempts=(post.attempts or 0)+1
                post.sendBuilder=now+6
                send=false
            end
            u[refiPlateauAndZoneTravelingBeforeTempReclaimOrder]=nil
            post.crew[u]={site=site,action=u[refiAssignedAction],travel=far,stop=now+(far and 155 or 93)}
            count=count+1
            return true
        end
        local free, crew={},{}
        for _,u in engineers do
            if assign(u) then table.insert(crew,u) else table.insert(free,u) end
        end
        if crew[1] then return free,crew end
    end

    -- After the first interceptor and walled guns, extend both shoulders
    -- of the pass. Keep the middle open for the ACU and reinforcements.
    local shoulders={{9,-9},{8,9},{2,-8},{3,8},{13,-14},{14,12},
        {17,-10},{15,10},{22,-8},{22,7},{11,-11},{10,14},
        {16,-16},{16,16},{24,-14},{24,14},{7,8},{8,-8},{27,7},{27,-9},
        {21,-20},{21,20},{16,-21},{16,21},{25,-17},{25,17},{8,-16},{8,16},
        {12,-19},{12,19},{17,-7},{17,7},{15,-23},{15,23},{23,-22},{23,22}}
    local function reinforcePass(brain,line,engineers,team,now)
        if M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive or M28Map.bIsCampaignMap
            or M28UnitInfo.IsUnitRestricted('uab2301',brain:GetArmyIndex()) then return end
        local near=M28Utilities.GetDistanceBetweenPositions
        local crews=line.pdCrew or {}
        line.pdCrew=crews
        local active=0
        for u,job in crews do
            if not M28UnitInfo.IsUnitValid(u) or u:GetAIBrain()~=brain or now>=job.stop
                or u[refiAssignedAction]~=job.action or u[M28UnitInfo.refbSpecialMicroActive]
                or not (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
                or u:IsUnitState('Attached') or M28UnitInfo.GetUnitHealthPercent(u)<0.7
                or (u:IsIdleState() and not u:IsPaused() and now>job.start+2)
                or (now>=job.check and (NemesisBuilderExposed(brain,u:GetPosition(),18,12,0)
                    or M28Conditions.IsTargetNearActiveNukeTarget(job.site,team,65))) then
                crews[u]=nil
            else
                if now>=job.check then
                    job.check=now+2
                    if u:IsPaused() and u[M28UnitInfo.refbPaused] and brain:GetEconomyStored('MASS')>=55
                        and brain:GetEconomyStored('ENERGY')>=680 then M28UnitInfo.PauseOrUnpauseMassUsage(u,false,team) end
                end
                active=active+1
            end
        end

        local function dispatch()
            local mass=brain:GetEconomyStored('MASS')
            local power=brain:GetEconomyStored('ENERGY')
            if now<(line.pdNext or 0) or active>=2 or power<280 or mass<10
                or (active>0 and (mass<60 or power<730))
                or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex)<4 then return end
            local builder,best
            for _,u in engineers do
                if not crews[u] and M28UnitInfo.IsUnitValid(u) and u.UnitId=='ual0208' and u:GetAIBrain()==brain
                    and u:GetFractionComplete()==1 and not u[M28UnitInfo.refbSpecialMicroActive]
                    and (M28Orders.bDontConsiderCombinedArmy or u.M28Active) and not u:IsPaused()
                    and not u:IsUnitState('Attached') and not u:IsUnitState('Capturing') and not u:IsUnitState('Reclaiming')
                    and M28UnitInfo.GetUnitHealthPercent(u)>0.7 and now-(u[M28UnitInfo.refiTimeLastTriedRetreating] or -100)>=6 then
                    local action=u[refiAssignedAction]
                    local idle=u:IsIdleState()
                    local d=near(u:GetPosition(),line.node)
                    if d<88 and (idle or action==refActionMoveToLandZone or action==refActionReclaimArea
                        or action==refActionAssistAirFactory or action==refActionAssistLandFactory) then
                        local score=d+(idle and 0 or 20)
                        if (not best or score<best) and u:CanBuild('uab2301')
                            and not NemesisBuilderExposed(brain,u:GetPosition(),18,12,0) then builder,best=u,score end
                    end
                end
            end
            if not builder then return end
            line.pdNext=now+5
            -- Count unique guns, including foundations, plus reservations
            -- that do not yet have a physical foundation on the terrain.
            local occupied={}
            local repair,priority
            local function safe(p)
                return not M28Conditions.IsTargetNearActiveNukeTarget(p,team,65)
                    and not NemesisBuilderExposed(brain,p,27,17,1) and builder:CanPathTo(p)
            end
            for _,gun in brain:GetUnitsAroundPoint(categories.uab2301,line.node,34,'Ally') do
                if M28UnitInfo.IsUnitValid(gun) and gun:GetAIBrain()==brain then
                    local p=gun:GetPosition()
                    table.insert(occupied,p)
                    local score=gun:GetFractionComplete()
                    if score==1 then score=-M28UnitInfo.GetUnitHealthPercent(gun) end
                    if score > -0.68 and (not priority or score>priority) then
                        local claimed=false
                        for _,job in crews do if near(p,job.site)<2 then claimed=true break end end
                        if not claimed and safe(p) then repair,priority=gun,score end
                    end
                end
            end
            for _,job in crews do
                local found=false
                for _,p in occupied do if near(p,job.site)<2 then found=true break end end
                if not found then table.insert(occupied,job.site) end
            end
            local site
            if repair then
                site=repair:GetPosition()
            else
                local n=table.getn(occupied)
                if n>=8 then line.pdNext=now+14 return end
                if (n>=5 and mass<55 and brain:GetEconomyTrend('MASS')<0) or power<450 then return end
                local function clear(p)
                    for _,q in occupied do if near(p,q)<5 then return false end end
                    return true
                end
                for _,offset in shoulders do
                    local row=M28Utilities.MoveInDirection(line.node,line.angle,offset[1],true,true,false)
                    local aim=M28Utilities.MoveInDirection(row,line.angle+90,offset[2],true,true,false)
                    local x,z=math.floor(aim[1])+0.5,math.floor(aim[3])+0.5
                    local p={x,GetTerrainHeight(x,z),z}
                    if clear(p) and M28Conditions.IsLocationInPlayableArea(p) and brain:CanBuildStructureAt('uab2301',p)
                        and not brain:GetUnitsAroundPoint(categories.uab2104,p,4,'Ally')[1]
                        and NemesisFiringLane(brain,p,line.goal) and safe(p) then
                        local plateau,zone=M28Map.GetClosestPlateauOrZeroAndZoneToPosition(p)
                        if CanBuildAtLocation(brain,'uab2301',p,plateau,zone,nil,false,true,true,true,false) then
                            site=p
                            break
                        end
                    end
                end
                if not site then return end
            end
            if builder[refiAssignedAction] then ClearEngineerTracking(builder) end
            if repair then
                M28Orders.IssueTrackedRepair(builder,repair,false,'NemRepairPass',false)
                TrackEngineerAction(builder,refActionRepairUnit,false,1)
            else
                M28Orders.IssueTrackedBuild(builder,site,'uab2301',false,'NemExtendPass',false)
                TrackEngineerAction(builder,refActionBuildEmergencyPD,true,1)
            end
            builder[refiPlateauAndZoneTravelingBeforeTempReclaimOrder]=nil
            crews[builder]={site=site,action=builder[refiAssignedAction],start=now,check=now+1,stop=now+128}
            active=active+1
            line.pdNext=now+6
        end
        dispatch()
        if active>0 then
            local rest,busy={},{}
            for _,u in engineers do
                if crews[u] then table.insert(busy,u) else table.insert(rest,u) end
            end
            if busy[1] then return rest,busy end
        end
    end

    -- A single Aeon interceptor can be saturated. Cover the two shoulders
    -- from separate pads behind the guns. Count actual nearby interceptors
    -- from ordinary construction as well as the opening projects.
    local pads={{6,-10},{8,9},{3,7},{2,-8},{12,-6},{11,7},{5,-14},{5,14},{0,5},{0,-5}}
    local function missileScreen(brain,line,engineers,team,now)
        local work=line.intercept
        local near=M28Utilities.GetDistanceBetweenPositions
        if work then
            local u=work.unit
            if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain()==brain and u[refiAssignedAction]==work.action
                and now<work.stop and not u[M28UnitInfo.refbSpecialMicroActive] and not u:IsUnitState('Attached')
                and (M28Orders.bDontConsiderCombinedArmy or u.M28Active) and M28UnitInfo.GetUnitHealthPercent(u)>0.7
                and not (u:IsIdleState() and now>work.start+2 and not u:IsPaused())
                and not M28Conditions.IsTargetNearActiveNukeTarget(work.site,team,65)
                and not NemesisBuilderExposed(brain,u:GetPosition(),18,12,0) then
                if u:IsPaused() and u[M28UnitInfo.refbPaused] and brain:GetEconomyStored('MASS')>=60
                    and brain:GetEconomyStored('ENERGY')>650 then M28UnitInfo.PauseOrUnpauseMassUsage(u,false,team) end
                return u
            end
            line.intercept=nil
        end
        if now<(line.screenDue or 0) or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive
            or M28Map.bIsCampaignMap or M28UnitInfo.IsUnitRestricted('uab4201',brain:GetArmyIndex()) then return end
        local origin=line.node
        local aim=M28Utilities.MoveInDirection(origin,line.angle,9,true,true,false)
        local positions={}
        local ready,guns=0,0
        local unfinished
        for _,v in brain:GetUnitsAroundPoint(categories.uab4201+categories.uab2301,aim,19,'Ally') do
            if M28UnitInfo.IsUnitValid(v) and v:GetAIBrain()==brain then
                if v.UnitId=='uab4201' then
                    table.insert(positions,v:GetPosition())
                    if v:GetFractionComplete()==1 then ready=ready+1 else unfinished=v end
                elseif v:GetFractionComplete()==1 then guns=guns+1 end
            end
        end
        -- Leave the first pair to the opening crew. Prioritize replacement
        -- if the original interceptor is knocked out after handoff.
        if not line.covered and (ready<1 or guns<1) then return end
        local goal=guns>=4 and 4 or (guns>=2 and 3 or 2)
        local forward=false
        if ready>=goal then
            local post=brain.NemesisOutpost
            if not post or not post.online or not post.centre or ready<2 or guns<2
                or brain:GetCurrentUnits(categories.ual0208)<3 then return end
            local held=0
            for _,v in brain:GetUnitsAroundPoint(categories.uab2104+categories.uab4201,post.centre,21,'Ally') do
                if M28UnitInfo.IsUnitValid(v) and v:GetAIBrain()==brain then
                    if v.UnitId=='uab4201' then return end
                    if v:GetFractionComplete()==1 then held=held+1 end
                end
            end
            if held<3 or NemesisBuilderExposed(brain,post.centre,44,30,6) then return end
            forward=true
            origin=post.centre
            aim=origin
            unfinished=nil
        end
        if brain:GetEconomyStored('ENERGY')<400 or brain:GetEconomyStored('MASS')<(ready<2 and 10 or 55)
            or M28Conditions.IsTargetNearActiveNukeTarget(aim,team,65) then return end
        local builder,best
        for _,u in engineers do
            if M28UnitInfo.IsUnitValid(u) and u.UnitId=='ual0208' and u:GetAIBrain()==brain and u:GetFractionComplete()==1
                and not u[M28UnitInfo.refbSpecialMicroActive] and (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
                and not u:IsPaused() and not u:IsUnitState('Attached') and not u:IsUnitState('Capturing')
                and M28UnitInfo.GetUnitHealthPercent(u)>0.7 and now-(u[M28UnitInfo.refiTimeLastTriedRetreating] or -100)>=6 then
                local action=u[refiAssignedAction]
                local d=near(u:GetPosition(),aim)
                if d<(forward and 115 or 87) and (not best or d<best) and u:CanBuild('uab4201')
                    and (u:IsIdleState() or action==refActionMoveToLandZone or action==refActionAssistLandFactory or action==refActionAssistAirFactory)
                    and not NemesisBuilderExposed(brain,u:GetPosition(),18,12,0) then builder,best=u,d end
            end
        end
        if not builder then return end
        local function clear(p)
            for _,q in positions do if near(p,q)<6 then return false end end
            return true
        end
        local function safe(p)
            return M28Conditions.IsLocationInPlayableArea(p) and not M28Conditions.IsTargetNearActiveNukeTarget(p,team,65)
                and not NemesisBuilderExposed(brain,p,29,18,1) and builder:CanPathTo(p)
        end
        line.screenDue=now+4
        local site
        if unfinished then
            if not line.covered then return end
            site=unfinished:GetPosition()
            if not safe(site) then return end
        else
            local angle=forward and M28Utilities.GetAngleFromAToB(origin,line.node) or line.angle
            for _,offset in pads do
                local row=M28Utilities.MoveInDirection(origin,angle,offset[1],true,true,false)
                local point=M28Utilities.MoveInDirection(row,angle+90,offset[2],true,true,false)
                local x,z=math.floor(point[1])+0.5,math.floor(point[3])+0.5
                local p={x,GetTerrainHeight(x,z),z}
                if clear(p) and near(p,aim)<18 and safe(p) and (not forward or not inTurretRange(brain,p,5)) and brain:CanBuildStructureAt('uab4201',p)
                    and not brain:GetUnitsAroundPoint(categories.uab2104,p,3,'Ally')[1] then
                    local plateau,zone=M28Map.GetClosestPlateauOrZeroAndZoneToPosition(p)
                    if CanBuildAtLocation(brain,'uab4201',p,plateau,zone,nil,false,true,true,true,false) then site=p break end
                end
            end
            if not site then return end
        end
        if builder[refiAssignedAction] then ClearEngineerTracking(builder) end
        if unfinished then
            M28Orders.IssueTrackedRepair(builder,unfinished,false,'NemResumeTMD',false)
            TrackEngineerAction(builder,refActionRepairUnit,false,1)
        else
            M28Orders.IssueTrackedBuild(builder,site,'uab4201',false,'NemOverlapTMD',false)
            TrackEngineerAction(builder,refActionBuildTMD,true,1)
        end
        builder[refiPlateauAndZoneTravelingBeforeTempReclaimOrder]=nil
        line.intercept={unit=builder,site=site,action=builder[refiAssignedAction],start=now,stop=now+110}
        return builder
    end

    -- Keep the gun in front of the hydro and the interceptor behind it,
    -- with overlapping coverage. Track each project across zone changes.
    local function buildPass(brain,line,engineers,team,now)
        local near=M28Utilities.GetDistanceBetweenPositions
        local centre=line.node
        if line.covered then
            return reinforcePass(brain,line,engineers,team,now)
        end
        if not line.projects then
            line.projects={
                {id='uab4201',action=refActionBuildTMD,advance=6},
                {id='uab2301',action=refActionBuildEmergencyPD,advance=10,face=line.goal},
            }
        end
        -- Crossfire on the other approach. Leave room for reinforcements
        -- and keep both guns inside the interceptor's umbrella.
        if line.projects[2] and not line.projects[3] and brain.NemesisOutpost and brain.NemesisOutpost.centre then
            local angle=M28Utilities.GetAngleFromAToB(centre,brain.NemesisOutpost.centre)
            local cross=M28Utilities.MoveInDirection(centre,angle,15,true,true,false)
            if cross and M28Conditions.IsLocationInPlayableArea(cross)
                and near(cross,M28Utilities.MoveInDirection(centre,line.angle,10,true,true,false))>=14 then
                line.projects[3]={id='uab2301',action=refActionBuildEmergencyPD,aim=cross,face=brain.NemesisOutpost.centre}
            end
        end
        local complete=0
        for _,job in line.projects do
            job.foundation=nil
            job.aim=job.aim or M28Utilities.MoveInDirection(centre,line.angle,job.advance,true,true,false)
            for _,u in brain:GetUnitsAroundPoint(categories[job.id],job.aim,job.id=='uab4201' and 12 or 7,'Ally') do
                if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain()==brain and (not job.foundation or u:GetFractionComplete()>job.foundation:GetFractionComplete()) then
                    job.foundation=u
                end
            end
            local unit=job.unit
            if job.foundation and job.foundation:GetFractionComplete()==1 then
                complete=complete+1
                job.unit=nil
            elseif unit and (not M28UnitInfo.IsUnitValid(unit) or unit:GetAIBrain()~=brain or now>job.stop
                or unit[refiAssignedAction]~=job.order or unit:IsIdleState() or unit[M28UnitInfo.refbSpecialMicroActive]
                or unit:IsUnitState('Attached') or M28UnitInfo.GetUnitHealthPercent(unit)<0.7) then
                job.unit=nil
            end
        end
        -- A blocked crossfire pad must not stall the rest of the battery.
        -- Hand it over to the wider site search once the core pair is safe.
        if complete<table.getn(line.projects) and line.projects[1].foundation and line.projects[2].foundation
            and line.projects[1].foundation:GetFractionComplete()==1 and line.projects[2].foundation:GetFractionComplete()==1 then
            line.firstPD=line.firstPD or now
            if now-line.firstPD>28 and not line.projects[3].unit and not line.projects[3].foundation then
                line.projects[3]=nil
            end
        end
        -- A T2 gun has a two-by-two skirt. Fortify its exposed edge
        -- and corners, leaving the supply lane between the guns open.
        if complete==table.getn(line.projects) then
            line.secured=line.secured or now
            local pending=false
            for _,job in line.projects do
                if job.id=='uab2301' and not job.walled then pending=true end
            end
            if not pending or now-line.secured>=12 or M28UnitInfo.IsUnitRestricted('uab5101',brain:GetArmyIndex()) then
                line.covered=now
                line.projects=nil
                return
            end
        end
        local function build(u)
            if not M28UnitInfo.IsUnitValid(u) or u.UnitId~='ual0208' or u:GetAIBrain()~=brain
                or u:GetFractionComplete()<1 or u[M28UnitInfo.refbSpecialMicroActive] or u:IsUnitState('Attached')
                or u:IsUnitState('Capturing') or not (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
                or near(u:GetPosition(),centre)>88 or M28UnitInfo.GetUnitHealthPercent(u)<0.7
                or NemesisBuilderExposed(brain,u:GetPosition(),18,12,0) then return end
            for _,job in line.projects do if job.unit==u then return true end end
            if u:IsPaused() or now-(u[M28UnitInfo.refiTimeLastTriedRetreating] or -100)<6
                or (u[refiAssignedAction] and not u:IsIdleState() and u[refiAssignedAction]~=refActionMoveToLandZone
                    and u[refiAssignedAction]~=refActionReclaimArea) then return end
            if complete==table.getn(line.projects) and u:CanBuild('uab5101') and brain:GetEconomyStored('ENERGY')>240 and not M28Overseer.bNoRushActive and not M28Overseer.bPacifistModeActive then
                for _,job in line.projects do
                    if job.id=='uab2301' and not job.walled and near(u:GetPosition(),job.aim)<22 then
                        local p=job.foundation:GetPosition()
                        local phys=job.foundation:GetBlueprint().Physics
                        local x=math.floor(p[1]-(phys.SkirtOffsetX or 0)+0.5)
                        local z=math.floor(p[3]-(phys.SkirtOffsetZ or 0)+0.5)
                        local target=job.face or line.goal
                        local dx,dz=target[1]-x,target[3]-z
                        local fx,fz=0,0
                        if math.abs(dx)>math.abs(dz) then fx=dx<0 and -1 or 1 else fz=dz<0 and -1 or 1 end
                        local count=0
                        for _,side in {-0.5,0.5,-1.5,1.5} do
                            local wx,wz=x+fx*1.5-fz*side,z+fz*1.5+fx*side
                            local site={wx,GetTerrainHeight(wx,wz),wz}
                            if M28Conditions.IsLocationInPlayableArea(site) and brain:CanBuildStructureAt('uab5101',site)
                                and not M28Conditions.IsTargetNearActiveNukeTarget(site,team,65)
                                and not NemesisBuilderExposed(brain,site,27,17,1) then
                                M28Orders.IssueTrackedBuild(u,site,'uab5101',count>0,'NemShieldGun',false)
                                count=count+1
                            end
                        end
                        job.walled=true
                        if count>0 then TrackEngineerAction(u,refActionBuildWall,true,1) return true end
                    end
                end
            end
            -- Start a gun immediately. The second T2 engineer can
            -- build the interceptor alongside it.
            for _,job in {line.projects[2],line.projects[1],line.projects[3]} do
                if not job.unit and (not job.foundation or job.foundation:GetFractionComplete()<1)
                    and (job~=line.projects[3] or (line.projects[1].foundation and line.projects[2].foundation
                        and brain:GetEconomyStored('ENERGY')>350 and brain:GetCurrentUnits(M28UnitInfo.refCategoryMex)>=4))
                    and now>=(job.next or 0) and (job.attempts or 0)<4 and u:CanBuild(job.id)
                    and not M28UnitInfo.IsUnitRestricted(job.id,brain:GetArmyIndex()) then
                    job.next=now+4
                    local aim=job.aim
                    local x,z=math.floor(aim[1]+0.5),math.floor(aim[3]+0.5)
                    local site=job.foundation and job.foundation:GetPosition() or GetBestBuildLocationForTarget(u,job.id,{x,GetTerrainHeight(x,z),z},{},5,false,true,true)
                    if site and job.face and not job.foundation and not NemesisFiringLane(brain,site,job.face) then
                        site=nil
                        for _,offset in {{3,0},{-3,0},{0,3},{0,-3},{4,3},{-4,3},{4,-3},{-4,-3}} do
                            local sx,sz=x+offset[1],z+offset[2]
                            local pad={sx,GetTerrainHeight(sx,sz),sz}
                            if M28Conditions.IsLocationInPlayableArea(pad) and NemesisFiringLane(brain,pad,job.face)
                                and brain:CanBuildStructureAt(job.id,pad) and u:CanPathTo(pad) then
                                local test=GetBestBuildLocationForTarget(u,job.id,pad,{},1,false,true,true)
                                if test and near(test,aim)<=7 and NemesisFiringLane(brain,test,job.face) then site=test break end
                            end
                        end
                    end
                    if not site and job.id=='uab4201' then
                        site=GetBestBuildLocationForTarget(u,job.id,{x,GetTerrainHeight(x,z),z},{},10,false,true,true)
                    end
                    if site and near(site,aim)<=(job.id=='uab4201' and 12 or 7) and M28Conditions.IsLocationInPlayableArea(site) and (job.foundation or brain:CanBuildStructureAt(job.id,site))
                        and not M28Conditions.IsTargetNearActiveNukeTarget(site,team,65) and not NemesisBuilderExposed(brain,site,27,17,1)
                        and u:CanPathTo(site) then
                        if job.foundation then
                            M28Orders.IssueTrackedRepair(u,job.foundation,false,'NemFinishPass',false)
                            TrackEngineerAction(u,refActionRepairUnit,false,1)
                        else
                            M28Orders.IssueTrackedBuild(u,site,job.id,false,'NemPassT2',false)
                            TrackEngineerAction(u,job.action,true,1)
                        end
                        job.attempts=(job.attempts or 0)+1
                        job.unit,job.order,job.stop=u,u[refiAssignedAction],now+132
                        return true
                    end
                end
            end
        end
        local rest,busy={},{}
        for _,u in engineers do
            if build(u) then table.insert(busy,u) else table.insert(rest,u) end
        end
        if busy[1] then return rest,busy end
    end

    -- A contact across the sector should not cancel work under a Seeker.
    -- Keep only the assigned worker, and release it for real local threats.
    local function upgradePass(engineers,state,data,team,water)
        local first=engineers and engineers[1]
        if water or not M28UnitInfo.IsUnitValid(first) then return end
        local brain=first:GetAIBrain()
        local line=brain.NemesisPass
        if not line or not line.goal or not brain.NemesisAI or not brain.NemesisSeeker
            or not brain.NemesisCloseFront or brain.Human or brain.M28Easy or brain.M28Team~=team
            or brain.NemesisFallback or brain.NemesisSeaUntil or brain[M28Overseer.refbCloseToUnitCap]
            or state[M28Map.subrefLZbSharedHumanBase] or data[M28Map.subrefbPacifistArea] then return end
        local now=GetGameTimeSeconds()
        if now<275 or now>1500 then return end
        local near=M28Utilities.GetDistanceBetweenPositions
        local centre=line.node
        local workers
        for _,u in engineers do
            if M28UnitInfo.IsUnitValid(u) and u.UnitId=='ual0208' and u:GetAIBrain()==brain and u:GetFractionComplete()==1
                and not u[M28UnitInfo.refbSpecialMicroActive] and not u:IsUnitState('Attached') and not u:IsUnitState('Capturing')
                and (M28Orders.bDontConsiderCombinedArmy or u.M28Active) and near(u:GetPosition(),centre)<88
                and M28UnitInfo.GetUnitHealthPercent(u)>0.70 then workers=true break end
        end
        if not workers or LandOwner(team,M28Team,M28Map,M28Overseer)~=brain
            or M28Conditions.IsTargetNearActiveNukeTarget(centre,team,65) then return end
        local interceptor=missileScreen(brain,line,engineers,team,now)
        if not interceptor then return buildPass(brain,line,engineers,team,now) end
        local rest,found={},false
        for _,u in engineers do
            if u==interceptor then found=true else table.insert(rest,u) end
        end
        local free,busy=buildPass(brain,line,rest,team,now)
        if not found then return free,busy end
        busy=busy or {}
        table.insert(busy,interceptor)
        return free or rest,busy
    end

    local function recallMex(u,owner,team)
        if not M28UnitInfo.IsUnitValid(u) then return end
        local action=u[refiAssignedAction]
        if action~=refActionBuildMex and action~=refActionCompletePartBuiltMex and action~=refActionRepairUnit
            and action~=refActionRepairAllyUnit then return end
        if u:GetAIBrain()~=owner or u[M28UnitInfo.refbSpecialMicroActive]
            or u:IsUnitState('Attached') or not (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
            or EntityCategoryContains(categories.COMMAND,u.UnitId) then return end
        local orders=u[M28Orders.reftiLastOrders]
        local last=orders and orders[u[M28Orders.refiOrderCount] or 1]
        if not last then return end
        -- The tail tag reserves this engineer for both northern sites.
        -- Check the first remaining build, skipping its approach move.
        if last.NemesisSide and orders[2] then
            M28Orders.UpdateRecordedOrders(u)
            orders=u[M28Orders.reftiLastOrders]
            last=orders and orders[1]
            if last and last[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueMove then last=orders[2] end
            if not last or last[M28Orders.subrefsOrderBlueprint]~='uab1103' then return end
        end
        local target=last[M28Orders.subrefoOrderUnitTarget]
        local id=last[M28Orders.subrefsOrderBlueprint]
        local site=last[M28Orders.subreftOrderPosition]
        if not id and M28UnitInfo.IsUnitValid(target) then id,site=target.UnitId,target:GetPosition() end
        if not id or not EntityCategoryContains(M28UnitInfo.refCategoryMex,id) or not NemesisMexUnsafe(owner,site) then return end
        local pos=u:GetPosition()
        local home=M28Map.GetPlayerStartPosition(owner)
        local dist=M28Utilities.GetDistanceBetweenPositions
        M28Orders.IssueTrackedClearCommands(u)
        if dist(pos,home)>24 and dist(pos,site)<48 and not M28Conditions.IsTargetNearActiveNukeTarget(home,team,65)
            and NavUtils.CanPathTo('Land',pos,home) then
            M28Orders.IssueTrackedMove(u,home,5,false,'NemLeaveMex',false)
        end
    end

    local function protectWork(engineers, state, team)
        local job = state and state.NemesisPostJob
        if not job then return end
        local unit = job.unit
        local now = GetGameTimeSeconds()
        if (job.wall and not M28UnitInfo.IsUnitValid(job.wall)) or not M28UnitInfo.IsUnitValid(unit) or now >= job.stop or unit[refiAssignedAction] ~= job.action
            or unit:IsIdleState() or unit:IsUnitState('Attached') or unit:IsPaused()
            or unit[M28UnitInfo.refbSpecialMicroActive] or M28UnitInfo.GetUnitHealthPercent(unit) < 0.85
            or not (M28Orders.bDontConsiderCombinedArmy or unit.M28Active) then
            state.NemesisPostJob = nil
            return
        end
        local brain = unit:GetAIBrain()
        if not brain.NemesisAI or brain.M28Team ~= team or brain.Human or not brain.NemesisOutpost
            or brain.NemesisOutpost.gun ~= job.gun then return end
        if now >= job.check then
            job.check = now + 1
            if M28Conditions.IsTargetNearActiveNukeTarget(job.site,team,65)
                or NemesisBuilderExposed(brain,unit:GetPosition(),42,15,3) then
                state.NemesisPostJob = nil
                return
            end
        end
        local other, found = {}, {}
        for _,worker in engineers or {} do
            if worker == unit then table.insert(found,worker) else table.insert(other,worker) end
        end
        if found[1] then return other, found end
    end

    -- The normal water filter can send the whole crew away or start a
    -- second launcher before the first torpedo volley reaches the dock.
    local visible = import('/mods/nemesis-ai/lua/AI/NemesisIntel.lua').Visible
    local subs = M28UnitInfo.refCategorySubmarine * categories.TECH1
    local launchers = M28UnitInfo.refCategoryTorpedoLauncher * categories.TECH1
    local repairers = groundEngineers * categories.TECH1
    local dockThreats = M28UnitInfo.refCategorySubmarine + categories.DIRECTFIRE + categories.INDIRECTFIRE
        + categories.GROUNDATTACK + categories.BOMBER
    local function dockThreat(brain, pos)
        local count = 0
        for _,enemy in brain:GetUnitsAroundPoint(dockThreats,pos,48,'Enemy') do
            if visible(brain,enemy) then
                if not EntityCategoryContains(subs,enemy.UnitId) then return 0 end
                if M28Utilities.GetDistanceBetweenPositions(pos,enemy:GetPosition()) <= 38 then count = count + 1 end
            end
        end
        return count
    end

    local function dockLauncher(brain, state, team)
        local best, pressure, lowest
        local allied = state[M28Map.subreftoLZOrWZAlliedUnits] or {}
        for _,gun in EntityCategoryFilterDown(launchers,allied) do
            if M28UnitInfo.IsUnitValid(gun) and gun:GetAIBrain()==brain and gun:GetFractionComplete()==1
                and not gun:IsUnitState('Upgrading') and not gun:IsPaused() then
                local pos = gun:GetPosition()
                local health = gun:GetHealth()/gun:GetMaxHealth()
                if (not lowest or health < lowest) and not M28Conditions.IsTargetNearActiveNukeTarget(pos,team,65) then
                    local count = dockThreat(brain,pos)
                    if count > 0 then
                        for _,yard in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryNavalFactory,pos,30,'Ally') do
                            if M28UnitInfo.IsUnitValid(yard) and yard:GetAIBrain()==brain and yard:GetFractionComplete()==1 then
                                best,pressure,lowest = gun,count,health
                                break
                            end
                        end
                    end
                end
            end
        end
        return best,pressure,lowest
    end

    local function dockWorker(unit, brain, gun)
        if not M28UnitInfo.IsUnitValid(unit) or unit:GetAIBrain()~=brain
            or not EntityCategoryContains(repairers,unit.UnitId)
            or not (M28Orders.bDontConsiderCombinedArmy or unit.M28Active) or unit[M28UnitInfo.refbSpecialMicroActive]
            or unit:GetFractionComplete()<1 or unit:IsPaused() or unit:IsUnitState('Attached')
            or unit:GetHealth()<unit:GetMaxHealth()*0.8 or unit:IsUnitState('Capturing') or unit:IsUnitState('Reclaiming')
            or M28Utilities.GetDistanceBetweenPositions(gun:GetPosition(),unit:GetPosition()) >
                (unit:GetBlueprint().Economy.MaxBuildDistance or 0) + 2 then return false end
        local action = unit[refiAssignedAction]
        if (unit[M28Orders.refiOrderCount] or 0)>1 or table.getn(unit:GetCommandQueue() or {})>1 then return false end
        local focus = unit:GetFocusUnit()
        if unit:IsUnitState('Building') or unit:IsUnitState('Repairing') then
            if focus==gun then return true end
            -- Switch away from a new foundation only. Avoid abandoning
            -- substantial construction or taking over another repair.
            return action==refActionBuildT1TorpLauncher and M28UnitInfo.IsUnitValid(focus)
                and focus:GetAIBrain()==brain and EntityCategoryContains(launchers,focus.UnitId)
                and focus:GetFractionComplete()<0.35
        end
        return unit:IsIdleState() or action==refActionBuildT1TorpLauncher or action==refActionAssistNavalFactory
            or action==refActionNavalSpareAction
    end

    -- Only release our own single repair order. The engineer may have
    -- received an unrelated task or a queued follow-up since the last pass.
    local function releaseDockRepair(unit)
        if unit[M28Orders.refiOrderCount]~=1 or not M28UnitInfo.IsUnitValid(unit)
            or not unit:GetAIBrain().NemesisAI or unit:GetAIBrain().Human
            or unit[M28UnitInfo.refbSpecialMicroActive] or unit:IsPaused() or unit:IsUnitState('Attached')
            or not (M28Orders.bDontConsiderCombinedArmy or unit.M28Active) then return end
        local order = unit[M28Orders.reftiLastOrders] and unit[M28Orders.reftiLastOrders][1]
        if order and order.NemesisDockRepair and unit:GetFocusUnit()==order[M28Orders.subrefoOrderUnitTarget]
            and unit:IsUnitState('Repairing') and table.getn(unit:GetCommandQueue() or {})==1 then
            M28Orders.IssueTrackedClearCommands(unit)
        end
    end

    local function dockCrew(engineers, state, team)
        if not engineers or not engineers[1] then return end
        local brain, gun, count, health
        if ((state[M28Map.subrefWZThreatEnemySubmersible] or 0)>0 or state[M28Map.subrefbDangerousEnemiesInAdjacentWZ])
            and (state[M28Map.refiEnemyAirToGroundThreat] or 0)<=0 then
            brain = LandOwner(team,M28Team,M28Map,M28Overseer)
            if brain and brain.NemesisPersonality=='nemesisai' and not brain.NemesisFallback then
                gun,count,health = dockLauncher(brain,state,team)
            end
        end
        if not gun then
            -- Paused builders can miss the first review after the fight.
            -- Check tagged orders again when the economy resumes.
            for _,u in engineers do
                if u[refiAssignedAction]==refActionRepairUnit then releaseDockRepair(u) end
            end
            return
        end
        local now = GetGameTimeSeconds()
        -- Hold idle builders for at most two T1 submarine firing cycles.
        -- If the attack stays on the yard, allow a second emplacement.
        if not gun.NemesisDockSeen or now-gun.NemesisDockSeen>8 then gun.NemesisDockUntil = now+8 end
        gun.NemesisDockSeen = now
        if health<1 then gun.NemesisDockUntil = now+5
        elseif now>=gun.NemesisDockUntil then return end
        -- A T1 sub can deal about 37.5 DPS. Two T1 engineers restore
        -- about that much with full resources. Bound the emergency drain.
        local others, crew = {}, {}
        local limit = math.min(6,2*count)
        for _,unit in engineers do
            if table.getn(crew)<limit and dockWorker(unit,brain,gun) and (health<1 or unit:IsIdleState()) then
                if health<1 and not (unit:IsUnitState('Repairing') and unit:GetFocusUnit()==gun) then
                    M28Orders.IssueTrackedRepair(unit,gun,false,'NemDock',false)
                    local order = unit[M28Orders.reftiLastOrders] and unit[M28Orders.reftiLastOrders][1]
                    if order and order[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueRepair
                        and order[M28Orders.subrefoOrderUnitTarget]==gun then
                        order.NemesisDockRepair = true
                        TrackEngineerAction(unit,refActionRepairUnit,false,1)
                    end
                end
                table.insert(crew,unit)
            else
                table.insert(others,unit)
            end
        end
        if crew[1] then return others,crew end
    end

    local filter = FilterToAvailableEngineersByTech
    FilterToAvailableEngineersByTech = function(engineers, core, data, state, team, plateau, zone, water)
        for _,u in engineers or {} do
            if u[M28UnitInfo.refbPaused] then NemesisResumeCollector(u) end
        end
        local restSide,courier
        if not water and not state[M28Map.subrefLZbSharedHumanBase] and not data[M28Map.subrefbPacifistArea] then
            local owner=LandOwner(team,M28Team,M28Map,M28Overseer)
            if engineers and owner and owner.NemesisPass then
                for _,worker in engineers do recallMex(worker,owner,team) end
            end
            restSide,courier=sidePair(engineers,team,water)
            if courier then engineers=restSide end
        end
        local free, crew = muster(engineers,state,data,team,water)
        if free then engineers=free end
        if courier then
            crew=crew or {}
            table.insert(crew,courier)
        end
        local rest,busy=upgradePass(engineers,state,data,team,water)
        if busy then
            engineers=rest
            crew=crew or {}
            for _,u in busy do table.insert(crew,u) end
        end
        -- Preserve only our own active reclaim queue. The first prop
        -- often disappears between allocation passes while the rest remain.
        if not water and core and engineers and engineers[1] and GetGameTimeSeconds()<240 then
            local owner=engineers[1]:GetAIBrain()
            local line=owner.NemesisPass
            local worker=line and line.collector
            if M28UnitInfo.IsUnitValid(worker) and owner.NemesisAI and not owner.Human and not owner.NemesisFallback
                and owner.M28Team==team and worker:GetAIBrain()==owner and GetGameTimeSeconds()<line.release
                and worker[refiAssignedAction]==refActionReclaimArea and not worker:IsIdleState() and not worker:IsPaused()
                and not worker[M28UnitInfo.refbSpecialMicroActive] and not worker:IsUnitState('Attached')
                and LandOwner(team,M28Team,M28Map,M28Overseer)==owner and M28UnitInfo.GetUnitHealthPercent(worker)>0.8
                and not M28Conditions.IsTargetNearActiveNukeTarget(worker:GetPosition(),team,65)
                and not NemesisBuilderExposed(owner,worker:GetPosition(),36,24,4) then
                for i,u in engineers do
                    if u==worker then
                        crew=crew or {}
                        table.insert(crew,u)
                        local remaining={}
                        for _,e in engineers do if e~=worker then table.insert(remaining,e) end end
                        engineers=remaining
                        break
                    end
                end
            end
        end
        local others, protected
        if water then
            others, protected = dockCrew(engineers,state,team)
        else
            others, protected = protectWork(engineers,state,team)
        end
        local available, assigned
        if (crew or protected) and not (others or engineers)[1] then
            assigned={}
        else
            available, assigned = filter(others or engineers, core, data, state, team, plateau, zone, water)
        end
        if crew then for _,worker in crew do table.insert(assigned,worker) end end
        if protected then for _,worker in protected do table.insert(assigned,worker) end end
        local first = available and available[1]
        if not water and first and first[1] then
            local spare = first[2] or available[2][1] or available[3][1]
            local index=localEconomy(first,state,data,team,spare)
            if not index and (expand(first[1], state, data, team) or fortify(first[1], state, data, team)
                or (spare and passPatch(first[1],state,data,team))
                or (spare and collect(first[1], state, data, team, plateau, zone))) then
                index = 1
            elseif not index and core and (GetGameTimeSeconds()>=240 or (GetGameTimeSeconds()>=134 and first[1]:GetAIBrain().NemesisPass)) then
                -- Try one worker per pass. A worker under fire should not
                -- block a safe one at the other end of the base.
                local candidate = math.mod(state.NemesisSalvageIndex or 0, table.getn(first)) + 1
                local owner = first[candidate]:GetAIBrain()
                -- In a duel with an established workforce, preserve the
                -- ordinary expansion and reclaim allocation.
                if owner.NemesisAI and (owner.NemesisCloseFront ~= nil or owner:GetCurrentUnits(groundEngineers) < 4) then
                    state.NemesisSalvageIndex = candidate
                    if salvage(first[candidate], state, data, team, spare) then index = candidate end
                end
            end
            if index then
                table.insert(assigned, table.remove(first, index))
                if not first[1] and not available[2][1] and not available[3][1] then return nil, assigned end
            end
        end
        return available, assigned
    end
end

-- GetReclaimablesInRect includes props in grid cells beyond the playable
-- border. Native area selection can reserve one before the simulation
-- rejects it. Return that worker to the current assignment pass. Never
-- mark the shared map or a prop unreachable for another army.
do
    local LandDuel = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandDuel
    local mobile = categories.LAND * M28UnitInfo.refCategoryEngineer
        - categories.COMMAND - categories.SUBCOMMANDER - categories.EXPERIMENTAL - categories.POD
    local choose = GetEngineerToReclaimNearbyArea
    GetEngineerToReclaimNearbyArea = function(u, priority, state, plateau, zone, energy, nearby, minimum, water, answer)
        local ok = choose(u,priority,state,plateau,zone,energy,nearby,minimum,water,answer)
        if not ok or water or u[refiAssignedAction] ~= refActionReclaimArea then return ok end
        local orders = u[M28Orders.reftiLastOrders]
        local first = orders and orders[1]
        if not first or orders[2] or first[M28Orders.subrefiOrderType] ~= M28Orders.refiOrderIssueReclaim then return ok end
        local prop = first[M28Orders.subrefoOrderUnitTarget]
        local point = prop and prop.CachePosition
        if not point or not point[1] or not point[3] or M28Conditions.IsLocationInPlayableArea(point)
            or not EntityCategoryContains(mobile,u.UnitId) or not (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
            or u[M28UnitInfo.refbSpecialMicroActive] or u[refbPrimaryBuilder] or u:IsPaused() or u:IsUnitState('Attached')
            or not u:IsIdleState() or u:GetCommandQueue()[1]
            or not LandDuel(u:GetAIBrain(),M28Team,M28Map,M28Overseer,true) then return ok end
        M28Orders.IssueTrackedClearCommands(u)
        return false
    end
end

-- Run after ordinary construction, expansion, salvage, and movement.
-- Only the allocator's remaining spare workers can assist. Keep spare
-- status so they can take a higher priority assignment on the next pass.
do
    local LandDuel = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandDuel
    local BuildReach = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').BuildReach
    local workers = M28UnitInfo.refCategoryEngineer * categories.LAND
        - categories.COMMAND - categories.SUBCOMMANDER - categories.POD - categories.EXPERIMENTAL
    local factories = M28UnitInfo.refCategoryLandFactory + M28UnitInfo.refCategoryAirFactory
    local resources = M28UnitInfo.refCategoryMex + M28UnitInfo.refCategoryPower + categories.HYDROCARBON
    local projects = factories + resources + M28UnitInfo.refCategoryMassFab + M28UnitInfo.refCategoryMassStorage
    local function eligible(u,brain,now)
        return M28UnitInfo.IsUnitValid(u) and u:GetAIBrain()==brain and not u[refiAssignedAction]
            and not u[refbPrimaryBuilder] and not u[M28UnitInfo.refbSpecialMicroActive]
            and not u[refiPlateauAndZoneTravelingBeforeTempReclaimOrder]
            and now-(u[M28UnitInfo.refiTimeLastTriedRetreating] or -10)>6
            and (M28Orders.bDontConsiderCombinedArmy or u.M28Active) and EntityCategoryContains(workers,u.UnitId)
            and u:GetFractionComplete()==1 and not u:IsPaused() and u:IsIdleState() and not u:IsUnitState('Attached')
            and not u:IsUnitState('Capturing') and not u:GetFocusUnit() and not u:GetCommandQueue()[1]
    end

    local LandOwner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    local nearby = import('/mods/nemesis-ai/lua/AI/NemesisReclaim.lua').Nearby
    -- The zone can remain contested after a gun secures its home side.
    -- Only spare workers may take visible wrecks with a few steps of travel.
    local function protectedReclaim(brain,u,team,now)
        if not brain.NemesisCloseFront or brain.NemesisPersonality~='nemesisai' or brain.NemesisSeaUntil
            or not M28Map.bReclaimManagerActive or now<(brain.NemesisFortReclaimAfter or 0)
            or LandOwner(team,M28Team,M28Map,M28Overseer)~=brain
            or brain:GetEconomyStoredRatio('MASS')>=0.85 or brain:GetEconomyStored('ENERGY')<160 then return end
        local dist=M28Utilities.GetDistanceBetweenPositions
        local pos,home=u:GetPosition(),M28Map.GetPlayerStartPosition(brain)
        if M28Conditions.IsTargetNearActiveNukeTarget(pos,team,65)
            or NemesisBuilderExposed(brain,pos,36,22,5) then return end
        local gun
        for _,v in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryPD*categories.TECH2,pos,24,'Ally') do
            if M28UnitInfo.IsUnitValid(v) and v:GetAIBrain()==brain and v:GetFractionComplete()==1
                and M28UnitInfo.GetUnitHealthPercent(v)>=0.8 then
                local p=v:GetPosition()
                if dist(home,p)>30 and dist(home,pos)<dist(home,p)-3 then gun=p break end
            end
        end
        if not gun then return end
        local bp=u:GetBlueprint()
        local reach=math.max(0,(bp.Economy.MaxBuildDistance or 5)-0.25)
        local radius=math.min(reach+6,12,math.max(0,(bp.Intel and bp.Intel.VisionRadius or 0)-1))
        if radius<=0 then return end
        local dx,dz=gun[1]-home[1],gun[3]-home[3]
        local length=dx*dx+dz*dz
        local function available(prop,p)
            if (prop.MaxMassReclaim or 0)*(prop.ReclaimLeft or 1)<4 or not prop.CachePosition
                or prop[M28Map.refbUnreachableReclaim] or not M28Utilities.IsTableEmpty(prop[reftUnitsReclaimingUs])
                or not M28Conditions.IsLocationInPlayableArea(p) or dist(p,gun)>24 then return false end
            local x,z=p[1]-home[1],p[3]-home[3]
            local along=(x*dx+z*dz)/length
            local sideX,sideZ=x-dx*along,z-dz*along
            if along<0 or along>=1 or sideX*sideX+sideZ*sideZ>144
                or dist(home,p)>=dist(home,gun)-3 then return false end
            local mid={(pos[1]+p[1])*0.5,0,(pos[3]+p[3])*0.5}
            return not M28Conditions.IsTargetNearActiveNukeTarget(p,team,65)
                and not NemesisBuilderExposed(brain,p,38,26,7) and not NemesisBuilderExposed(brain,mid,38,26,7)
        end
        local best=nearby(brain,u,radius,available,false)
        if not best then return end
        -- A spare without a safe wreck must not consume another zone's turn.
        brain.NemesisFortReclaimAfter=now+4
        -- One extra collector at a time, counting travel to its reserved prop.
        for _,v in brain:GetListOfUnits(workers,false,true) do
            local q=v[M28Orders.reftiLastOrders]
            if M28UnitInfo.IsUnitValid(v) and v.NemesisFortReclaimTarget and not v:IsIdleState()
                and q and q[1] and q[1][M28Orders.subrefoOrderUnitTarget]==v.NemesisFortReclaimTarget then return end
        end
        M28Orders.IssueTrackedReclaim(u,best,false,'NemFortReclaim',false,true)
        local q=u[M28Orders.reftiLastOrders]
        if not q or not q[1] or q[1][M28Orders.subrefoOrderUnitTarget]~=best then return end
        u.NemesisFortReclaimTarget=best
        u[refiLastReclaimTargetValue]=(best.MaxMassReclaim or 0)*(best.ReclaimLeft or 1)
        local x,z=M28Map.GetReclaimSegmentsFromLocation(best.CachePosition)
        TrackEngineerAction(u,refActionReclaimArea,false,1,nil,{x,z})
        return true
    end

    -- Recover a substantial abandoned foundation before optional new
    -- work consumes the native available pool. Active tasks stay native.
    local foundations = categories.STRUCTURE - categories.NAVAL - categories.EXPERIMENTAL
    local function resumeWIP(brain,available,state,team,engineers,now,data)
        -- The last builder can die between two allocation passes. Do not
        -- let a background observation consume the new worker's turn.
        if (not available and now < (state.NemesisWIPCheck or 0))
            or not LandOwner(team,M28Team,M28Map,M28Overseer)
            or state[M28Map.subrefLZbSharedHumanBase] or (data and data[M28Map.subrefbPacifistArea])
            or state[M28Map.subrefbDangerousEnemiesInThisLZ]
            or (state[M28Map.refiEnemyAirToGroundThreat] or 0)>0 then return end
        local idle={}
        local expansion=data and data[M28Map.subrefMexUnbuiltLocations]
        for tech=3,1,-1 do
            for index,u in (available and available[tech]) or {} do
                if table.getn(idle)<16 and eligible(u,brain,now)
                    and not (tech==1 and expansion and expansion[1] and table.getn(available[1])<=1) then
                    table.insert(idle,{unit=u,tech=tech,index=index})
                end
            end
        end
        if not idle[1] and now<(state.NemesisWIPCheck or 0) then return end
        state.NemesisWIPCheck=now+4
        local active,pending={},{}
        for _,u in engineers or {} do
            if M28UnitInfo.IsUnitValid(u) and not u:IsIdleState() and not u:IsPaused() then
                local focus=u:GetFocusUnit()
                if focus and (u:IsUnitState('Building') or u:IsUnitState('Repairing')) then active[focus]=u end
                local q=u[M28Orders.reftiLastOrders]
                local first=q and q[1]
                if first and u[refbPrimaryBuilder] and first[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueBuild
                    and u:GetCommandQueue()[1] then
                    local id,point=first[M28Orders.subrefsOrderBlueprint],first[M28Orders.subreftOrderPosition]
                    if id and point then
                        pending[id]=pending[id] or {}
                        table.insert(pending[id],point)
                    end
                end
                if first and first[M28Orders.subrefoOrderUnitTarget] and u:GetCommandQueue()[1]
                    and (first[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueRepair
                        or first[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueGuard) then
                    active[first[M28Orders.subrefoOrderUnitTarget]]=u
                end
            end
        end
        local dist=M28Utilities.GetDistanceBetweenPositions
        local best,worker,score,nearest
        local paths=0
        local allied=state[M28Map.subreftoLZOrWZAlliedUnits] or {}
        local count=table.getn(allied)
        local start=state.NemesisWIPIndex or 0
        local candidates=0
        for offset=1,math.min(count,256) do
            local index=math.mod(start+offset-1,count)+1
            state.NemesisWIPIndex=index
            local t=allied[index]
            if t and t.NemesisWIP and M28UnitInfo.IsUnitValid(t) and t:GetFractionComplete()>=1 then
                t.NemesisWIP=nil
            end
            if M28UnitInfo.IsUnitValid(t) and t:GetAIBrain()==brain
                and EntityCategoryContains(foundations,t.UnitId) and t:GetFractionComplete()<1
                and not t[refbDontIncludeAsPartCompleteBuildingForConstruction]
                and not t[M28Building.refoGameEnderBeingShielded] and not t:IsPaused()
                and not t:IsUnitState('BeingUpgraded') and not t:IsUnitState('Upgrading')
                and not t:IsUnitState('Reclaiming') then
                candidates=candidates+1
                local fraction=t:GetFractionComplete()
                local seen=t.NemesisWIP
                local former=seen and seen.builder
                local interrupted=former and (not M28UnitInfo.IsUnitValid(former) or former:IsIdleState())
                -- Decay is abandonment, not productive progress.
                if not seen or fraction>seen.fraction+0.00001 then
                    seen={fraction=fraction,since=now,working=seen and true or nil}
                    t.NemesisWIP=seen
                end
                seen.fraction=fraction
                if interrupted then seen.builder=nil end
                local busy,stale=active[t],false
                for _,point in pending[t.UnitId] or {} do
                    if dist(point,t:GetPosition())<=2 then busy=true break end
                end
                local function inspect(u)
                    if not M28UnitInfo.IsUnitValid(u) then return end
                    stale=true
                    if u:IsIdleState() or u:IsPaused() then return end
                    if u:GetFocusUnit()==t and (u:IsUnitState('Building') or u:IsUnitState('Repairing')) then busy=true end
                    local q=u[M28Orders.reftiLastOrders]
                    local first=q and q[1]
                    if first and first[M28Orders.subrefoOrderUnitTarget]==t and u:GetCommandQueue()[1]
                        and (first[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueRepair
                            or first[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueGuard) then busy=true end
                end
                for _,u in t:GetGuards() or {} do inspect(u) end
                for _,u in t.Repairers or {} do inspect(u) end
                if busy then
                    seen.since=now
                    seen.builder=active[t]
                end
                local mature=now-seen.since>=12 or (fraction>=0.2 and (interrupted or (not stale and not seen.working)))
                if busy then seen.working=true end
                if not busy and mature and idle[1] and now>=(brain.NemesisWIPAfter or 0)
                    and brain:GetEconomyStored('MASS')>=5 and brain:GetEconomyStored('ENERGY')>=100 then
                    local point=t:GetPosition()
                    if M28Conditions.IsLocationInPlayableArea(point)
                        and not M28Conditions.IsTargetNearActiveNukeTarget(point,team,65)
                        and not NemesisBuilderExposed(brain,point,40,22,4) then
                        for _,entry in idle do
                            local u=entry.unit
                            local origin=u:GetPosition()
                            local distance=dist(origin,point)
                            local reachable=distance<=math.max(0,(BuildReach(u,t.UnitId) or 0)-0.5)
                            if not reachable and distance<=22 and paths<4 then
                                paths=paths+1
                                local path,nodes,length
                                if u:CanPathTo(point) then
                                    path,nodes,length=NavUtils.PathTo(M28UnitInfo.GetUnitPathingType(u),origin,point)
                                end
                                reachable=path and length and length<=30 and table.getn(path)<=8
                                if reachable then
                                    for _,p in path do
                                        local area,route=M28Map.GetLandOrWaterZoneData(p,true,team)
                                        if route~=state or not M28Conditions.IsLocationInPlayableArea(p)
                                            or M28Conditions.IsTargetNearActiveNukeTarget(p,team,65)
                                            or NemesisBuilderExposed(brain,p,40,22,4) then reachable=false break end
                                    end
                                end
                            end
                            if reachable
                                and not NemesisBuilderExposed(brain,origin,40,22,4)
                                and not M28Conditions.IsTargetNearActiveNukeTarget(origin,team,65)
                                and (not score or fraction>score or (fraction==score and distance<nearest)) then
                                best,worker,score,nearest=t,entry,fraction,distance
                            end
                        end
                    end
                end
                if candidates>=24 then break end
            end
        end
        if not best then return end
        -- A rejected command leaves the worker available. An accepted
        -- repair is a real assignment and survives optional spare duties.
        brain.NemesisWIPAfter=now+8
        local u=worker.unit
        M28Orders.IssueTrackedRepair(u,best,false,'NemWIP',false)
        local q=u[M28Orders.reftiLastOrders]
        local first=q and q[1]
        if first and first[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueRepair
            and first[M28Orders.subrefoOrderUnitTarget]==best and u:GetCommandQueue()[1] then
            best.NemesisWIP.since=now
            best.NemesisWIP.working=true
            TrackEngineerAction(u,refActionRepairUnit,false,2)
            return worker
        end
    end

    local availableEngineers=FilterToAvailableEngineersByTech
    FilterToAvailableEngineersByTech=function(engineers,core,data,state,team,plateau,zone,water)
        local available,assigned=availableEngineers(engineers,core,data,state,team,plateau,zone,water)
        local brain=not water and engineers and engineers[1] and engineers[1]:GetAIBrain()
        if brain and brain.NemesisAI and brain.M28Team==team and not brain.Human
            and not brain.M28Easy and not brain.NemesisFallback then
            local selected=resumeWIP(brain,available,state,team,engineers,GetGameTimeSeconds(),data)
            if selected then
                table.insert(assigned,table.remove(available[selected.tech],selected.index))
                if not available[1][1] and not available[2][1] and not available[3][1] then available=nil end
            end
        end
        return available,assigned
    end

    -- Full storage near the army limit cannot buy many more units. Finish
    -- an existing major investment with genuinely spare, in-range labor.
    local function surplus(brain,team,state,spares,now)
        if now<1200 or now<(brain.NemesisSurplusAfter or 0)
            or LandOwner(team,M28Team,M28Map,M28Overseer)~=brain
            or brain:GetEconomyStoredRatio('MASS')<0.9 or brain:GetEconomyStoredRatio('ENERGY')<0.9
            or brain:GetEconomyTrend('MASS')<0 or brain:GetEconomyTrend('ENERGY')<0 then return end
        local army=brain:GetArmyIndex()
        local cap=GetArmyUnitCap(army)
        if not cap or cap<=0 or GetArmyUnitCostTotal(army)<cap*0.9 then return end
        for tech=3,2,-1 do
            -- Rotate through large reserve pools without scanning every
            -- engineer for nearby projects on each allocation pass.
            local crew=spares[tech] or {}
            local size=table.getn(crew)
            local cursor=tech==3 and 'NemesisNextT3Assist' or 'NemesisNextT2Assist'
            local start=state[cursor] or 0
            for offset=0,math.min(size,4)-1 do
                local index=math.mod(start+offset,size)+1
                state[cursor]=index
                local u=crew[index]
                if eligible(u,brain,now) then
                    local origin=u:GetPosition()
                    if NemesisBuilderExposed(brain,origin,40,22,4)
                        or M28Conditions.IsTargetNearActiveNukeTarget(origin,team,65) then continue end
                    local best,score
                    for _,t in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryExperimentalLevel,origin,36,'Ally') do
                        if not M28UnitInfo.IsUnitValid(t) or t:GetAIBrain()~=brain or t:GetFractionComplete()>=1
                            or t:GetFractionComplete()<=0 or t:IsPaused() or t:IsUnitState('Upgrading')
                            or t:IsUnitState('BeingUpgraded') or t:IsUnitState('Reclaiming')
                            or t[refbDontIncludeAsPartCompleteBuildingForConstruction]
                            or t[M28Building.refoGameEnderBeingShielded] then continue end
                        local point=t:GetPosition()
                        local reach=BuildReach(u,t.UnitId)
                        if not reach or M28Utilities.GetDistanceBetweenPositions(origin,point)>reach-0.5
                            or not M28Conditions.IsLocationInPlayableArea(point)
                            or NemesisBuilderExposed(brain,point,40,22,4)
                            or M28Conditions.IsTargetNearActiveNukeTarget(point,team,65) then continue end
                        local helpers,seen=0,{}
                        local function count(worker)
                            if not seen[worker] and M28UnitInfo.IsUnitValid(worker) and not worker:IsIdleState()
                                and not worker:IsPaused() then seen[worker]=true helpers=helpers+1 end
                        end
                        for _,worker in t:GetGuards() or {} do count(worker) end
                        for _,worker in t.Repairers or {} do count(worker) end
                        for _,worker in t[M28Orders.toUnitsOrderedToRepairThis] or {} do count(worker) end
                        if helpers>=4 or not import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua')
                            .CanFundOptionalBuild(brain,u,t.UnitId,12,350,1700) then continue end
                        local fraction=t:GetFractionComplete()
                        if not score or fraction>score then best,score=t,fraction end
                    end
                    if best then
                        M28Orders.IssueTrackedRepair(u,best,false,'NemSurplus',false)
                        local list=u[M28Orders.reftiLastOrders]
                        local order=list and list[1]
                        if order and order[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueRepair
                            and order[M28Orders.subrefoOrderUnitTarget]==best and u:GetCommandQueue()[1] then
                            TrackEngineerAction(u,refActionRepairUnit,false,100,nil,nil,true)
                            brain.NemesisSurplusAfter=now+4
                            return true
                        end
                    end
                end
            end
        end
    end

    local function project(brain,u,team,allowFactory)
        local origin=u:GetPosition()
        if M28Conditions.IsTargetNearActiveNukeTarget(origin,team,65)
            or NemesisBuilderExposed(brain,origin,40,22,4) then return end
        local best,cost,action
        for _,t in brain:GetUnitsAroundPoint(projects,origin,36,'Ally') do
            if M28UnitInfo.IsUnitValid(t) and t:GetAIBrain()==brain and not t:IsPaused()
                and not t[refbDontIncludeAsPartCompleteBuildingForConstruction] and not t:IsUnitState('Reclaiming') then
                local rank,job
                if t:GetFractionComplete()<1 then
                    rank,job = 1,refActionRepairUnit
                elseif t:IsUnitState('Upgrading') then
                    rank,job = 2,refActionAssistUpgrade
                elseif allowFactory and t:IsUnitState('Building') and EntityCategoryContains(factories,t.UnitId) then
                    local product=t:GetFocusUnit()
                    if M28UnitInfo.IsUnitValid(product) and product:GetFractionComplete()<1
                        and not EntityCategoryContains(categories.ENGINEER+categories.SCOUT,product.UnitId) then
                        rank=3
                        job=EntityCategoryContains(M28UnitInfo.refCategoryLandFactory,t.UnitId)
                            and refActionAssistLandFactory or refActionAssistAirFactory
                    end
                end
                if job then
                    local target=t:GetPosition()
                    local guards=table.getn(t:GetGuards() or {})
                    local dist=M28Utilities.GetDistanceBetweenPositions(origin,target)
                    local score=rank*20+dist+10*guards
                    if guards<3 and (not cost or score<cost) and M28Conditions.IsLocationInPlayableArea(target)
                        and not M28Conditions.IsTargetNearActiveNukeTarget(target,team,65)
                        and not NemesisBuilderExposed(brain,target,40,22,4)
                        and (dist <= (BuildReach(u,t.UnitId) or 0)
                            or NavUtils.CanPathTo(M28UnitInfo.GetUnitPathingType(u),origin,target)) then
                        best,cost,action=t,score,job
                    end
                end
            end
        end
        if not best then return end
        local repair = action==refActionRepairUnit
        local issue=repair and M28Orders.IssueTrackedRepair or M28Orders.IssueTrackedGuard
        issue(u,best,false,'NemAssist',false)
        local list=u[M28Orders.reftiLastOrders]
        local first=list and list[1]
        if first and first[M28Orders.subrefoOrderUnitTarget]==best and u:GetCommandQueue()[1]
            and first[M28Orders.subrefiOrderType]==(repair and M28Orders.refiOrderIssueRepair or M28Orders.refiOrderIssueGuard) then
            TrackEngineerAction(u,action,false,100,nil,nil,true)
            return true
        end
    end

    -- Confirm a sustained idle spell before helping local air production.
    -- Expansion, repair and reclaim have already had first choice.
    local function outpost(brain,team,plateau,data,state,spares,now)
        local previous = state.NemesisPadIdle
        state.NemesisPadIdle = nil
        local island = data[M28Map.subrefLZIslandRef]
        if not island or not spares[1] or not spares[1][2] or state[M28Map.subrefLZbCoreBase]
            or brain.NemesisPersonality ~= 'nemesisai'
            or brain[M28Overseer.refbCloseToUnitCap]
            or not M28Utilities.IsTableEmpty(data[M28Map.subrefMexUnbuiltLocations]) then return end
        local region = M28Map.tAllPlateaus[plateau]
        local zones = region and region[M28Map.subrefPlateauLandZones]
        local counts = region and region[M28Map.subrefPlateauIslandMexCount]
        local deposits = counts and counts[island]
        if not zones or table.getn(zones) ~= 1 or not deposits or deposits < 1 or deposits > 2
            or LandOwner(team,M28Team,M28Map,M28Overseer) ~= brain
            or M28Map.GetClosestPlateauOrZeroAndZoneToPosition(M28Map.GetPlayerStartPosition(brain)) == plateau then return end

        -- Rebuild from this pass only, keyed by entity id without unit refs.
        -- Missing or ineligible workers never carry their streak forward.
        local current = {}
        local crew = {}
        for _,worker in spares[1] do
            if eligible(worker,brain,now) and EntityCategoryContains(categories.TECH1,worker.UnitId)
                and M28Utilities.IsTableEmpty(worker[reftQueuedBuildings]) then
                local pos = worker:GetPosition()
                if M28Map.GetClosestPlateauOrZeroAndZoneToPosition(pos) == plateau then
                    local id = worker:GetEntityId()
                    local former = previous and previous[id]
                    local gap = former and now-former.at
                    local since = now
                    if gap and gap >= 3 and gap <= 9
                        and M28Utilities.GetDistanceBetweenPositions(former.pos,pos) <= 1 then since = former.since end
                    local record = {since=since,at=now,pos={pos[1],pos[2],pos[3]}}
                    current[id] = record
                    table.insert(crew,{worker=worker,pos=pos,since=since})
                end
            end
        end
        if crew[1] then state.NemesisPadIdle = current end
        if not crew[2] or now < (state.NemesisPadAfter or 0) then return end
        table.sort(crew,function(a,b)
            if a.since ~= b.since then return a.since < b.since end
            return a.worker:GetEntityId() < b.worker:GetEntityId()
        end)

        local function safe(pos)
            return not NemesisBuilderExposed(brain,pos,40,22,4)
                and not M28Conditions.IsTargetNearActiveNukeTarget(pos,team,65)
        end

        -- The allocator can forget a spare action without replacing the
        -- engine guard. Only cancel our original order, never its successor.
        local function release(worker,factory,plane,order,limit)
            -- Allow a temporary dodge ten more seconds to finish. Never
            -- clear a replacement order or interrupt active micro.
            for second=1,limit+10 do
                WaitTicks(10)
                if not M28UnitInfo.IsUnitValid(worker) or worker:GetAIBrain() ~= brain then return end
                local queue = worker[M28Orders.reftiLastOrders]
                local action = worker[refiAssignedAction]
                if not queue or queue[1] ~= order or queue[2] or worker[refbPrimaryBuilder]
                    or (action and action ~= refActionAssistAirFactory)
                    or not (M28Orders.bDontConsiderCombinedArmy or worker.M28Active) then return end
                if not worker[M28UnitInfo.refbSpecialMicroActive] and (
                    second >= limit or not M28UnitInfo.IsUnitValid(factory) or factory:IsPaused()
                    or factory:GetAIBrain() ~= brain or factory:GetFocusUnit() ~= plane
                    or not M28UnitInfo.IsUnitValid(plane) or plane:GetFractionComplete() >= 1
                    or brain:GetEconomyStored('MASS') < 20 or brain:GetEconomyStored('ENERGY') < 250
                    or not M28Utilities.IsTableEmpty(data[M28Map.subrefMexUnbuiltLocations])
                    or state[M28Map.subrefbDangerousEnemiesInThisLZ] or (state[M28Map.refiEnemyAirToGroundThreat] or 0) > 0) then
                    M28Orders.IssueTrackedClearCommands(worker)
                    return
                end
            end
        end

        -- Earlier dispatch helped Aeon in paired openings but hurt UEF.
        -- Keep the original timings and crew radius for the other factions.
        local aeon = brain:GetFactionIndex() == M28UnitInfo.refFactionAeon
        local crewRadius = aeon and 28 or 16

        -- Keep a second builder on the island. If both are far from
        -- the pad, leave them available to the ordinary planner.
        local function hasCrew(site)
            if M28Map.GetClosestPlateauOrZeroAndZoneToPosition(site) ~= plateau then return false end
            local count,close = 0,false
            for _,other in crew do
                local distance = M28Utilities.GetDistanceBetweenPositions(other.pos,site)
                if distance <= 48 then count = count+1 end
                if distance <= crewRadius then close = true end
                if count >= 2 and close then return true end
            end
            return false
        end

        -- A distant worker can spend the entire guard window walking.
        -- Let it leave earlier for a fresh plane and keep the same total
        -- wait plus assist budget as a worker already near the pad.
        local idleDelay, travelAllowance = aeon and 24 or 30, aeon and 10 or 0
        local function assist(worker,pos,factory,age)
            if not M28UnitInfo.IsUnitValid(factory) or factory:GetAIBrain() ~= brain or factory:IsPaused()
                or factory:GetFractionComplete() < 1 or factory:IsUnitState('Upgrading')
                or table.getn(factory:GetGuards() or {}) >= 2 then return end
            local plane = factory:GetFocusUnit()
            if not M28UnitInfo.IsUnitValid(plane) or plane:GetFractionComplete() >= 1
                or not EntityCategoryContains(categories.MOBILE*categories.AIR-categories.SCOUT-categories.ENGINEER,plane.UnitId) then return end
            local site = factory:GetPosition()
            local distance = M28Utilities.GetDistanceBetweenPositions(pos,site)
            local travel = distance > 16 and travelAllowance or 0
            if age < idleDelay-travel or (travel > 0 and plane:GetFractionComplete() > 0.5) then return end
            if not hasCrew(site) or not safe(site) or not NavUtils.CanPathTo(M28UnitInfo.GetUnitPathingType(worker),pos,site)
                or not import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').CanFundOptionalBuild(brain,worker,plane.UnitId,4,50,400) then return end

            M28Orders.IssueTrackedGuard(worker,factory,false,'NemPad',false)
            local queue = worker[M28Orders.reftiLastOrders]
            local order = queue and queue[1]
            if order and order[M28Orders.subrefoOrderUnitTarget] == factory and worker:GetCommandQueue()[1]
                and order[M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueGuard then
                TrackEngineerAction(worker,refActionAssistAirFactory,false,100,nil,nil,true)
                ForkThread(release,worker,factory,plane,order,10+travel)
                state.NemesisPadAfter = now+5
                return true
            end
        end

        for _,candidate in crew do
            local age = now-candidate.since
            if age >= idleDelay-travelAllowance and safe(candidate.pos) then
                local worker,pos = candidate.worker,candidate.pos
                for _,factory in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryAirFactory,pos,32,'Ally') do
                    if assist(worker,pos,factory,age) then
                        current[worker:GetEntityId()] = nil
                        return true
                    end
                end
            end
        end
    end

    -- A T1 gun costs almost seven T1 extractors. Cover upgraded sites or
    -- clusters first. Only spend a large surplus on an isolated T1.
    local function guardMex(brain,team,plateau,zone,data,state,spares,now)
        if not spares[1] or not spares[1][1] or now < 300 or now < (brain.NemesisMexGuardAfter or 0)
            or now < (state.NemesisGunCheck or 0) or brain.NemesisPersonality ~= 'nemesisai'
            or state[M28Map.subrefLZbSharedHumanBase] or data[M28Map.subrefbPacifistArea]
            or state[M28Map.subrefbDangerousEnemiesInThisLZ] or (state[M28Map.refiEnemyAirToGroundThreat] or 0)>0
            or not M28Utilities.IsTableEmpty(data[M28Map.subrefHydroUnbuiltLocations])
            or not M28Utilities.IsTableEmpty(state[M28Map.subreftoPartBuiltMexes])
            or state[M28Map.subrefLZbCoreBase] or brain[M28Overseer.refbCloseToUnitCap]
            or not M28Utilities.IsTableEmpty(data[M28Map.subrefMexUnbuiltLocations])
            or (state[M28Map.subrefLZThreatEnemyMobileIndirectTotal] or 0) > 0
            or (state[M28Map.subrefLZThreatEnemyStructureIndirect] or 0) > 0
            or (state[M28Map.subrefThreatEnemyDFStructures] or 0) > 0 then return end
        state.NemesisGunCheck = now+8
        local mass = brain:GetEconomyStored('MASS')
        local energy = brain:GetEconomyStored('ENERGY')
        if mass < 350 or energy < 2500 or LandOwner(team,M28Team,M28Map,M28Overseer) ~= brain then return end
        local distance = M28Utilities.GetDistanceBetweenPositions
        local home = M28Map.GetPlayerStartPosition(brain)
        local function safe(p)
            return not NemesisBuilderExposed(brain,p,64,28,8)
                and not M28Conditions.IsTargetNearActiveNukeTarget(p,team,65)
        end
        local function covered(p)
            if brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryPD,p,21,'Ally')[1] then return true end
            for _,q in state[M28Map.subrefQueuedBuildings] or {} do
                local id,site = q[M28Map.subrefBuildingID],q[M28Map.subrefBuildingLocation]
                if id and site and EntityCategoryContains(M28UnitInfo.refCategoryPD,id)
                    and distance(p,site)<=21 then return true end
            end
        end
        local function owned(m)
            return M28UnitInfo.IsUnitValid(m) and m:GetAIBrain()==brain and m:GetFractionComplete()==1
        end
        local function choose(worker)
            local pos = worker:GetPosition()
            local best,score
            for _,m in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryMex,pos,30,'Ally') do
                if owned(m) then
                    local p = m:GetPosition()
                    local pl,z = M28Map.GetPlateauAndLandZoneReferenceFromPosition(p)
                    if pl==plateau and z==zone and distance(home,p)>75 and not covered(p) then
                        local value = EntityCategoryContains(categories.TECH1,m.UnitId) and 1 or 3
                        for _,other in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryMex,p,14,'Ally') do
                            if other~=m and owned(other) then value=value+1 end
                        end
                        local rank = value*40-distance(pos,p)
                        if (value>=2 or (mass>=800 and brain:GetEconomyStoredRatio('MASS')>=0.75))
                            and (not score or rank>score) and safe(p) then best,score=p,rank end
                    end
                end
            end
            return best
        end
        local function build(worker,p)
            local id=M28Factory.GetBlueprintThatCanBuildOfCategory(brain,M28UnitInfo.refCategoryPD*categories.TECH1,worker)
            if not id or not worker:CanBuild(id) or M28UnitInfo.IsUnitRestricted(id,brain:GetArmyIndex()) then return end
            local bp=__blueprints[id]
            local cost=bp and bp.Economy
            if not cost or not cost.BuildCostMass or not cost.BuildCostEnergy
                or mass<cost.BuildCostMass+100 or energy<cost.BuildCostEnergy+500
                or not import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').CanFundOptionalBuild(brain,worker,id,10,100,500) then return end
            local pos=worker:GetPosition()
            if not safe(pos) or not safe({(pos[1]+p[1])*0.5,0,(pos[3]+p[3])*0.5}) then return end
            -- Leave all four storage pads open. Check the line of fire back to the extractor.
            local best,travel
            for _,offset in {{5,0},{-5,0},{0,5},{0,-5},{4,4},{-4,4},{4,-4},{-4,-4}} do
                local x,z=p[1]+offset[1],p[3]+offset[2]
                local site={x,GetTerrainHeight(x,z),z}
                local d=distance(site,pos)
                if (not travel or d<travel) and M28Conditions.IsLocationInPlayableArea(site)
                    and site[2]>=GetSurfaceHeight(x,z) and brain:CanBuildStructureAt(id,site)
                    and CanBuildAtLocation(brain,id,site,plateau,zone,nil,false,true,true,true,false)
                    and not brain:CheckBlockingTerrain(site,p,'None') and worker:CanPathTo(site)
                    and safe(site) then best,travel=site,d end
            end
            if not best then return end
            M28Orders.IssueTrackedBuild(worker,best,id,false,'NemMexGuard',false)
            local q=worker[M28Orders.reftiLastOrders]
            local order=q and q[worker[M28Orders.refiOrderCount]]
            if not order or order[M28Orders.subrefiOrderType]~=M28Orders.refiOrderIssueBuild
                or order[M28Orders.subrefsOrderBlueprint]~=id
                or distance(best,order[M28Orders.subreftOrderPosition])>0.5 then return end
            TrackEngineerAction(worker,refActionBuildEmergencyPD,true,1)
            brain.NemesisMexGuardAfter=now+60
            return true
        end
        local budget=2
        for index,worker in spares[1] do
            if eligible(worker,brain,now) and EntityCategoryContains(categories.TECH1,worker.UnitId)
                and M28Utilities.IsTableEmpty(worker[reftQueuedBuildings]) then
                local p=choose(worker)
                if p and build(worker,p) then return index end
                budget=budget-1
                if budget==0 then break end
            end
        end
    end

    -- Reserve a free worker before the minor-zone planner transfers it
    -- elsewhere. The normal filter retains construction and recovery jobs.
    local availableWorkers = FilterToAvailableEngineersByTech
    FilterToAvailableEngineersByTech = function(engineers,core,data,state,team,plateau,zone,water)
        local available,assigned = availableWorkers(engineers,core,data,state,team,plateau,zone,water)
        local first = not core and not water and available and available[1] and available[1][1]
        if first then
            local brain = first:GetAIBrain()
            if brain.NemesisAI and brain.M28Team==team and not brain.NemesisFallback and not brain.Human
                and not brain.M28Easy and not M28Map.bIsCampaignMap then
                local index = guardMex(brain,team,plateau,zone,data,state,available,GetGameTimeSeconds())
                if index then
                    table.insert(assigned,table.remove(available[1],index))
                    if not available[1][1] and not available[2][1] and not available[3][1] then return nil,assigned end
                end
            end
        end
        return available,assigned
    end

    local report=UpdateSpareEngineerNumber
    UpdateSpareEngineerNumber=function(state,spares)
        report(state,spares)
        if state.NemesisReviewSpare then state.NemesisReviewSpare=spares end
    end
    local allocate=ConsiderLandOrWaterZoneEngineerAssignment
    ConsiderLandOrWaterZoneEngineerAssignment=function(data,state,team,plateau,zone,engineers,water)
        local now=GetGameTimeSeconds()
        local brain=not water and engineers and engineers[1] and engineers[1]:GetAIBrain()
        if not brain or not brain.NemesisAI or brain.M28Team~=team or now<(state.NemesisAssistCheck or 0)
            or data[M28Map.subrefbPacifistArea] or state[M28Map.subrefLZbSharedHumanBase]
            or M28Map.bIsCampaignMap or brain.Human or brain.M28Easy or brain.NemesisFallback then
            return allocate(data,state,team,plateau,zone,engineers,water)
        end
        state.NemesisAssistCheck=now+4
        state.NemesisReviewSpare=true
        allocate(data,state,team,plateau,zone,engineers,water)
        local spares=state.NemesisReviewSpare
        state.NemesisReviewSpare=nil
        if type(spares)~='table' then return end
        if (state[M28Map.refiEnemyAirToGroundThreat] or 0)>0 then return end
        if brain.NemesisCloseFront and now>=(brain.NemesisFortReclaimAfter or 0)
            and brain:GetCurrentUnits(M28UnitInfo.refCategoryPD*categories.TECH2)>0 then
            for tech=1,3 do
                for _,u in spares[tech] or {} do
                    if eligible(u,brain,now) and protectedReclaim(brain,u,team,now) then break end
                end
                if now<(brain.NemesisFortReclaimAfter or 0) then break end
            end
        end
        if state[M28Map.subrefbDangerousEnemiesInThisLZ] then return end
        if M28Map.bReclaimManagerActive and now >= (brain.NemesisPatchDue or 0) then
            local budget=3
            for tech=1,3 do
                for _,u in spares[tech] or {} do
                    if eligible(u,brain,now) then
                        if NemesisSweepSpare(u,state,team,now) then
                            brain.NemesisPatchDue=now+2
                            -- Let other spare workers assist after the opening.
                            budget=0
                            break
                        end
                        budget=budget-1
                        -- Keep the ordinary cadence when storage or total
                        -- reclaim is ample. A miss during scarcity costs no cooldown.
                        if budget==2 and (brain:GetEconomyStoredRatio('MASS')>=0.75
                            or brain:GetArmyStat('Economy_Reclaimed_Mass',0).Value>=now*2) then
                            brain.NemesisPatchDue=now+2
                            budget=0
                        end
                        if budget==0 then break end
                    end
                end
                if budget==0 then break end
            end
        end
        if surplus(brain,team,state,spares,now) then return end
        if outpost(brain,team,plateau,data,state,spares,now) then return end
        if now<600 or not LandDuel(brain,M28Team,M28Map,M28Overseer,true) then return end
        local mass=brain:GetEconomyStored('MASS')
        local energy=brain:GetEconomyStored('ENERGY')
        if mass<350 or energy<1700 or mass+brain:GetEconomyTrend('MASS')*30<150
            or energy+brain:GetEconomyTrend('ENERGY')*30<750 then return end
        local production=mass>800 and energy>3000 and not brain[M28Overseer.refbCloseToUnitCap]
        local budget=3
        for tech=3,1,-1 do
            for _,u in spares[tech] or {} do
                if eligible(u,brain,now) then
                    project(brain,u,team,production)
                    budget=budget-1
                    if budget==0 then return end
                end
            end
        end
    end
end

-- Only idle workers at the recovery point can service a damaged hull.
-- Keep the actual order handle so emergency reassignment always wins.
do
    local function valid(u)
        return M28UnitInfo.IsUnitValid(u) and not u:BeenDestroyed()
    end
    local function head(worker)
        local list = worker[M28Orders.reftiLastOrders]
        return list and list[1]
    end
    local function owns(brain,r)
        return valid(r.worker) and r.worker:GetAIBrain() == brain and head(r.worker) == r.order
            and r.worker[refiAssignedAction] == r.action
            and (M28Orders.bDontConsiderCombinedArmy or r.worker.M28Active)
    end
    function NemesisReleaseCrew(brain,job)
        for _,r in job.crew or {} do
            if owns(brain,r) then
                M28Orders.IssueTrackedClearCommands(r.worker)
                ClearEngineerTracking(r.worker)
            end
        end
        job.crew = nil
    end
    local function assign(brain,u,job,worker,recycle)
        local action = recycle and refActionReclaimFriendlyUnit or refActionRepairUnit
        local orderType = recycle and M28Orders.refiOrderIssueReclaim or M28Orders.refiOrderIssueRepair
        local before = head(worker)
        if recycle then M28Orders.IssueTrackedReclaim(worker,u,false,'NemSalvageHull',false,true)
        else M28Orders.IssueTrackedRepair(worker,u,false,'NemRepairHull',false) end
        local order = head(worker)
        if order and order ~= before and order[M28Orders.subrefiOrderType] == orderType
            and order[M28Orders.subrefoOrderUnitTarget] == u and worker:GetCommandQueue()[1] then
            TrackEngineerAction(worker,action,false,1)
            M28Micro.TrackTemporaryUnitMicro(worker,6,nil,true)
            table.insert(job.crew,{worker=worker,order=order,action=action})
            return true
        end
    end

    local function crew(brain,u)
        local candidates = {}
        local category = M28UnitInfo.refCategoryEngineer * categories.LAND * (categories.TECH2 + categories.TECH3)
            - categories.EXPERIMENTAL - categories.POD
        for _,worker in brain:GetUnitsAroundPoint(category,u:GetPosition(),36,'Ally') do
            if valid(worker) and worker:GetAIBrain()==brain and worker:GetFractionComplete()==1
                and (M28Orders.bDontConsiderCombinedArmy or worker.M28Active)
                and not worker[refbPrimaryBuilder] and not worker[M28UnitInfo.refbSpecialMicroActive]
                and (not worker[refiAssignedAction] or worker[refbHasSpareAction])
                and not worker:IsPaused() and not worker:IsUnitState('Attached')
                and worker:IsIdleState() and not worker:GetCommandQueue()[1]
                and M28Utilities.IsTableEmpty(worker[reftQueuedBuildings])
                and worker:GetHealth() >= worker:GetMaxHealth()*0.9 then
                local gap = M28Utilities.GetDistanceBetweenPositions(worker:GetPosition(),u:GetPosition())
                local rate = worker:GetBuildRate()
                if rate > 0 and (gap <= 7 or worker:CanPathTo(u:GetPosition())) then
                    table.insert(candidates,{unit=worker,rate=rate,gap=gap})
                    if table.getn(candidates)>=12 then break end
                end
            end
        end
        table.sort(candidates,function(a,b)
            if a.rate ~= b.rate then return a.rate>b.rate end
            if a.gap ~= b.gap then return a.gap<b.gap end
            return a.unit:GetEntityId()<b.unit:GetEntityId()
        end)
        return candidates
    end

    local function shortage(brain)
        return brain:GetEconomyStoredRatio('MASS') <= 0.1 and brain:GetEconomyTrend('MASS') <= 0
            and brain:GetEconomyRequested('MASS') > brain:GetEconomyIncome('MASS')*1.15
            and M28Team.tTeamData[brain.M28Team][M28Team.subrefbTeamIsStallingMass]
            and brain:GetCurrentUnits(M28UnitInfo.refCategoryParagon) == 0
    end

    -- The native unit-reclaim task creates the intact wreck without firing
    -- SpiderDeath. Reserve it for an otherwise unaffordable, critical hull.
    local function canRecycle(brain,u,job,now)
        if u.UnitId ~= 'url0402' or not job.shortage or not shortage(brain)
            or now-job.arrived<5 or now-(u.NemesisHullHit or 0)<6 or job.repaired
            or u:GetHealth()>u:GetMaxHealth()*0.08 or not u:IsIdleState()
            or not u:GetBlueprint().CategoriesHash.RECLAIMABLE
            or not M28Utilities.IsTableEmpty(u.Repairers) or not M28Utilities.IsTableEmpty(u:GetGuards())
            or not M28Utilities.IsTableEmpty(u[reftUnitsReclaimingUs]) then return false end
        local _,state = M28Map.GetLandOrWaterZoneData(u:GetPosition(),true,brain.M28Team)
        return state and state[M28Map.subrefLZbCoreBase] and not state[M28Map.subrefbEnemiesInThisOrAdjacentLZ]
            and (brain.NemesisScreenUntil or 0) <= now
    end

    function NemesisServiceExperimental(brain,u,job,now)
        if job.phase=='salvage' then return end
        job.crew = job.crew or {}
        for i=table.getn(job.crew),1,-1 do
            if not owns(brain,job.crew[i]) then table.remove(job.crew,i) end
        end
        if shortage(brain) then
            if canRecycle(brain,u,job,now) and not job.attempted then
                local ready = {}
                for _,c in crew(brain,u) do
                    if c.gap<=14 and c.rate>=30 and c.unit:GetReclaimCosts(u)<=850 then table.insert(ready,c.unit) end
                end
                if ready[4] then
                    job.attempted=true
                    for i=1,math.min(6,table.getn(ready)) do assign(brain,u,job,ready[i],true) end
                    if table.getn(job.crew)>=4 then
                        job.phase,job.stop='salvage',now+30
                    else NemesisReleaseCrew(brain,job) end
                end
            end
            job.shortage=true
            return
        end
        job.shortage=false
        if brain:GetEconomyStoredRatio('ENERGY')<0.5 or brain:GetEconomyStoredRatio('MASS')<0.30
            or M28Team.tTeamData[brain.M28Team][M28Team.subrefbTeamIsStallingEnergy] then return end
        local economy = u:GetBlueprint().Economy
        local count = table.getn(job.crew)
        if count>=4 then return end
        local budget = brain:GetEconomyStored('MASS')*0.035 + brain:GetEconomyTrend('MASS')*10
        for _,c in crew(brain,u) do
            local cost = c.rate*0.75*economy.BuildCostMass/math.max(1,economy.BuildTime)
            if cost<=budget and assign(brain,u,job,c.unit,false) then
                job.repaired=true
                budget=budget-cost
                if table.getn(job.crew)>=4 then break end
            end
        end
    end

    function NemesisCrewSafe(brain,u,job,now)
        for _,r in job.crew or {} do
            if owns(brain,r) and (not r.worker[M28UnitInfo.refbSpecialMicroActive]
                or (r.worker[M28UnitInfo.refbLowerPriorityMicroActive]
                    and (r.worker[M28UnitInfo.refiGameTimeToResetMicroActive] or 0) <= now+2)) then
                M28Micro.TrackTemporaryUnitMicro(r.worker,6,nil,true)
            end
        end
        if job.phase=='salvage' then
            if now>=job.stop or (u.NemesisHullHit or 0)>job.arrived or (brain.NemesisScreenUntil or 0)>now
                or not M28Utilities.IsTableEmpty(u.Repairers) or not M28Utilities.IsTableEmpty(u:GetGuards())
                or brain:GetEconomyStoredRatio('MASS')>=0.30
                or brain:GetCurrentUnits(M28UnitInfo.refCategoryParagon)>0 then return false end
            local count=0
            for _,r in job.crew do
                if owns(brain,r) and not r.worker:IsPaused() and r.worker:GetCommandQueue()[1] then count=count+1 end
            end
            return count>=3
        elseif job.crew and job.crew[1] and (brain:GetEconomyStoredRatio('ENERGY')<0.25
            or brain:GetEconomyStoredRatio('MASS')<0.12) then
            NemesisReleaseCrew(brain,job)
        end
        return true
    end
end

do
    local coreReview = ConsiderCoreBaseLandZoneEngineerAssignment
    ConsiderCoreBaseLandZoneEngineerAssignment = function(state,team,plateau,zone,engineers)
        local data = M28Team.tTeamData[team]
        local now = GetGameTimeSeconds()
        if data and (now>=900 or not M28Utilities.IsTableEmpty(data[M28Team.reftEnemyNukeLaunchers])
            or M28Conditions.GetCurrentM28UnitsOfCategoryInTeam(M28UnitInfo.refCategorySMD,team)>0) then
            local p = M28Conditions.NemesisDefense(team)
            if p and state==p.state then
                -- A modest late-game precaution uses the stock priority window.
                -- Never shorten a real request or assume a hidden enemy silo.
                local key = M28Map.refiTimeOfLastSMDPrioritisationRequest
                if p.complete<p.count and (not state[key] or now-state[key]>360) then state[key]=now-350 end
                -- Auto-build starts even on a gifted empty launcher. Pause only
                -- spare sites, then let the normal reloader recheck after losses.
                for _,u in p.excess or {} do
                    if M28UnitInfo.IsUnitValid(u) and u:GetFractionComplete()>=1 and not u:IsPaused()
                        and (M28Orders.bDontConsiderCombinedArmy or u.M28Active) then
                        M28UnitInfo.PauseOrUnpauseUnitWithoutTracking(u,true)
                        M28UnitInfo.SetUnitMissileAutoBuildStatus(u,false)
                        M28Building.CheckIfWantToBuildAnotherMissile(u)
                    end
                end
            end
        end
        return coreReview(state,team,plateau,zone,engineers)
    end

    -- The stock guard order otherwise favours the most advanced round.
    -- Prioritize a late first load when a simultaneous salvo would leak.
    function NemesisFirstRound(state,team)
        local p = M28Conditions.NemesisDefense(team)
        local u = p and p.behind
        if u and p.state==state and p.ready<math.max(p.count,p.threat) and M28UnitInfo.IsUnitValid(u)
            and not u:IsPaused() and M28UnitInfo.GetMissileCount(u)==0 then return u end
    end

    -- Game-ender templates bypass normal construction requests. Hide only
    -- the redundant silo slot for this call. Shield and AA bookkeeping still
    -- writes through to the original template.
    local fortify = GETemplateConsiderDefences
    GETemplateConsiderDefences = function(workers,builders,state,plateau,zone,template,id,team,limit)
        local key = M28Map.subrefGESMDLocation
        local pos = template[key]
        if pos and pos[1] and pos[3] and not M28UnitInfo.IsUnitValid(template[M28Map.subrefGESMDUnit]) then
            local p = M28Conditions.NemesisDefense(team)
            if p then
                local skip = p.outposts>=3
                for _,site in p.sites do
                    if VDist2Sq(pos[1],pos[3],site[1],site[3])<=60*60 then skip=true break end
                end
                if skip then template=setmetatable({[key]={}},{__index=template,__newindex=template}) end
            end
        end
        return fortify(workers,builders,state,plateau,zone,template,id,team,limit)
    end

    local request = GetBPToAssignToSMD
    GetBPToAssignToSMD = function(plateau,zone,team,state,core,low,power,engineers)
        local p = M28Conditions.NemesisDefense(team)
        if not p then return request(plateau,zone,team,state,core,low,power,engineers) end
        if state[M28Map.reftObjectiveLocation] then return request(plateau,zone,team,state,core,low,power,engineers) end
        if state == p.state and p.count > 0 then
            -- Start independent reload clocks before committing all the
            -- engineers to assisting one very slow missile.
            local effort = math.min(540,math.max(120,p.income))
            if p.built < p.count then return effort,false end
            -- The fourth result requests a specific unfinished structure
            -- via refActionRepairUnit. Keep the final crew on construction
            -- without scheduling yet another foundation.
            if core and p.finish and M28UnitInfo.IsUnitValid(p.finish) and p.finish:GetFractionComplete() < 1 then
                return effort,false,nil,p.finish
            end
            local bp,assist,shield,building = request(plateau,zone,team,state,core,low,power,engineers)
            if core and p.behind and math.max(p.count,p.threat)>p.ready and p.threat>=2 and not low and not power
                and not shield and not building then return math.max(bp,effort),true end
            if assist or shield or building then return bp,assist,shield,building end
            return 0,false
        end
        local bp,assist,shield,building = request(plateau,zone,team,state,core,low,power,engineers)
        if bp <= 0 or assist or shield or building then return bp,assist,shield,building end
        if p.complete < p.count or p.outposts >= 3 then return 0,false end
        if state==p.state and p.built>0 then return 0,false end
        -- Keep a secondary base from requesting a copy of the entire pool.
        for _,u in state[M28Map.subreftoLZOrWZAlliedUnits] or {} do
            if M28UnitInfo.IsUnitValid(u) and EntityCategoryContains(M28UnitInfo.refCategorySMD,u.UnitId) then
                if u:GetFractionComplete()>=1 then return 0,false end
            end
        end
        return bp,false
    end
end

-- A capture can arrive before its new team's zone is initialized.
do
    local record = RecordPartBuiltMex
    RecordPartBuiltMex = function(engineer,mex)
        if M28Map.NemesisStructureZoneReady(mex,true) then return record(engineer,mex) end
    end
end

-- A coarse path endpoint can be in the defended zone even when the
-- interpolated point or a subsequent cliff adjustment falls outside.
-- Keep valid search origins and all long-range threat offsets intact.
do
    local landOwner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    local nav = M28Utilities.NavUtils
    local inherited = GetStartSearchPositionForEmergencyPD

    local function inZone(pos, plateau, zone)
        local p,z = M28Map.GetPlateauAndLandZoneReferenceFromPosition(pos)
        return p == plateau and z == zone
    end

    local function recover(enemy, mid, plateau, zone, distance)
        local layer = M28Map.refPathingTypeLand
        local route = nav.DetailedPathTo(layer,enemy,mid)
        if not route then
            -- Connected endpoints can still have no detailed route.
            -- Only sample toward the midpoint on connected terrain.
            if not nav.CanPathTo(layer,mid,enemy) then return end
            route = {}
        end
        local previous, travel = enemy, 0
        local minimum = math.max(30, distance * 0.6)
        -- Walk the detailed route in travel order. Test the actual
        -- interpolated position, including the last leg to the midpoint.
        local count = table.getn(route)
        for i = 1, count + 1 do
            local nextPoint = route[i] or mid
            local length = M28Utilities.GetDistanceBetweenPositions(previous,nextPoint)
            if length > 0 and travel + length >= minimum then
                local offset = math.max(0,minimum-travel)
                -- Even a long final leg can cross the zone between waypoints.
                -- Include its end, without sampling more than 8 subdivisions.
                local steps = math.min(8,math.ceil((length-offset)/5))
                for step = 0,steps do
                    local fraction = (offset+(length-offset)*step/math.max(1,steps))/length
                    local x = previous[1] + (nextPoint[1]-previous[1]) * fraction
                    local z = previous[3] + (nextPoint[3]-previous[3]) * fraction
                    local point = {x,GetTerrainHeight(x,z),z}
                    if inZone(point,plateau,zone) and GetSurfaceHeight(x,z) <= point[2]+0.1
                        and M28Utilities.GetDistanceBetweenPositions(point,enemy) >= 30
                        and nav.CanPathTo(layer,mid,point) then return point end
                end
            end
            previous, travel = nextPoint, travel + length
        end
    end

    GetStartSearchPositionForEmergencyPD = function(enemy,mid,plateau,zone,cell,state,tech)
        local original = inherited(enemy,mid,plateau,zone,cell,state,tech)
        if not original or inZone(original,plateau,zone)
            or (state[M28Map.subrefiNearbyEnemyLongRangeDFThreat] or 0) > 0
            or not M28Utilities.IsTableEmpty(state[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]) then return original end
        local distance = M28Utilities.GetDistanceBetweenPositions(enemy,mid)
        if distance < (tech >= 2 and 70 or 45) then return original end
        for team,entry in cell[M28Map.subrefLZTeamData] or {} do
            if entry == state and landOwner(team,M28Team,M28Map,M28Overseer) then
                return recover(enemy,mid,plateau,zone,distance) or original
            end
        end
        return original
    end
end
