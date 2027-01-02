function ConsiderDodgingShot(oUnit, oWeapon)
    local bDebugMessages = false if M28Profiler.bGlobalDebugOverride == true then   bDebugMessages = true end
    local sFunctionRef = 'ConsiderDodgingShot'
    M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerStart)

    if not(ScenarioInfo.Options.M28DodgeMicro == 2) and not(EntityCategoryContains(M28UnitInfo.refCategoryLandScout, oUnit.UnitId)) then
        local oWeaponBP = oWeapon.Blueprint or oWeapon.bp
        if bDebugMessages == true then
            LOG(sFunctionRef..': Just fired, oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; Unit combat range='..(oUnit[M28UnitInfo.refiCombatRange] or 'nil')..'; oWeaponBP.RangeCategory='..(oWeaponBP.RangeCategory or 'nil'))
            if oWeapon.GetCurrentTarget then
                LOG(sFunctionRef..': Is current target valid='..tostring(M28UnitInfo.IsUnitValid(oWeapon:GetCurrentTarget()))..'; Weapon category='..(oWeaponBP.WeaponCategory or 'nil')..'; ManualFire='..tostring(oWeaponBP.ManualFire or false))
                if not(M28UnitInfo.IsUnitValid(oWeapon:GetCurrentTarget())) then
                    LOG(sFunctionRef..': Invalid target, will do reprs of it:'..reprs(oWeapon:GetCurrentTarget())..' will also draw black square around the weapon target position which is '..repru(oWeapon:GetCurrentTargetPos()))
                    local tCurTargetPos = oWeapon:GetCurrentTargetPos()
                    if M28Utilities.IsTableEmpty(tCurTargetPos) == false then
                        M28Utilities.DrawLocation(tCurTargetPos, nil, 3, 200)
                    end
                else
                    LOG(sFunctionRef..': Valid target='..oWeapon:GetCurrentTarget().UnitId..M28UnitInfo.GetUnitLifetimeCount(oWeapon:GetCurrentTarget()))
                end
            else
                LOG(sFunctionRef..': Dont have a current target for this weapon')
            end
        end
        --Direct fire, t1 mobile arti, t2 mobile missile launchers, Cruiser missiles, and experimental land
        if oWeapon.GetCurrentTarget and (oWeaponBP.WeaponCategory == 'Direct Fire' or oWeaponBP.WeaponCategory == 'Direct Fire Naval' or oWeaponBP.WeaponCategory == 'Direct Fire Experimental' or (oWeaponBP.WeaponCategory == 'Artillery' and EntityCategoryContains(categories.TECH1, oUnit.UnitId)) or (oWeaponBP.WeaponCategory == 'Missile' and oWeaponBP.MaxRadius <= 80) or (not(M28Utilities.bFAFActive) and (oUnit[M28UnitInfo.refiCombatRange] or 0) > 0 and (oWeaponBP.RangeCategory == 'UWRC_IndirectFire' or oWeaponBP.RangeCategory == 'UWRC_DirectFire'))) or (oWeaponBP.WeaponCategory == 'Indirect Fire' and oWeaponBP.MuzzleVelocity <= 25) or (oWeaponBP.WeaponCategory == 'Missile' and not(oWeaponBP.ManualFire)) then
            if bDebugMessages == true then LOG(sFunctionRef..': Have a valid weapon category, will see if have targets to consider dodging') end
            local oWeaponTarget
            local iRadiusSize = math.min(5, 1 + math.max(oWeaponBP.DamageRadius + 0.5 + 7 * (oWeaponBP.FiringRandomness or 0), 1))
            local tWeaponTarget
            if oWeapon.GetCurrentTarget and not(oWeapon:BeenDestroyed()) then oWeaponTarget = oWeapon:GetCurrentTarget() end
            local bConsiderUnitsInArea = false
            if not(M28UnitInfo.IsUnitValid(oWeaponTarget)) or EntityCategoryContains(categories.NAVAL * categories.MOBILE, oWeaponTarget.UnitId) or ((oWeaponBP.DamageRadius or 0) >= 1 and ((oWeaponBP.FiringTolerance or 0) >= 0.5 or oWeapon.WeaponCategory == 'Artillery')) then bConsiderUnitsInArea = true end

            local tUnitsToConsiderDodgeFor = {}

            local function ConsiderAddingUnitToTable(oCurUnit, bIncludeBusyUnits)
                if bDebugMessages == true then LOG(sFunctionRef..': Considering if we should add oCurUnit='..oCurUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oCurUnit)..'; Brain='..oCurUnit:GetAIBrain().Nickname..'; Unit state='..M28UnitInfo.GetUnitState(oCurUnit)..'; Special micro active='..tostring(oCurUnit[M28UnitInfo.refbSpecialMicroActive] or false)..'; Time='..GetGameTimeSeconds()..'; refiGameTimeToResetMicroActive='..(oCurUnit[M28UnitInfo.refiGameTimeToResetMicroActive] or 'nil')) end
                local aiBrain = oCurUnit:GetAIBrain()
                --M28Easy - dont dodge unless damaged ACU dodging t1 arti fire
                if aiBrain.NemesisAI and aiBrain.M28AI and (not(aiBrain.M28Easy) or (oCurUnit[M28ACU.refbTreatingAsACU] and oCurUnit:GetHealthPercent() < 0.9 and EntityCategoryContains(M28UnitInfo.refCategoryIndirect * categories.TECH1, oUnit.UnitId))) and (not(aiBrain[refiMaxUnitsToDodgeMicroAtOnce]) or aiBrain[refiCurUnitsDodging] < aiBrain[refiMaxUnitsToDodgeMicroAtOnce]) and (bIncludeBusyUnits or (not(oCurUnit:IsUnitState('Upgrading')) and (not(oCurUnit[M28UnitInfo.refbSpecialMicroActive]) or oCurUnit[M28UnitInfo.refbLowerPriorityMicroActive]))) then
                    if EntityCategoryContains(categories.AIR + categories.STRUCTURE, oCurUnit.UnitId) then
                        --Do nothing
                    elseif EntityCategoryContains(categories.MOBILE, oCurUnit.UnitId) then
                        if oCurUnit:GetFractionComplete() == 1 and M28UnitInfo.IsUnitValid(oCurUnit) then
                            if not(oCurUnit[M28UnitInfo.refbEasyBrain]) then
                                --Engineers - dont dodge if almost done construction or dodging bomb and under fixed shield
                                if EntityCategoryContains(M28UnitInfo.refCategoryEngineer, oCurUnit.UnitId) and (oCurUnit:GetWorkProgress() >= 0.4 and (oCurUnit:GetWorkProgress() >= 0.95 or ((oWeaponBP.Damage or 100) <= 50 and (oCurUnit:GetWorkProgress() >= 0.8 or oCurUnit:GetFocusUnit().UnitId and EntityCategoryContains(categories.DEFENSE, oCurUnit:GetFocusUnit().UnitId))))) then
                                    if bDebugMessages == true then LOG(sFunctionRef..': Wont dodge shot as almost done with construction or low damaage shot and we are building defensive unit, work progress='..oCurUnit:GetWorkProgress()..'; Weapon damage='..(oWeaponBP.Damage or 'nil')) end
                                else
                                    if bDebugMessages == true then LOG(sFunctionRef..': Added unit to table of units to consider dodging for') end
                                    table.insert(tUnitsToConsiderDodgeFor, oCurUnit)
                                end
                            end
                        end
                    end
                end
            end
            local bIncludeBusyUnits = false
            if oWeaponBP.Damage >= 5000 then bIncludeBusyUnits = true end
            if not(bConsiderUnitsInArea) then
                --Is it a unit with a shield?
                if EntityCategoryContains(categories.SHIELD, oWeaponTarget.UnitId) then
                    --local iCurShield, iMaxShield = M28UnitInfo.GetCurrentAndMaximumShield(oWeaponTarget, true)
                    if not (oWeaponTarget.MyShield and oWeaponTarget.MyShield.GetHealth and oWeaponTarget.MyShield:GetHealth() > 0) then
                        ConsiderAddingUnitToTable(oWeaponTarget, bIncludeBusyUnits)
                    end
                else
                    ConsiderAddingUnitToTable(oWeaponTarget, bIncludeBusyUnits)
                end
                if bDebugMessages == true then LOG(sFunctionRef..': Dont want to consider units in area so will only consider oWeaponTarget') end

            else
                --Does the weapon have an aoe?
                if bDebugMessages == true then LOG(sFunctionRef..': oWeaponBP.DamageRadius='..(oWeaponBP.DamageRadius or 'nil')..'; will consider units in an area if it is an aoe attack, oWeaponTarget='..(oWeaponTarget.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oWeaponTarget) or 'nil')) end
                if (oWeaponBP.DamageRadius or 0) > 0.1 then
                    --Get all units in area
                    if oWeaponTarget then
                        tWeaponTarget = oWeaponTarget:GetPosition()
                        --Add to list of locations in the zone to avoid if its an M28 unit  and we arent getting close to unit cap and early-mid game
                        --Commented out as not sure it makes things better
                        --[[if oWeaponTarget:GetAIBrain().M28AI and GetGameTimeSeconds() <= 1800 and (oWeaponTarget:GetAIBrain()[M28Overseer.refiExpectedRemainingCap] or 0) >= 200 and tWeaponTarget[2] >= M28Map.iMapWaterHeight then
                            local tTargetLZData, tTargetLZTeamData = M28Map.GetLandOrWaterZoneData(tWeaponTarget, true, oWeaponTarget:GetAIBrain().M28Team)
                            local iExistingEntries = 0
                            if M28Utilities.IsTableEmpty(tTargetLZTeamData[M28Map.reftiLocationsToAvoid]) == false then
                                iExistingEntries = table.getn(tTargetLZTeamData[M28Map.reftiLocationsToAvoid])
                            else
                                tTargetLZTeamData[M28Map.reftiLocationsToAvoid] = {}
                            end
                            if bDebugMessages == true then LOG(sFunctionRef..': iExistingEntries in locations to avoid='..iExistingEntries..'; if <10 then will insert') end
                            if iExistingEntries < 10 then
                                local tTargetToAvoid = {tWeaponTarget[1], tWeaponTarget[2], tWeaponTarget[3]}
                                table.insert(tTargetLZTeamData[M28Map.reftiLocationsToAvoid], tTargetToAvoid)
                                ForkThread(DelayedRemovalOfTargetToAvoid, tTargetLZTeamData, tTargetToAvoid, 3)
                            end
                        end--]]
                    else
                        tWeaponTarget = oWeapon:GetCurrentTargetPos()
                    end

                    if M28Utilities.IsTableEmpty(tWeaponTarget) == false then
                        if bDebugMessages == true then LOG(sFunctionRef..': iRadiusSize='..iRadiusSize..'; based ond amage radius='..oWeaponBP.DamageRadius..'; and firing randomness='..(oWeaponBP.FiringRandomness or 'nil')..'; will draw weapon target')
                            M28Utilities.DrawLocation(tWeaponTarget, 1)
                        end
                        local tAllUnitsInArea = GetUnitsInRect(Rect(tWeaponTarget[1]-iRadiusSize, tWeaponTarget[3]-iRadiusSize, tWeaponTarget[1]+iRadiusSize, tWeaponTarget[3]+iRadiusSize))
                        if M28Utilities.IsTableEmpty(tAllUnitsInArea) == false then
                            --Do we have shield units in the area with at least 20% shield? Will assume shield covers all the units
                            local tShieldsInArea = EntityCategoryFilterDown(categories.SHIELD, tAllUnitsInArea)
                            local bUnderMobileShield = false
                            if M28Utilities.IsTableEmpty(tShieldsInArea) == false then
                                local iCurShield, iMaxShield
                                for iShield, oShield in tShieldsInArea do
                                    iCurShield, iMaxShield = M28UnitInfo.GetCurrentAndMaximumShield(oShield, true)
                                    if bDebugMessages == true then LOG(sFunctionRef..': oCurUnit='..oShield.UnitId..M28UnitInfo.GetUnitLifetimeCount(oShield)..'; iCurShield='..iCurShield..'; iMaxShield='..iMaxShield) end
                                    if (iCurShield or 0) > (iMaxShield or 0) * 0.2 then
                                        bUnderMobileShield = true
                                        if bDebugMessages == true then LOG(sFunctionRef..': Unit has at least 20% shield remaining so wont dodge') end
                                        break
                                    end
                                end
                            end
                            if not(bUnderMobileShield) then
                                for iNearbyUnit, oNearbyUnit in tAllUnitsInArea do
                                    --Exclude shields (note we also exclude shields that are directly targeted further above)
                                    if not oNearbyUnit:GetAIBrain().NemesisAI then
                                        -- Never inspect a bystander's shield to order a Nemesis dodge.
                                    elseif oNearbyUnit.MyShield and oNearbyUnit.MyShield.GetHealth and oNearbyUnit.MyShield:GetHealth() > 0 and (oNearbyUnit:GetBlueprint().Defense.Shield.ShieldSize or 0) > 1.5 then
                                        if bDebugMessages == true then LOG(sFunctionRef..': Mobile shield that is still active so wont try and dodge') end
                                    else
                                        ConsiderAddingUnitToTable(oNearbyUnit, bIncludeBusyUnits)
                                    end
                                end
                            end
                        end
                    end
                end
            end
            if bDebugMessages == true then LOG(sFunctionRef..': Is table of units to consider dodging empty='..tostring(M28Utilities.IsTableEmpty(tUnitsToConsiderDodgeFor))..'; Weapon damage='..oWeaponBP.Damage) end
            if M28Utilities.IsTableEmpty(tUnitsToConsiderDodgeFor) == false then
                local bOnlyDodgeIfNotMoving = false
                --Calculate time to impact
                local iDistToTarget = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oWeapon:GetCurrentTargetPos())
                local iMaxTimeToRun = 3
                if oWeaponBP.WeaponCategory == 'Artillery' or ((M28Utilities.bLoudModActive or M28Utilities.bQuietModActive) and oWeaponBP.BallisticArc == 'RULEUBA_HighArc') then
                    iDistToTarget = iDistToTarget + 15
                    iMaxTimeToRun = 0.8
                elseif oWeaponBP.WeaponCategory == 'Missile' or oWeaponBP.Label == 'MissileWeapon' or oWeaponBP.Label == 'MissileRack' then
                    iDistToTarget = iDistToTarget + 10
                    iMaxTimeToRun = 0.8
                    if tWeaponTarget and iRadiusSize then
                        bOnlyDodgeIfNotMoving = true
                    end
                end
                local iShotSpeed = oWeaponBP.MuzzleVelocity
                if (iShotSpeed or 0) > 0 then --laser is 0
                    local iTimeUntilImpact = iDistToTarget / iShotSpeed
                    local bCancelDodge = false
                    local iHoverMaxTimeToRun, iUnitSpeed

                    if iMaxTimeToRun < 1.1 then iHoverMaxTimeToRun = 1.1 end
                    if bDebugMessages == true then LOG(sFunctionRef..': Dist to target='..iDistToTarget..'; Shot speed='..iShotSpeed..'; iTimeUntilImpact='..iTimeUntilImpact..'; Is weapon target a bot='..tostring(EntityCategoryContains(M28UnitInfo.refCategoryLightAttackBot, (oWeaponTarget.UnitId or 'uel0001')))..'; bOnlyDodgeIfNotMoving='..tostring(bOnlyDodgeIfNotMoving)..'; tWeaponTarget='..repru(tWeaponTarget)..'; iRadiusSize='..(iRadiusSize or 'nil')..'; oWeaponBP.WeaponCategory='..(oWeaponBP.WeaponCategory or 'nil')..'; oWeaponBP.Label='..(oWeaponBP.Label or 'nil')..'; bOnlyDodgeIfNotMoving='..tostring(bOnlyDodgeIfNotMoving)) end
                    if iTimeUntilImpact > 0.8 or (oWeaponTarget and EntityCategoryContains(M28UnitInfo.refCategoryLightAttackBot, oWeaponTarget.UnitId) and iTimeUntilImpact >= 0.2) then
                        for iTarget, oTarget in tUnitsToConsiderDodgeFor do
                            bCancelDodge = false
                            if bDebugMessages == true then LOG(sFunctionRef..': oTarget='..oTarget.UnitId..M28UnitInfo.GetUnitLifetimeCount(oTarget)..'; Weapon damage='..oWeaponBP.Damage..'; Target health='..oTarget:GetHealth()..'; Time since last weapon event='..GetGameTimeSeconds() -  (oTarget[M28UnitInfo.refiLastWeaponEvent] or 0)..'; Unit speed='..M28UnitInfo.GetUnitSpeed(oTarget)) end
                            --Does the shot do enough damage that we want to try and dodge it? (experimentals - consider high damage shots like ythotha ball)
                            if ((oTarget[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oTarget)) < 12500 or oWeaponBP.Damage >= 3000) and (oWeaponBP.Damage / oTarget:GetHealth() >= 0.01 or (EntityCategoryContains(categories.COMMAND, oTarget.UnitId) and ((oWeaponBP.WeaponCategory == 'Artillery' and EntityCategoryContains(categories.INDIRECTFIRE - categories.TECH3, oUnit.UnitId) and (oWeaponBP.Damage / oTarget:GetHealth() >= 0.0035)) or (oWeaponBP.WeaponCategory == 'Missile' and EntityCategoryContains(categories.INDIRECTFIRE - categories.TECH3, oUnit.UnitId) and (oWeaponBP.Damage / oTarget:GetHealth() >= 0.006))))) then
                                --Dont dodge if Sera destroyer that has recently fired, as it reduces its DPS massively - we set it as low priority micro when its main weapon fires, so check for this
                                if bOnlyDodgeIfNotMoving then
                                    local tFirstOrder = oTarget[M28Orders.reftiLastOrders][1]
                                    if bDebugMessages == true then LOG(sFunctionRef..': Only want to dodge if we are moving and will be far away from the waepon target, order type='..(tFirstOrder[M28Orders.subrefiOrderType] or 'nil')..'; Dist from weapon target='..M28Utilities.GetDistanceBetweenPositions(tWeaponTarget, oTarget:GetPosition())..'; iRadiusSize='..iRadiusSize) end
                                    if tFirstOrder[M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueMove and M28Utilities.GetDistanceBetweenPositions(tWeaponTarget, tFirstOrder[M28Orders.subreftOrderPosition]) > 2 + iRadiusSize then
                                        bCancelDodge = true
                                        if bDebugMessages == true then LOG(sFunctionRef..': Dodging missile - we are already planning on moving away from the missile') end
                                    else
                                        iUnitSpeed = M28UnitInfo.GetUnitSpeed(oTarget)
                                        if iUnitSpeed > 1 then --if slower then might be slowing to a stop? or have just recently stopped and so be likely to stop again soon?
                                            local tExpectedPositionToMoveTo = M28Utilities.MoveInDirection(oTarget:GetPosition(), M28UnitInfo.GetUnitFacingAngle(oTarget), iUnitSpeed * iTimeUntilImpact, true, false, true)
                                            if bDebugMessages == true then LOG(sFunctionRef..': Will still dodge if are moving even if dont have move order, Hover label of tExpectedPositionToMoveTo='..(NavUtils.GetLabel(M28Map.refPathingTypeHover, oTarget:GetPosition()) or 'nil')..'; Hover label of cur unit position='..(NavUtils.GetLabel(M28Map.refPathingTypeHover, tExpectedPositionToMoveTo) or 'nil')) end
                                            if tExpectedPositionToMoveTo and NavUtils.GetLabel(M28Map.refPathingTypeHover, oTarget:GetPosition()) == NavUtils.GetLabel(M28Map.refPathingTypeHover, tExpectedPositionToMoveTo) and M28Utilities.GetDistanceBetweenPositions(tWeaponTarget, tExpectedPositionToMoveTo) > 3 + iRadiusSize then
                                                if bDebugMessages == true then LOG(sFunctionRef..': Expect we will have moved away from the missile so cancelling dodge') end
                                                bCancelDodge = true
                                            end
                                        end
                                    end
                                end
                                if (oTarget.UnitId == 'xss0201' or oTarget.UnitId == 'xes0307') and not(bCancelDodge) and oTarget[M28UnitInfo.refiLastWeaponEvent] and oTarget[M28UnitInfo.refbSpecialMicroActive] and GetGameTimeSeconds() -  oTarget[M28UnitInfo.refiLastWeaponEvent] < 1 then
                                    bCancelDodge = true
                                    if bDebugMessages == true then LOG(sFunctionRef..': Wont dodge for sera destroyer as it has recently fired, but if time to impact is a while want to consider dodging in a moment, iTimeUntilImpact='..iTimeUntilImpact) end
                                    --Dont bother dodging if missile attack and we are moving away from it
                                    if iTimeUntilImpact >= 2.5 and not(M28UnitInfo.IsUnitUnderwater(oTarget)) then
                                        --          ConsiderDelayedMissileDodge(oTarget, oLauncher, oWeapon, iTimeToDodge,                                              iTimeToWaitInSeconds, iDistanceFromOrigPositionToDodge)
                                        ForkThread(ConsiderDelayedMissileDodge, oTarget, oUnit,                     oWeapon, math.max(1, math.min(2, iTimeUntilImpact - 1.6)), 1 - math.max(0.5, GetGameTimeSeconds() - oTarget[M28UnitInfo.refiLastWeaponEvent] or 0), (oWeaponBP.DamageRadius or 0) + 2)
                                    end
                                end
                                if not(bCancelDodge) then
                                    --Do we think we can dodge the shot?
                                    --If we are a large unit then only dodge if will be a while for the shot to hit
                                    local oBP = oTarget:GetBlueprint()
                                    if not(oBP.SizeX) then oBP = __blueprints[oTarget.UnitId] end
                                    local iAverageSize = (oBP.SizeX + oBP.SizeZ) * 0.5
                                    local iExpectedTimeWanted = math.min(2.5, 0.4 + iAverageSize * 1.5 / oBP.Physics.MaxSpeed)
                                    if bDebugMessages == true then LOG(sFunctionRef..': iAverageSize='..iAverageSize..'; Is unit underwater='..tostring(M28UnitInfo.IsUnitUnderwater(oTarget))..'; SizeY='..oBP.SizeY..'; Terrain height='..GetTerrainHeight(oTarget:GetPosition()[1], oTarget:GetPosition()[3])..'; Surface height='..GetSurfaceHeight(oTarget:GetPosition()[1], oTarget:GetPosition()[3])..'; water height='..M28Map.iMapWaterHeight..'; aoe='..(oWeaponBP.DamageRadius or 'nil')..'; oTarget max speed='..oBP.Physics.MaxSpeed..'; iTimeUntilImpact='..iTimeUntilImpact..'; iExpectedTimeWanted='..iExpectedTimeWanted..'; speed of oTarget='..M28UnitInfo.GetUnitSpeed(oTarget)) end
                                    if iAverageSize < 0.89 or ((iTimeUntilImpact >= 2 or not(EntityCategoryContains(categories.EXPERIMENTAL, oUnit.UnitId)) and (iTimeUntilImpact > iExpectedTimeWanted) or (oTarget and iTimeUntilImpact >= 1.2 and oWeaponBP.Damage >= 300 and iTimeUntilImpact + 0.3 > iExpectedTimeWanted and oBP.Physics.MaxSpeed >= 4 and M28UnitInfo.GetUnitSpeed(oTarget) >= 2.5))) then
                                        --Are we not underwater?
                                        if not(M28UnitInfo.IsUnitUnderwater(oTarget)) then
                                            --If dealing with an ACU then drastically reduce the dodge time so we can overcharge if we havent recently and have enemies in range and enough power
                                            if EntityCategoryContains(categories.COMMAND, oTarget.UnitId) then
                                                if oTarget:IsUnitState('Teleporting') or (oTarget:IsUnitState('Upgrading') and M28UnitInfo.GetUnitHealthPercent(oTarget) >= 0.9 - oTarget:GetWorkProgress()) then
                                                    --Dont cancel upgrade/teleport
                                                    bCancelDodge = true
                                                    --Dont have ACU dodge missiles if it is retreating (since missiles arent homing)
                                                elseif oTarget:IsUnitState('Moving') and GetGameTimeSeconds() - (oTarget[M28ACU.refiTimeLastWantedToRun] or 0) <= 2 and oWeaponBP.WeaponCategory == 'Missile' and EntityCategoryContains(categories.INDIRECTFIRE - categories.STRUCTURE, oUnit.UnitId) and oTarget[M28Orders.reftiLastOrders][oTarget[M28Orders.refiOrderCount]][M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueMove and M28Utilities.GetDistanceBetweenPositions(oTarget[M28Orders.reftiLastOrders][oTarget[M28Orders.refiOrderCount]][M28Orders.subreftOrderPosition], oTarget:GetPosition()) >= 5 then
                                                    bCancelDodge = true
                                                elseif M28Conditions.CanUnitUseOvercharge(oTarget:GetAIBrain(), oTarget) and (GetGameTimeSeconds() - (oTarget[M28UnitInfo.refiTimeOfLastOverchargeShot] or 0)) > 5 then
                                                    --If we have units we can hit then cancel
                                                    if oTarget:GetHealth() >= 5000 and (GetGameTimeSeconds() - (oTarget[M28UnitInfo.refiLastWeaponEvent] or 0) <= 2 or M28Utilities.IsTableEmpty(oTarget:GetAIBrain():GetUnitsAroundPoint(M28UnitInfo.refCategoryLandCombat, oTarget:GetPosition(), oTarget[M28UnitInfo.refiDFRange], 'Enemy')) == false) then
                                                        bCancelDodge = true
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Will cancel dodge as we can overcharge instead, time since last overcharge='..(GetGameTimeSeconds() - (oTarget[M28UnitInfo.refiTimeOfLastOverchargeShot] or 0))..'; Brain energy stored='..oTarget:GetAIBrain():GetEconomyStored('ENERGY')) end
                                                    else
                                                        local iPlateau, iLandZone = M28Map.GetPlateauAndLandZoneReferenceFromPosition(oUnit:GetPosition(), true, oUnit)
                                                        local tLZTeamData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iLandZone][M28Map.subrefLZTeamData][oUnit:GetAIBrain().M28Team]
                                                        if tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] >= 200 then
                                                            if bDebugMessages == true then LOG(sFunctionRef..': Reducing dodge time drastically as have ACU that can overcharge enemies in range but it also wants to dodge a shot; will cancel if damage is very low that are dodging. oWeaponBP.Damage='..oWeaponBP.Damage) end
                                                            if oWeaponBP.Damage <= 100 then
                                                                bCancelDodge = true
                                                            else
                                                                iMaxTimeToRun = math.min(0.8, iMaxTimeToRun) --(M27 uses 0.9; if set too low then ACU may not actually move)
                                                            end
                                                        end
                                                    end
                                                end
                                            elseif EntityCategoryContains(categories.EXPERIMENTAL, oTarget.UnitId) then
                                                --If we are a GC, Monkey or Ythotha that has an enemy experimental nearby but not in range, then cancel dodging as want to get in range to be able to  fire
                                                local oTargetBP = oTarget:GetBlueprint()
                                                if not(oTargetBP.SizeX) then oTargetBP = __blueprints[oTarget.UnitId] end
                                                if bDebugMessages == true then LOG(sFunctionRef..': Deciding if experimental wants to dodge shot, iDistToTarget='..iDistToTarget..'; Damage='..oWeaponBP.Damage..'; Experimental size='..math.max(oTargetBP.SizeX, oTargetBP.SizeZ)..'; Time since last weapon event='..GetGameTimeSeconds() - (oTarget[M28UnitInfo.refiLastWeaponEvent] or 0)) end
                                                --Dont dodge at all if we have fired recently and the damage isn't massive
                                                if GetGameTimeSeconds() - (oTarget[M28UnitInfo.refiLastWeaponEvent] or 0) <= 5 and oWeaponBP.Damage <= 4000 then
                                                    bCancelDodge = true
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Target is an experimental that has fired recently and the damage isnt massive so we dont want to dodge, weapon damage='..(oWeaponBP.Damage or 'nil')) end
                                                elseif iDistToTarget <= 90 and math.max(oTargetBP.SizeX, oTargetBP.SizeZ) >= 7 and (GetGameTimeSeconds() - (oTarget[M28UnitInfo.refiLastWeaponEvent] or 0) <= 20 or oWeaponBP.Damage <= 4000) then --megalith and fatboy
                                                    bCancelDodge = true
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Megalith or fatboy in size so wont dodge shot') end
                                                else
                                                    local orders = oTarget[M28Orders.reftiLastOrders]
                                                    local tLastOrder = orders and orders[oTarget[M28Orders.refiOrderCount]]
                                                    if tLastOrder and tLastOrder[M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueAttack and M28UnitInfo.IsUnitValid(tLastOrder[M28Orders.subrefoOrderUnitTarget]) and EntityCategoryContains(M28UnitInfo.refCategoryLandExperimental + categories.COMMAND, tLastOrder[M28Orders.subrefoOrderUnitTarget].UnitId) and (not(EntityCategoryContains(M28UnitInfo.refCategoryYthotha, tLastOrder[M28Orders.subrefoOrderUnitTarget].UnitId)) or oWeaponBP.Damage <= 4000) then
                                                        bCancelDodge = true
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Target '..oTarget.UnitId..M28UnitInfo.GetUnitLifetimeCount(oTarget)..' was trying to attack an enemy exp or ACU, targets target='..tLastOrder[M28Orders.subrefoOrderUnitTarget].UnitId..M28UnitInfo.GetUnitLifetimeCount(tLastOrder[M28Orders.subrefoOrderUnitTarget])..'; so will cancel dodge') end
                                                    end
                                                end
                                                if not(bCancelDodge) and not(oUnit[M28UnitInfo.refbCanKite]) then
                                                    --Special case - if dealing with say a GC that is trying to dodge a shot from a ythotha, then get its facing to that unit, and dont dodge if angle dif is so large that it would likely cause it to stop firing at the unit if it was to dodge
                                                    if oTarget.UnitId == 'ual0401' and oUnit.UnitId and M28Utilities.GetDistanceBetweenPositions(oTarget:GetPosition(), oUnit:GetPosition()) <= oTarget[M28UnitInfo.refiDFRange] then
                                                        local iCurFacingAngle = M28UnitInfo.GetUnitFacingAngle(oTarget)
                                                        local iAngleToAttacker = M28Utilities.GetAngleFromAToB(oTarget:GetPosition(), oUnit:GetPosition())
                                                        local iAngleDif = M28Utilities.GetAngleDifference(iCurFacingAngle, iAngleToAttacker)
                                                        if iAngleDif > 15 then bCancelDodge = true end
                                                        if bDebugMessages == true then LOG(sFunctionRef..'; Considering whether to abort dodge, iAngleDif='..iAngleDif..'; bCancelDodge='..tostring(bCancelDodge)) end
                                                    end
                                                end
                                            end

                                            if not(bCancelDodge) then
                                                iMaxTimeToRun = math.min(2.5, iMaxTimeToRun)
                                                if bDebugMessages == true then LOG(sFunctionRef..': Will try to dodge shot. iTimeUntilImpact='..iTimeUntilImpact..'; iMaxTimeToRun='..iMaxTimeToRun..'; iAverageSize='..iAverageSize) end
                                                if iHoverMaxTimeToRun and EntityCategoryContains(categories.HOVER, oTarget.UnitId) then
                                                    DodgeShot(oTarget, oUnit, oWeapon, math.min(math.max(0.95, iTimeUntilImpact), iHoverMaxTimeToRun))
                                                elseif iAverageSize < 1 and iTimeUntilImpact <= 1.1 and oBP.Physics.MaxSpeed >= 3 and oBP.Physics.MaxAcceleration >= 3 and not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher, oTarget.UnitId)) then
                                                    AltDodgeShot(oTarget, oUnit, oWeapon, math.min(iTimeUntilImpact, iMaxTimeToRun))
                                                else
                                                    DodgeShot(oTarget, oUnit, oWeapon, math.min(iTimeUntilImpact, iMaxTimeToRun))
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
    end
    M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerEnd)
end
