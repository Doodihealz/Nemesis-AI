local standardNovaxTarget = GetNovaxTarget

function GetNovaxTarget(aiBrain, oNovax)
    local bDebugMessages = false if M28Profiler.bGlobalDebugOverride == true then   bDebugMessages = true end
    local sFunctionRef = 'GetNovaxTarget'
    M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerStart)



    local Experimental = import('/mods/nemesis-ai/lua/AI/NemesisExperimental.lua')
    if not Experimental.Allowed(aiBrain, M28Team, M28Map, M28Overseer) then
        return standardNovaxTarget(aiBrain, oNovax)
    end
    local function Known(unit)
        return M28UnitInfo.IsUnitValid(unit) and Experimental.Seen(aiBrain, unit)
    end
    local function Contacts(units)
        local result = {}
        for _, unit in units or {} do
            if Known(unit) then table.insert(result, unit) end
        end
        return result
    end
    local function Search(category, position, radius, alliance)
        local units = aiBrain:GetUnitsAroundPoint(category, position, radius, alliance)
        return alliance == 'Enemy' and Contacts(units) or units
    end

    local oTarget
    local iTeam = aiBrain.M28Team
    local iStartPlateauOrZero, iStartLandOrWaterZone = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(oNovax:GetPosition())
    if not iStartPlateauOrZero or not iStartLandOrWaterZone or iStartLandOrWaterZone <= 0 then return end
    local tStartLZOrWZData
    local tStartLZOrWZTeamData
    if iStartPlateauOrZero == 0 then
        tStartLZOrWZData = M28Map.tPondDetails[M28Map.tiPondByWaterZone[iStartLandOrWaterZone]][M28Map.subrefPondWaterZones][iStartLandOrWaterZone]
        tStartLZOrWZTeamData = tStartLZOrWZData[M28Map.subrefWZTeamData][iTeam]
    else
        tStartLZOrWZData =  M28Map.tAllPlateaus[iStartPlateauOrZero][M28Map.subrefPlateauLandZones][iStartLandOrWaterZone]
        tStartLZOrWZTeamData = tStartLZOrWZData[M28Map.subrefLZTeamData][iTeam]
    end

    --Get list of significant enemy shielding (will ignore targets under these shields)
    local iMediumSearchRange = 53 --Omni range is 60, so getunitsaroundpoint baed on this range should be fine; means we wont pickup all nearby enemy shields, but should still do ok
    local iShortSearchRange = 32 --ragne of novax laser
    local tNearbyEnemyShields = Search(M28UnitInfo.refCategoryFixedShield + M28UnitInfo.refCategoryShieldBoat + M28UnitInfo.refCategoryMobileLandShield * categories.TECH3 - M28UnitInfo.refCategoryFatboy, oNovax:GetPosition(), iMediumSearchRange + 60, 'Enemy') --shield boats have a size of 120 so a radius of 60, so want to include max enemy search range (iMediumSearchRange) plus this, to make sure all shields are taken into account
    --tNearbyEnemyShields = GetEnemyUnitsInCurrentAndAdjacentZonesOfCategory(iStartPlateauOrZero, tStartLZOrWZData, tStartLZOrWZTeamData, iTeam, M28UnitInfo.refCategoryFixedShield + M28UnitInfo.refCategoryShieldBoat + M28UnitInfo.refCategoryMobileLandShield * categories.TECH3)
    local tNotLowHealthNearbyShields = {}
    local tMobileShieldsToCheck = {}
    local tNearbyNovax = Search(M28UnitInfo.refCategorySatellite, oNovax:GetPosition(), 30, 'Ally')
    local iNearbyNovax = table.getn(tNearbyNovax)
    local iShieldHealthThreshold = 3000 * iNearbyNovax
    if M28Utilities.IsTableEmpty(tNearbyEnemyShields) == false then
        local iCurShield, iMaxShield
        for iUnit, oUnit in tNearbyEnemyShields do
            iCurShield, iMaxShield = M28UnitInfo.GetCurrentAndMaximumShield(oUnit, false)
            if iCurShield >= iShieldHealthThreshold and not(M28UnitInfo.IsUnitUnderwater(oUnit)) then
                table.insert(tNotLowHealthNearbyShields, oUnit)
                if EntityCategoryContains(categories.MOBILE, oUnit.UnitId) then
                    table.insert(tMobileShieldsToCheck, oUnit)
                end
            end

        end
    end
    local bHaveShieldsToCheck = not(M28Utilities.IsTableEmpty(tNotLowHealthNearbyShields))

    function DoShieldsCoverUnit(oTargetUnit, oOptionalShieldToIgnore, bUseDetailedShieldCheck, iOptionalThresholdOverride)
        local tPosition = oTargetUnit:GetPosition()
        if bUseDetailedShieldCheck or EntityCategoryContains(M28UnitInfo.refCategoryStructure - M28UnitInfo.refCategoryFixedShield, oTargetUnit.UnitId) then
            local bUnderFixedShield = M28Logic.IsTargetUnderShield(aiBrain, oTargetUnit, iOptionalThresholdOverride or iShieldHealthThreshold, false, true, false, true)
            if bDebugMessages == true then LOG(sFunctionRef..': Will use istargetundershield function for this unit, bUnderFixedShield='..tostring(bUnderFixedShield or false)) end
            if bUnderFixedShield then
                return true
            elseif M28Utilities.IsTableEmpty(tMobileShieldsToCheck) == false then
                for iUnit, oUnit in tMobileShieldsToCheck do
                    if M28Utilities.GetDistanceBetweenPositions(tPosition, oUnit:GetPosition()) <= oUnit:GetBlueprint().Defense.Shield.ShieldSize * 0.5 then
                        return true
                    end
                end
            end
        elseif bHaveShieldsToCheck then
            for iUnit, oUnit in tNotLowHealthNearbyShields do
                if not(oUnit == oOptionalShieldToIgnore) then
                    if M28Utilities.GetDistanceBetweenPositions(tPosition, oUnit:GetPosition()) <= oUnit:GetBlueprint().Defense.Shield.ShieldSize * 0.5 then
                        return true
                    end
                end
            end
        end
        return false
    end

    --Check for priority override (but still consider shields and ACU even if have a priority target)
    if bDebugMessages == true then LOG(sFunctionRef .. ': Time='..GetGameTimeSeconds()..'; Is there a valid target override set=' .. tostring(oNovax[refoPriorityTargetOverride]) .. '; Time since last override=' .. GetGameTimeSeconds() - (oNovax[refiTimeOfLastOverride] or -100)) end
    if Known(oNovax[refoPriorityTargetOverride]) and (GetGameTimeSeconds() - oNovax[refiTimeOfLastOverride]) <= 11 then

        --Are there any near-exposed shields nearby? Then target them instead

        if bDebugMessages == true then LOG(sFunctionRef .. ': is table of nearby shields empty=' .. tostring(M28Utilities.IsTableEmpty(tNearbyEnemyShields)) .. '; target subject to this=' .. oNovax[refoPriorityTargetOverride].UnitId .. M28UnitInfo.GetUnitLifetimeCount(oNovax[refoPriorityTargetOverride])) end
        if M28Utilities.IsTableEmpty(tNearbyEnemyShields) == false then
            local iCurShield, iMaxShield
            local iLowestShield = 4000 + 1000 * iNearbyNovax
            local iMaxShieldPercent = (0.3 + math.min(0.4, iNearbyNovax * 0.1))
            for iUnit, oUnit in tNearbyEnemyShields do
                iCurShield, iMaxShield = M28UnitInfo.GetCurrentAndMaximumShield(oUnit)
                if bDebugMessages == true then LOG(sFunctionRef..': Considering whether to target enemy near-exposed shield, oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; iCurShield='..iCurShield..'; iMaxShield='..iMaxShield) end
                if iCurShield <= iLowestShield and iCurShield <= iMaxShield * iMaxShieldPercent then
                    if not (M28Logic.IsTargetUnderShield(aiBrain, oUnit, iLowestShield + 1,                     false,                      false,                  false)) then
                        oTarget = oUnit
                        iLowestShield = iCurShield
                        if bDebugMessages == true then LOG(sFunctionRef .. ': Nearby shield with low health, setting oTarget=' .. oTarget.UnitId .. M28UnitInfo.GetUnitLifetimeCount(oTarget)) end
                    end
                end
            end
        end
        if not(oTarget) then
            --Is there an expoesd enemy ACU that we can kill instead?
            if ScenarioInfo.Options.Victory == "demoralization" then
                local iRange = math.max(20, oNovax:GetBlueprint().Weapon[1].MaxRadius)
                local tNearbyACUs = GetEnemyUnitsInCurrentAndAdjacentZonesOfCategory(iStartPlateauOrZero, tStartLZOrWZData, tStartLZOrWZTeamData, iTeam, categories.COMMAND)
                local iDPS = 243

                if M28Utilities.IsTableEmpty(tNearbyACUs) == false then
                    local iShortestTimeToKillTarget = 60 --Wont consider ACUs where will take more than this time to kill them
                    local iTimeToKillTarget
                    local iCurDPSMod = 0
                    for iACU, oACU in Contacts(tNearbyACUs) do
                        iTimeToKillTarget = 10000
                        if not(oACU:IsUnitState('Attached')) and not(M28Map.IsUnderwater(oACU:GetPosition())) then --Even if ACU slightly above water watn to ignore since it could probably easily get underwater
                            local iACUCurShield, iACUMaxShield = M28UnitInfo.GetCurrentAndMaximumShield(oACU)
                            iCurDPSMod = -M28UnitInfo.GetACUShieldRegenRate(oACU) - M28UnitInfo.GetUnitHealthRegenRate(oACU)
                            local iACUHealth = oACU:GetHealth() + iACUCurShield
                            if iDPS + iCurDPSMod > 0 then
                                iTimeToKillTarget = iACUHealth / (iDPS + iCurDPSMod)
                                if iTimeToKillTarget > 0 and  iTimeToKillTarget < iShortestTimeToKillTarget then
                                    --Are there nearby shields?
                                    if not(DoShieldsCoverUnit(oACU, nil, true)) then
                                        iShortestTimeToKillTarget = iTimeToKillTarget
                                        oTarget = oACU
                                    end
                                end
                            end
                        end
                    end
                    if bDebugMessages == true then LOG(sFunctionRef..': iShortestTimeToKillTarget='..iShortestTimeToKillTarget..'; is oTarget valid='..tostring(M28UnitInfo.IsUnitValid(oTarget))) end
                end
            end

            if not(oTarget) then
                --Target the priority override
                oTarget = oNovax[refoPriorityTargetOverride]
            end
        end
    end

    if not (oTarget) then
        --Normal targeting logic - see M28 devlog and xls for logic behind some of this
        local iRange = math.max(20, oNovax:GetBlueprint().Weapon[1].MaxRadius)
        local iSpeed = oNovax:GetBlueprint().Physics.MaxSpeed
        local iTimeToTarget
        local iTimeToKillTarget
        local iDPS = 243
        local iCurDPSMod
        local iBestTargetValue = 105
        local iBestValueWithNoThreshold = 0
        local oBestTargetWithNoThreshold
        local iCurValue
        local iCategoriesToSearch
        local iMassFactor
        local iCurShield, iMaxShield
        local tPositionToSearchFrom = oNovax:GetPosition()
        local iNearestShield, iCurShieldDistance, iNearestWater, tPossiblePosition, tPossibleShields, iACUSpeed, iCurAmphibiousGroup

        local tEnemyUnits = Search(M28UnitInfo.refCategoryMobileLand + M28UnitInfo.refCategoryNavalSurface + M28UnitInfo.refCategoryStructure, tPositionToSearchFrom, iMediumSearchRange, 'Enemy')
        if not(tEnemyUnits) then tEnemyUnits = {} end
        --GetEnemyUnitsInCurrentAndAdjacentZonesOfCategory(iStartPlateauOrZero, tStartLZOrWZData, tStartLZOrWZTeamData, iTeam, nil)
        local bIncreaseMAAWeighting = false
        if M28Team.tAirSubteamData[aiBrain.M28AirSubteam][M28Team.subrefiOurGunshipThreat] >= 5000 and not(M28Team.tAirSubteamData[aiBrain.M28AirSubteam][M28Team.refbFarBehindOnAir]) and (M28Team.tAirSubteamData[aiBrain.M28AirSubteam][M28Team.refbHaveAirControl] or M28Team.tAirSubteamData[aiBrain.M28AirSubteam][M28Team.subrefiOurGunshipThreat] >= 30000) then bIncreaseMAAWeighting = true end
        function GetUnitTypeMassWeighting(oUnit)
            if EntityCategoryContains(M28UnitInfo.refCategoryFixedShield + M28UnitInfo.refCategoryMobileLandShield + M28UnitInfo.refCategoryShieldBoat, oUnit.UnitId) then
                return 4
            elseif EntityCategoryContains(M28UnitInfo.refCategoryT1Mex, oUnit.UnitId) then
                return 5
            elseif EntityCategoryContains(M28UnitInfo.refCategoryT2Mex, oUnit.UnitId) then
                return 2
            elseif EntityCategoryContains(M28UnitInfo.refCategoryT3Mex, oUnit.UnitId) then
                return 1.5
            elseif EntityCategoryContains(categories.COMMAND, oUnit.UnitId) and M28Team.tTeamData[oUnit:GetAIBrain().M28Team][M28Team.refbAssassinationOrSimilar] then
                return 3
            elseif EntityCategoryContains(M28UnitInfo.refCategoryVolatile * categories.STRUCTURE + M28UnitInfo.refCategoryVolatile * categories.LAND, oUnit.UnitId) and oUnit.GetFractionComplete and oUnit:GetFractionComplete() == 1 then
                return 2
                --Adjustments for certain categories to just bring them above iBestTargetValue starting threshold
            elseif EntityCategoryContains(M28UnitInfo.refCategoryEngineer, oUnit.UnitId) then
                return 1.35
            elseif bIncreaseMAAWeighting and EntityCategoryContains(M28UnitInfo.refCategoryGroundAA, oUnit.UnitId) then
                return 1.5
            elseif EntityCategoryContains(M28UnitInfo.refCategoryFatboy, oUnit.UnitId) then
                if oUnit.MyShield.GetHealth and oUnit.MyShield:GetHealth() <= 3000 and oUnit:GetFractionComplete() >= 0.5 then
                    return 1.5
                else return 1.25
                end
            else
                return 1
            end
        end
        local oUnitBP
        --Add current target to enemy units to be considered if it's still valid (wont worry about duplication); originally was essential when doing the 'include adjacent zone units' approach, but now is more of a redundancy for if the novax moves just too far away while circling a target
        if bDebugMessages == true then LOG(sFunctionRef..'; Considering if last novax target still valid, oNovax[refoNovaxLastTarget]='..(oNovax[refoNovaxLastTarget].UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oNovax[refoNovaxLastTarget]) or 'nil')..'; Is valid='..tostring(Known(oNovax[refoNovaxLastTarget]))) end
        if Known(oNovax[refoNovaxLastTarget]) then table.insert(tEnemyUnits, oNovax[refoNovaxLastTarget]) end

        local iFractionComplete
        local toUnshieldedNearbyFixedShields = {}
        for iUnit, oUnit in tEnemyUnits do
            --Ignore units that are mobile and attached, or underwater
            if bDebugMessages == true then LOG(sFunctionRef .. ': Considering enemy unit ' .. oUnit.UnitId .. M28UnitInfo.GetUnitLifetimeCount(oUnit) .. '; Unit state=' .. M28UnitInfo.GetUnitState(oUnit) .. '; Does it contain mobile category=' .. tostring(EntityCategoryContains(categories.MOBILE, oUnit.UnitId)) .. '; is it underwater=' .. tostring(M28UnitInfo.IsUnitUnderwater(oUnit)) .. '; Is it under shield=' .. tostring(DoShieldsCoverUnit(oUnit, oUnit))..'; Unti AIBrain owner='..oUnit:GetAIBrain().Nickname..' with index '..oUnit:GetAIBrain():GetArmyIndex()..'; Dist to unit='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNovax:GetPosition())..'; Fraction complete='..oUnit:GetFractionComplete()..'; Under construction shield condition='..tostring(iFractionComplete > 0.35 and oUnitBP.Defense.Shield.ShieldMaxHealth and oUnitBP.Defense.Shield.ShieldMaxHealth >= 10000 and oUnit:GetHealth() <= 500 and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNovax:GetPosition()) <= iShortSearchRange)) end
            if not (oUnit:IsUnitState('Attached') and EntityCategoryContains(categories.MOBILE, oUnit.UnitId)) and not(M28UnitInfo.IsUnitUnderwater(oUnit)) then
                --Ignore units that are shielded
                if not (DoShieldsCoverUnit(oUnit, oUnit)) or (EntityCategoryContains(M28UnitInfo.refCategoryFatboy, oUnit.UnitId) and (oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1] or 0) > 0 and (M28Map.tAllPlateaus[oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1]][M28Map.subrefPlateauLandZones][oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2]][M28Map.subrefLZTeamData][iTeam][M28Map.subrefThreatEnemyShield] or 0) == 0 and not(DoShieldsCoverUnit(oUnit, oUnit, true, math.max(iShieldHealthThreshold + 1000, iShieldHealthThreshold * 1.3)))) then
                    iMassFactor = GetUnitTypeMassWeighting(oUnit)
                    oUnitBP = oUnit:GetBlueprint()
                    iCurDPSMod = 0
                    iCurValue = (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) * iMassFactor
                    iFractionComplete = oUnit:GetFractionComplete()
                    if iFractionComplete < 0.9 then
                        if iFractionComplete < 0.15 or not((EntityCategoryContains(M28UnitInfo.refCategoryAllShieldUnits, oUnit.UnitId) or (oUnit.MyShield and not(M28Utilities.bFAFActive)))) then
                            iCurValue = iCurValue * iFractionComplete
                            if oUnitBP.Defense.Shield.ShieldMaxHealth and oUnitBP.Defense.Shield.ShieldMaxHealth >= 10000 and oUnit:GetHealth() <= 500 and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNovax:GetPosition()) <= iShortSearchRange then
                                iCurValue = iCurValue * 3 --still want slight increase in value of part-complete shield even if low completion %
                            end
                            --Under construction shield that is nearing completion and is in range of novax - massively increase value (to avoid e.g. prioritising a different unit such as damaged t3 arti when enemy shield if built will prevent us damaging it as well)
                        elseif iFractionComplete > 0.25 and oUnitBP.Defense.Shield.ShieldMaxHealth and oUnitBP.Defense.Shield.ShieldMaxHealth >= 10000 and oUnit:GetHealth() <= 500 and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNovax:GetPosition()) <= iShortSearchRange then
                            if bDebugMessages == true then LOG(sFunctionRef..': Massively increasing value of under construction shield t hat is in our range') end
                            iCurValue = iCurValue * 10
                        end
                    end
                    if oUnitBP.Defense.Shield and M28UnitInfo.IsUnitShieldEnabled(oUnit) then
                        if oUnit.MyShield.GetHealth and oUnit.MyShield:GetHealth() > 0 then
                            iCurDPSMod = oUnitBP.Defense.Shield.ShieldRegenRate
                            if not (iCurDPSMod) then
                                if EntityCategoryContains(categories.COMMAND + categories.SUBCOMMANDER, oUnit.UnitId) then
                                    iCurDPSMod = M28UnitInfo.GetACUShieldRegenRate(oUnit)
                                    if (iCurDPSMod or 0) == 0 then
                                        M28Utilities.ErrorHandler('For some reason the unit has a shield with health but no regen rate; oUnit=' .. oUnit.UnitId .. M28UnitInfo.GetUnitLifetimeCount(oUnit), nil, true)
                                        iCurDPSMod = 0
                                    end
                                else
                                    M28Utilities.ErrorHandler('For some reason the unit has a shield with health but no regen rate; oUnit=' .. oUnit.UnitId .. M28UnitInfo.GetUnitLifetimeCount(oUnit), nil, true)
                                    iCurDPSMod = 0
                                end
                            end
                        else
                            iCurDPSMod = 0
                        end
                    else
                        iCurDPSMod = 0
                    end
                    iCurDPSMod = iCurDPSMod + (oUnitBP.Defense.RegenRate or 0)
                    iTimeToTarget = math.max(0, M28Utilities.GetDistanceBetweenPositions(oNovax:GetPosition(), oUnit:GetPosition()) - iRange) / iSpeed
                    iCurShield, iMaxShield = M28UnitInfo.GetCurrentAndMaximumShield(oUnit)

                    if iMaxShield >= 6000 and iCurShield == 0 and oUnit:GetHealth() < 1000 then
                        if not(DoShieldsCoverUnit(oUnit, oUnit, true, 100)) then
                            table.insert(toUnshieldedNearbyFixedShields, oUnit)
                            iCurValue = iCurValue * 2
                        end
                    end
                    --v317 - assume will take 1s as basic patch for revent novax nerf (v323 increased from 1s to 3s)
                    iTimeToKillTarget = math.max(2.5, (oUnit:GetHealth() + iCurShield + math.min(iMaxShield - iCurShield, iTimeToTarget * iCurDPSMod)) / math.max(0.001, iDPS - iCurDPSMod))
                    if iMaxShield == 0 and not (EntityCategoryContains(categories.COMMAND, oUnit.UnitId)) then
                        --If target is already in firing range then prioritise low health units; if its outside firing range then instead prioritise higher health units (that are worth a detour to kill)
                        if iTimeToTarget > 0 then
                            iCurValue = iCurValue * math.max(M28UnitInfo.GetUnitHealthPercent(oUnit), 0.25)
                        elseif oUnit:GetMaxHealth() >= 600 then
                            iCurValue = iCurValue * (1 + 0.2 * (1-M28UnitInfo.GetUnitHealthPercent(oUnit)))
                        end
                        --v323 - further change so if target max health is low and it doesnt have a shield, then lower value so we prioritise higher total health units (while still prioritising those almost dead), with exception of volatile units like energy storage and mass fabs
                        if oUnit:GetMaxHealth() <= 1200 and not(oUnitBP.Defense.Shield) and not(EntityCategoryContains(categories.VOLATILE, oUnit.UnitId)) then
                            iCurValue = iCurValue * 0.5
                        end
                    end

                    iCurValue = iCurValue / math.max(1.5, iTimeToTarget * 0.9 + iTimeToKillTarget)


                    --Massively adjust mass factor if dealing with nearby ACU that can kill before it gets to safety
                    if ScenarioInfo.Options.Victory == "demoralization" and EntityCategoryContains(categories.COMMAND, oUnit.UnitId) and (iTimeToTarget + iTimeToKillTarget) < 60 and (iMaxShield + oUnit:GetMaxHealth()) <= 25000 then
                        iACUSpeed = oUnitBP.Physics.MaxSpeed
                        --Get nearest shield
                        iNearestShield = 10000
                        tPossibleShields = Search(M28UnitInfo.refCategoryFixedShield, oUnit:GetPosition(), 102, 'Enemy')
                        --Dont do mobile shields since risk thinking no mobile shields, then revealing them and aborting attack, then losing intle on the mobile shield and repeating attack; so better to just attack if there's a mobile shield
                        if M28Utilities.IsTableEmpty(tPossibleShields) == false then
                            for iShield, oShield in tPossibleShields do
                                iCurShieldDistance = M28Utilities.GetDistanceBetweenPositions(oShield:GetPosition(), oUnit:GetPosition()) - oShield:GetBlueprint().Defense.Shield.ShieldSize * 0.5
                                if iCurShieldDistance < iNearestShield then
                                    iNearestShield = iCurShieldDistance
                                end
                            end
                        end
                        --Could the ACU get under a shield before it dies?
                        if bDebugMessages == true then LOG(sFunctionRef .. ': Have a nearby ACU target, will consider if we can kill it before it gets to safety; iNearestShield=' .. iNearestShield .. '; iACUSpeed=' .. iACUSpeed) end
                        if iNearestShield / iACUSpeed > iTimeToKillTarget then

                            iNearestWater = nil
                            if iStartPlateauOrZero > 0 and M28Utilities.IsTableEmpty(tStartLZOrWZData[M28Map.subrefAdjacentWaterZones]) then
                                iNearestWater = 10000
                            else
                                --Where is the nearest water to the ACU
                                iCurAmphibiousGroup = NavUtils.GetLabel(M28Map.refPathingTypeAmphibious, oUnit:GetPosition())
                                for iDistance = 20, 100, 20 do
                                    for iAngle = 0, 315, 45 do
                                        tPossiblePosition = M28Utilities.MoveInDirection(oUnit:GetPosition(), iAngle, iDistance, true, false, true)
                                        tPossiblePosition[2] = GetTerrainHeight(tPossiblePosition[1], tPossiblePosition[3])
                                        if M28Map.IsUnderwater(tPossiblePosition) then
                                            --Can the enemy ACU path here?
                                            if NavUtils.GetLabel(M28Map.refPathingTypeAmphibious, tPossiblePosition) == iCurAmphibiousGroup then
                                                iNearestWater = iDistance
                                                break
                                            end
                                        end
                                    end
                                    if iNearestWater then
                                        break
                                    end
                                end
                            end
                            if bDebugMessages == true then LOG(sFunctionRef .. ': iNearestWater=' .. (iNearestWater or 'nil')) end
                            if (iNearestWater or 10000) / iACUSpeed > iTimeToKillTarget then
                                iCurValue = iCurValue * 30
                                if bDebugMessages == true then LOG(sFunctionRef .. ': Think we can kill the ACU so massively increasing the curvalue to ' .. iCurValue) end
                            end
                        end
                    end
                    if bDebugMessages == true then LOG(sFunctionRef .. ' Unit ' .. oUnit.UnitId .. M28UnitInfo.GetUnitLifetimeCount(oUnit) .. ' iCurValue=' .. iCurValue .. '; iTimeToTarget=' .. iTimeToTarget .. '; iTimeToKillTarget=' .. iTimeToKillTarget .. '; iCurShield=' .. iCurShield .. '; iMaxShield=' .. iMaxShield .. '; iCurDPSMod=' .. iCurDPSMod..'; Cur health='..oUnit:GetHealth()) end
                    if iCurValue > iBestTargetValue then
                        if bDebugMessages == true then LOG(sFunctionRef .. ': Have a new best target, iBestTargetValue=' .. iBestTargetValue .. '; Target=' .. oUnit.UnitId .. M28UnitInfo.GetUnitLifetimeCount(oUnit)) end
                        iBestTargetValue = iCurValue
                        oTarget = oUnit
                    elseif not(oTarget) and iCurValue > iBestValueWithNoThreshold then
                        iBestValueWithNoThreshold = iCurValue
                        oBestTargetWithNoThreshold = oUnit
                    end
                elseif bDebugMessages == true then
                    LOG(sFunctionRef .. ': Target unit ' .. oUnit.UnitId .. M28UnitInfo.GetUnitLifetimeCount(oUnit) .. ' is underwater or under a shield')
                end
            end
        end
        if oTarget and M28Utilities.IsTableEmpty(toUnshieldedNearbyFixedShields) == false and not(oTarget.MyShield) then
            if bDebugMessages == true then LOG(sFunctionRef..': Considering switching from actual best target to a vulnerable nearby shield') end
            local iClosestShieldDist = 10000
            local iCurShieldDist
            for iUnit, oUnit in toUnshieldedNearbyFixedShields do
                iCurShieldDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNovax:GetPosition())
                if iCurShieldDist < iClosestShieldDist then
                    iClosestShieldDist = iCurShieldDist
                    oTarget = oUnit
                    if bDebugMessages == true then LOG(sFunctionRef..': Switching target to oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)) end
                end
            end
        end

        --If shields have recently dropped to T3 arti and the unit is far enough away that it wont have been considered from the above, then consider targeting (unless we are already targeting a fixed shield or ACU)
        local oNearestRecentlyFailedShield
        local iNearestRecentlyFailedShieldDist = 100000
        if (not(oTarget) or not(EntityCategoryContains(M28UnitInfo.refCategoryFixedShield + categories.COMMAND + M28UnitInfo.refCategoryGameEnder + M28UnitInfo.refCategoryFixedT3Arti, oTarget.UnitId))) then
            local tiUnitsToRemove = {}
            local iCurDist
            local bAdjustValueForDistance = false
            local bAssignedPriorityShield = false

            function ConsiderTableOfPriorityUnits(tTableOfUnits, iPriorityShieldSearchDist)
                for iUnit, oUnit in tTableOfUnits do
                    if bDebugMessages == true then LOG(sFunctionRef..': Considering priority unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; Health of shield='..oUnit.MyShield:GetHealth()..'; Dist to novax='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNovax:GetPosition())..'; Do shields cover this shield='..tostring((DoShieldsCoverUnit(oUnit, oUnit)))..'; iBestTargetValue='..iBestTargetValue) end
                    if not Known(oUnit) then
                        -- Keep unseen shield reports without reading their live state.
                    elseif oUnit.MyShield.GetHealth and oUnit.MyShield:GetHealth() >= 3000 then
                        table.insert(tiUnitsToRemove, iUnit)
                    elseif oUnit:GetFractionComplete() == 1 then
                        --Is the unit outside of the search range from above, but still close enoguh that we want to consider?
                        iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNovax:GetPosition())
                        if iCurDist < iNearestRecentlyFailedShieldDist then--and oUnit.MyShield:GetHealth() == 1 then
                            iNearestRecentlyFailedShieldDist = iCurDist
                            oNearestRecentlyFailedShield = oUnit
                        end
                        if iCurDist > iMediumSearchRange and iCurDist < iPriorityShieldSearchDist then
                            --Is the unit covered by another shield?
                            if not (DoShieldsCoverUnit(oUnit, oUnit)) then
                                iMassFactor = GetUnitTypeMassWeighting(oUnit)
                                iCurValue = (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) * iMassFactor
                                --Want to get the closest recently dropped sheidl (in case more than one)
                                if bAdjustValueForDistance then iCurValue = iCurValue * (0.5 + (1-iCurDist / iPriorityShieldSearchDist)) end
                                if bDebugMessages == true then LOG(sFunctionRef..': Recently dropped shield iCurValue='..iCurValue) end
                                if iCurValue > iBestTargetValue then
                                    if not(bAdjustValueForDistance) then
                                        bAdjustValueForDistance = true
                                        iCurValue = iCurValue * (0.5 + (1-iCurDist / iPriorityShieldSearchDist))
                                    end
                                    iBestTargetValue = iCurValue
                                    oTarget = oUnit
                                    bAssignedPriorityShield = true
                                end
                            end
                        end
                        -- iMediumSearchRange
                    end
                end
                if M28Utilities.IsTableEmpty(tiUnitsToRemove) == false then
                    for iCurEntry = table.getn(tiUnitsToRemove), 1, -1 do
                        table.remove(tTableOfUnits, iCurEntry)
                    end
                end
            end
            if M28Conditions.IsTableOfUnitsStillValid(M28Team.tTeamData[iTeam][M28Team.reftEnemyShieldsFailedToArti]) then
                ConsiderTableOfPriorityUnits(M28Team.tTeamData[iTeam][M28Team.reftEnemyShieldsFailedToArti], math.max(iMediumSearchRange * 2, 150))
            end
            if not(bAssignedPriorityShield) and (not(oTarget) or not(EntityCategoryContains(M28UnitInfo.refCategoryFatboy, oTarget.UnitId))) and M28Conditions.IsTableOfUnitsStillValid(M28Team.tTeamData[iTeam][M28Team.reftoVulnerableFatboys]) then
                ConsiderTableOfPriorityUnits(M28Team.tTeamData[iTeam][M28Team.reftoVulnerableFatboys], math.max(iMediumSearchRange * 3, 350))
            end
        end

        --Consider ignoring closest target and focusing on something furhter away if we dont have a high value target
        local bConsiderFurtherAwayMexes = false
        if not(oTarget) then bConsiderFurtherAwayMexes = true
            --NOTE: iBestTargetValue is already set at a threshold to mean really low value targets are ignored
        else
            if GetUnitTypeMassWeighting(oTarget) < 1.5 and iBestTargetValue < 150 then
                --Not a high value category; consider if we will still deal lots of damage relative to the mass cost; e.g. a T2 mex costs 900 mass with 2.5k health, so a dps of 243 would take 10.3s to kill, so 900 / 10.3 = 87.4 (ignoring the x2 weighting).  for a sniperbot, it's c.2s to kill a 880 mass unit so worth targeting (value is c.440); for a blaze it's c.4s to kill a 180 mass unit so c.45 mass/s; for UEF Fixed T2 flak (no modifier) it's 39 mass/s; i.e. if go with a value of 80 then it should exclude a lot of low value targets
                bConsiderFurtherAwayMexes = true --will consider further away mexes, but not much further away
            end
        end

        if bDebugMessages == true then LOG(sFunctionRef..': Finished considering all units at time '..GetGameTimeSeconds()..' in cur and adjacent zones, iStartPlateauOrZero='..(iStartPlateauOrZero)..'; iStartLandOrWaterZone='..iStartLandOrWaterZone..'; oTarget='..(oTarget.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oTarget) or 'nil')..'; iBestTargetValue='..iBestTargetValue..'; bConsiderFurtherAwayMexes='..tostring(bConsiderFurtherAwayMexes)) end

        if bConsiderFurtherAwayMexes then
            local iFurtherAwayMexTargetDist
            if oTarget then
                iFurtherAwayMexTargetDist = math.min(150, M28Map.iMapSize * 0.4)
            else
                iFurtherAwayMexTargetDist = math.min(750, math.max(200, M28Map.iMapSize * 0.6))
            end
            if bDebugMessages == true then LOG(sFunctionRef..': Searching for unshielded T1 and T2 mexes, iFurtherAwayMexTargetDist='..iFurtherAwayMexTargetDist..'; M28Map.iMapSize='..M28Map.iMapSize) end


            --Get low priority target (i.e. further away target) - for now have done a copy of M27 approach
            tEnemyUnits = Search(M28UnitInfo.refCategoryT2Mex + M28UnitInfo.refCategoryT3Mex, oNovax:GetPosition(), iFurtherAwayMexTargetDist, 'Enemy')
            local iClosestTarget = 10000
            local iCurDist
            if M28Utilities.IsTableEmpty(tEnemyUnits) == false then
                for iUnit, oUnit in tEnemyUnits do
                    if bDebugMessages == true then LOG(sFunctionRef..': Searching for mexes, oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; Dist to novax='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNovax:GetPosition())..'; Is underwtaer='..tostring(M28UnitInfo.IsUnitUnderwater(oUnit))..'; Is under shield='..tostring(M28Logic.IsTargetUnderShield(aiBrain, oUnit, 0, false, false, true, false))) end
                    if oUnit:GetFractionComplete() == 1 and not(M28UnitInfo.IsUnitUnderwater(oUnit)) and not (M28Logic.IsTargetUnderShield(aiBrain, oUnit, 0, false, false, true, false)) then
                        iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNovax:GetPosition())
                        if iCurDist < iClosestTarget then
                            iClosestTarget = iCurDist
                            oTarget = oUnit
                        end
                    end
                end
            end

            if oNearestRecentlyFailedShield and oTarget and iClosestTarget * 2 > iNearestRecentlyFailedShieldDist then
                oTarget = oNearestRecentlyFailedShield
            end

            if bDebugMessages == true then LOG(sFunctionRef..': oTarget after searching for nearby mexes='..(oTarget.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oTarget) or 'nil')..'; iClosestTarget='..(iClosestTarget or 'nil')) end

            --If enemy has fatboys then consider targeting one of these if the zone lacks enemy fixed shields
            if iClosestTarget >= 100 and (iClosestTarget >= 350 or not(oTarget) or not(oTarget == oNearestRecentlyFailedShield)) then

                if (not(oTarget) or M28Utilities.IsTableEmpty(tStartLZOrWZData[M28Map.subrefoNearbyEnemyLongRangeDFThreats]) == false) and M28Utilities.IsTableEmpty(M28Team.tTeamData[iTeam][M28Team.reftEnemyLandExperimentals]) == false then
                    local tFatboysToConsider
                    if oTarget then tFatboysToConsider = EntityCategoryFilterDown(M28UnitInfo.refCategoryFatboy, tStartLZOrWZData[M28Map.subrefoNearbyEnemyLongRangeDFThreats])
                    else tFatboysToConsider = EntityCategoryFilterDown(M28UnitInfo.refCategoryFatboy, M28Team.tTeamData[iTeam][M28Team.reftEnemyLandExperimentals])
                    end
                    if bDebugMessages == true then LOG(sFunctionRef..': Is table of enemy LR threats empty='..tostring(tStartLZOrWZData[M28Map.subrefoNearbyEnemyLongRangeDFThreats])..'; is tFatboysToConsider empty='..tostring(M28Utilities.IsTableEmpty(tFatboysToConsider))) end
                    if M28Utilities.IsTableEmpty(tFatboysToConsider) == false then
                        for iUnit, oUnit in Contacts(tFatboysToConsider) do
                            if M28UnitInfo.IsUnitValid(oUnit) and not(M28UnitInfo.IsUnitUnderwater(oUnit)) and oUnit:GetFractionComplete() >= 0.35 then
                                --Check no fixed shields in this LZ
                                local tUnitLZData, tUnitLZTeamData = M28Map.GetLandOrWaterZoneData(oUnit:GetPosition(), true, iTeam)
                                if bDebugMessages == true then LOG(sFunctionRef..': Fatboy oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; Dist to fatboy='.. M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNovax:GetPosition())) end
                                if (tUnitLZTeamData[M28Map.subrefThreatEnemyShield] or 0) <= 350 then
                                    iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNovax:GetPosition())
                                    if iCurDist < iClosestTarget then
                                        iClosestTarget = iCurDist
                                        oTarget = oUnit
                                    end
                                end
                            end
                        end
                    end
                end

            end
            if not(oTarget) and oNearestRecentlyFailedShield and iNearestRecentlyFailedShieldDist < 500 then
                oTarget = oNearestRecentlyFailedShield
                iClosestTarget = iNearestRecentlyFailedShieldDist
            end

            if not (oTarget) or iClosestTarget >= 500 then
                --Prev target was closer and a mex or surface navy that isn't under shield coverage? (redundancy as shouldve already considered earlier)
                if Known(oNovax[refoNovaxLastTarget]) and EntityCategoryContains(M28UnitInfo.refCategoryMex + M28UnitInfo.refCategoryNavalSurface, oNovax[refoNovaxLastTarget].UnitId) then
                    iCurDist = M28Utilities.GetDistanceBetweenPositions(oNovax[refoNovaxLastTarget]:GetPosition(), tPositionToSearchFrom)
                    if iCurDist < iClosestTarget and not(M28UnitInfo.IsUnitUnderwater(oNovax[refoNovaxLastTarget])) and not(M28Logic.IsTargetUnderShield(aiBrain, oNovax[refoNovaxLastTarget], 2000, false, false, false, nil)) then
                        if bDebugMessages == true then LOG(sFunctionRef..': setting oTarget to the novax last target for now, although will also consider enemy naval surface in a moment, iCurDist='..iCurDist) end
                        oTarget = oNovax[refoNovaxLastTarget]
                        iClosestTarget = iCurDist
                    end
                end

                --Nearest surface naval unit
                tEnemyUnits = Search(M28UnitInfo.refCategoryNavalSurface, tPositionToSearchFrom, 1000, 'Enemy')
                if bDebugMessages == true then LOG(sFunctionRef .. ': No high priority targets, will search for lower priority, first with surface naval units. Is table empty=' .. tostring(M28Utilities.IsTableEmpty(tEnemyUnits))) end
                if M28Utilities.IsTableEmpty(tEnemyUnits) == false then
                    local iClosestDist = 10000
                    if oTarget then iClosestDist = iClosestTarget end
                    for iUnit, oUnit in tEnemyUnits do
                        if not(M28UnitInfo.IsUnitUnderwater(oUnit)) then
                            iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tPositionToSearchFrom)
                            if iCurDist < iClosestDist then
                                if not(M28Logic.IsTargetUnderShield(aiBrain, oUnit, 2000, false, false, false, nil)) then
                                    iClosestDist = iCurDist
                                    oTarget = oUnit
                                end
                            end
                        end
                    end
                else
                    --Target nearest unshielded T3+ mobile land unit or T2 structure; if are none, then just get the nearest mobile land unit:
                    tEnemyUnits = Search(M28UnitInfo.refCategoryMobileLand + M28UnitInfo.refCategoryStructure, tPositionToSearchFrom, 1000, 'Enemy')
                    if M28Utilities.IsTableEmpty(tEnemyUnits) == false then
                        local iCurDist
                        local iClosestUnshieldedDist = 10000
                        local iClosestShieldedDist = 10000
                        local oClosestShieldedUnit
                        local oClosestUnshieldedUnit
                        local oClosestHighValueUnit
                        local iClosestHighValueUnit = 10000
                        if oTarget then iClosestHighValueUnit = iClosestTarget oClosestHighValueUnit = oTarget end
                        local tNovaxPosition = oNovax:GetPosition()
                        for iUnit, oUnit in tEnemyUnits do
                            if not(M28UnitInfo.IsUnitUnderwater(oUnit)) then
                                iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tNovaxPosition)
                                if iCurDist < math.max(iClosestUnshieldedDist, iClosestShieldedDist, iClosestHighValueUnit) then
                                    if iCurDist < iClosestShieldedDist then
                                        oClosestShieldedUnit = oUnit
                                        iClosestShieldedDist = iCurDist
                                    end
                                    if iCurDist < iClosestUnshieldedDist and iCurDist <= math.max(250, iClosestShieldedDist) then
                                        if not (M28Logic.IsTargetUnderShield(aiBrain, oUnit, 10000, false, true, true, false)) then
                                            oClosestUnshieldedUnit = oUnit
                                            iClosestUnshieldedDist = iCurDist
                                        end
                                    end
                                    if iCurDist < iClosestHighValueUnit then
                                        oClosestHighValueUnit = oUnit
                                    end
                                end
                            end
                        end

                        if oClosestUnshieldedUnit and iClosestUnshieldedDist <= math.max(250, iClosestShieldedDist + 60) then
                            oTarget = oClosestUnshieldedUnit
                        elseif oClosestShieldedUnit then
                            oTarget = oClosestShieldedUnit
                        else
                            oTarget = oClosestHighValueUnit --If nil then will just be ttargeting enemy base/start position
                        end
                    end
                end
            end
        end
        if not(oTarget) and iBestValueWithNoThreshold >= iBestTargetValue * 0.5 then --i.e. we didnt find anything with iBestTargetValue, so will now consider units with up to half of it
            oTarget = oBestTargetWithNoThreshold
        end
    end
    M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerEnd)
    return oTarget
end
