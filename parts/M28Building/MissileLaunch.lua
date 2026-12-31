-- Generated from the Nemesis fork of M28AI v326 by maudlin27, CC BY-NC-SA 4.0.
-- Keep the firing decision separate from the defender's missile dodge.
local NemesisIntel=import('/mods/nemesis-ai/lua/AI/NemesisIntel.lua')
local function NemesisKnownInterceptors(brain, center, radius)
    local army = brain:GetArmyIndex()
    local known = {}
    for _, unit in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryTMD, center, radius, 'Enemy') do
        local blip = unit:GetBlip(army)
        if blip and not blip:IsKnownFake(army) and blip:IsSeenNow(army) then
            table.insert(known, unit)
        end
    end
    return known
end

-- A fixed SMD footprint is a reason to send ordinary scouts back through
-- the existing zone scheduler. Its visual timestamps remain observed facts.
local function NemesisRequestSMDScout(brain,point)
    local _,state=M28Map.GetLandOrWaterZoneData(point,true,brain.M28Team)
    if state then state[M28Map.refiScoutingPriority]=M28Map.subrefiScoutingHighPriority end
end

local function NemesisIssueNuke(launcher,target)
    if not (M28Orders.bDontConsiderCombinedArmy or launcher.M28Active)
        or M28UnitInfo.GetMissileCount(launcher)<1 then return false end
    local previous={}
    for _,order in (launcher[M28Orders.reftiLastOrders] or {}) do previous[order]=true end
    M28Orders.IssueTrackedNukeMissileLaunch(launcher,target,2,false,'Nuke',false)
    -- A stale order for the same point is not a newly accepted launch.
    -- The tracked helper may append while Busy instead of replacing slot 1.
    for _,order in (launcher[M28Orders.reftiLastOrders] or {}) do
        local point=order[M28Orders.subreftOrderPosition]
        if not previous[order] and order[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueNukeMissile
            and point and M28Utilities.GetDistanceBetweenPositions(point,target)<1 then return true end
    end
    return false
end

-- Battlefield shots are a last resort for ordinary silos. Moving columns
-- are deliberately excluded: a stopped, concentrated fight is more reliable
-- than assuming an army will keep its current heading throughout the flight.
local function NemesisBattlefieldUnit(brain,unit)
    if not NemesisIntel.Visible(brain,unit) then return false end
    local hash=unit:GetBlueprint().CategoriesHash or {}
    if not (hash.MOBILE and (hash.LAND or hash.NAVAL)) or hash.AIR or hash.EXPERIMENTAL
        or hash.COMMAND or hash.SUBCOMMANDER or hash.ENGINEER or hash.INSIGNIFICANTUNIT then return false end
    local layer=unit:GetCurrentLayer()
    return (layer=='Land' or layer=='Water') and unit:GetFractionComplete()>=1
        and not unit:IsUnitState('Moving') and M28UnitInfo.GetUnitSpeed(unit)<=0.2
end

local function NemesisBattlefieldValue(brain,launcher,point,aoe,damage,minRange,maxRange,previous)
    local distance=M28Utilities.GetDistanceBetweenPositions
    local gap=distance(launcher:GetPosition(),point)
    if gap<minRange or gap>maxRange or not M28Conditions.IsLocationInPlayableArea(point) then return 0 end
    local _,zone=M28Map.GetLandOrWaterZoneData(point,true,brain.M28Team)
    local base=zone and zone[M28Map.reftClosestFriendlyBase]
    if not base or distance(base,point)>350 then return 0 end
    local count,mass,checked,cohort=0,0,0,{}
    local water=GetSurfaceHeight(point[1],point[3])>GetTerrainHeight(point[1],point[3])+0.1
    for _,unit in brain:GetUnitsAroundPoint(categories.MOBILE*(categories.LAND+categories.NAVAL),point,aoe*0.65,'Enemy') do
        checked=checked+1
        if checked>160 then break end
        if NemesisBattlefieldUnit(brain,unit) and distance(unit:GetPosition(),point)<=aoe*0.65
            and (unit:GetCurrentLayer()=='Water')==water then
            local bp=unit:GetBlueprint()
            local cost=(bp.Economy or {}).BuildCostMass or 0
            local health=unit:GetHealth()
            local anchor=previous and previous[unit]
            if cost>=200 and health>0 and (not previous or anchor and distance(anchor,unit:GetPosition())<=2) then
                local p=unit:GetPosition()
                cohort[unit]=anchor or {p[1],p[2],p[3]}
                count=count+1
                mass=mass+cost*math.min(1,damage/health)
            end
        end
    end
    if count<6 or mass<20000 then return 0 end
    -- The normal scorer discounts all mobile units heavily. The stopped core
    -- has already passed a stricter test, matching the existing defensive 0.8.
    local value=M28Logic.GetDamageFromBomb(brain,point,aoe,damage,2,2.5,nil,nil,nil,0.8,false,nil,false)
    if type(value)~='number' or value<20000 then return 0 end
    return math.min(mass,value),cohort
end

local function NemesisBattlefieldSafe(brain,launcher,point,aoe,allies)
    local distance=M28Utilities.GetDistanceBetweenPositions
    local flight=20+distance(launcher:GetPosition(),point)/40
    for _,unit in allies do
        if M28UnitInfo.IsUnitValid(unit) then
            local bp=unit:GetBlueprint()
            local hash=bp.CategoriesHash or {}
            local radius=aoe*2.5
            local pos=unit:GetPosition()
            local gap=distance(pos,point)
            if hash.MOBILE then
                -- Check the direct approach through impact time. A distant
                -- patrol is not unsafe merely because its top speed is high.
                local vx,_,vz=unit:GetVelocity()
                if type(vx)~='number' or type(vz)~='number' then return false end
                vx,vz=vx*10*flight,vz*10*flight
                local length=vx*vx+vz*vz
                if length>0 then
                    local fraction=math.max(0,math.min(1,((point[1]-pos[1])*vx+(point[3]-pos[3])*vz)/length))
                    local dx,dz=point[1]-pos[1]-vx*fraction,point[3]-pos[3]-vz*fraction
                    gap=math.min(gap,math.sqrt(dx*dx+dz*dz))
                end
                if not hash.AIR then
                    local screening=0
                    for _,weapon in (bp.Weapon or {}) do screening=math.max(screening,weapon.MaxRadius or 0) end
                    -- Surface defenders can screen or step forward while a
                    -- missile rises; include weapon reach and a short buffer.
                    radius=radius+math.max(40,screening)+5*math.max((bp.Physics or {}).MaxSpeed or 0,M28UnitInfo.GetUnitSpeed(unit))
                end
            end
            if hash.COMMAND then radius=radius+aoe end
            if gap<=radius then return false end
        end
    end
    return true
end

local function NemesisBattlefieldTarget(brain,launcher,aoe,damage,minRange,maxRange,recent,blocked)
    local cells,candidates={},{}
    local checked,considered=0,0
    local _,zone=M28Map.GetLandOrWaterZoneData(launcher:GetPosition(),true,brain.M28Team)
    local home=zone and zone[M28Map.reftClosestFriendlyBase]
    if not home then return end
    for _,unit in brain:GetUnitsAroundPoint(categories.MOBILE*(categories.LAND+categories.NAVAL),home,350,'Enemy') do
        checked=checked+1
        if checked>160 then break end
        if NemesisBattlefieldUnit(brain,unit) then
            local pos=unit:GetPosition()
            local key=math.floor(pos[1]/aoe)..':'..math.floor(pos[3]/aoe)
            if not cells[key] then
                cells[key]=true
                considered=considered+1
                if recent(pos) and not blocked(brain,pos,launcher:GetPosition()) then
                    local value,cohort=NemesisBattlefieldValue(brain,launcher,pos,aoe,damage,minRange,maxRange)
                    if value>0 then table.insert(candidates,{point={pos[1],pos[2],pos[3]},value=value,cohort=cohort}) end
                end
                if considered>=12 then break end
            end
        end
    end
    if not next(candidates) then return end
    table.sort(candidates,function(a,b)return a.value>b.value end)
    -- One team-wide allied query, reused across the bounded candidate shortlist.
    local allies=brain:GetUnitsAroundPoint(categories.ALLUNITS,launcher:GetPosition(),M28Map.iMapSize*1.5,'Ally')
    for _,candidate in candidates do
        if NemesisBattlefieldSafe(brain,launcher,candidate.point,aoe,allies) then
            return candidate.point,candidate.value,candidate.cohort
        end
    end
end

local function NemesisConsiderLaunchingMissile(oLauncher, oOptionalWeapon)
    --Should be called via forkthread when missile created due to creating a loop
    --oOptioanlWeapon - if specified then can get the missile speed
    local bDebugMessages = false if M28Profiler.bGlobalDebugOverride == true then   bDebugMessages = true end
    local sFunctionRef = 'ConsiderLaunchingMissile'
    M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerStart)
    if M28UnitInfo.IsUnitValid(oLauncher) and not(oLauncher[refbActiveMissileChecker]) then
        local aiBrain = oLauncher:GetAIBrain()
        -- Local aliases keep the opponent's copies of these helpers intact.
        local function knownShields()
            local units=NemesisIntel.Confirmed(aiBrain,M28Team.tTeamData[aiBrain.M28Team][M28Team.reftEnemySMD])
            for _,u in units do NemesisIntel.Observe(aiBrain,u,GetGameTimeSeconds()) end
            return units
        end
        local function IsSMDBlockingTarget(brain,target,origin,delay,adjust,units)
            return NemesisIntel.Blocking(brain,target,origin,delay,adjust,units,NemesisRequestSMDScout)
        end
        local iSecondsToWaitIfNoTarget = 10
        if bDebugMessages == true then LOG(sFunctionRef..': aiBrain.HostileCampaignAI='..tostring(aiBrain.HostileCampaignAI or false)..'; ScenarioInfo.Options.CmpAIDelay='..tonumber((ScenarioInfo.Options.CmpAIDelay or 1))..'; ScenarioInfo.OpEnded='..tostring(ScenarioInfo.OpEnded or false)..'; Time='..GetGameTimeSeconds()) end
        if not(aiBrain.HostileCampaignAI) or tonumber(ScenarioInfo.Options.CmpAIDelay) <= GetGameTimeSeconds() then
            --Aeon SML - one case having 11s threshold was fine, another when it was 12.1s since it fired a nuke it ended up clearing the old order
            local iTimeToWaitBetweenLaunches = 6 --i.e. TML
            if EntityCategoryContains(M28UnitInfo.refCategorySML, oLauncher.UnitId) then
                if EntityCategoryContains(categories.EXPERIMENTAL, oLauncher.UnitId) then
                    iTimeToWaitBetweenLaunches = 8
                else
                    iTimeToWaitBetweenLaunches = 13 --had game where 10s delay wasnt enough (when iTimeToWaitBetweenLaunches was set to 8); 11s also wasnt (cybran SML); 13s still wasnt enough so added further 6s increase below which resolved it; also always have had 13s for aeon nuke which takes longer
                end
                if oLauncher:IsUnitState('Busy') and not(EntityCategoryContains(categories.EXPERIMENTAL, oLauncher.UnitId)) then iTimeToWaitBetweenLaunches = iTimeToWaitBetweenLaunches + 6 end
            end

            if bDebugMessages == true then
                LOG(sFunctionRef..': Start of code for oLauncher='..oLauncher.UnitId..M28UnitInfo.GetUnitLifetimeCount(oLauncher)..' owned by brain '..oLauncher:GetAIBrain().Nickname..' at time='..GetGameTimeSeconds()..'; launcher position='..repru(oLauncher:GetPosition())..'Unit missile count='..M28UnitInfo.GetMissileCount(oLauncher)..'; Time since last issued a nuke launch order='..GetGameTimeSeconds() - (oLauncher[refiTimeLastFiredMissile] or -1000)..'; iTimeToWaitBetweenLaunches='..iTimeToWaitBetweenLaunches)
            end

            if oLauncher[refbSpecialLauncherTargeting] == nil then
                oLauncher[refbSpecialLauncherTargeting] = false --default
                --TML special case - TML batteries for snipe targets - dont use this logic
                if EntityCategoryContains(M28UnitInfo.refCategoryTML, oLauncher.UnitId) then
                    local tLZData, tLZTeamData = M28Map.GetLandOrWaterZoneData(oLauncher:GetPosition(), true, oLauncher:GetAIBrain().M28Team)
                    if tLZTeamData[M28Map.refbGetTMLBattery] then
                        oLauncher[refbSpecialLauncherTargeting] = true
                        ForkThread(TMLBatteryMonitor, tLZTeamData, oLauncher)
                    end
                end
            end
            if oLauncher[refbSpecialLauncherTargeting] then M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerEnd) return end

            --If we have just tried giving an order to fire then wait longer
            if bDebugMessages == true then LOG(sFunctionRef..': Checking if we have tried firing recently, iTimeToWaitBetweenLaunches='..iTimeToWaitBetweenLaunches..'; refiTimeLastFiredMissile='..(oLauncher[refiTimeLastFiredMissile] or 'nil')..'; Time since last fired='..GetGameTimeSeconds() - (oLauncher[refiTimeLastFiredMissile] or 0)..'; Unit state='..M28UnitInfo.GetUnitState(oLauncher)) end
            if oLauncher[refiTimeLastFiredMissile] and GetGameTimeSeconds() - oLauncher[refiTimeLastFiredMissile] <= iTimeToWaitBetweenLaunches then
                if bDebugMessages == true then LOG(sFunctionRef..': we tried firing recently so will do a delayed launch instead') end
                M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerEnd)
                --LOG('Forked consideration of launching missile Delay3')
                DelayedConsiderLaunchingMissile(oLauncher, iTimeToWaitBetweenLaunches - (GetGameTimeSeconds() - oLauncher[refiTimeLastFiredMissile]), true, true)
                M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerStart)
            else
                if bDebugMessages == true then LOG(sFunctionRef..': Beginning main launcher logic, setting active missile checker to true') end
                oLauncher[refbActiveMissileChecker] = true
                local bDontCheckPlayableArea = not(M28Map.bIsCampaignMap)

                local tTarget
                local bBattlefieldTarget,frontCohort=false,nil
                -- Silo evaluations can overlap while waiting for intel. Keep
                -- the recent-target closures local to the evaluating silo.
                local RefreshRecentlyNukedLocations,HaventRecentlyNukedLocation
                local iBestTargetValue
                local iCurTargetValue
                local tEnemyCategoriesOfInterest
                local aiBrain = oLauncher:GetAIBrain()
                local iMaxRange = 250 --basic default, should get overwritten
                local iMinRange = 0
                local iAOE, iDamage

                local bTML = false
                local bSML = false
                local bCheckForSMD = false
                local iMinDelayBetweenNukes = 15 + 40 * M28Map.iMapSize / 1024 --Aeon nuke takes 60s to get to corner of setons, think it takes 5s longer to fire, so will go with 55 for non-aeon; as a very rough approximation will allow 15s for non-Aeon to fire and then rise and then fall, and 40s for travelling, so are slightly better on 40km+ maps at not double-nuking the same spot

                local iTeam = aiBrain.M28Team
                local iTotalWaitCount = 0 --Nukes will spread calculations over a number of ticks, this tracks the ticks waited
                if EntityCategoryContains(M28UnitInfo.refCategoryTML, oLauncher.UnitId) then
                    bTML = true
                elseif EntityCategoryContains(M28UnitInfo.refCategorySML, oLauncher.UnitId) then
                    bSML = true
                    -- Seed legal SMD records even with a single conventional silo.
                    knownShields()
                    if not(EntityCategoryContains(categories.EXPERIMENTAL, oLauncher.UnitId)) then
                        bCheckForSMD = true --default
                        -- Launcher counts are not a loaded, coordinated salvo.
                        -- Keep conventional nukes out of confirmed SMD coverage;
                        -- experimental launchers retain their saturation policy.

                        if EntityCategoryContains(categories.AEON, oLauncher.UnitId) then iMinDelayBetweenNukes = iMinDelayBetweenNukes + 5 end
                    else
                        --yolona - refuce min delay if enemy has lots of SMD as may be trying to overwhelm
                        if M28Utilities.IsTableEmpty(knownShields()) == false then
                            local bAllowMultipleNukesAtTarget = false

                            if M28Team.tTeamData[iTeam][M28Team.refbSMDBlockingLastNukeTarget] then
                                bAllowMultipleNukesAtTarget = true
                                if bDebugMessages == true then LOG(sFunctionRef..': Enemy has SMDs and there was an SMD blockign the last nuke target so we want to reduce the delay between nuke targets') end
                            else
                                local bEnemyHasLoadedOrLotsOfSMD = false
                                if table.getn(knownShields()) >= 3 then
                                    bEnemyHasLoadedOrLotsOfSMD = true
                                else
                                    for iSMD, oSMD in knownShields() do
                                        if oSMD:GetFractionComplete()>=1 then
                                            bEnemyHasLoadedOrLotsOfSMD = true
                                            break
                                        end
                                    end
                                end
                                if bDebugMessages == true then LOG(sFunctionRef..': bEnemyHasLoadedOrLotsOfSMD='..tostring(bEnemyHasLoadedOrLotsOfSMD)) end

                                if bEnemyHasLoadedOrLotsOfSMD then
                                    --if any nuke target in the last 30s is currently covered by SMD, then remove min delay
                                    if M28Utilities.IsTableEmpty(M28Team.tTeamData[iTeam][M28Team.subrefNukeLaunchLocations]) == false then
                                        local iThresholdTime = GetGameTimeSeconds() - 30
                                        for iTime, tLocation in M28Team.tTeamData[iTeam][M28Team.subrefNukeLaunchLocations] do

                                            if bDebugMessages == true then LOG(sFunctionRef..': Considering nuke launch location if it was fired within threshold time, fired in threshold='..tostring(iTime >= iThresholdTime)..'; IsSMDBlockingTarget='..tostring(IsSMDBlockingTarget(aiBrain, tLocation, oLauncher:GetPosition(), 30, 0, false))..'; iTime='..iTime..'; tLocation='..repru(tLocation)) end
                                            if iTime >= iThresholdTime and IsSMDBlockingTarget(aiBrain, tLocation, oLauncher:GetPosition(), 30, 0, false) then
                                                bAllowMultipleNukesAtTarget = true
                                                if bDebugMessages == true then LOG(sFunctionRef..': Want to allow multiple nukes at targets') end
                                            end
                                        end
                                    end
                                end
                            end
                            if bAllowMultipleNukesAtTarget then iMinDelayBetweenNukes = 0 end
                        end
                        if bDebugMessages == true then LOG(sFunctionRef..': Finished considering the min delay between nukes at the same location for a yolona, iMinDelayBetweenNukes='..iMinDelayBetweenNukes..'; Is table of enemy SMD empty='..tostring(M28Utilities.IsTableEmpty(knownShields()))) end
                    end


                elseif EntityCategoryContains(categories.COMMAND + categories.SUBCOMMANDER, oLauncher.UnitId) then
                    M28Utilities.ErrorHandler('Are running TML logic on an ACU or SACU, but code not setup to work for this yet')
                else M28Utilities.ErrorHandler('Unknown type of launcher, code to fire a missile wont work; oLauncher='..oLauncher.UnitId..M28UnitInfo.GetUnitLifetimeCount(oLauncher))
                end

                if bTML or bSML then
                    iAOE, iDamage, iMinRange, iMaxRange = M28UnitInfo.GetLauncherAOEStrikeDamageMinAndMaxRange(oLauncher)

                    if bTML then
                        --tEnemyCategoriesOfInterest = iTMLHighPriorityCategories
                    else --SML
                        if oLauncher[M28UnitInfo.refbEasyBrain] then
                            tEnemyCategoriesOfInterest = {M28UnitInfo.refCategoryExperimentalStructure, M28UnitInfo.refCategoryFixedT3Arti + M28UnitInfo.refCategorySML + categories.COMMAND, M28UnitInfo.refCategoryT3Mex + M28UnitInfo.refCategoryT3Power}
                        else
                            tEnemyCategoriesOfInterest = {M28UnitInfo.refCategoryExperimentalStructure, M28UnitInfo.refCategoryFixedT3Arti + M28UnitInfo.refCategorySML + categories.COMMAND, M28UnitInfo.refCategoryT3Mex + M28UnitInfo.refCategoryT3Power, M28UnitInfo.refCategoryLandExperimental + M28UnitInfo.refCategoryStructure * categories.TECH3 + M28UnitInfo.refCategoryFixedT2Arti - M28UnitInfo.refCategoryExperimentalStructure - M28UnitInfo.refCategoryFixedT3Arti - M28UnitInfo.refCategorySML - M28UnitInfo.refCategoryT3Mex - M28UnitInfo.refCategorySMD - M28UnitInfo.refCategoryT3Power, M28UnitInfo.refCategoryNavalSurface * categories.TECH3 + M28UnitInfo.refCategoryNavalSurface * categories.EXPERIMENTAL}
                        end
                    end

                    if bDebugMessages == true then LOG(sFunctionRef..': Will consider missile target. iMinRange='..(iMinRange or 'nil')..'; iAOE='..(iAOE or 'nil')..'; iDamage='..(iDamage or 'nil')..'; bSML='..tostring((bSML or false))..'; bTML='..tostring(bTML or false)..'; Is laucher valid='..tostring(M28UnitInfo.IsUnitValid(oLauncher))..'; Time='..GetGameTimeSeconds()) end
                    if M28UnitInfo.IsUnitValid(oLauncher) then
                        local bHaveBlockingSMD = false
                        if bTML then
                            --DEALING WITH TML---------------------------------------------------
                            --local tHighHealthTargets = {}
                            local tStartPos = oLauncher:GetPosition()
                            local tPotentialTargets
                            local iValidTargets = 0
                            local tValidTargets = {}
                            local iTMLRange = (oLauncher[M28UnitInfo.refiManualRange] or iTMLMissileRange)
                            local iTMLAOE = math.max(oLauncher[M28UnitInfo.refiIndirectAOE] or 0, 2)
                            local iPotentialInRangeDistance = iTMLRange + iTMLAOE + 4 --unlikely to have larger buildings than this
                            local tNearbyEnemyTMD
                            if bDebugMessages == true then LOG(sFunctionRef..': Will consider enemy ACU in TML targets in FAF/steam, M28Utilities.bFAFActive='..tostring(M28Utilities.bFAFActive)..'; Is table of enemy ACUs empty='..tostring(M28Utilities.IsTableEmpty(M28Team.tTeamData[iTeam][M28Team.reftEnemyACUs]))) end
                            local tACUsInRange = {}
                            if (M28Utilities.bFAFActive or M28Utilities.bSteamActive) and M28Utilities.IsTableEmpty(M28Team.tTeamData[iTeam][M28Team.reftEnemyACUs]) == false then
                                local iCurDist
                                for iACU, oACU in M28Team.tTeamData[iTeam][M28Team.reftEnemyACUs] do
                                    if NemesisIntel.Visible(aiBrain,oACU) and ((oACU[refiTMLShotsFired] or 0) <= 2 or ((oACU[refiTMLShotsHit] or 0) > 0 and oACU[refiTMLShotsHit] / oACU[refiTMLShotsFired] >= 0.33))  then
                                        iCurDist = M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), oLauncher:GetPosition())
                                        if iCurDist <= iTMLRange then
                                            --Track ACU positions
                                            ForkThread(MonitorUnitRecentPositions, oACU)
                                            --Is enemy ACU stationery?
                                            if oACU[M28UnitInfo.reftRecentUnitPositions][2] then
                                                --Is ACU stationery, and hasnt moved from when we last had intel of their position?
                                                if bDebugMessages == true then LOG(sFunctionRef..': Considering oACU owned by brain ='..oACU:GetAIBrain().Nickname..'; Dist to recent position2='..M28Utilities.GetDistanceBetweenPositions(oACU[M28UnitInfo.reftRecentUnitPositions][2], oACU:GetPosition())..'; Unit state='..M28UnitInfo.GetUnitState(oACU)..'; Dist to last known position='..M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), oACU[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])..'; iCurDist='..iCurDist..'; Shots fired='..(oACU[refiTMLShotsFired] or 0)..'; refiTMLShotsHit='..(oACU[refiTMLShotsHit] or 0)..'; Dist to position 4='..M28Utilities.GetDistanceBetweenPositions((oACU[M28UnitInfo.reftRecentUnitPositions][4] or {0,0,0}), oACU:GetPosition())) end
                                                if oACU:GetHealth() <= 18000 and (not(oACU.MyShield and oACU.MyShield.GetHealth) or oACU.MyShield:GetHealth() <= 3000) and M28Utilities.GetDistanceBetweenPositions(oACU[M28UnitInfo.reftRecentUnitPositions][2], oACU:GetPosition()) <= 0.1 and not(oACU:IsUnitState('Moving')) and M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), oACU[M28UnitInfo.reftLastKnownPositionByTeam][iTeam]) <= 2 then
                                                    --Check ACU doesnt have very high health or shield
                                                    if iCurDist <= 150 then iSecondsToWaitIfNoTarget = 1 elseif iCurDist <= 180 then iSecondsToWaitIfNoTarget = 2 else iSecondsToWaitIfNoTarget = 3 end
                                                    if iCurDist <= 60 or (oACU[refiTMLShotsFired] or 0) == 0 or (oACU[M28UnitInfo.reftRecentUnitPositions][4] and M28Utilities.GetDistanceBetweenPositions(oACU[M28UnitInfo.reftRecentUnitPositions][4], oACU:GetPosition()) <= 0.1) then
                                                        --Is there TMD protecting the ACU from us?
                                                        local tACULZData, tACULZTeamData = M28Map.GetLandOrWaterZoneData(oACU:GetPosition(), false, iTeam)
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Is table of TMD in ACU LZ empty='..tostring(M28Utilities.IsTableEmpty(tACULZTeamData[M28Map.subreftoEnemyTMD]))..'; ACU y position='..oACU:GetPosition()[2]..'; iMapWaterHeight='..M28Map.iMapWaterHeight) end
                                                        if M28Utilities.IsTableEmpty(tACULZTeamData[M28Map.subreftoEnemyTMD]) and not(M28Map.IsUnderwater({oACU:GetPosition()[1], oACU:GetPosition()[2] + (oACU:GetBlueprint().SizeY or 0) + iAOE - 0.5, oACU:GetPosition()[3]}, false)) then

                                                            local tNearbyTMD = NemesisKnownInterceptors(aiBrain, oACU:GetPosition(), iTMLMissileRange + 30)
                                                            local bProtectedByTMD = false
                                                            if M28Utilities.IsTableEmpty(tNearbyTMD) == false then
                                                                for iTMD, oTMD in tNearbyTMD do
                                                                    if IsTMDProtectingUnitFromTML(oTMD, oACU, oLauncher) then
                                                                        bProtectedByTMD = true
                                                                        break
                                                                    end
                                                                end
                                                            end
                                                            if bDebugMessages == true then LOG(sFunctionRef..': Is table of nearby TMD empty='..tostring(M28Utilities.IsTableEmpty(tACULZTeamData[M28Map.subreftoEnemyTMD]))..'; bProtectedByTMD='..tostring(bProtectedByTMD)) end
                                                            if not(bProtectedByTMD) then
                                                                table.insert(tACUsInRange, oACU)
                                                            end
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                            end
                            if M28Utilities.IsTableEmpty(tACUsInRange) == false then
                                tPotentialTargets = tACUsInRange
                                if M28Utilities.IsTableEmpty(oLauncher[reftUnprotectedUnitTargetsForThisTML]) == false then
                                    for iTarget, oTarget in oLauncher[reftUnprotectedUnitTargetsForThisTML] do
                                        table.insert(tPotentialTargets, oTarget)
                                    end
                                end
                            else
                                tPotentialTargets = oLauncher[reftUnprotectedUnitTargetsForThisTML]
                            end

                            --First refresh list of untis in range for any that are dead
                            if bDebugMessages == true then LOG(sFunctionRef..': Is table of potential targets empty='..tostring(M28Utilities.IsTableEmpty(tPotentialTargets))) end
                            if M28Utilities.IsTableEmpty(tPotentialTargets) == false then
                                local iPotentialTargets = table.getn(tPotentialTargets)
                                local iCurDist
                                for iCurEntry = iPotentialTargets, 1, -1 do
                                    if NemesisIntel.Visible(aiBrain,tPotentialTargets[iCurEntry]) then
                                        if bDontCheckPlayableArea or M28Conditions.IsLocationInPlayableArea(tPotentialTargets[iCurEntry]:GetPosition()) then
                                            --Can we hit this unit factoring in AOE?
                                            iCurDist = M28Utilities.GetDistanceBetweenPositions(tPotentialTargets[iCurEntry]:GetPosition(), tStartPos)
                                            if bDebugMessages == true then LOG(sFunctionRef..': Considering entry '..iCurEntry..'; Unit='..tPotentialTargets[iCurEntry].UnitId..M28UnitInfo.GetUnitLifetimeCount(tPotentialTargets[iCurEntry])..'; iCurDist='..iCurDist..'; iPotentialInRangeDistance='..iPotentialInRangeDistance..'; iTMLRange='..iTMLRange..'; iTMLAOE='..iTMLAOE..'; refiStrikeDamageAssigned='..(tPotentialTargets[iCurEntry][M28Air.refiStrikeDamageAssigned] or 0)) end
                                            if iCurDist <= iPotentialInRangeDistance then
                                                if iCurDist <= iTMLRange or iCurDist <= iTMLRange + math.max(iTMLAOE, 0.5 * math.min(tPotentialTargets[iCurEntry]:GetBlueprint().Physics.SkirtSizeX, tPotentialTargets[iCurEntry]:GetBlueprint().Physics.SkirtSizeZ)) then
                                                    table.insert(tValidTargets, tPotentialTargets[iCurEntry])
                                                    iValidTargets = iValidTargets + 1
                                                end
                                            end
                                        end
                                    end
                                end
                            end

                            local oBestTarget
                            if bDebugMessages == true then LOG(sFunctionRef..': iValidTargets='..iValidTargets) end
                            if iValidTargets == 0 then
                                --Disable autobuild and pause the TML since we have no targets - handled below to cover cases where for whatever reason we fail to find a valid target
                            else
                                --Have at least 1 valid target, so want to pick the best one

                                iBestTargetValue = 120 --wont consider targets worth less than this
                                local sLauncherLocationRef = M28Utilities.ConvertLocationToReference(oLauncher:GetPosition())
                                for iUnit, oUnit in tValidTargets do
                                    iCurTargetValue = 0
                                    if M28Utilities.IsTableEmpty(oUnit[reftoShieldsProvidingCoverage]) == false then
                                        iCurTargetValue = 0
                                        if bDebugMessages == true then LOG(sFunctionRef..': Shields are covering unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)) end
                                    elseif oUnit.Dead or oUnit:GetFractionComplete() <= 0.6 and (oUnit:GetFractionComplete() <= 1 - 0.25 * M28UnitInfo.GetUnitTechLevel(oUnit)) then
                                        if bDebugMessages == true then LOG(sFunctionRef..': Unit under construction so TMD checks are less reliable (although we have a backup later on) and benefit reduced, with bomb damage potentially including other buildings nearby') end
                                    else
                                        --GetDamageFromBomb(aiBrain, tBaseLocation,         iAOE, iDamage, iFriendlyUnitDamageReductionFactor, iFriendlyUnitAOEFactor, bCumulativeShieldHealthCheck, iOptionalSizeAdjust, iOptionalModIfNeedMultipleShots, iMobileValueOverrideFactorWithin75Percent, bT3ArtiShotReduction, iOptionalShieldReductionFactor, bIncludePreviouslySeenEnemies, iOptionalSpecialCategoryDamageFactor, iOptionalSpecialCategory, iOptionalReclaimFactor)
                                        iCurTargetValue = M28Logic.GetDamageFromBomb(aiBrain, oUnit:GetPosition(), iAOE, iDamage,       nil,                                nil,                true,                           nil,                nil,                            nil,                                        false,              nil,                            true,                               nil,                                nil,                    nil)
                                        if EntityCategoryContains(M28UnitInfo.refCategoryMex + M28UnitInfo.refCategoryPower + M28UnitInfo.refCategorySMD + M28UnitInfo.refCategorySML, oUnit.UnitId) then iCurTargetValue = iCurTargetValue * 1.5 end
                                        --Adjust value if we think the missile will hit a cliff
                                        if oUnit[tbExpectMissileBlockedByCliff][sLauncherLocationRef] == nil then
                                            if not(oUnit[tbExpectMissileBlockedByCliff]) then oUnit[tbExpectMissileBlockedByCliff] = {} end
                                            local tExpectedMissileVertical = M28Utilities.MoveInDirection(oLauncher:GetPosition(), M28Utilities.GetAngleFromAToB(oLauncher:GetPosition(), oUnit:GetPosition()), 31, true)
                                            tExpectedMissileVertical[2] = tExpectedMissileVertical[2] + 60 --Doing testing, it actually only goes up by 50, but I think it travels in an arc from here to the target, as in a test scenario doing at less than +60 meant it thought it would hit a cliff when it didnt
                                            -- {oLauncher:GetPosition()[1], oLauncher:GetPosition()[2] + 65, oLauncher:GetPosition()[3]}
                                            oUnit[tbExpectMissileBlockedByCliff][sLauncherLocationRef] = M28Logic.IsLineBlocked(aiBrain, tExpectedMissileVertical, oUnit:GetPosition(), iAOE, false)
                                        end
                                        if bDebugMessages == true then LOG(sFunctionRef..': Potential TML target '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; iCurTargetValue before adj for blocked='..iCurTargetValue..'; oUnit[tbExpectMissileBlockedByCliff][sLauncherLocationRef]='..tostring(oUnit[tbExpectMissileBlockedByCliff][sLauncherLocationRef])..'; oUnit[refiTMLShotsFired]='..(oUnit[refiTMLShotsFired] or 0)..'; refiTimeOfLastLaunch='..(oUnit[refiTimeOfLastLaunch] or 'nil')..'; oUnit[refbProtectedByTerrain]='..tostring(oUnit[refbProtectedByTerrain] or false)..'; oLauncher[reftTerrainBlockedTargets]='..repru(oLauncher[reftTerrainBlockedTargets] or {'nil'})..'; iDamage='..iDamage..'; iAOE='..iAOE..'; Unit health='..oUnit:GetHealth()..'; Unit position='..repru(oUnit:GetPosition())..'; Is reftoShieldsProvidingCoverage empty='..tostring(M28Utilities.IsTableEmpty(oUnit[reftoShieldsProvidingCoverage]))) end
                                        if oUnit[tbExpectMissileBlockedByCliff][sLauncherLocationRef] then iCurTargetValue = iCurTargetValue * 0.2 end
                                        --Check against actual terrain blocked blacklist
                                        if oUnit[refbProtectedByTerrain] then
                                            iCurTargetValue = 0
                                        elseif M28Utilities.IsTableEmpty(oLauncher[reftTerrainBlockedTargets]) == false then
                                            for iEntry, tLocation in oLauncher[reftTerrainBlockedTargets] do
                                                if M28Utilities.GetDistanceBetweenPositions(tLocation, oUnit:GetPosition()) <= 1.5 then
                                                    oUnit[refbProtectedByTerrain] = true
                                                    iCurTargetValue = 0
                                                    break
                                                end
                                            end
                                        end
                                        if oUnit[M28Air.refiStrikeDamageAssigned] and iCurTargetValue > 0 and oUnit[M28Air.refiStrikeDamageAssigned] > oUnit:GetHealth() then
                                            iCurTargetValue = iCurTargetValue * 0.1
                                            if bDebugMessages == true then LOG(sFunctionRef..': Reducing cur target to 10% as we have assigned bomber striked damage, oUnit[M28Air.refiStrikeDamageAssigned]='..oUnit[M28Air.refiStrikeDamageAssigned]..'; Health='..oUnit:GetHealth()) end
                                        end
                                        if iCurTargetValue > 0 then
                                            if (oUnit[refiTMLShotsFired] or 0) > 0 then
                                                --Reduce shots fired if we dealt damage with our last missile (as may have e.g. hit mass storage blocking us from reaching the target mex)
                                                if bDebugMessages == true then LOG(sFunctionRef..': Last TML target='..(oLauncher[refoLastTMLTarget].UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oLauncher[refoLastTMLTarget]) or 'nil')..'; Launcher mass killed='..(oLauncher.VetExperience or oLauncher.Sync.totalMassKilled or 0)..'; TML mass kills='..(oLauncher[refiLastTMLMassKills] or 0)..'; is oUnit[refbRecheckTMLAndTMDWhenConstructedByTeam] nil='..tostring(oUnit[refbRecheckTMLAndTMDWhenConstructedByTeam] == nil)) end
                                                if oLauncher[refoLastTMLTarget] == oUnit and (oLauncher.VetExperience or oLauncher.Sync.totalMassKilled or 0) > (oLauncher[refiLastTMLMassKills] or 0) then
                                                    oLauncher[refiLastTMLMassKills] = (oLauncher.VetExperience or oLauncher.Sync.totalMassKilled or 0)
                                                    oUnit[refiTMLShotsFired] = oUnit[refiTMLShotsFired] - 1
                                                end
                                                if oUnit[refiTMLShotsFired] > math.min((oUnit[refiTMLShotsHit] or 0), 4) and (oUnit[refiTimeOfLastLaunch] or oUnit[refiTMLShotsFired] >= 2) then
                                                    if oUnit[refbRecheckTMLAndTMDWhenConstructedByTeam][iTeam] then iCurTargetValue = 0
                                                    else
                                                        local iUnitMaxHealth = oUnit:GetMaxHealth()
                                                        local iUnitCurShield, iUnitMaxShield = M28UnitInfo.GetCurrentAndMaximumShield(oUnit)
                                                        if (iUnitMaxHealth + iUnitMaxShield <= iDamage and M28UnitInfo.IsUnitValid(oUnit[refoLastTMLLauncher])) and (not(oUnit[refoLastTMLLauncher] == oLauncher) or GetGameTimeSeconds() - (oUnit[refiTimeOfLastLaunch] or -100) <= 35) then
                                                            iCurTargetValue = 0
                                                        else
                                                            local iUnitRegen = (oUnit:GetBlueprint().Defense.RegenRate or 0)
                                                            --Assume unit will have effectively increased its max health by regenerating over 30s
                                                            if iUnitRegen > 0 then iUnitMaxHealth = iUnitMaxHealth + iUnitRegen * 30 end
                                                            local iExpectedShots = math.ceil((iUnitMaxHealth + iUnitMaxShield) / iDamage)


                                                            if oUnit[refiTMLShotsFired] - (oUnit[refiTMLShotsHit] or 0) > iExpectedShots then
                                                                --Reduce by 50% for each time are over
                                                                iCurTargetValue = iCurTargetValue * math.pow(0.5, (oUnit[refiTMLShotsFired] - iExpectedShots - math.min(4, (oUnit[refiTMLShotsHit] or 0))))
                                                                if EntityCategoryContains(M28UnitInfo.refCategoryStructure, oUnit.UnitId) and oUnit[refiTMLShotsFired] - iExpectedShots - (oUnit[refiTMLShotsHit] or 0) >= 3 then
                                                                    iCurTargetValue = 0
                                                                end
                                                            end
                                                        end
                                                        if bDebugMessages == true then LOG(sFunctionRef..': iUnitMaxHealth='..iUnitMaxHealth..'; iUnitMaxShield='..iUnitMaxShield..'; oUnit[refiTMLShotsFired]='..oUnit[refiTMLShotsFired]..'; refiTMLShotsHit='..(oUnit[refiTMLShotsHit] or 'nil')..'; oUnit[refiTimeOfLastLaunch]='..(oUnit[refiTimeOfLastLaunch] or 'nil')..'; iCurTargetValue after adjusting for excess='..iCurTargetValue) end
                                                    end
                                                end
                                            elseif oUnit[refbRecheckTMLAndTMDWhenConstructedByTeam][iTeam] then
                                                iCurTargetValue = iCurTargetValue * 0.25
                                                if bDebugMessages == true then LOG(sFunctionRef..': Target was recorded when under construction, significantly decreasing value due to risk of enemy TMD as appears to be issue with logic not picking up tmd when unit is being upgraded') end
                                                if iCurTargetValue > iBestTargetValue or oUnit:GetFractionComplete() == 1 then
                                                    --Do more detailed check
                                                    if oUnit:GetFractionComplete() == 1 then
                                                        --Redundancy in event onconstructed didnt trigger
                                                        RecordTMLAndTMDForEnemyUnitTargetJustDetected(oUnit, iTeam)
                                                        if oUnit[refbRecheckTMLAndTMDWhenConstructedByTeam][iTeam] then oUnit[refbRecheckTMLAndTMDWhenConstructedByTeam][iTeam] = false end
                                                    else
                                                        if not(tNearbyEnemyTMD) then tNearbyEnemyTMD = NemesisKnownInterceptors(aiBrain, oLauncher:GetPosition(), iTMLMissileRange + 20) end
                                                        if M28Utilities.IsTableEmpty(tNearbyEnemyTMD) == false then
                                                            RecordIfUnitIsProtectedFromTMLByTMD(oUnit, oLauncher, tNearbyEnemyTMD, false)
                                                        end
                                                    end
                                                    if M28Utilities.IsTableEmpty(oUnit[reftTMDCoveringThisUnit]) == false then
                                                        if M28Utilities.IsTableEmpty(oLauncher[reftUnprotectedUnitTargetsForThisTML]) then
                                                            iCurTargetValue = 0
                                                            if bDebugMessages == true then LOG(sFunctionRef..': No longer an unrptoected target for this TML') end
                                                        else
                                                            local bRecordedStill = false
                                                            for iRecordedUnit, oRecordedUnit in oLauncher[reftUnprotectedUnitTargetsForThisTML] do
                                                                if oRecordedUnit == oUnit then
                                                                    bRecordedStill = true
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Still recorded as an unrptoected target for this TML') end
                                                                    break
                                                                end
                                                            end
                                                            if not(bRecordedStill) then
                                                                iCurTargetValue = 0
                                                            end
                                                        end
                                                    end

                                                end
                                            end
                                        end
                                    end
                                    if iBestTargetValue < iCurTargetValue then
                                        if EntityCategoryContains(categories.MOBILE, oUnit.UnitId) then iCurTargetValue = math.max(125, iCurTargetValue * 0.2) end
                                        iBestTargetValue = iCurTargetValue
                                        oBestTarget = oUnit
                                    end
                                end
                                if oBestTarget then
                                    tTarget = oBestTarget:GetPosition()
                                    --Target ground following FAF changes to TMLs
                                    tTarget[2] = GetSurfaceHeight(tTarget[1], tTarget[3])
                                    RecordTMLMissileTarget(oLauncher, oBestTarget)
                                    if bDebugMessages == true then LOG(sFunctionRef..': oBestTarget='..oBestTarget.UnitId..M28UnitInfo.GetUnitLifetimeCount(oBestTarget)..'; iBestTargetValue='..iBestTargetValue..'; SHots fired afteri ncluding this one='..oBestTarget[refiTMLShotsFired]..'; refiTMLShotsHit='..(oBestTarget[refiTMLShotsHit] or 'nil')..'; Mass killed prior to missile impacting='..oLauncher[refiLastTMLMassKills]) end
                                end
                            end
                            if bDebugMessages == true then LOG(sFunctionRef..': iValidTargets='..iValidTargets..'; tTarget='..repru((tTarget or {'nil'}))..'; Is oBestTarget valid='..tostring(M28UnitInfo.IsUnitValid(oBestTarget))) end
                        else --SML - work out which location would deal the most damage - consider all high value structures and the enemy start position
                            --DEALING WITH NUKE---------------------------------------------------
                            --Reduce AOE by 0.5 if >10 to be more reliable (since height differences mean we might incorrectly think we will hit a high value target?)
                            if iAOE > 10 then iAOE = math.max(10, iAOE - 0.5) end
                            iBestTargetValue = 0
                            --Shortlist of locations we have recently nuked
                            local tRecentlyNuked = {}
                            local iTimeSMDNeedsToHaveBeenBuiltFor = 200 + iTimeForSMDToBeConstructed --default, will adjust
                            local iMissileSpeed
                            if oOptionalWeapon then iMissileSpeed = (__blueprints[oOptionalWeapon.Blueprint.ProjectileId].Physics.MaxSpeed or 40)
                            else iMissileSpeed = 40
                            end
                            if bDebugMessages == true then
                                LOG(sFunctionRef..': oLauncher='..oLauncher.UnitId..M28UnitInfo.GetUnitLifetimeCount(oLauncher)..'; Breakdown of the weapon table='..reprs(oOptionalWeapon)..'; iMissileSpeed='..iMissileSpeed..'; missile speed per BP='..(__blueprints[oOptionalWeapon.Blueprint.ProjectileId].Physics.MaxSpeed or 'nil'))
                            end

                            local iNukeSegmentSize = 15
                            local tiNukeSegmentsConsidered = {}
                            local iCurNukeSegmentX, iCurNukeSegmentZ
                            local bAlreadyConsideredBestAOETarget = true

                            local iPositionsConsideredThisTick = 0
                            local iAbortThreshold = 60000

                            function GetNukeSegmentsFromPosition(tPosition)
                                return math.ceil(tPosition[1] / iNukeSegmentSize), math.ceil(tPosition[3] / iNukeSegmentSize)
                            end
                            function RecordHaveConsideredNukeLocation(tPosition, bConsideredBestAOETarget)
                                iCurNukeSegmentX, iCurNukeSegmentZ = GetNukeSegmentsFromPosition(tPosition)
                                if not(tiNukeSegmentsConsidered[iCurNukeSegmentX]) then tiNukeSegmentsConsidered[iCurNukeSegmentX] = {} end
                                tiNukeSegmentsConsidered[iCurNukeSegmentX][iCurNukeSegmentZ] = true
                                if bConsideredBestAOETarget then
                                    iPositionsConsideredThisTick = iPositionsConsideredThisTick + 5 --approximation - will likely be more than this
                                else
                                    iPositionsConsideredThisTick = iPositionsConsideredThisTick + 1
                                end

                            end

                            if bDebugMessages == true then LOG(sFunctionRef..': Checking nuke launch locations, is table empty='..tostring(M28Utilities.IsTableEmpty(M28Team.tTeamData[iTeam][M28Team.subrefNukeLaunchLocations]))..'; Time of check='..GetGameTimeSeconds()) end
                            function RefreshRecentlyNukedLocations()
                                tRecentlyNuked={}
                                if M28Utilities.IsTableEmpty(M28Team.tTeamData[iTeam][M28Team.subrefNukeLaunchLocations]) == false and iMinDelayBetweenNukes > 0 then
                                    local iTimeSinceFired
                                    local iLoopCheck
                                    for iTime, tLocation in M28Team.tTeamData[iTeam][M28Team.subrefNukeLaunchLocations] do
                                        if bDebugMessages == true then LOG(sFunctionRef..': Considering iTime='..iTime..'; tLocation='..repru(tLocation)..'; GameTime='..GetGameTimeSeconds()) end
                                        iTimeSinceFired = GetGameTimeSeconds() - iTime

                                        if iTimeSinceFired < iMinDelayBetweenNukes then --Testing with Aeon SML on setons it takes 60s to go from one corner to another roughly
                                            iLoopCheck = 0
                                            while tRecentlyNuked[iTimeSinceFired] do
                                                iTimeSinceFired = iTimeSinceFired - 0.0001
                                                iLoopCheck = iLoopCheck + 1
                                                if iLoopCheck >= 20 then M28Utilities.ErrorHandler('Potential infinite loop with nuke location recording, will stop attempting to record extra recently nuked locations') break end
                                            end
                                            tRecentlyNuked[iTimeSinceFired] = {tLocation[1], tLocation[2], tLocation[3]}
                                        end
                                    end
                                end
                            end

                            RefreshRecentlyNukedLocations()

                            if bDebugMessages == true then LOG(sFunctionRef..': tRecentlyNuked='..repru((tRecentlyNuked or {'nil'}))) end

                            function HaventRecentlyNukedLocation(tLocation )--, bIgnoreIfCoveredBySMD) --bIgnoreIfCoveredBySMD - removed from v46 (previously would set to true if want to ignore the fact that we have recenlty nuked the target if it is covered by SMD (i.e. if there is SMD then we likely want to overwhelm the target hence want to fire multiple nukes at the same location)

                                if bDebugMessages == true then LOG(sFunctionRef..': Is table of recently nuked locations empty='..tostring(M28Utilities.IsTableEmpty(tRecentlyNuked))..'; tLocation='..repru(tLocation)) end
                                if M28Utilities.IsTableEmpty(tRecentlyNuked) then return true
                                else
                                    for iTimeSinceFired, tRecentLocation in tRecentlyNuked do
                                        if bDebugMessages == true then LOG(sFunctionRef..': Considering tLocation='..repru(tLocation)..'; Distance to tRecentLocation='..M28Utilities.GetDistanceBetweenPositions(tLocation, tRecentLocation)..'; is smd blocking targeet='..tostring(IsSMDBlockingTarget(aiBrain, tLocation, oLauncher:GetPosition(), 180, 0))..'; iTimeSinceFired='..iTimeSinceFired) end
                                        --if iTimeSinceFired <= iMinDelayBetweenNukes then --(incorporated into refreshrecentlynukedlocations)
                                        if M28Utilities.GetDistanceBetweenPositions(tLocation, tRecentLocation) <= 50 then
                                            return false
                                            --[[ Old logic (removed v46 and replaced with iMinDelayBetweenNukes)
                                            if bIgnoreIfCoveredBySMD then
                                                if IsSMDBlockingTarget(aiBrain, tLocation, oLauncher:GetPosition(), 60, 0) then
                                                    return true --we have fired here recently but we want to fire multiple nukes to overwhelm smd
                                                else
                                                    return false --we have fired here recently and there's no smd to overwhelm
                                                end
                                            else
                                                return false --we have fired here recently and dont care about overwhelming smd
                                            end--]]
                                        end
                                        --end
                                    end
                                end
                                return true --we havent fired here recently
                            end

                            --Decide whether to value destroying reclaim
                            local iReclaimFactor
                            if M28Utilities.IsTableEmpty(M28Map.tiVeryHighValueReclaimSegments) == false and not(M28Map.bIsCampaignMap) then
                                iReclaimFactor = 0.4
                            end

                            --First get the best location if just target the start position or locations near here
                            if HaventRecentlyNukedLocation(M28Map.GetPrimaryEnemyBaseLocation(aiBrain)) then--, not(bCheckForSMD)) then
                                iTimeSMDNeedsToHaveBeenBuiltFor = iTimeForSMDToBeConstructed + 190 - (M28Utilities.GetDistanceBetweenPositions( M28Map.GetPrimaryEnemyBaseLocation(aiBrain), oLauncher:GetPosition()) / iMissileSpeed + 10)
                                --GetBestAOETarget(aiBrain, tBaseLocation,                              iAOE, iDamage, bOptionalCheckForSMD, tSMLLocationForSMDCheck, iOptionalTimeSMDNeedsToHaveBeenBuiltFor, iSMDRangeAdjust, iFriendlyUnitDamageReductionFactor, iFriendlyUnitAOEFactor, iOptionalMaxDistanceCheckOptions, iMobileValueOverrideFactorWithin75Percent, iOptionalShieldReductionFactor, iOptionalReclaimFactor)
                                tTarget, iBestTargetValue = M28Logic.GetBestAOETarget(aiBrain, M28Map.GetPrimaryEnemyBaseLocation(aiBrain), iAOE, iDamage, bCheckForSMD,        oLauncher:GetPosition(),    nil,                                    nil,                2,                                  2.5,                    nil,                            nil,                                        nil,                            iReclaimFactor)
                                RecordHaveConsideredNukeLocation(M28Map.GetPrimaryEnemyBaseLocation(aiBrain), true)
                                if bDebugMessages == true then LOG(sFunctionRef..': Not recently nuked primary enemy base, IsSMDBlockingTarget='..tostring(IsSMDBlockingTarget(aiBrain, tTarget, oLauncher:GetPosition(), iTimeSMDNeedsToHaveBeenBuiltFor))..'; bCheckForSMD='..tostring(bCheckForSMD)..'; iTimeSMDNeedsToHaveBeenBuiltFor='..iTimeSMDNeedsToHaveBeenBuiltFor) end
                            end

                            --Cycle through other start positions to see if can get a better target, but reduce value of target if we havent scouted it in the last 5 minutes
                            if bDebugMessages == true then
                                LOG(sFunctionRef..': Considering best target for nuke.  If target enemy base then iBestTargetValue='..iBestTargetValue..'; bCheckForSMD='..tostring(bCheckForSMD))
                            end
                            local iPlateauOrZero, iLandOrWaterZone
                            local bAbortLoop = false
                            for iBrain, oBrain in M28Team.tTeamData[iTeam][M28Team.subreftoEnemyBrains] do
                                local tEnemyStartPosition =  M28Map.PlayerStartPoints[oBrain:GetArmyIndex()]
                                if (bDontCheckPlayableArea or M28Conditions.IsLocationInPlayableArea(tEnemyStartPosition)) and M28Utilities.GetDistanceBetweenPositions(tEnemyStartPosition, M28Map.GetPrimaryEnemyBaseLocation(aiBrain)) >= 30 then
                                    --Have we scouted this location recently or do we have radar coverage
                                    local tLZOrWZTeamData
                                    iPlateauOrZero, iLandOrWaterZone = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(tEnemyStartPosition)
                                    if iPlateauOrZero > 0 then
                                        tLZOrWZTeamData  = M28Map.tAllPlateaus[iPlateauOrZero][M28Map.subrefPlateauLandZones][iLandOrWaterZone][M28Map.subrefLZTeamData][iTeam]
                                    else
                                        --Water zone
                                        tLZOrWZTeamData = M28Map.tPondDetails[M28Map.tiPondByWaterZone[iLandOrWaterZone]][M28Map.subrefPondWaterZones][iLandOrWaterZone][M28Map.subrefWZTeamData][iTeam]
                                    end


                                    if bDebugMessages == true then LOG(sFunctionRef..': Cycling through start points, considering brain '..(oBrain.Nickname or 'nil')..' with start point '..repru(tEnemyStartPosition)) end
                                    if GetGameTimeSeconds() - (tLZOrWZTeamData[M28Map.refiTimeLastHadVisual] or -1000) <= 300 or tLZOrWZTeamData[M28Map.refiRadarCoverage] >= 20 then
                                        iCurNukeSegmentX, iCurNukeSegmentZ = GetNukeSegmentsFromPosition(tEnemyStartPosition)
                                        if not(tiNukeSegmentsConsidered[iCurNukeSegmentX] and tiNukeSegmentsConsidered[iCurNukeSegmentX][iCurNukeSegmentZ]) then
                                            if HaventRecentlyNukedLocation(tEnemyStartPosition) then --, not(bCheckForSMD)) then
                                                RecordHaveConsideredNukeLocation(tEnemyStartPosition, false)
                                                --GetDamageFromBomb(aiBrain, tBaseLocation,         iAOE, iDamage, iFriendlyUnitDamageReductionFactor, iFriendlyUnitAOEFactor, bCumulativeShieldHealthCheck, iOptionalSizeAdjust, iOptionalModIfNeedMultipleShots, iMobileValueOverrideFactorWithin75Percent, bT3ArtiShotReduction, iOptionalShieldReductionFactor, bIncludePreviouslySeenEnemies, iOptionalSpecialCategoryDamageFactor, iOptionalSpecialCategory, iOptionalReclaimFactor)
                                                iCurTargetValue = M28Logic.GetDamageFromBomb(aiBrain, tEnemyStartPosition, iAOE, iDamage,   2,                                  2.5                     , nil,                          nil,                nil,                            nil,                                        false,                  nil,                            true,                       nil,                                    nil,                    iReclaimFactor)
                                                if bDebugMessages == true then LOG(sFunctionRef..': Considering the start position '..repru( tEnemyStartPosition)..'; value ignroign SMD='..iCurTargetValue) end
                                                if iCurTargetValue > iBestTargetValue then
                                                    iTimeSMDNeedsToHaveBeenBuiltFor = iTimeForSMDToBeConstructed + 190 - (M28Utilities.GetDistanceBetweenPositions( tEnemyStartPosition, oLauncher:GetPosition()) / iMissileSpeed + 10)
                                                    if IsSMDBlockingTarget(aiBrain,  tEnemyStartPosition, oLauncher:GetPosition(), iTimeSMDNeedsToHaveBeenBuiltFor) then
                                                        iCurTargetValue = 0
                                                        if bDebugMessages == true then LOG(sFunctionRef..': SMD is blocking target so rejecting protected candidate. iTimeSMDNeedsToHaveBeenBuiltFor='..iTimeSMDNeedsToHaveBeenBuiltFor) end
                                                    end
                                                    if iCurTargetValue > iBestTargetValue then
                                                        bAlreadyConsideredBestAOETarget = false
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Have a better start position target, dealing damage of '..iCurTargetValue..' vs prev best value of '..iBestTargetValue..'; iTimeSMDNeedsToHaveBeenBuiltFor='..iTimeSMDNeedsToHaveBeenBuiltFor) end
                                                        iBestTargetValue = iCurTargetValue
                                                        tTarget = {tEnemyStartPosition[1], tEnemyStartPosition[2], tEnemyStartPosition[3]}
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                            end
                            function ConsiderPotentialNukeLocation(tLocationToConsiderNuke, bOverrideCheckForSMD, iOptionalMobileOverrideFactor)
                                iCurNukeSegmentX, iCurNukeSegmentZ = GetNukeSegmentsFromPosition(tLocationToConsiderNuke)
                                if not(tiNukeSegmentsConsidered[iCurNukeSegmentX] and tiNukeSegmentsConsidered[iCurNukeSegmentX][iCurNukeSegmentZ]) then
                                    if HaventRecentlyNukedLocation(tLocationToConsiderNuke) then --, not(bOverrideCheckForSMD)) then
                                        RecordHaveConsideredNukeLocation(tLocationToConsiderNuke, false)
                                        if (bDontCheckPlayableArea or M28Conditions.IsLocationInPlayableArea(tLocationToConsiderNuke)) then
                                            --GetDamageFromBomb(aiBrain, tBaseLocation,         iAOE, iDamage, iFriendlyUnitDamageReductionFactor, iFriendlyUnitAOEFactor, bCumulativeShieldHealthCheck, iOptionalSizeAdjust, iOptionalModIfNeedMultipleShots, iMobileValueOverrideFactorWithin75Percent, bT3ArtiShotReduction, iOptionalShieldReductionFactor, bIncludePreviouslySeenEnemies, iOptionalSpecialCategoryDamageFactor, iOptionalSpecialCategory, iOptionalReclaimFactor)
                                            iCurTargetValue = M28Logic.GetDamageFromBomb(aiBrain, tLocationToConsiderNuke, iAOE, iDamage,   2,                                  2.5,                    nil,                            nil,                nil,                            iOptionalMobileOverrideFactor,                  false,              nil,                            true,                       nil,                                    nil,                    iReclaimFactor)
                                            if bDebugMessages == true then LOG(sFunctionRef..': tLocationToConsiderNuke='..repru(tLocationToConsiderNuke)..'; iCurTargetValue='..iCurTargetValue..'; iPositionsConsideredThisTick='..iPositionsConsideredThisTick) end
                                            --Stop looking if tried >=10 targets and have one that is at least 20k of value
                                            if iCurTargetValue > iBestTargetValue then
                                                iTimeSMDNeedsToHaveBeenBuiltFor = iTimeForSMDToBeConstructed + 190 - (M28Utilities.GetDistanceBetweenPositions( tLocationToConsiderNuke, oLauncher:GetPosition()) / iMissileSpeed + 10)
                                                if bOverrideCheckForSMD and IsSMDBlockingTarget(aiBrain, tLocationToConsiderNuke, oLauncher:GetPosition(), iTimeSMDNeedsToHaveBeenBuiltFor) then
                                                    if bDebugMessages == true then LOG(sFunctionRef..': SMD is blocking the unit target '..repru(tLocationToConsiderNuke)..'; rejecting protected candidate; iTimeSMDNeedsToHaveBeenBuiltFor='..iTimeSMDNeedsToHaveBeenBuiltFor) end
                                                    iCurTargetValue = 0 end
                                                if iCurTargetValue > iBestTargetValue then
                                                    bAlreadyConsideredBestAOETarget = false
                                                    iBestTargetValue = iCurTargetValue
                                                    tTarget = tLocationToConsiderNuke
                                                    if bDebugMessages == true then LOG(sFunctionRef..': New best target with value='..iBestTargetValue..'; iTimeSMDNeedsToHaveBeenBuiltFor='..iTimeSMDNeedsToHaveBeenBuiltFor) end
                                                end
                                            end
                                            --Note: Mass value of mexes is doubled, so 3 T3 mexes would give a value of 27600
                                            if iPositionsConsideredThisTick >= 8 and iBestTargetValue >= iAbortThreshold then
                                                if bDebugMessages == true then LOG(sFunctionRef..': Have a target with a decent amount of value and have already tried quite a few units.  iBestTargetValue='..iBestTargetValue..'; iPositionsConsideredThisTick='..iPositionsConsideredThisTick) end
                                                bAbortLoop = true
                                            end
                                        end
                                    end
                                end
                                --Spread out calculations over a number of ticks due to their intesnity
                                if iPositionsConsideredThisTick >= 10 and not(bAbortLoop) then
                                    if bDebugMessages == true then LOG(sFunctionRef..': Considered '..iPositionsConsideredThisTick..' targets, will wait 1 tick before considering more for performance reasons. iBestTargetValue='..iBestTargetValue) end
                                    M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerEnd)
                                    WaitTicks(1)
                                    M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerStart)
                                    RefreshRecentlyNukedLocations()
                                    iPositionsConsideredThisTick = 0
                                    iTotalWaitCount = iTotalWaitCount + 1
                                    if not(M28UnitInfo.IsUnitValid(oLauncher)) then
                                        tTarget = nil
                                        bAbortLoop = true
                                    end
                                    --Lower requirements to stop searching over time
                                    if iTotalWaitCount >= 20 then
                                        iAbortThreshold = iAbortThreshold * 0.95
                                        if iTotalWaitCount >= 100 then
                                            iAbortThreshold = math.min(iAbortThreshold * 0.95, 1000)
                                            if iTotalWaitCount >= 150 then bAbortLoop = true end
                                        end
                                        if iBestTargetValue >= iAbortThreshold then bAbortLoop = true end
                                    end
                                end
                            end

                            function ConsiderTableOfPotentialTargets(tEnemyUnitsOfInterest, bOverrideCheckForSMD, iOptionalMobileOverrideFactor)
                                if M28Utilities.IsTableEmpty(tEnemyUnitsOfInterest) == false then
                                    for iUnit, oUnit in tEnemyUnitsOfInterest do
                                        if NemesisIntel.Visible(aiBrain,oUnit) then
                                            if bDebugMessages == true then LOG(sFunctionRef..': Considering unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; iPositionsConsideredThisTick='..iPositionsConsideredThisTick..'; Have we recently nuked this location='..tostring((HaventRecentlyNukedLocation(oUnit:GetPosition())))) end
                                            ConsiderPotentialNukeLocation(oUnit:GetPosition(), bOverrideCheckForSMD, iOptionalMobileOverrideFactor)
                                            if bAbortLoop then break end
                                        end
                                    end
                                end
                            end

                            --Consider a defensive nuke as well if enemy has land experimentals or battleships that are relatively near a friendly base - treat as higher value than normal where not covered by SMD (e.g. if have yolona then only want defensive nukes if expect the nuke to land)
                            local tEnemyClosestLandAndNavalThreats = {}
                            local iDefensiveThreshold = 350
                            local iBestValueOfDefensiveNuke = 0
                            local iDefensiveNukePlateauAndZone = {}
                            if M28Map.iMapSize <= 512 then iDefensiveThreshold = 260 end
                            local tLZData, tLZTeamData = M28Map.GetLandOrWaterZoneData(oLauncher:GetPosition(), true, iTeam)
                            if tLZTeamData then
                                iDefensiveThreshold = math.max(125, math.min(iDefensiveThreshold, M28Utilities.GetDistanceBetweenPositions(oLauncher:GetPosition(), tLZTeamData[M28Map.reftClosestEnemyBase])) * 0.475)
                            end
                            local iCurUnitPlateauOrZero, iCurUnitZone
                            local toClosestEnemyUntisByPlateauAndZone = {}

                            if bDebugMessages == true then LOG(sFunctionRef..': Considering priority enemy land threats near our base, is table of enemy land experimenatls empty='..tostring(M28Utilities.IsTableEmpty(M28Team.tTeamData[iTeam][M28Team.reftEnemyLandExperimentals]))) end
                            if M28Utilities.IsTableEmpty(M28Team.tTeamData[iTeam][M28Team.reftEnemyLandExperimentals]) == false then
                                for iUnit, oUnit in  M28Team.tTeamData[iTeam][M28Team.reftEnemyLandExperimentals] do
                                    if NemesisIntel.Visible(aiBrain,oUnit) then
                                        iCurUnitPlateauOrZero, iCurUnitZone = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(oUnit:GetPosition())
                                        if (iCurUnitZone or 0) > 0 and (iCurUnitPlateauOrZero or -1) >= 0 then
                                            local tUnitLZOrWZData, tUnitLZOrWZTeamData = M28Map.GetLandOrWaterZoneData(oUnit:GetPosition(), true, iTeam)
                                            if bDebugMessages == true then LOG(sFunctionRef..': Considering enemy unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' that is '..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tUnitLZOrWZTeamData[M28Map.reftClosestFriendlyBase])..' dist to the closest friendly base; iDefensiveThreshold='..iDefensiveThreshold) end
                                            if M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tUnitLZOrWZTeamData[M28Map.reftClosestFriendlyBase]) <= iDefensiveThreshold then
                                                table.insert(tEnemyClosestLandAndNavalThreats, oUnit)
                                                if not(toClosestEnemyUntisByPlateauAndZone[iCurUnitPlateauOrZero]) then toClosestEnemyUntisByPlateauAndZone[iCurUnitPlateauOrZero] = {} end
                                                if not(toClosestEnemyUntisByPlateauAndZone[iCurUnitPlateauOrZero][iCurUnitZone]) then toClosestEnemyUntisByPlateauAndZone[iCurUnitPlateauOrZero][iCurUnitZone] = {} end
                                                table.insert(toClosestEnemyUntisByPlateauAndZone[iCurUnitPlateauOrZero][iCurUnitZone], oUnit)
                                            end
                                        end
                                    end
                                end
                            end
                            if M28Utilities.IsTableEmpty(M28Team.tTeamData[iTeam][M28Team.reftEnemyBattleships]) == false then
                                for iUnit, oUnit in  M28Team.tTeamData[iTeam][M28Team.reftEnemyBattleships] do
                                    if NemesisIntel.Visible(aiBrain,oUnit) then
                                        iCurUnitPlateauOrZero, iCurUnitZone = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(oUnit:GetPosition())
                                        if (iCurUnitZone or 0) > 0 and (iCurUnitPlateauOrZero or -1) >= 0 then
                                            local tUnitLZOrWZData, tUnitLZOrWZTeamData = M28Map.GetLandOrWaterZoneData(oUnit:GetPosition(), true, iTeam)
                                            if M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tUnitLZOrWZTeamData[M28Map.reftClosestFriendlyBase]) <= iDefensiveThreshold then
                                                table.insert(tEnemyClosestLandAndNavalThreats, oUnit)
                                                if not(toClosestEnemyUntisByPlateauAndZone[iCurUnitPlateauOrZero]) then toClosestEnemyUntisByPlateauAndZone[iCurUnitPlateauOrZero] = {} end
                                                if not(toClosestEnemyUntisByPlateauAndZone[iCurUnitPlateauOrZero][iCurUnitZone]) then toClosestEnemyUntisByPlateauAndZone[iCurUnitPlateauOrZero][iCurUnitZone] = {} end
                                                table.insert(toClosestEnemyUntisByPlateauAndZone[iCurUnitPlateauOrZero][iCurUnitZone], oUnit)
                                            end
                                        end
                                    end
                                end
                            end
                            if M28Utilities.IsTableEmpty(tEnemyClosestLandAndNavalThreats) == false then
                                local iMassValueOfThreats = M28UnitInfo.GetMassCostOfUnits(tEnemyClosestLandAndNavalThreats, true)
                                if bDebugMessages == true then LOG(sFunctionRef..': Mass value of nearby threats='..iMassValueOfThreats) end
                                if iMassValueOfThreats * 2 > iBestTargetValue and iMassValueOfThreats > 24000 then
                                    --Go through the actual zones and consider targeting units in here, but always checking for SMD even with yolona
                                    for iPlateauOrZero, tSubtable in toClosestEnemyUntisByPlateauAndZone do
                                        for iZone, tUnits in tSubtable do
                                            if M28UnitInfo.GetMassCostOfUnits(tUnits, true) >= 24000 then
                                                local iBestValuePreCheck = iBestTargetValue
                                                if bDebugMessages == true then LOG(sFunctionRef..': Best target value pre check for experimental land untis in P'..iPlateauOrZero..'Z'..iZone..'='..iBestTargetValue) end
                                                ConsiderTableOfPotentialTargets(tUnits, true, 0.8)
                                                if bDebugMessages == true then LOG(sFunctionRef..': Best target value post check for experimental land untis in P'..iPlateauOrZero..'Z'..iZone..'='..iBestTargetValue) end
                                                if iBestTargetValue > iBestValuePreCheck then
                                                    iBestValueOfDefensiveNuke = iBestTargetValue
                                                    iDefensiveNukePlateauAndZone = {iPlateauOrZero, iZone}
                                                end
                                            end
                                        end
                                    end
                                end
                            end



                            if bDebugMessages == true then LOG(sFunctionRef..': iBestTargetValue for enemy base='..iBestTargetValue..'; if <80k then will consider other targets. tTarget='..repru(tTarget)..'; iBestValueOfDefensiveNuke='..iBestValueOfDefensiveNuke) end
                            if iBestTargetValue < 80000 and (not(oLauncher[M28UnitInfo.refbEasyBrain]) or iBestTargetValue < 30000) then --If have high value location for nearest enemy start then just go with this
                                --Consider high reclaim segments
                                if M28Utilities.IsTableEmpty(M28Map.tiVeryHighValueReclaimSegments) == false then
                                    for iEntry, tSegmentXZ in M28Map.tiVeryHighValueReclaimSegments do
                                        local tSegmentMidpoint = M28Map.GetReclaimLocationFromSegment(tSegmentXZ[1], tSegmentXZ[2])
                                        local tReclaimLZData, tReclaimLZTeamData = M28Map.GetLandOrWaterZoneData(tSegmentMidpoint, true, iTeam)
                                        if tReclaimLZTeamData[M28Map.refiModDistancePercent] > 0.6 then --If changing 0.6 threshold also update getdamagefrombomb
                                            ConsiderPotentialNukeLocation(tSegmentMidpoint, bCheckForSMD)
                                            if bAbortLoop then break end
                                        end
                                    end
                                end



                                for iRef, iCategory in tEnemyCategoriesOfInterest do
                                    ConsiderTableOfPotentialTargets(aiBrain:GetUnitsAroundPoint(iCategory, oLauncher:GetPosition(), iMaxRange, 'Enemy'), bCheckForSMD)

                                end
                                if iBestTargetValue > iBestValueOfDefensiveNuke then
                                    --GetBestAOETarget(aiBrain, tBaseLocation, iAOE, iDamage, bOptionalCheckForSMD, tSMLLocationForSMDCheck, iOptionalTimeSMDNeedsToHaveBeenBuiltFor, iSMDRangeAdjust, iFriendlyUnitDamageReductionFactor, iFriendlyUnitAOEFactor, iOptionalMaxDistanceCheckOptions, iMobileValueOverrideFactorWithin75Percent, iOptionalShieldReductionFactor, iOptionalReclaimFactor)

                                    if tTarget then
                                        local tOldTarget = {tTarget[1], tTarget[2], tTarget[3]}
                                        local iOldTargetValue = iBestTargetValue
                                        if bDebugMessages == true then
                                            local iTargetPlateauOrZero, iTargetZone = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(tTarget)
                                            LOG(sFunctionRef..': Have a best target, tTarget before getting best aoe target='..repru(tTarget)..'; iTargetPlateauOrZero='..(iTargetPlateauOrZero or 'nil')..'; iTargetZone='..(iTargetZone or 'nil'))
                                        end
                                        --function GetBestAOETarget(aiBrain, tBaseLocation, iAOE, iDamage, bOptionalCheckForSMD, tSMLLocationForSMDCheck, iOptionalTimeSMDNeedsToHaveBeenBuiltFor, iSMDRangeAdjust, iFriendlyUnitDamageReductionFactor, iFriendlyUnitAOEFactor, iOptionalMaxDistanceCheckOptions, iMobileValueOverrideFactorWithin75Percent, iOptionalShieldReductionFactor, iOptionalReclaimFactor)
                                        tTarget, iBestTargetValue = M28Logic.GetBestAOETarget(aiBrain, tTarget,         iAOE, iDamage, bCheckForSMD,        oLauncher:GetPosition(), nil,                                       nil,                2,                                      2.5,                    nil,                            nil,                                        nil,                            iReclaimFactor, true)
                                        --Redundancy for cases where best AOE target actually gives a worse outcome (hopefully ahve fixed issue in getbestaoe target to avoid this, so below is to be safe
                                        if bDebugMessages == true then LOG(sFunctionRef..': iBestTargetValue after getting best aoe target='..iBestTargetValue..'; iOldTargetValue='..iOldTargetValue) end
                                        if iBestTargetValue < iOldTargetValue then
                                            --Redundancy - make sure are comparing like with like
                                            local iRevisedTargetSimpleValue = M28Logic.GetDamageFromBomb(aiBrain, tTarget, iAOE, iDamage,       nil,                                nil,                true,                           nil,                nil,                            nil,                                        false,              nil,                            true,                               nil,                                nil,                    nil)
                                            if bDebugMessages == true then LOG(sFunctionRef..': Revised target simple value='..iRevisedTargetSimpleValue..'; iBestTargetValue='..iBestTargetValue) end
                                            if iRevisedTargetSimpleValue < iBestTargetValue then
                                                tTarget = {tOldTarget[1], tOldTarget[2], tOldTarget[3]}
                                                iBestTargetValue = iOldTargetValue
                                                if bDebugMessages == true then LOG(sFunctionRef..': have switched to old target') end
                                            else
                                                --Increase old value target (so more likely to fire)
                                                iBestTargetValue = iOldTargetValue
                                            end
                                        end
                                    end
                                end
                                if bDebugMessages == true then LOG(sFunctionRef..': iBestTargetValue after getting best location='..iBestTargetValue..'; Best location for this target='..repru(tTarget)) end
                            end
                            if bDebugMessages == true then LOG(sFunctionRef..': If value is <14k then will clear target unless have yolona; iBestTargetValue='..iBestTargetValue..'; tTarget='..repru(tTarget or {'nil'})) end
                            if iBestTargetValue < 20000 then --Mex is 4.6k base, with a 1.75 factor is 8050; with mass storage would be 9450; therefore if want to hit 3+ mex equivalents with a nuke, min value should be at least 19k (just over 2 capped T3 mexes)
                                if iBestTargetValue < 2000 or (not(EntityCategoryContains(categories.EXPERIMENTAL, oLauncher.UnitId)) and (iBestTargetValue <= 15000 or not(M28Team.tTeamData[iTeam][M28Team.refbDefendAgainstArti]))) then
                                    if bDebugMessages == true then LOG(sFunctionRef..': CLearing target as not valuable enough') end
                                    tTarget = nil
                                end
                            end --Increased vs M27 as will only apuse if no target


                            function ChangeTargetToClosestUnitToLauncher(tUnitsToConsider, iOptionalLeadingDistanceBaseAdjust)
                                local iClosestEnemyDist = 100000
                                local oClosestEnemyUnit
                                local iCurEnemyDist
                                local iBaseLeadingDistance = iOptionalLeadingDistanceBaseAdjust or iAOE * 0.7
                                for iUnit, oUnit in NemesisIntel.Confirmed(aiBrain,tUnitsToConsider) do
                                    iCurEnemyDist = M28Utilities.GetDistanceBetweenPositions(oLauncher:GetPosition(), oUnit:GetPosition())
                                    if iCurEnemyDist < iClosestEnemyDist then
                                        iClosestEnemyDist = iCurEnemyDist
                                        oClosestEnemyUnit = oUnit
                                    end
                                end
                                if oClosestEnemyUnit then
                                    --Base target is this unit
                                    local tPotentialAltTarget = oClosestEnemyUnit:GetPosition()
                                    --Ajdust for unit facing direction if it is moving
                                    local iUnitFacingAngle = M28UnitInfo.GetUnitFacingAngle(oClosestEnemyUnit)
                                    if oClosestEnemyUnit:IsUnitState('Moving') then
                                        tPotentialAltTarget = M28Utilities.MoveInDirection(oClosestEnemyUnit:GetPosition(), M28UnitInfo.GetUnitFacingAngle(oClosestEnemyUnit), iBaseLeadingDistance, true, false, true)
                                    end
                                    --Check the value of this isn't negative (due to friendly fire)
                                    --GetDamageFromBomb(aiBrain, tBaseLocation,     iAOE, iDamage, iFriendlyUnitDamageReductionFactor, iFriendlyUnitAOEFactor, bCumulativeShieldHealthCheck, iOptionalSizeAdjust, iOptionalModIfNeedMultipleShots, iMobileValueOverrideFactorWithin75Percent, bT3ArtiShotReduction, iOptionalShieldReductionFactor, bIncludePreviouslySeenEnemies, iOptionalSpecialCategoryDamageFactor, iOptionalSpecialCategory, iOptionalReclaimFactor)
                                    if M28Logic.GetDamageFromBomb(aiBrain, tPotentialAltTarget, iAOE, iDamage,   2,                                  2.5,                    nil,                            nil,                nil,                            0.6,                                       nil,                    nil,                            true,                           nil,                                nil,                    iReclaimFactor) > 0 then
                                        tTarget = tPotentialAltTarget
                                        --Adjust the target further if it is far away
                                        local iCurDist = M28Utilities.GetDistanceBetweenPositions(tTarget, oLauncher:GetPosition())
                                        if iCurDist >= 300 then
                                            if bDebugMessages == true then LOG(sFunctionRef..': Target is far away so will adjust further, tTarget pre adjust='..repru(tTarget)) end
                                            tTarget = M28Utilities.MoveInDirection(tTarget, iUnitFacingAngle, math.min(iBaseLeadingDistance, (iCurDist - 300) / 30), true, false, true)
                                            if bDebugMessages == true then LOG(sFunctionRef..': tTarget post adjust='..repru(tTarget)) end
                                        end
                                    end

                                    if bDebugMessages == true then LOG(sFunctionRef..': tPotentialAltTarget='..repru(tPotentialAltTarget)..'; tTarget after update='..repru(tTarget)..' based on oClosestEnemyUnit='..oClosestEnemyUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oClosestEnemyUnit)..' at position '..repru(oClosestEnemyUnit:GetPosition())..' with unit state='..M28UnitInfo.GetUnitState(oClosestEnemyUnit)..' and facing angle='..M28UnitInfo.GetUnitFacingAngle(oClosestEnemyUnit)..'; iAOE='..iAOE..'; Damage of bomb at potential target='..M28Logic.GetDamageFromBomb(aiBrain, tPotentialAltTarget, iAOE, iDamage,   2,                                  2.5,                    nil,                            nil,                nil,                            0.6)) end
                                end
                            end

                            if tTarget and iBestTargetValue <= iBestValueOfDefensiveNuke and M28Utilities.IsTableEmpty(toClosestEnemyUntisByPlateauAndZone) == false and M28Utilities.IsTableEmpty(toClosestEnemyUntisByPlateauAndZone[toClosestEnemyUntisByPlateauAndZone[1]][toClosestEnemyUntisByPlateauAndZone[2]]) == false then
                                if bDebugMessages == true then LOG(sFunctionRef..': Will launch a defensive nuke, positio before adjust='..repru(tTarget)) end
                                --Doing a defensive nuke so target the enemy unit nearest us, and adjust slightly for its facing direction
                                ChangeTargetToClosestUnitToLauncher(toClosestEnemyUntisByPlateauAndZone[toClosestEnemyUntisByPlateauAndZone[1]][toClosestEnemyUntisByPlateauAndZone[2]])
                            elseif M28Utilities.IsTableEmpty(tTarget) == false then
                                --Still check if significant threat is made of mobile units

                                local tTargetZoneData, tTargetZoneTeamData = M28Map.GetLandOrWaterZoneData(tTarget, true, iTeam)
                                if bDebugMessages == true then LOG(sFunctionRef..': Arent firing as a defensvie unit, checking structure value in zone, tTargetZoneTeamData[M28Map.subrefThreatEnemyStructureTotalMass]='..(tTargetZoneTeamData[M28Map.subrefThreatEnemyStructureTotalMass] or 'nil')) end
                                if (tTargetZoneTeamData[M28Map.subrefThreatEnemyStructureTotalMass] or 0) <  iBestTargetValue * 0.5 then
                                    --Are there enemy experimentals or battleships in this zone?
                                    local tEnemyExperimentalsAndBattleships = EntityCategoryFilterDown(M28UnitInfo.refCategoryLandExperimental + M28UnitInfo.refCategoryNavalSurface * categories.BATTLESHIP,tTargetZoneTeamData[M28Map.subrefTEnemyUnits])
                                    tEnemyExperimentalsAndBattleships=NemesisIntel.Confirmed(aiBrain,tEnemyExperimentalsAndBattleships)
                                    if M28Utilities.IsTableEmpty(tEnemyExperimentalsAndBattleships) then
                                        tEnemyExperimentalsAndBattleships = aiBrain:GetUnitsAroundPoint(M28UnitInfo.refCategoryLandExperimental + M28UnitInfo.refCategoryNavalSurface * categories.BATTLESHIP, tTarget, iAOE, 'Enemy')
                                        if bDebugMessages == true then LOG(sFunctionRef..': No enemy experimentals in the zone being targeting, is units around point empty='..tostring(M28Utilities.IsTableEmpty(tEnemyExperimentalsAndBattleships))) end
                                    end
                                    if M28Utilities.IsTableEmpty( tEnemyExperimentalsAndBattleships) == false then
                                        local bHaveMobileUnitsAndNoUnderConstruction = false
                                        local bHaveAttackingOrPatrollingUnits = false

                                        for iUnit, oUnit in NemesisIntel.Confirmed(aiBrain,tEnemyExperimentalsAndBattleships) do
                                            if bDebugMessages == true then LOG(sFunctionRef..': Checking enemy unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; Fraction complete='..oUnit:GetFractionComplete()..'; Unit state='..M28UnitInfo.GetUnitState(oUnit)..'; Dead='..tostring(oUnit.Dead or false)) end
                                            if oUnit:GetFractionComplete() < 1 and oUnit:GetFractionComplete() >= 0.05 then
                                                bHaveMobileUnitsAndNoUnderConstruction = false
                                                break
                                            else
                                                if oUnit:IsUnitState('Moving') then
                                                    bHaveMobileUnitsAndNoUnderConstruction = true
                                                elseif oUnit:IsUnitState('Attacking') or oUnit:IsUnitState('Patrolling') then
                                                    bHaveAttackingOrPatrollingUnits = true
                                                end
                                            end
                                        end
                                        local iDistanceAdjust
                                        if bHaveMobileUnitsAndNoUnderConstruction then iDistanceAdjust = iAOE * 0.75
                                        elseif bHaveAttackingOrPatrollingUnits then iDistanceAdjust = iAOE * 0.45
                                        end
                                        if iDistanceAdjust then
                                            if bDebugMessages == true then LOG(sFunctionRef..': tTarget before updating to nearest experimental or battleship='..repru(tTarget)) end
                                            ChangeTargetToClosestUnitToLauncher(tEnemyExperimentalsAndBattleships)
                                            if bDebugMessages == true then LOG(sFunctionRef..': tTarget after updating to nearest experimental or battleship='..repru(tTarget)) end
                                        end
                                    end
                                end
                            end
                            --Yolona target SMD that will stop us, if there are any, instead of our actual target, so we dont risk trying to take on loads of SMD in one go
                            if bDebugMessages == true then
                                LOG(sFunctionRef..': Checking if we are a yolona in which case we want to target any blocking SMD first, tTarget='..repru(tTarget)..'; bCheckForSMD='..tostring(bCheckForSMD)..'; Yolona='..tostring(EntityCategoryContains(categories.EXPERIMENTAL, oLauncher.UnitId))..'; Is table of enemy SMD empty='..tostring(M28Utilities.IsTableEmpty(knownShields()))..'; If enemy has more than 1 SMD will consider targeting SMD instead of the best target for the missile')
                                if M28Utilities.IsTableEmpty(knownShields()) == false then LOG(sFunctionRef..': Number of enemy SMD='..table.getn(knownShields())) end
                            end
                            if tTarget and not(bCheckForSMD) and EntityCategoryContains(categories.EXPERIMENTAL, oLauncher.UnitId) and M28Utilities.IsTableEmpty(knownShields()) == false then
                                --WOrk out which SMD are intercepting our missile
                                local tSMDBlockingTarget = IsSMDBlockingTarget(aiBrain, tTarget, oLauncher:GetPosition(), 60, 0, true)
                                if bDebugMessages == true then
                                    LOG(sFunctionRef..': Is table of enemy SMD blocking target empty='..tostring(M28Utilities.IsTableEmpty(tSMDBlockingTarget)))
                                    if M28Utilities.IsTableEmpty(tSMDBlockingTarget) == false then LOG(sFunctionRef..': Number of SMD blocking target='..table.getn(tSMDBlockingTarget)) end
                                end
                                --Only target down SMD if we have 2+ SMD or a loaded SMD blocking our desired target (otherwise it may be better to just ignore)
                                if M28Utilities.IsTableEmpty(tSMDBlockingTarget) == false then
                                    local bLotsOfSMDOrLoaded = false
                                    if table.getn(tSMDBlockingTarget) >= 4 then
                                        bLotsOfSMDOrLoaded = true
                                    else
                                        local iSMDCount = 0
                                        for iBlockingSMD, oBlockingSMD in tSMDBlockingTarget do

                                            if oBlockingSMD:GetFractionComplete() == 1 then
                                                iSMDCount = iSMDCount + 1
                                                if oBlockingSMD:GetFractionComplete()>=1 then
                                                    bLotsOfSMDOrLoaded = true
                                                end
                                            end
                                        end
                                        if not(bLotsOfSMDOrLoaded) and iSMDCount >= 2 then
                                            bLotsOfSMDOrLoaded = true
                                        end
                                    end
                                    if bLotsOfSMDOrLoaded then
                                        bHaveBlockingSMD = true
                                        local tAltTarget = GetBestAOETargetForSpecifiedBuildings(aiBrain, iTeam, oLauncher:GetPosition(), tSMDBlockingTarget, iAOE, iDamage)
                                        if bDebugMessages == true then LOG(sFunctionRef..': Yolona target will be intercepted by SMD, want to take out the nearest blocking SMD first, tTarget='..repru(tTarget)..'; tAltTarget after facotirng in blockgin SMD='..repru(tAltTarget)) end
                                        if tAltTarget then
                                            if bDebugMessages == true then LOG(sFunctionRef..': Will now draw ttarget and talttarget, tTarget will be in blue, tAltTarget will be in gold')
                                                M28Utilities.DrawLocation(tTarget)
                                                M28Utilities.DrawLocation(tAltTarget, 4)
                                            end

                                            tTarget = tAltTarget
                                        end
                                    end
                                end
                            elseif not(tTarget) and EntityCategoryContains(categories.EXPERIMENTAL, oLauncher.UnitId) and M28Utilities.IsTableEmpty(knownShields()) == false then
                                local tPotentialSMDTargets = {}
                                for iRecordedSMD, oRecordedSMD in knownShields() do
                                    if M28UnitInfo.IsUnitValid(oRecordedSMD) and oRecordedSMD:GetFractionComplete() >= 0.9 then
                                        table.insert(tPotentialSMDTargets, oRecordedSMD)
                                    end
                                end
                                if bDebugMessages == true then LOG(sFunctionRef..': Is tPotentialSMDTargets empty='..tostring(M28Utilities.IsTableEmpty(tPotentialSMDTargets))) end
                                if M28Utilities.IsTableEmpty(tPotentialSMDTargets) == false then
                                    if table.getn(tPotentialSMDTargets) == 1 then
                                        tTarget = tPotentialSMDTargets[1]:GetPosition()
                                    else
                                        local bHaveNonRecentTarget = false
                                        for iRecordedSMD, oRecordedSMD in tPotentialSMDTargets do
                                            if HaventRecentlyNukedLocation(oRecordedSMD:GetPosition()) then
                                                tTarget = oRecordedSMD:GetPosition()
                                                bHaveNonRecentTarget = true
                                                break
                                            end
                                        end
                                        if not(bHaveNonRecentTarget) and not(tTarget) then tTarget = tPotentialSMDTargets[1]:GetPosition() end
                                    end
                                end
                            end
                        end

                        if bDebugMessages == true then LOG(sFunctionRef..': Considering whether to launch at time '..GetGameTimeSeconds()..', tTarget='..repru(tTarget)) end
                        -- Final check after all intermittent scoring yields. Require a
                        -- confirmed target, or an observed and actively contested wreck.
                        if tTarget and bSML then
                            -- Scoring yields can expose a new SMD before launch.
                            knownShields()
                            local confirmed=false
                            for _,u in aiBrain:GetUnitsAroundPoint(categories.ALLUNITS-categories.WALL,tTarget,iAOE,'Enemy') do
                                if NemesisIntel.Visible(aiBrain,u) then
                                    local cost=(u:GetBlueprint().Economy or {}).BuildCostMass or 0
                                    if cost>=450 or EntityCategoryContains(categories.COMMAND,u.UnitId) then confirmed=true break end
                                end
                            end
                            local freshValue=M28Logic.GetDamageFromBomb(aiBrain,tTarget,iAOE,iDamage,2,2.5,
                                nil,nil,nil,nil,false,nil,false)
                            if not confirmed or type(freshValue)~='number' or freshValue<=0 or (bCheckForSMD and IsSMDBlockingTarget(aiBrain,tTarget,oLauncher:GetPosition()))
                                or not M28Utilities.IsTableEmpty(aiBrain:GetUnitsAroundPoint(categories.COMMAND,tTarget,iAOE*2.5,'Ally')) then
                                tTarget=nil
                            end
                        end
                        if bSML and bCheckForSMD and not tTarget then
                            tTarget,iBestTargetValue,frontCohort=NemesisBattlefieldTarget(aiBrain,oLauncher,iAOE,iDamage,
                                iMinRange,iMaxRange,HaventRecentlyNukedLocation,IsSMDBlockingTarget)
                            -- Check the same units, relative to their original
                            -- positions. Fresh arrivals in the cell cannot replace
                            -- a column which has already moved on. Only a last-
                            -- resort candidate pays this wait.
                            if tTarget then
                                for sample=1,2 do
                                    M28Profiler.FunctionProfiler(sFunctionRef,M28Profiler.refProfilerEnd)
                                    WaitSeconds(3)
                                    M28Profiler.FunctionProfiler(sFunctionRef,M28Profiler.refProfilerStart)
                                    if not M28UnitInfo.IsUnitValid(oLauncher) or oLauncher:GetAIBrain()~=aiBrain
                                        or aiBrain.M28IsDefeated or aiBrain.NemesisRetired or aiBrain.M28Team~=iTeam
                                        or not (M28Orders.bDontConsiderCombinedArmy or oLauncher.M28Active) then
                                        if M28UnitInfo.IsUnitValid(oLauncher) then oLauncher[refbActiveMissileChecker]=false end
                                        M28Profiler.FunctionProfiler(sFunctionRef,M28Profiler.refProfilerEnd)
                                        return
                                    end
                                    iBestTargetValue,frontCohort=NemesisBattlefieldValue(aiBrain,oLauncher,tTarget,
                                        iAOE,iDamage,iMinRange,iMaxRange,frontCohort)
                                    if iBestTargetValue<20000 then tTarget=nil break end
                                end
                                RefreshRecentlyNukedLocations()
                            end
                            bBattlefieldTarget=tTarget~=nil
                        end
                        if oLauncher.Dead then
                            if bDebugMessages == true then LOG(sFunctionRef..': Launcher is dead now') end
                        elseif tTarget then
                            --Launch missile
                            if bDebugMessages == true then LOG(sFunctionRef..': Will launch missile at tTarget='..repru(tTarget)..'; Cur time='..GetGameTimeSeconds()) end
                            if bTML then
                                --Adjust target it outside our range but inside our AOE
                                if EntityCategoryContains(M28UnitInfo.refCategoryStructure, oLauncher.UnitId) then --redundancy to make sure not dealing with mobile unit
                                    local iDistToTarget = M28Utilities.GetDistanceBetweenPositions(tTarget, oLauncher:GetPosition())
                                    if iDistToTarget > oLauncher[M28UnitInfo.refiManualRange] then
                                        if iDistToTarget - oLauncher[M28UnitInfo.refiManualRange] > oLauncher[M28UnitInfo.refiIndirectAOE] then
                                            M28Utilities.ErrorHandler('Have a TML launcher with a target outside its range+manual range')
                                        else
                                            tTarget = M28Utilities.MoveInDirection(oLauncher:GetPosition(), M28Utilities.GetAngleFromAToB(oLauncher:GetPosition(), tTarget), oLauncher[M28UnitInfo.refiManualRange] - 0.01)
                                            if bDebugMessages == true then LOG(sFunctionRef..': Updating target so we can hit the actual target with our aoe, tTarget='..repru(tTarget)..'; iDistToTarget pre this adjust='..iDistToTarget) end
                                        end
                                    end
                                end
                                M28Orders.IssueTrackedTMLMissileLaunch(oLauncher, tTarget, 0.25, false, 'TMLFire', true)
                                if M28UnitInfo.GetMissileCount(oLauncher) <= 1 then
                                    --oLauncher:SetAutoMode(true)
                                    M28UnitInfo.SetUnitMissileAutoBuildStatus(oLauncher, true)
                                end
                                --oLauncher:SetPaused(false)
                                M28UnitInfo.PauseOrUnpauseUnitWithoutTracking(oLauncher, false)
                                if bDebugMessages == true then
                                    local tExpectedMissileVertical = M28Utilities.MoveInDirection(oLauncher:GetPosition(), M28Utilities.GetAngleFromAToB(oLauncher:GetPosition(), tTarget), 31, true)
                                    tExpectedMissileVertical[2] = tExpectedMissileVertical[2] + 60 --Doing testing, it actually only goes up by 50, but I think it travels in an arc from here to the target, as in a test scenario doing at less than +60 meant it thought it would hit a cliff when it didnt
                                    local bShotBlocked = M28Logic.IsLineBlocked(aiBrain, tExpectedMissileVertical, tTarget, iAOE, false)
                                    LOG(sFunctionRef..': Just launched tactical missile at tTarget='..repru(tTarget)..'; oLauncher position='..repru(oLauncher:GetPosition())..'; dist to target='..M28Utilities.GetDistanceBetweenPositions(oLauncher:GetPosition(), tTarget)..'; launcher range='..oLauncher[M28UnitInfo.refiManualRange]..'; bShotBlocked='..tostring(bShotBlocked))
                                    --[[local iColour = 1
                                    if bShotBlocked then iColour = 2 end
                                    M28Utilities.DrawLocation(tTarget, nil, iColour)--]] --drawing locations will desync a replay, so only want to manually enable this debugging where we need it
                                end
                            else
                                if bDebugMessages == true then LOG(sFunctionRef..': Have a nuke target, tTarget='..repru(tTarget)..'; have we not recently nuked this location='..tostring(HaventRecentlyNukedLocation(tTarget))..'; iTotalWaitCount='..iTotalWaitCount) end
                                if iTotalWaitCount >= 1 then
                                    if not(HaventRecentlyNukedLocation(tTarget)) then --, true, iTotalWaitCount * 0.1 + 2)) then
                                        --Presumably the target we chose as the best target is no longer appropriate because another nuke has just nuked it
                                        if bDebugMessages == true then LOG(sFunctionRef..': Will wait 1 second then try getting a target again since we are about to nuke a location that we just nuked') end
                                        oLauncher[refbActiveMissileChecker] = false
                                        M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerEnd)
                                        WaitSeconds(1)
                                        M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerStart)
                                        tTarget = nil
                                        --LOG('Forked consideration of launching missile 1')
                                        ForkThread(ConsiderLaunchingMissile, oLauncher, oOptionalWeapon)
                                    end
                                end
                                if tTarget then
                                    if bDebugMessages == true then
                                        M28Utilities.DrawCircleAtTarget({ tTarget[1], tTarget[2], tTarget[3] }, 2, 200, iAOE)
                                        if bDebugMessages == true then LOG(sFunctionRef..': Giving order to fire nuke at tTarget='..repru(tTarget)..'; Launcher='..oLauncher.UnitId..M28UnitInfo.GetUnitLifetimeCount(oLauncher)..' owend by brain '..oLauncher:GetAIBrain().Nickname..'; iBestTargetValue='..(iBestTargetValue or 'nil')..'; Is SMD blocking target='..tostring(IsSMDBlockingTarget(aiBrain, tTarget, oLauncher:GetPosition(), 60, 0))..'; Time='..GetGameTimeSeconds()) end
                                    end
                                    if bBattlefieldTarget then
                                        knownShields()
                                        local allies=aiBrain:GetUnitsAroundPoint(categories.ALLUNITS,oLauncher:GetPosition(),M28Map.iMapSize*1.5,'Ally')
                                        if not HaventRecentlyNukedLocation(tTarget)
                                            or NemesisBattlefieldValue(aiBrain,oLauncher,tTarget,iAOE,iDamage,iMinRange,iMaxRange,frontCohort)<20000
                                            or not NemesisBattlefieldSafe(aiBrain,oLauncher,tTarget,iAOE,allies)
                                            or IsSMDBlockingTarget(aiBrain,tTarget,oLauncher:GetPosition()) then
                                            oLauncher[refbActiveMissileChecker]=false
                                            ForkThread(DelayedConsiderLaunchingMissile,oLauncher,10,true,true)
                                            M28Profiler.FunctionProfiler(sFunctionRef,M28Profiler.refProfilerEnd)
                                            return
                                        end
                                    end
                                    if not NemesisIssueNuke(oLauncher,tTarget) then
                                        -- No fire event will wake a rejected order. Retry
                                        -- only if the launcher remains loaded and valid.
                                        oLauncher[refbActiveMissileChecker]=false
                                        ForkThread(DelayedConsiderLaunchingMissile,oLauncher,10,true,true)
                                        M28Profiler.FunctionProfiler(sFunctionRef,M28Profiler.refProfilerEnd)
                                        return
                                    end
                                    --[[M28Orders.IssueTrackedClearCommands(oLauncher)
                                    IssueNuke({oLauncher}, tTarget)
                                    oLauncher[reftActiveNukeTarget] = {tTarget[1], tTarget[2], tTarget[3]}
                                    --Unpause incase we paused previously
                                    if oLauncher[refbPausedAsNoTargets] then
                                        oLauncher[refbPausedAsNoTargets] = false
                                        if M28UnitInfo.GetMissileCount(oLauncher) <= 1 then
                                            oLauncher:SetAutoMode(true)
                                        end
                                        oLauncher:SetPaused(false)
                                    end
                                    if not(M28Team.tTeamData[iTeam][M28Team.subrefNukeLaunchLocations]) then M28Team.tTeamData[iTeam][M28Team.subrefNukeLaunchLocations] = {} end

                                    M28Team.tTeamData[iTeam][M28Team.subrefNukeLaunchLocations][math.floor(GetGameTimeSeconds())] = tTarget--]]
                                    if not(bHaveBlockingSMD) then bHaveBlockingSMD = IsSMDBlockingTarget(aiBrain, tTarget, oLauncher:GetPosition(), 60, 0) end
                                    if bDebugMessages == true then LOG(sFunctionRef..': Launching nuke at tTarget='..repru(tTarget)..'; bHaveBlockingSMD='..tostring(bHaveBlockingSMD)..'; M28Team.tTeamData[iTeam][M28Team.subrefNukeLaunchLocations]='..repru(M28Team.tTeamData[iTeam][M28Team.subrefNukeLaunchLocations])..'; Time of game='..GetGameTimeSeconds()) end
                                    --Send a voice taunt if havent in last 10m and we expect to do significant damage
                                    if not(bHaveBlockingSMD) and iBestTargetValue >= (25000 + 5000 * M28Chat.iNukeGloatingMessagesSent) then
                                        if M28Orders.bDontConsiderCombinedArmy or oLauncher.M28Active then
                                            M28Chat.iNukeGloatingMessagesSent = M28Chat.iNukeGloatingMessagesSent + 1
                                            ForkThread(M28Chat.SendGloatingMessage, aiBrain, 20, 600)
                                        end
                                    elseif bHaveBlockingSMD then
                                        --Record that our last nuke target had a blocking SMD (so we allow any delay between nuke missiles)
                                        M28Team.tTeamData[iTeam][M28Team.refbSMDBlockingLastNukeTarget] = true
                                    end
                                end
                            end
                        else
                            --Disable autobuild and pause, and clear launcher
                            if not(oLauncher[refbPausedAsNoTargets]) and not(EntityCategoryContains(categories.EXPERIMENTAL, oLauncher.UnitId)) then
                                --Dont pause if we have loads of resources
                                if M28Conditions.HaveLowPower(iTeam) or (M28Team.tTeamData[iTeam][M28Team.subrefiTeamGrossMass] <= 400 and M28Team.tTeamData[iTeam][M28Team.subrefiTeamAverageMassPercentStored] < 0.8 or (M28Team.tTeamData[iTeam][M28Team.subrefiTeamGrossMass] <= 30 * M28Team.tTeamData[iTeam][M28Team.subrefiActiveM28BrainCount] and (M28Team.tTeamData[iTeam][M28Team.subrefiTeamGrossMass] <= 25 or M28Team.tTeamData[iTeam][M28Team.subrefiTeamAverageMassPercentStored] <= 0.99))) then
                                    oLauncher[refbPausedAsNoTargets] = true
                                    --oLauncher:SetAutoMode(false)
                                    --oLauncher:SetPaused(true)
                                    M28UnitInfo.SetUnitMissileAutoBuildStatus(oLauncher, false)
                                    M28UnitInfo.PauseOrUnpauseUnitWithoutTracking(oLauncher, true)
                                    if oLauncher.UnitId == 'xsb2401' then M28Utilities.ErrorHandler('Pausing Yolona') end
                                    if bDebugMessages == true then LOG(sFunctionRef..': Pausing unit '..oLauncher.UnitId..M28UnitInfo.GetUnitLifetimeCount(oLauncher)..' as have no targets') end
                                end
                            end
                            oLauncher[refbActiveMissileChecker] = false
                            M28Orders.IssueTrackedClearCommands(oLauncher)
                            M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerEnd)
                            WaitSeconds(iSecondsToWaitIfNoTarget)
                            M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerStart)
                            if bDebugMessages == true then LOG(sFunctionRef..': Have waited '..iSecondsToWaitIfNoTarget..' seconds, will now reconsider launching the missile, time='..GetGameTimeSeconds()) end
                            --LOG('Forked consideration of launching missile 2')
                            ForkThread(ConsiderLaunchingMissile, oLauncher, oOptionalWeapon)
                        end
                    end
                    --Already have an else error handler above so dont need below
                    --else M28Utilities.ErrorHandler('Unrecognised launcher type, UnitID='..(oLauncher.UnitId or 'nil')..'; wont consider launching a missile')
                end
                oLauncher[refbActiveMissileChecker] = false
            end
        end
    end
    M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerEnd)
end
