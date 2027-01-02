-- Plan a single early circuit from public deposits and current team intel.
-- Let normal air and engineer managers own the aircraft, loading and emergencies.
do
    local owner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    local function dist(a,b) return M28Utilities.GetDistanceBetweenPositions(a,b) end
    local function eligible(brain)
        return brain and brain.NemesisAI and brain.NemesisPersonality=='nemesisai'
            and not brain.NemesisFallback and not brain[M28Overseer.refbCloseToUnitCap]
            and owner(brain.M28Team,M28Team,M28Map,M28Overseer)==brain
    end

    local function safe(brain,site)
        local t = site.state
        return not t[M28Map.subrefbDangerousEnemiesInThisLZ]
            and (t[M28Map.subrefTThreatEnemyCombatTotal] or 0)<=0
            and (t[M28Map.subrefThreatEnemyStructureTotalMass] or 0)<=0
            and (t[M28Map.refiEnemyAirToGroundThreat] or 0)<=0
            and not IsThereAAInZone(t,false,30,60)
            and not M28Conditions.IsTargetNearActiveNukeTarget(site.point,brain.M28Team,65)
            and not brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryMex,site.point,3,'Ally')[1]
            and not brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryEngineer,site.point,34,'Ally')[1]
    end
    function NemesisClearLeg(brain,origin,site)
        if not eligible(brain) or not safe(brain,site) then return false end
        local p,z = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(origin)
        return p and z and z>0 and not DoesEnemyHaveAAThreatAlongPath(brain.M28Team,p,z,
            site.p,site.z,false,30,60,false,brain.M28AirSubteam,true,nil,origin,nil,site.point)
    end

    local function candidates(brain,home,now,margin)
        local team,sites,byZone = brain.M28Team,{},{}
        local failed = M28Team.tTeamData[team][M28Team.refiLastFailedIslandAndZoneDropTime]
        for _,point in M28Map.tMassPoints do
            local walk = dist(home,point)
            if walk>=145 and walk<=475 and M28Conditions.IsLocationInPlayableArea(point)
                and GetTerrainHeight(point[1],point[3])>=GetSurfaceHeight(point[1],point[3]) then
                local p,z=M28Map.GetClosestPlateauOrZeroAndZoneToPosition(point)
                local region=p and p>0 and M28Map.tAllPlateaus[p]
                local area=region and region[M28Map.subrefPlateauLandZones][z]
                local state=area and area[M28Map.subrefLZTeamData][team]
                local enemy=state and state[M28Map.reftClosestEnemyBase]
                local island=area and area[M28Map.subrefLZIslandRef]
                local cooldown=failed and failed[island]
                if enemy and island and island>0 and walk<=(margin or 1.14)*dist(point,enemy)
                    and not area[M28Map.subrefbPacifistArea] and not state[M28Map.subrefLZbSharedHumanBase]
                    and not state[M28Map.subrefLZbCoreBase]
                    and (not cooldown or now-(cooldown[z] or -300)>180) then
                    local site={p=p,z=z,island=island,point=point,state=state,walk=walk}
                    if safe(brain,site) then
                        local prior=byZone[area]
                        if not prior then
                            site.value=math.min(320,walk)
                            if not M28Utilities.IsTableEmpty(state[M28Map.subrefTEngineersTravelingHere]) then
                                site.value=site.value-65
                            end
                            byZone[area]=site
                            table.insert(sites,site)
                        else
                            prior.value=prior.value+45
                            if walk<prior.walk then prior.walk,prior.point=walk,point end
                        end
                    end
                end
            end
        end
        return sites
    end

    -- If one stop closed while loading, use a nearby unclaimed deposit
    -- within a short additional flight of the last stop.
    function NemesisReserveStop(brain,first,last)
        local best,range
        local home=M28Map.GetPlayerStartPosition(brain)
        for _,site in candidates(brain,home,GetGameTimeSeconds(),1.25) do
            local leg=dist(last.point,site.point)
            if leg>=72 and leg<=145 and dist(first.point,site.point)>=95 and (not range or leg<range)
                and M28Utilities.IsTableEmpty(site.state[M28Map.subrefTEngineersTravelingHere])
                and first.walk+dist(first.point,last.point)+leg<=850
                and NemesisClearLeg(brain,last.point,site) then
                best,range=site,leg
            end
        end
        return best
    end

    -- Keep the search bounded even on unusually dense maps.
    local function route(brain,home,now)
        local sites=candidates(brain,home,now)
        if not sites[3] then return end
        table.sort(sites,function(a,b)
            if a.value~=b.value then return a.value>b.value end
            if a.p~=b.p then return a.p<b.p end
            return a.z<b.z
        end)
        local best,score
        local n=math.min(10,table.getn(sites))
        local gaps={}
        for i=1,n do
            gaps[i]={[i]=0}
            for j=1,i-1 do
                local d=dist(sites[i].point,sites[j].point)
                gaps[i][j],gaps[j][i]=d,d
            end
        end
        -- Prefer long walks saved, multiple deposits at the first stop
        -- and an early second landing. Count each distinct zone once.
        for i=1,n do
            local a=sites[i]
            for j=1,n do
                local b=sites[j]
                local leg=gaps[i][j]
                if leg>=95 then
                    for k=1,n do
                        local c=sites[k]
                        local last=gaps[j][k]
                        if last>=95 and gaps[i][k]>=95 then
                            local length=a.walk+leg+last
                            local value=a.value+b.value+c.value-length*0.45-leg*0.1+2.0*(a.value-a.walk)
                            if length<=850 and (not score or value>score) then
                                score,best=value,{a,b,c}
                            end
                        end
                    end
                end
            end
        end
        if best and NemesisClearLeg(brain,home,best[1]) and NemesisClearLeg(brain,best[1].point,best[2])
            and NemesisClearLeg(brain,best[2].point,best[3]) then return best end
    end

    function NemesisExpansionPlan(brain)
        local now=GetGameTimeSeconds()
        if now>330 or brain.NemesisLiftUsed or not eligible(brain) then return end
        if now>=(brain.NemesisLiftReview or 0) then
            brain.NemesisLiftReview=now+10
            if M28Overseer.bUnitRestrictionsArePresent then
                local faction=M28UnitInfo.ConvertFactionToCategory(brain:GetFactionIndex())
                local allowed=false
                for _,id in EntityCategoryGetUnitList(faction * categories.TECH1 * M28UnitInfo.refCategoryTransport) do
                    if not M28UnitInfo.IsUnitRestricted(id,brain:GetArmyIndex()) then allowed=true break end
                end
                if not allowed then brain.NemesisLiftSites=nil return end
            end
            brain.NemesisLiftSites=route(brain,M28Map.GetPlayerStartPosition(brain),now)
        end
        return brain.NemesisLiftSites
    end

    -- Native loading sizes the crew from one island. Prefer a stop on an
    -- island with room for the full crew. With only tiny islands, assemble
    -- over home and resolve the actual destination at dispatch.
    local function loadZone(brain,plan)
        for i=3,1,-1 do
            local goal=plan[i]
            local counts=M28Map.tAllPlateaus[goal.p][M28Map.subrefPlateauIslandMexCount]
            if counts and (counts[goal.island] or 0)>=3 then return goal end
        end
        local p,z=M28Map.GetClosestPlateauOrZeroAndZoneToPosition(M28Map.GetPlayerStartPosition(brain))
        local region=M28Map.tAllPlateaus[p]
        local area=region and region[M28Map.subrefPlateauLandZones][z]
        local island=area and area[M28Map.subrefLZIslandRef]
        local counts=region and region[M28Map.subrefPlateauIslandMexCount]
        if island and counts and (counts[island] or 0)>=3 then
            return {p=p,z=z,island=island}
        end
    end

    local islandDrop=GetIslandPlateauAndLandZoneForTransportToTravelTo
    GetIslandPlateauAndLandZoneForTransportToTravelTo=function(team,ship)
        local brain=ship:GetAIBrain()
        local plan=brain.NemesisLiftOrder
        local now=GetGameTimeSeconds()
        if plan and (now>=plan.expires or (plan.ship and not M28UnitInfo.IsUnitValid(plan.ship))) then
            brain.NemesisLiftOrder=nil
            plan=nil
        end
        if plan and (not plan.ship or plan.ship==ship) and now>=(brain.NemesisRecoverUntil or 0)
            and not ship[refbCombatDrop] and not ship.NemesisCargo and not ship.NemesisStops
            and not ship[M28UnitInfo.refbSpecialMicroActive] and (M28Orders.bDontConsiderCombinedArmy or ship.M28Active)
            and EntityCategoryContains(M28UnitInfo.refCategoryTransport*categories.TECH1,ship.UnitId)
            and (plan.ship or M28Utilities.IsTableEmpty(ship:GetCargo())) and eligible(brain) then
            local goal=loadZone(brain,plan)
            if goal then
                plan.ship=ship
                ship.NemesisLift=plan
                ship.NemesisShuttleTick=now
                ship.NemesisShuttlePlateau,ship.NemesisShuttleZone=goal.p,goal.z
                return goal.island,goal.p,goal.z
            end
        end
        if ship.NemesisLift then ship.NemesisLift=nil end
        return islandDrop(team,ship)
    end
end
