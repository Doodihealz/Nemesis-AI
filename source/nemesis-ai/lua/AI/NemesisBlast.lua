-- Adapted from M28AI v326 GetDamageFromBomb by maudlin27, CC BY-NC-SA 4.0.
-- Preserve its damage/value arithmetic while constraining every enemy live
-- read to current sight. No brain proxy, global method rewrite or runtime import.
function Bind(M28Utilities,M28UnitInfo,M28Map,M28Team,M28Building,M28Overseer,M28Profiler,Visible)
    local function Confirmed(brain,units)
        local result={}
        for _,unit in units or {} do if Visible(brain,unit) then table.insert(result,unit) end end
        return result
    end
    local function shieldHealth(unit)
        if not unit.MyShield then return 0,0 end
        return M28UnitInfo.GetCurrentAndMaximumShield(unit)
    end
    -- Fixed structure coverage may include much larger domes than the normal
    -- local search. Merge known handles, but refresh only visible generators.
    local shieldRange = 46
    local function IsTargetUnderShield(brain,target,threshold,unused,ignoreMobile,partComplete,cumulative,nearby)
        local candidates,seen={},{}
        local function add(unit)
            if unit and not seen[unit] and Visible(brain,unit) then
                seen[unit]=true table.insert(candidates,unit)
            end
        end
        for _,unit in target[M28Building.reftoShieldsProvidingCoverage] or {} do add(unit) end
        local point=target:GetPosition()
        if nearby then
            -- The broad search is a superset. Recorded coverage above
            -- still applies even if a large generator is farther away.
            for _,entry in nearby do
                local unit=entry.unit
                if (unit~=target or not EntityCategoryContains(M28UnitInfo.refCategoryStructure,target.UnitId))
                    and M28Utilities.GetDistanceBetweenPositions(entry.pos,point)<=shieldRange then add(unit) end
            end
        else
            local category=M28UnitInfo.refCategoryFixedShield
            if not ignoreMobile then category=category+M28UnitInfo.refCategoryMobileLandShield end
            for _,unit in brain:GetUnitsAroundPoint(category,point,shieldRange,'Enemy') do
                if unit~=target or not EntityCategoryContains(M28UnitInfo.refCategoryStructure,target.UnitId) then add(unit) end
            end
        end
        local total=0
        for _,unit in candidates do
            local fraction=unit:GetFractionComplete()
            local defense=unit:GetBlueprint().Defense
            local spec=defense and defense.Shield
            if spec and spec.ShieldSize and (fraction>=0.95 or partComplete) and (not ignoreMobile
                or EntityCategoryContains(M28UnitInfo.refCategoryFixedShield,unit.UnitId))
                and M28Utilities.GetDistanceBetweenPositions(unit:GetPosition(),point)<=spec.ShieldSize*0.5+2 then
                local current,maximum=shieldHealth(unit)
                if partComplete or fraction<1 then current=maximum end
                total=total+current
                if not cumulative and current>=(threshold or 0) or cumulative and total>=(threshold or 0) then return true end
            end
        end
        return false
    end

local function Damage(aiBrain, tBaseLocation, iAOE, iDamage, iFriendlyUnitDamageReductionFactor, iFriendlyUnitAOEFactor, bCumulativeShieldHealthCheck, iOptionalSizeAdjust, iOptionalModIfNeedMultipleShots, iMobileValueOverrideFactorWithin75Percent, bT3ArtiShotReduction, iOptionalShieldReductionFactor, bIncludePreviouslySeenEnemies, iOptionalSpecialCategoryDamageFactor, iOptionalSpecialCategory, iOptionalReclaimFactor, bCheckIfUnderwater, iOptionalGunshipFactor)
    --Below is largely a copy of M27 logic
    --iFriendlyUnitDamageReductionFactor - optional, assumed to be 0 if not specified; will reduce the damage from the bomb by any friendly units in the aoe
    --iFriendlyUnitAOEFactor - e.g. if 2, then will search for friendly units in 2x the aoe
    --bCumulativeShieldHealthCheck - if this is true, then will treat a unit as unshielded if its cumulative shield health check is below the damage
    --iOptionalSizeAdjust - Defaults to 1, % of value to assign to a normal (mex sized) target; if this isn't 1 then will adjust values accordingly, with T3 power given a value of 1, larger buildings given a greater value, and T1 PD sized buildings given half of iOptionalSizeAdjust
    --iOptionalModIfNeedMultipleShots - Defaults to 0.1; % of value to assign if we wont kill the target with a single shot (experimentals will always give at least 0.5 value)
    --bT3ArtiShotReduction - if this is true then will reduce value of targets where we have fired lots of shots at them
    --iOptionalShieldReductionFactor - if shields exceed iDamage, then this will be used in place of 0 (the default), i.e. what % of the mass damage should be used if the shield means 0 damage will be dealt
    --iOptionalReclaimFactor - if this isnt nil, then will include the value of reclaim if the location looks like it is available to the enemy and damage is high enough that it's reasonable to assume we will kill the reclaim; requires there to be a friendly unit damage reduction factor (to avoid too much of a CPU load given how oftne this function is called)
    --iOptionalGunshipFactor - if not nil, and iAOE is >15, then will check for enemy gunships in the zone and include this % of their value where they are inside the aoe by at least 15

    local bDebugMessages = false if M28Profiler.bGlobalDebugOverride == true then   bDebugMessages = true end
    local sFunctionRef = 'GetDamageFromBomb'
    M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerStart)



    local iTotalDamage = 0
    local bCheckForShields = true
    if iDamage >= 25000 then bCheckForShields = false end
    local iCategoryToSearch
    if iDamage >= 10000 then
        if M28Overseer.refiRoughTotalUnitsInGame >= 800 then
            iCategoryToSearch = M28UnitInfo.refCategoryMobileLand + M28UnitInfo.refCategoryStructure + M28UnitInfo.refCategoryAllNavy + M28UnitInfo.refCategoryAllAir * categories.EXPERIMENTAL - categories.TECH1 - M28UnitInfo.refCategoryMobileLand * categories.TECH2 + categories.COMMAND
        else
            iCategoryToSearch = M28UnitInfo.refCategoryMobileLand + M28UnitInfo.refCategoryStructure + M28UnitInfo.refCategoryAllNavy + M28UnitInfo.refCategoryAllAir * categories.EXPERIMENTAL - M28UnitInfo.refCategoryMobileLand * categories.TECH1 + categories.COMMAND
        end
    else
        iCategoryToSearch = M28UnitInfo.refCategoryMobileLand + M28UnitInfo.refCategoryStructure + M28UnitInfo.refCategoryAllNavy + M28UnitInfo.refCategoryAllAir * categories.EXPERIMENTAL
        if M28Overseer.refiRoughTotalUnitsInGame >= 1000 then iCategoryToSearch = iCategoryToSearch - M28UnitInfo.refCategoryMobileLand * categories.TECH1 + categories.COMMAND end
    end
    if bDebugMessages == true then LOG(sFunctionRef..': Near start, Time='..GetGameTimeSeconds()..'; bCheckForShields='..tostring(bCheckForShields)..'; tBaseLocation='..repru(tBaseLocation)..'; iAOE='..iAOE..'; iDamage='..iDamage..'; bCumulativeShieldHealthCheck='..tostring(bCumulativeShieldHealthCheck or false)..'; iOptionalSizeAdjust='..(iOptionalSizeAdjust or 'nil')..'; iOptionalModIfNeedMultipleShots='..(iOptionalModIfNeedMultipleShots or 'nil')..'; iMobileValueOverrideFactorWithin75Percent='..(iMobileValueOverrideFactorWithin75Percent or 'nil')..'; bT3ArtiShotReduction='..tostring(bT3ArtiShotReduction or false)..'; iOptionalShieldReductionFactor='..(iOptionalShieldReductionFactor or 'nil')) end
    local bCheckForCaptureTarget = M28Map.bIsCampaignMap
    local iSearchRangeIncrease = 0
    if bCheckForCaptureTarget then iSearchRangeIncrease = 4 end --incase when tested the campaign this was an issue (as originally used a value of iAOE + 4 prior to changing in v74)
    local tEnemiesInRange = Confirmed(aiBrain,aiBrain:GetUnitsAroundPoint(iCategoryToSearch, tBaseLocation, iAOE + iSearchRangeIncrease, 'Enemy'))
    local tLZOrWZData, tLZOrWZTeamData

    --Expand enemies in range with gunships if specified
    if iOptionalGunshipFactor and iAOE > 15  then
        if not(tLZOrWZTeamData) then
            local iPlateauOrZero, iLZOrWZ = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(tBaseLocation)

            if (iLZOrWZ or 0) > 0 then
                if iPlateauOrZero == 0 then
                    tLZOrWZData = M28Map.tPondDetails[M28Map.tiPondByWaterZone[iLZOrWZ]][M28Map.subrefPondWaterZones][iLZOrWZ]
                    tLZOrWZTeamData = tLZOrWZData[M28Map.subrefWZTeamData][aiBrain.M28Team]
                else
                    tLZOrWZData = M28Map.tAllPlateaus[iPlateauOrZero][M28Map.subrefPlateauLandZones][iLZOrWZ]
                    tLZOrWZTeamData = tLZOrWZData[M28Map.subrefLZTeamData][aiBrain.M28Team]
                end
            end
        end
        if tLZOrWZTeamData and (tLZOrWZTeamData[M28Map.refiEnemyAirToGroundThreat] or 0) >= 100 and M28Utilities.IsTableEmpty(tLZOrWZTeamData[M28Map.reftLZEnemyAirUnits]) == false then
            local tEnemyGunships = EntityCategoryFilterDown(M28UnitInfo.refCategoryGunship - categories.HIGHALTAIR - categories.EXPERIMENTAL, tLZOrWZTeamData[M28Map.reftLZEnemyAirUnits])
            if M28Utilities.IsTableEmpty(tEnemyGunships) == false then
                local iGunshipDistThreshold = math.min(iAOE * 0.5, iAOE - 15)
                local iGunshipDist
                for iUnit, oUnit in tEnemyGunships do
                    if Visible(aiBrain,oUnit) then
                        iGunshipDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tBaseLocation)
                        if iGunshipDist <= iGunshipDistThreshold and iGunshipDist + (oUnit:GetPosition()[2] - tBaseLocation[2]) < iAOE then
                            table.insert(tEnemiesInRange, oUnit)
                            if bDebugMessages == true then LOG(sFunctionRef..': Adding enemy gunship to those in range, oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)) end
                        end
                    end
                end
            end
        end
    end
    local iMassFactor
    local iCurHealth, iMaxHealth
    local iCurShield = 0
    local iMaxShield = 0
    local tFriendlyUnits
    local iSizeAdjustFactor = iOptionalSizeAdjust or 1
    local iDifBetweenSize8And2 = 0

    local tiSizeAdjustFactors
    local iFactorIfWontKill = iOptionalModIfNeedMultipleShots or 0.1
    if not(iSizeAdjustFactor == 1) then
        iDifBetweenSize8And2 = iSizeAdjustFactor - 1
        --Key values are 1, 2 (Mex), 6 (T2 pgen), 8 (T3 PGen), 10 (rapidfire arti); could potentially go up to 20 (czar)
        tiSizeAdjustFactors = {[1] = 2, [2] = 1, [3] = 0.9, [4] = 0.75, [5] = 0.6, [6] = 0.5, [7] = 0.3, [8] = 0, [9] = -0.1, [10] = -0.25}

    end

    local function GetBuildingSizeFactor(sBlueprint)
        if iSizeAdjustFactor == 1 then
            return 1
        else

            local oBlueprint = M28UnitInfo.GetBlueprintFromID(sBlueprint)
            local iCurSize = math.min((oBlueprint.Physics.SkirtSizeX or 0), (oBlueprint.Physics.SkirtSizeZ or 0))
            local iCurSize = math.floor(iCurSize)
            if bDebugMessages == true then LOG(sFunctionRef..': iCurSize='..iCurSize..'; tiSizeAdjustFactors[iCurSize]='..(tiSizeAdjustFactors[iCurSize] or 'nil')..'; expected factor='..1 + (tiSizeAdjustFactors[iCurSize] or -0.35) * iDifBetweenSize8And2) end

            return 1 + (tiSizeAdjustFactors[iCurSize] or -0.35) * iDifBetweenSize8And2
        end
    end

    if iFriendlyUnitDamageReductionFactor then
        --Reduce damage dealt based on nearby friendly units

        tFriendlyUnits = aiBrain:GetUnitsAroundPoint(categories.ALLUNITS - categories.BENIGN - M28UnitInfo.refCategorySatellite, tBaseLocation, iAOE * (iFriendlyUnitAOEFactor or 1), 'Ally')
        if M28Utilities.IsTableEmpty(tFriendlyUnits) == false then
            for iUnit, oUnit in tFriendlyUnits do
                if oUnit.GetBlueprint and not(oUnit.Dead) then
                    if bDebugMessages == true then LOG(sFunctionRef..': Have friendly unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' with mass cost='..(oUnit[M28UnitInfo.refiUnitMassCost] or 'nil')..' that will factor in to damage') end
                    if EntityCategoryContains(categories.COMMAND, oUnit.UnitId) then
                        if M28Team.tTeamData[aiBrain.M28Team][M28Team.refbAssassinationOrSimilar] then
                            iTotalDamage = iTotalDamage - 100000
                        else
                            iTotalDamage = iTotalDamage - 15000 * iFriendlyUnitDamageReductionFactor
                        end
                    else
                        iTotalDamage = iTotalDamage - (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) * oUnit:GetFractionComplete() * iFriendlyUnitDamageReductionFactor
                    end
                end
            end
        end
    end
    if bDebugMessages == true then LOG(sFunctionRef..': Is table of enemies in range empty='..tostring(M28Utilities.IsTableEmpty(tEnemiesInRange))..'; tBaselocation='..repru(tBaseLocation)) end
    if M28Utilities.IsTableEmpty(tEnemiesInRange) == false then
        -- Every victim is inside the blast radius. One expanded search
        -- covers all their local shield queries. Keep this snapshot local
        -- to one synchronous score, never across teams, ticks or shots.
        local nearby
        if bCheckForShields and table.getn(tEnemiesInRange) >= 4 and iAOE <= shieldRange then
            nearby = {}
            local shields = M28UnitInfo.refCategoryFixedShield + M28UnitInfo.refCategoryMobileLandShield
            for _,unit in aiBrain:GetUnitsAroundPoint(shields,tBaseLocation,iAOE+shieldRange,'Enemy') do
                if Visible(aiBrain,unit) then table.insert(nearby,{unit=unit,pos=unit:GetPosition()}) end
            end
        end
        local iShieldThreshold = math.max(iDamage * 0.9, iDamage - 500)
        local iCurDist
        local iMobileDamageDistThreshold = iAOE * 0.75
        local iMobileDamageFactorWithinThreshold
        local iMobileDamageFactorOutsideThreshold = 0.2
        local iMobileDamageNotMovingWithinThreshold
        local iMobileDamageFactorOutsideThresholdMoving
        if iMobileValueOverrideFactorWithin75Percent then
            iMobileDamageFactorWithinThreshold = math.max(iMobileDamageFactorOutsideThreshold, iMobileValueOverrideFactorWithin75Percent)
        else
            if iAOE >= 3.5 then
                if iAOE >= 10 then
                    iMobileDamageFactorWithinThreshold = iMobileDamageFactorOutsideThreshold * 1.75
                else
                    iMobileDamageFactorWithinThreshold = iMobileDamageFactorOutsideThreshold * 1.25
                end
            else
                iMobileDamageFactorWithinThreshold = iMobileDamageFactorOutsideThreshold
            end
        end
        iMobileDamageNotMovingWithinThreshold = math.min(iMobileDamageFactorWithinThreshold + 0.1, iMobileDamageFactorWithinThreshold * 1.5, 1)
        iMobileDamageFactorWithinThreshold = math.max(iMobileDamageFactorWithinThreshold - 0.1, iMobileDamageFactorWithinThreshold * 0.5) --value for if we are moving
        iMobileDamageFactorOutsideThresholdMoving = math.max(iMobileDamageFactorOutsideThreshold - 0.1, iMobileDamageFactorOutsideThreshold * 0.5)

        local iPlateauOrZero, iLandOrWaterZone
        local tLZOrWZTeamData
        local iT3ArtiMissedShotFactor

        if bT3ArtiShotReduction then
            iPlateauOrZero, iLandOrWaterZone = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(tBaseLocation)
            if iPlateauOrZero > 0 then
                tLZOrWZTeamData  = M28Map.tAllPlateaus[iPlateauOrZero][M28Map.subrefPlateauLandZones][iLandOrWaterZone][M28Map.subrefLZTeamData][aiBrain.M28Team]
            else
                --Water zone
                tLZOrWZTeamData = M28Map.tPondDetails[M28Map.tiPondByWaterZone[iLandOrWaterZone]][M28Map.subrefPondWaterZones][iLandOrWaterZone][M28Map.subrefWZTeamData][aiBrain.M28Team]
            end
            iT3ArtiMissedShotFactor = M28Building.GetArtiValueFactorForShotFailures((tLZOrWZTeamData[M28Map.subrefiIneffectiveArtiShotCount] or 0))
        end

        local iACUExtraFactor = 1
        if M28Map.bIsCampaignMap or ScenarioInfo.Options.Victory == "demoralization" or M28Team.tTeamData[aiBrain.M28Team][M28Team.refbAssassinationOrSimilar] then

            if M28Utilities.IsTableEmpty(M28Team.tTeamData[aiBrain.M28Team][M28Team.reftEnemyACUs]) == false and table.getn(M28Team.tTeamData[aiBrain.M28Team][M28Team.reftEnemyACUs]) > 1 and ScenarioInfo.Options.Share == 'FullShare' then
                iACUExtraFactor = 2
            else
                iACUExtraFactor = 5
            end
        end
        -- not(aiBrain[M27Overseer.refiActiveEnemyBrains] > 1 and ScenarioInfo.Options.Share == 'FullShare')
        for iUnit, oUnit in tEnemiesInRange do
            if bDebugMessages == true then
                if M28UnitInfo.IsUnitValid(oUnit) then
                    LOG(sFunctionRef..': Considering enemy unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; Fraction complete='..oUnit:GetFractionComplete()..'; Is unit mobile air='..tostring(EntityCategoryContains(categories.AIR * categories.MOBILE, oUnit.UnitId))..'; Distance to tBaseLocation='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tBaseLocation))
                end
            end
            if Visible(aiBrain,oUnit) and oUnit.GetBlueprint and (oUnit:GetFractionComplete() < 1 or not(EntityCategoryContains(categories.AIR * categories.MOBILE, oUnit.UnitId))) then
                iMassFactor = 1
                --Is the unit within range of the aoe?
                iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tBaseLocation)
                if bDebugMessages == true then LOG(sFunctionRef..': Considering unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; Distance to base location='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tBaseLocation)..'; iAOE='..iAOE) end
                --Special logic for campaign
                if bCheckForCaptureTarget and oUnit[M28UnitInfo.refbIsCaptureTarget] and oUnit.CanTakeDamage then
                    if iCurDist <= iAOE + 3 then
                        iTotalDamage = iTotalDamage - 10000
                        if oUnit.UnitId == 'uec1902' then iTotalDamage = iTotalDamage - 50000 end --Black sun control centre
                    else
                        if oUnit.UnitId == 'uec1902' then iTotalDamage = iTotalDamage - 10000 end --Black sun control centre
                    end
                    if bDebugMessages == true then LOG(sFunctionRef..': oUnit is a capture target='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; reducing damage from bomb, iCurDist='..iCurDist..'; Damage after reduction (but may still have other units)='..iTotalDamage) end
                end
                if iCurDist <= iAOE then
                    --Is the unit shielded by more than 90% of our damage?
                    --IsTargetUnderShield(aiBrain, oTarget, iIgnoreShieldsWithLessThanThisCurHealth, bReturnShieldHealthInstead, bIgnoreMobileShields, bTreatPartCompleteAsComplete, bCumulativeShieldHealth)
                    if bCheckForShields and IsTargetUnderShield(aiBrain, oUnit, iShieldThreshold, false, false, nil, bCumulativeShieldHealthCheck, nearby) then iMassFactor = (iOptionalShieldReductionFactor or 0) end
                    if bDebugMessages == true then LOG(sFunctionRef..': Mass factor after considering if under shield='..iMassFactor..'; iOptionalShieldReductionFactor='..(iOptionalShieldReductionFactor or 'nil')..'; Is target under shield='..tostring(IsTargetUnderShield(aiBrain, oUnit, iShieldThreshold, false, false, nil, bCumulativeShieldHealthCheck))) end
                    if iMassFactor > 0 then
                        if bCheckForShields then
                            iCurShield, iMaxShield = shieldHealth(oUnit)
                        end
                        iCurHealth = iCurShield + oUnit:GetHealth()
                        iMaxHealth = iMaxShield + oUnit:GetMaxHealth()
                        --Set base mass value based on health
                        if not(iFactorIfWontKill == 1) then
                            if iDamage >= iMaxHealth or iDamage >= math.min(iCurHealth * 3, iCurHealth + 1000) then
                                --Do nothing - stick with default mass factor of 1
                            else
                                --Still some value in damaging a unit (as might get a second strike), but far less than killing it
                                if EntityCategoryContains(categories.EXPERIMENTAL, oUnit.UnitId) then

                                    iMassFactor = iMassFactor * math.min(math.max(0.5, iFactorIfWontKill), iDamage / math.max(iCurHealth * 1.5, iMaxHealth))
                                else
                                    iMassFactor = iMassFactor * math.min(iDamage / iMaxHealth, iFactorIfWontKill)
                                end
                            end
                        end
                        --Adjust for building size if specified (e.g. useful for if firing from unit with randomness factor)
                        iMassFactor = iMassFactor * GetBuildingSizeFactor(oUnit.UnitId)
                        if bDebugMessages == true then LOG(sFunctionRef..': oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; iMassFactor after considering if will kill it and how large it is='..iMassFactor..'; iFactorIfWontKill='..iFactorIfWontKill..'; Building size factor='..GetBuildingSizeFactor(oUnit.UnitId)) end
                        --Is the target mobile and not under construction? Then reduce to 20% as unit might dodge or not be there when bomb lands
                        if oUnit:GetFractionComplete() == 1 then
                            if EntityCategoryContains(categories.MOBILE, oUnit.UnitId) then
                                if iCurDist <= iMobileDamageDistThreshold then
                                    if oUnit:IsUnitState('Moving') then
                                        iMassFactor = iMassFactor * iMobileDamageFactorWithinThreshold
                                    else
                                        iMassFactor = iMassFactor * iMobileDamageNotMovingWithinThreshold
                                    end
                                else
                                    if oUnit:IsUnitState('Moving') then
                                        iMassFactor = iMassFactor * iMobileDamageFactorOutsideThresholdMoving
                                    else
                                        iMassFactor = iMassFactor * iMobileDamageFactorOutsideThreshold
                                    end
                                end
                                --Is it a mex that will be killed outright and/or a volatile structure? Then increase the value of killing it
                            elseif iMassFactor >= 1 and EntityCategoryContains(categories.MASSEXTRACTION + M28UnitInfo.refCategoryVolatile, oUnit.UnitId) then iMassFactor = iMassFactor * 1.75
                            end
                        end
                        if bT3ArtiShotReduction then
                            iMassFactor = iMassFactor * iT3ArtiMissedShotFactor
                        end
                        --Increase mass factor for ACUs if we are in assassination or campaign
                        if EntityCategoryContains(categories.COMMAND, oUnit.UnitId) then
                            iMassFactor = iMassFactor * iACUExtraFactor
                        end

                        --Increase mass factor for special category specified
                        if iOptionalSpecialCategoryDamageFactor and EntityCategoryContains(iOptionalSpecialCategory, oUnit.UnitId) then iMassFactor = iMassFactor * iOptionalSpecialCategoryDamageFactor end

                        iTotalDamage = iTotalDamage + (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) * oUnit:GetFractionComplete() * iMassFactor
                        --Increase further for SML and SMD that might have a missile
                        if EntityCategoryContains(M28UnitInfo.refCategorySML - M28UnitInfo.refCategoryBattleship, oUnit.UnitId) then
                            if oUnit:GetFractionComplete() == 1 then
                                iTotalDamage = iTotalDamage + 12000 * math.min(iMassFactor, 1)
                            end
                        elseif EntityCategoryContains(M28UnitInfo.refCategorySMD, oUnit.UnitId) then
                            if oUnit:GetFractionComplete() == 1 then
                                iTotalDamage = iTotalDamage + 3600 * math.min(iMassFactor, 1)
                                --Also increase if we have a nuke launcher more than 35% complete

                                local function HaveSML(oBrain)
                                    local tFriendlyNukes = oBrain:GetListOfUnits(M28UnitInfo.refCategorySML, false, true)
                                    if M28Utilities.IsTableEmpty(tFriendlyNukes) == false then
                                        for iUnit, oUnit in tFriendlyNukes do
                                            if oUnit:GetFractionComplete() == 1 then
                                                if oUnit:GetWorkProgress() >= 0.35 then
                                                    return true
                                                elseif oUnit.GetNukeSiloAmmoCount and oUnit:GetNukeSiloAmmoCount() >= 1 then
                                                    return true
                                                end
                                            end
                                        end
                                    end
                                    return false
                                end
                                local bHaveFriendlySMLNearlyLoaded = false
                                if not(bHaveFriendlySMLNearlyLoaded) then
                                    for iBrain, oBrain in M28Team.tTeamData[aiBrain.M28Team][M28Team.subreftoFriendlyActiveM28Brains] do
                                        if not(oBrain == aiBrain) then
                                            if HaveSML(oBrain) then
                                                bHaveFriendlySMLNearlyLoaded = true
                                                break
                                            end
                                        end
                                    end
                                end
                                if bHaveFriendlySMLNearlyLoaded then
                                    iTotalDamage = iTotalDamage + 10000
                                end
                            end
                        end
                        if bDebugMessages == true then LOG(sFunctionRef..': Finished considering the unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; iTotalDamage='..iTotalDamage..';refiUnitMassCost='..oUnit[M28UnitInfo.refiUnitMassCost]..'; oUnit:GetFractionComplete()='..oUnit:GetFractionComplete()..'; iMassFactor after considering if unit is mobile='..iMassFactor..'; distance between unit and target='..M28Utilities.GetDistanceBetweenPositions(tBaseLocation, oUnit:GetPosition())) end
                    end
                end

            end
        end
        if bCheckForCaptureTarget and M28Utilities.IsTableEmpty(tLZOrWZData[M28Map.subreftoUnitsToCapture]) == false then
            if bDebugMessages == true then LOG(sFunctionRef..': Have capture targets for this zone') end
            for iCaptureTarget, oCaptureTarget in tLZOrWZData[M28Map.subreftoUnitsToCapture] do
                iCurDist = M28Utilities.GetDistanceBetweenPositions(oCaptureTarget:GetPosition(), tBaseLocation)
                if M28UnitInfo.IsUnitValid(oCaptureTarget) and iCurDist <= iAOE + 3 then
                    iTotalDamage = iTotalDamage - 10000
                    if oCaptureTarget.UnitId == 'uec1902' then iTotalDamage = iTotalDamage - 60000 end --Black sun control centre
                elseif iCurDist <= iAOE + 45 then
                    iTotalDamage = iTotalDamage - 5000
                    if oCaptureTarget.UnitId == 'uec1902' then iTotalDamage = iTotalDamage - 30000 end --Black sun control centre
                end
                if bDebugMessages == true then LOG(sFunctionRef..': oCaptureTarget='..(oCaptureTarget.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oCaptureTarget) or 'nil')..'; damage after update='..iTotalDamage) end
            end
        end
    end
    if bDebugMessages == true then LOG(sFunctionRef..': Finished going through units in the aoe, iTotalDamage in mass='..iTotalDamage..'; tBaseLocation='..repru(tBaseLocation)..'; iAOE='..iAOE..'; iDamage='..iDamage) end

    M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerEnd)
    return iTotalDamage
end
    local function Shielded(brain,target,threshold)
        if not Visible(brain,target) then return false end
        return IsTargetUnderShield(brain,target,math.max(0.01,threshold or 0))
    end
    return Damage,Shielded
end
