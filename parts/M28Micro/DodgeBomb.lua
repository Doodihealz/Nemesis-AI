function DodgeBomb(oBomber, oWeapon, projectile)
    local bDebugMessages = false if M28Profiler.bGlobalDebugOverride == true then   bDebugMessages = true end
    local sFunctionRef = 'DodgeBombsFiredByUnit'
    M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerStart)

    -- Dodge orders may yield. The plane can be destroyed before the
    -- next target is checked, so retain only its army and team.
    if not oBomber or oBomber.Dead or oBomber:BeenDestroyed() then
        M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerEnd)
        return
    end
    local source = oBomber:GetAIBrain()
    local bomberTeam = source.M28Team
    local tBombTarget = GetBombTarget(oWeapon, projectile)
    if bDebugMessages == true then LOG(sFunctionRef..': Start fo code for bomber '..oBomber.UnitId..M28UnitInfo.GetUnitLifetimeCount(oBomber)..'; is tBombTarget nil='..tostring(tBombTarget == nil)..'; Time='..GetGameTimeSeconds()) end
    --LOUD - recall Sprouto saying that bombs home in on target, so dont try and dodge
    if tBombTarget and type(tBombTarget) ~= "number" and not(M28Utilities.bLoudModActive) then
        if bDebugMessages == true then LOG(sFunctionRef..': bomb fired by oBomber='..oBomber.UnitId..M28UnitInfo.GetUnitLifetimeCount(oBomber)..'; Dist to target from bomber='..M28Utilities.GetDistanceBetweenPositions(oBomber:GetPosition(), tBombTarget)..'; Bomber speed='..M28UnitInfo.GetUnitSpeed(oBomber)) end
        oBomber[M28UnitInfo.refiLastDodgeBombEvent] = GetGameTimeSeconds()
        local iBombSize = 2.5
        if oWeapon.GetBlueprint then iBombSize = math.max(iBombSize, (oWeapon:GetBlueprint().DamageRadius or iBombSize)) end
        local iTimeToRun = 2.4 --T1, was 1.75 for v83 and earlier but it turned out to not be long enough for a t1 engi to dodge a t1 bomber
        if iBombSize > 2.5 then iTimeToRun = math.min(2.9, iTimeToRun + (iBombSize - 2.5) * 0.5) end --increased the min to 2.9 as of v84
        if EntityCategoryContains(categories.TECH2, oBomber.UnitId) then
            iBombSize = 3
            iTimeToRun = 2.4 --1.95 for v83 and earlier
            if iBombSize > 3 then iTimeToRun = math.min(2.9, iTimeToRun + (iBombSize - 3) * 0.5) end --increased the min to 2.9 as of v84
        elseif EntityCategoryContains(categories.TECH3, oBomber.UnitId) then
            iTimeToRun = 2.5
            --Consider recording for special asf suicide logic
            if bDebugMessages == true then LOG(sFunctionRef..': Will consider logic for suiciding into strat bomber') end
            ForkThread(M28Air.ConsiderRecordingStratBomberToSuicideInto, oBomber)
        end --Some t2 bombers do damage in a spread (cybran, uef)
        --local iTimeToRun = math.min(7, iBombSize + 1)
        local iRadiusSize = iBombSize + 2.5 --was +1 for v83 and earlier, but found if an engi was running towards the bomb target already it wouldn't get picked up and would die

        local iBomberArmyIndex = source:GetArmyIndex()

        if bDebugMessages == true then
            LOG(sFunctionRef..': oBomber='..oBomber.UnitId..M28UnitInfo.GetUnitLifetimeCount(oBomber)..'; Bomber position='..repru(oBomber:GetPosition())..'; tBombTarget='..repru(tBombTarget)..'; Dist between position and target='..M28Utilities.GetDistanceBetweenPositions(oBomber:GetPosition(), tBombTarget)..'; Angle='..M28Utilities.GetAngleFromAToB(oBomber:GetPosition(), tBombTarget)..'; Bomber facing direction='..M28UnitInfo.GetUnitFacingAngle(oBomber)..'; will draw bomb target in black')
            M28Utilities.DrawLocation(tBombTarget, 3, 20)
        end --black ring around target

        local tAllUnitsInArea = GetUnitsInRect(Rect(tBombTarget[1]-iRadiusSize, tBombTarget[3]-iRadiusSize, tBombTarget[1]+iRadiusSize, tBombTarget[3]+iRadiusSize))
        local bDontCheckIfFriendlyGunships = true
        if bDebugMessages == true then LOG(sFunctionRef..': Is table of units in rectangle around bomb radius empty='..tostring(M28Utilities.IsTableEmpty(tAllUnitsInArea))) end
        if M28Utilities.IsTableEmpty(tAllUnitsInArea) == false then
            local tMobileLandAndGunshipsInArea
            if iBombSize <= 9 then tMobileLandAndGunshipsInArea = EntityCategoryFilterDown(M28UnitInfo.refCategoryMobileLand - categories.EXPERIMENTAL, tAllUnitsInArea)
            else
                if EntityCategoryContains(categories.EXPERIMENTAL, oBomber.UnitId) then
                    tMobileLandAndGunshipsInArea = EntityCategoryFilterDown(M28UnitInfo.refCategoryGunship, tAllUnitsInArea)
                    bDontCheckIfFriendlyGunships = false --we get friendly gunships to split up via separate logic
                    iTimeToRun = math.max(iTimeToRun + 1.5, 5.5) --v68 - increased time from iTimeToRun, 3.5 due to issue with ahwassa bomb damage being spread over time
                    table.insert(M28Air.tiRecentExpBomberTargets, {tBombTarget[1], tBombTarget[2], tBombTarget[3]}) --NOTE: GetTimeForExpBomberToTurnToRally assumes this is updated here (i.e. called via fork thread so this code runs after GetTimeForExpBomberToTurnToRally)
                    ForkThread(M28Air.RemoveFirstExpBomberTarget, 10)
                    --also track last target
                    --oBomber[M28Air.refiExpLastBombTarget] = {tBombTarget[1], tBombTarget[2], tBombTarget[3]}
                else
                    tMobileLandAndGunshipsInArea = EntityCategoryFilterDown(M28UnitInfo.refCategoryMobileLand - categories.EXPERIMENTAL + M28UnitInfo.refCategoryGunship, tAllUnitsInArea)
                end
                if bDebugMessages == true then LOG(sFunctionRef..': Are including gunships in the category of unit to consider dodging') end
            end
            if bDebugMessages == true then LOG(sFunctionRef..': Is table of mobile land units in rectangle around bomb radius empty='..tostring(M28Utilities.IsTableEmpty(tMobileLandAndGunshipsInArea))) end
            if M28Utilities.IsTableEmpty(tMobileLandAndGunshipsInArea) == false then
                local oCurBrain
                local tNearbyFixedShields
                local function AreUnderFixedShield(oUnitConsidering)
                    if not(tNearbyFixedShields) and not(oUnitConsidering:GetAIBrain().M28Team == bomberTeam) then
                        tNearbyFixedShields = {}
                        local iTargetPlateauOrZero, iTargetLandOrWaterZone = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(oUnitConsidering:GetPosition())
                        if (iTargetPlateauOrZero or 0) > 0 then
                            local tTargetLZData = M28Map.tAllPlateaus[iTargetPlateauOrZero][M28Map.subrefPlateauLandZones][iTargetLandOrWaterZone]
                            local tTargetLZTeamData = tTargetLZData[M28Map.subrefLZTeamData][oUnitConsidering:GetAIBrain().M28Team]
                            if tTargetLZTeamData and (tTargetLZTeamData[M28Map.subrefLZSValue] or 0) >= 250 then
                                tNearbyFixedShields = EntityCategoryFilterDown(M28UnitInfo.refCategoryFixedShield, tTargetLZTeamData[M28Map.subreftoLZOrWZAlliedUnits])
                            end
                        end
                    end
                    if tNearbyFixedShields and tNearbyFixedShields[1] then
                        for iShield, oShield in tNearbyFixedShields do
                            if not(oShield.Dead) and not oShield:BeenDestroyed() and oShield.MyShield and oShield:GetFractionComplete() == 1 and oShield.MyShield.GetHealth and oShield.MyShield:GetHealth() > 0 then
                                if M28Utilities.GetDistanceBetweenPositions(oShield:GetPosition(), oUnitConsidering:GetPosition()) < (oShield:GetBlueprint().Defense.Shield.ShieldSize or 10) * 0.5 - 1 then
                                    return true
                                end
                            end
                        end
                    end
                    return false
                end
                for iUnit, oUnit in tMobileLandAndGunshipsInArea do
                    if not(oUnit.Dead) and not oUnit:BeenDestroyed() and oUnit.GetUnitId and oUnit.GetPosition and oUnit.GetAIBrain then
                        if bDebugMessages == true then LOG(sFunctionRef..': Considering unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; Does unit already have micro active='..tostring((oUnit[M28UnitInfo.refbSpecialMicroActive] or false))..'; refbLowerPriorityMicroActive='..tostring(oUnit[M28UnitInfo.refbLowerPriorityMicroActive] or false)..'; iTimeToRun='..iTimeToRun..'; AreUnderFixedShield='..tostring(AreUnderFixedShield(oUnit) or false)) end
                        oCurBrain = oUnit:GetAIBrain()
                        if oCurBrain.M28AI and not(oCurBrain.M28IsDefeated) and not(oCurBrain:IsDefeated()) and IsEnemy(oCurBrain:GetArmyIndex(), iBomberArmyIndex) then
                            if not(oUnit[M28UnitInfo.refbEasyBrain]) then
                                --ACU specific
                                if EntityCategoryContains(categories.COMMAND, oUnit.UnitId) then
                                    local aiBrain = oCurBrain
                                    --If ACU is upgrading might not want to cancel
                                    local bDontTryAndDodge = false
                                    if oUnit:IsUnitState('Upgrading') then
                                        --Are we facing a T1 bomb?
                                        if EntityCategoryContains(categories.TECH1, oBomber.UnitId) then
                                            bDontTryAndDodge = true
                                        else
                                            --Facing T2+ bomb, so greater risk if we dont try and dodge; dont dodge if are almost complete
                                            if oUnit:GetWorkProgress() >= 0.9 then
                                                bDontTryAndDodge = true
                                            else
                                                --Is it a T2 bomber, and there arent many bombers nearby?
                                                if EntityCategoryContains(categories.TECH2, oBomber.UnitId) then
                                                    local tNearbyBombers = aiBrain:GetUnitsAroundPoint(M28UnitInfo.refCategoryBomber + M28UnitInfo.refCategoryGunship - categories.TECH1, oUnit:GetPosition(), 100, 'Enemy')
                                                    if M28Utilities.IsTableEmpty(tNearbyBombers) == true then
                                                        bDontTryAndDodge = true
                                                    else
                                                        local iEnemyBomberCount = 0
                                                        for iEnemy, oEnemy in tNearbyBombers do
                                                            if M28UnitInfo.IsUnitValid(oEnemy) then
                                                                iEnemyBomberCount = iEnemyBomberCount + 1
                                                                if iEnemyBomberCount >= 4 then break end
                                                            end
                                                        end
                                                        if iEnemyBomberCount < 4 then bDontTryAndDodge = true end
                                                    end
                                                end
                                            end
                                        end
                                    elseif oUnit:IsUnitState('Teleporting') then
                                        bDontTryAndDodge = true
                                    end
                                    if bDebugMessages == true then LOG(sFunctionRef..': bDontTryAndDodge after checking if upgrading='..tostring(bDontTryAndDodge)) end
                                    if not(bDontTryAndDodge) then
                                        --Is there a significant enemy land threat and we are against a T1 bomber?
                                        local iPlateau, iLandZone = M28Map.GetPlateauAndLandZoneReferenceFromPosition(oUnit:GetPosition(), true, oUnit)
                                        if iLandZone > 0 and EntityCategoryContains(categories.TECH1, oBomber.UnitId) and M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iLandZone][M28Map.subrefLZTeamData][aiBrain.M28Team][M28Map.subrefTThreatEnemyCombatTotal] * 1.2 > math.min(300, M28UnitInfo.GetCombatThreatRating({ oUnit }, false, false, false, false, false, false, false)) then
                                            bDontTryAndDodge = true
                                        end
                                    end

                                    if not(bDontTryAndDodge) then
                                        if oUnit[M28UnitInfo.refbSpecialMicroActive] and not(EntityCategoryContains(categories.AIR, oUnit.UnitId)) and not(oUnit[M28UnitInfo.refbLowerPriorityMicroActive]) then
                                            if bDebugMessages == true then LOG(sFunctionRef..': Will move in a circle as micro is already active') end
                                            MoveInCircleTemporarily(oUnit, iTimeToRun)
                                        else
                                            if bDebugMessages == true then LOG(sFunctionRef..': Will move away from bomb target temporarily') end
                                            MoveAwayFromTargetTemporarily(oUnit, iTimeToRun, tBombTarget)
                                            oUnit[M28UnitInfo.refiGameTimeMicroStarted] = GetGameTimeSeconds()
                                        end
                                    end

                                else
                                    --If we are already in the process of dodging then dont try dodging some more, unless our micro is about to expire
                                    if oUnit[M28UnitInfo.refbSpecialMicroActive] and not(oUnit[M28UnitInfo.refbLowerPriorityMicroActive]) and (oUnit[M28UnitInfo.refiGameTimeToResetMicroActive] or 0) - GetGameTimeSeconds() > 0.5 then
                                        if bDebugMessages == true then LOG(sFunctionRef..': Unit has recently tried dodging so dont want to give it another dodge order as it might end up not moving') end
                                    else
                                        --Are we a mobile shield that isn't on the same team as the bomber? If so, then dont worry about dodging
                                        if not(EntityCategoryContains(M28UnitInfo.refCategoryMobileLandShield, oUnit.UnitId)) or not oUnit.MyShield or not(oUnit.MyShield.GetHealth) or oUnit.MyShield:GetHealth() == 0 or not(oUnit.MyShield.Enabled) or oUnit.MyShield.DepletedByEnergy then
                                            if bDontCheckIfFriendlyGunships or not(EntityCategoryContains(M28UnitInfo.refCategoryGunship, oUnit.UnitId)) or not(oUnit:GetAIBrain().M28Team == bomberTeam) then
                                                if not(EntityCategoryContains(M28UnitInfo.refCategoryEngineer, oUnit.UnitId)) or (oUnit:GetWorkProgress() or 0) == 0 or not(AreUnderFixedShield(oUnit)) then
                                                    if bDebugMessages == true then LOG(sFunctionRef..': about to call moveawayfromtargettemporarily') end
                                                    MoveAwayFromTargetTemporarily(oUnit, iTimeToRun, tBombTarget)
                                                    oUnit[M28UnitInfo.refiGameTimeMicroStarted] = GetGameTimeSeconds()
                                                end
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    else
        if bDebugMessages == true then LOG(sFunctionRef..': tBombTarget is nil or are in LOUD') end
    end
    M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerEnd)
end
