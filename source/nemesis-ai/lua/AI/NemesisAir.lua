-- Nemesis AI. Derived from maudlin27's M28AI v326, CC BY-NC-SA 4.0.
-- Bind to the active runtime explicitly. Do not start a second unit manager.
iVariantVerifyAirAAChecks = 0
iVariantVerifyAirAAMismatches = 0
function Bind(M28Utilities, M28UnitInfo, M28Team, M28Map, M28Orders, M28Logic,
        M28Conditions, M28Overseer, M28Profiler, TargetUnitWithAirAA, AddAssignedAttacker,
        PlanAirSortie, AirSortieTarget, refiStrikeDamageAssigned, IsThereAAInZone, DoesEnemyHaveAAThreatAlongPath, AirScreenHazards, AirScreenClear)


-- Never inspect current target properties until the owning army has a contact.
local function Contact(brain, unit, seenOnly)
    if not brain or not unit or IsDestroyed(unit) or not unit.GetBlip then return false end
    local army = brain:GetArmyIndex()
    local blip = unit:GetBlip(army)
    if not blip or IsDestroyed(blip) or blip:IsKnownFake(army) then return false end
    return (blip:IsSeenNow(army) or not seenOnly and
        ((blip.IsOnRadar and blip:IsOnRadar(army)) or (blip.IsOnOmni and blip:IsOnOmni(army))
        or (blip.IsOnSonar and blip:IsOnSonar(army)))) and M28UnitInfo.IsUnitValid(unit)
end

-- A real sighting is required to inspect a victim's hull or kill payout.
local function Visible(brain, unit, role)
    if not Contact(brain, unit, true) or not AirSortieTarget(brain, unit, role) then return false end
    local index = brain:GetArmyIndex()
    local contact = unit:GetBlip(index)
    return contact and contact:IsSeenNow(index) and not contact:IsKnownFake(index)
end


local parsedRestrictions = {}
local function RestrictionMatches(expression, id)
    if not expression or expression == '' then return false end
    local category = parsedRestrictions[expression]
    if category == nil then
        -- Moho unites comma-separated groups and intersects the words
        -- within a group. The native parser does not treat '+' as union.
        local ok, result = pcall(ParseEntityCategory, expression)
        category = ok and result or false
        parsedRestrictions[expression] = category
    end
    if not category then return nil end
    return EntityCategoryContains(category, id)
end

-- A short firing window bounds fighter/gunship commitment. Bombers retain
-- M28's recorded per-pass strike budget and its removal accounting.
local function WeaponDamageAgainst(unit, target, seconds, sourceLayer, groundAAOnly)
    local damage = 0
    local layer = target:GetCurrentLayer()
    for _, weapon in unit:GetBlueprint().Weapon or {} do
        local caps = weapon.FireTargetLayerCapsTable and weapon.FireTargetLayerCapsTable[sourceLayer or 'Air']
        if caps and string.find('|'..caps..'|', '|'..layer..'|', 1, true)
            and not weapon.DummyWeapon and not weapon.ManualFire and not weapon.FireOnDeath
            and (not weapon.EnabledByEnhancement or unit.HasEnhancement and unit:HasEnhancement(weapon.EnabledByEnhancement))
            and weapon.WeaponCategory ~= 'Death'
            and (not groundAAOnly or weapon.WeaponCategory == 'Anti Air' and weapon.CannotAttackGround == false
                and weapon.DamageType == 'Normal' and not weapon.CountedProjectile and not weapon.NukeWeapon
                and not weapon.OverChargeWeapon and not weapon.BelowWaterTargetsOnly)
            and (weapon.Damage or 0) > 0 and (layer == 'Air' or not weapon.CannotAttackGround)
            and (not weapon.TargetRestrictOnlyAllow or weapon.TargetRestrictOnlyAllow == ''
                or RestrictionMatches(weapon.TargetRestrictOnlyAllow, target.UnitId))
            and (not weapon.TargetRestrictDisallow or weapon.TargetRestrictDisallow == ''
                or RestrictionMatches(weapon.TargetRestrictDisallow, target.UnitId) == false) then
            local salvo = math.max(1, weapon.MuzzleSalvoSize or 1)
            local cycle = math.max(1 / math.max(0.01, weapon.RateOfFire or 1),
                (salvo - 1) * (weapon.MuzzleSalvoDelay or 0))
            damage = damage + weapon.Damage * salvo * math.max(1, weapon.DoTPulses or 1)
                * (seconds and seconds / cycle or 1)
        end
    end
    return damage
end

local function ShieldBudget(brain, target)
    local shield = target.MyShield
    if not shield or type(shield.GetMaxHealth) ~= 'function' then return 0 end
    if Contact(brain, target, true) and type(shield.GetHealth) == 'function' then return math.max(0, shield:GetHealth()) end
    return math.max(0, shield:GetMaxHealth())
end

local function TrackedAgainst(unit, target)
    local queue = unit[M28Orders.reftiLastOrders]
    local current = queue and queue[1]
    if not current then return false end
    if current[M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueAttack then
        return current[M28Orders.subrefoOrderUnitTarget] == target
    end
    local kind = current[M28Orders.subrefiOrderType]
    local point = current[M28Orders.subreftOrderPosition]
    return (kind == M28Orders.refiOrderIssueMove or kind == M28Orders.refiOrderIssueAggressiveMove
        or kind == M28Orders.refiOrderIssueGroundAttack) and point
        and M28Utilities.GetDistanceBetweenPositions(point, target:GetPosition()) < 0.1
end

local function AssignAirAATargets(tAvailableAirAA, tEnemyTargets, iTeam, iAirSubteam, tExistingThreatAssignedByUnitRef, bLastEnemiesToTarget, bSendAllAirAA)
    --bLastEnemiesToTarget - if this is true, then will assign more air units than normal to deal with the threat
    local bDebugMessages = false if M28Profiler.bGlobalDebugOverride == true then   bDebugMessages = true end
    local sFunctionRef = 'AssignAirAATargets'
    M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerStart)

    for i=table.getn(tAvailableAirAA),1,-1 do
        if not M28UnitInfo.IsUnitValid(tAvailableAirAA[i]) then table.remove(tAvailableAirAA,i) end
    end
    local observer = tAvailableAirAA[1] and tAvailableAirAA[1]:GetAIBrain()
    local contacts = {}
    for _, target in tEnemyTargets or {} do
        if Contact(observer, target, false) then table.insert(contacts, target) end
    end
    tEnemyTargets = contacts
    if not observer or not contacts[1] then
        M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerEnd)
        return
    end
    -- Radar identifies the blueprint, not current hull or transported units.
    -- Cache each contact's permitted strength for this assignment pass only.
    local threat, visual = {}, {}
    local function EnemyThreat(target)
        if threat[target] == nil then
            visual[target] = Contact(observer, target, true)
            threat[target] = M28UnitInfo.GetAirThreatLevel({target}, true, true, false, true, true, true, not visual[target])
        end
        return threat[target]
    end
    local tStartPoint = {M28Team.tAirSubteamData[iAirSubteam][M28Team.reftAirAsfSupportPoint][1], M28Team.tAirSubteamData[iAirSubteam][M28Team.reftAirAsfSupportPoint][2], M28Team.tAirSubteamData[iAirSubteam][M28Team.reftAirAsfSupportPoint][3]}

    --Copy of M28Utiliteis function (for speed)
    local function GetRoughDistanceBetweenPositions(tPosition1, tPosition2)
        --If want a rough indication of proximity but it isnt as important as speed
        return math.max(math.abs(tPosition1[1] - tPosition2[1]), math.abs(tPosition1[3] - tPosition2[3]))
    end
    --local bDontCheckPlayableArea = not(M28Map.bIsCampaignMap) --Can have issues with air units not receiving orders which might be caused by air units going outside the playable area

    --local iAvailableAirSize = table.getn(tAvailableAirAA)
    local iEnemyTargetSize = table.getn(tEnemyTargets)
    local iClosestUnitDist, oClosestUnit, iCurDist, iCurValueAssigned, iThreatWanted, iClosestAARef
    local iCurLoopCount
    local iMaxLoopCount = 200 --Wont assign more than this number of AA units to a particular target, partly as an infinite loop check, and partly to avoid too much on a single unit (e.g. czar or ahwassa)
    local tEnemyAirAAAndCargoUnits = {}

    local tPriorityEnemyTargets
    if M28Team.tTeamData[iTeam][M28Team.refiEnemyAirToGroundThreat] >= 10000 then
        local tCzarsAndExpBombers = EntityCategoryFilterDown(M28UnitInfo.refCategoryCzar + categories.BOMBER * categories.EXPERIMENTAL, tEnemyTargets)
        if M28Utilities.IsTableEmpty(tCzarsAndExpBombers) == false then
            tPriorityEnemyTargets = tCzarsAndExpBombers
        end
    end

    -- One fighter pool per assignment pass. Movement waits for the next beat.
    -- Group adjacent entries so each new pick only rescans the winner's block.
    -- Both levels use strict < in the original order, including exact ties.
    local poolSize = table.getn(tAvailableAirAA)
    local dense = not bDebugMessages
    if dense then
        local seen = 0
        for key, unit in tAvailableAirAA do
            seen = seen + 1
            if key ~= seen then dense = false break end
        end
        dense = dense and seen == poolSize
    end
    local remaining = poolSize
    local positions, distance, best, taken = {}, {}, {}, {}
    local block = 16
    local function HaveFighters()
        if dense then return remaining > 0 end
        return not M28Utilities.IsTableEmpty(tAvailableAirAA)
    end

    local function ConsiderAttackingUnit(oEnemyUnit, iThreatToAssign)
        iCurLoopCount = 0
        iCurValueAssigned = (tExistingThreatAssignedByUnitRef[oEnemyUnit.EntityId] or 0)
        if iCurValueAssigned >= iThreatToAssign or not HaveFighters() then return end
        local tBasePosition = oEnemyUnit:GetPosition()
        if dense then
            if not positions[1] then
                for i = 1, poolSize do positions[i] = tAvailableAirAA[i]:GetPosition() end
            end
            local tx, tz = tBasePosition[1], tBasePosition[3]
            local abs, max, min = math.abs, math.max, math.min
            for first = 1, poolSize, block do
                local closest, index = 100000, false
                for i = first, min(first + block - 1, poolSize) do
                    if not taken[i] then
                        local pos = positions[i]
                        local d = max(abs(tx - pos[1]), abs(tz - pos[3]))
                        distance[i] = d
                        if d < closest then closest, index = d, i end
                    end
                end
                best[first] = index
            end
            while remaining > 0 and iCurValueAssigned < iThreatToAssign and iCurLoopCount < iMaxLoopCount do
                iCurLoopCount = iCurLoopCount + 1
                local winner, selected, closest = false, false, 100000
                for first = 1, poolSize, block do
                    local i = best[first]
                    if i and distance[i] < closest then
                        winner, selected, closest = first, i, distance[i]
                    end
                end
                if not selected then break end
                if M28Utilities.bVariantVerifyNative then
                    local refDist, refIndex = 100000, false
                    for i, unit in tAvailableAirAA do
                        if not taken[i] then
                            local d = GetRoughDistanceBetweenPositions(tBasePosition, unit:GetPosition())
                            if d < refDist then refDist, refIndex = d, i end
                        end
                    end
                    iVariantVerifyAirAAChecks = iVariantVerifyAirAAChecks + 1
                    if closest ~= refDist or selected ~= refIndex then
                        iVariantVerifyAirAAMismatches = iVariantVerifyAirAAMismatches + 1
                        LOG('VERIFY MISMATCH AirAA nearest fighter')
                        selected, closest = refIndex, refDist
                        winner = selected - math.mod(selected - 1, block)
                    end
                end
                local unit = tAvailableAirAA[selected]
                if not unit.Dead then TargetUnitWithAirAA(unit, oEnemyUnit, closest) end
                iCurValueAssigned = iCurValueAssigned + M28UnitInfo.GetAirThreatLevel({unit}, false, true, false, true, true, true)
                taken[selected] = true
                remaining = remaining - 1
                if remaining == 0 or iCurValueAssigned >= iThreatToAssign then break end
                local nextDistance, nextIndex = 100000, false
                for i = winner, min(winner + block - 1, poolSize) do
                    if not taken[i] and distance[i] < nextDistance then
                        nextDistance, nextIndex = distance[i], i
                    end
                end
                best[winner] = nextIndex
            end
            return
        end
        while iCurValueAssigned < iThreatToAssign do
            iCurLoopCount = iCurLoopCount + 1
            if iCurLoopCount > iMaxLoopCount then break end
            iClosestUnitDist = 100000
            for iAAUnit, oAAUnit in tAvailableAirAA do
                iCurDist = GetRoughDistanceBetweenPositions(tBasePosition, oAAUnit:GetPosition())
                if iCurDist < iClosestUnitDist then
                    iClosestUnitDist = iCurDist
                    oClosestUnit = oAAUnit
                    iClosestAARef = iAAUnit
                end
            end
            if bDebugMessages == true then
                local iEnemyPlateauOrZero, iEnemyLandOrWaterZone = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(oClosestUnit:GetPosition())
                LOG(sFunctionRef..': iClosestUnitDist='..iClosestUnitDist..'; oClosestUnit='..oClosestUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oClosestUnit)..'; will issue attack order if far away and have visibility; iEnemyPlateauOrZero='..iEnemyPlateauOrZero..'; iEnemyLandOrWaterZone='..iEnemyLandOrWaterZone..' tBasePosition='..repru(tBasePosition)..'; In playable area='..tostring(M28Conditions.IsLocationInPlayableArea(tBasePosition))..'; Can see enemy='..tostring(M28UnitInfo.CanSeeUnit(oClosestUnit:GetAIBrain(), oEnemyUnit))..'; enemy unit pos='..repru(oEnemyUnit:GetPosition())..'; terrain height='..GetTerrainHeight(oEnemyUnit:GetPosition()[1],oEnemyUnit:GetPosition()[3])..'; currentlayer='..oEnemyUnit:GetCurrentLayer())
            end
            if not(oClosestUnit.Dead) then --redundancy
                TargetUnitWithAirAA(oClosestUnit, oEnemyUnit, iClosestUnitDist)
            end
            iCurValueAssigned = iCurValueAssigned + M28UnitInfo.GetAirThreatLevel({ oClosestUnit }, false, true, false, true, true, true)
            table.remove(tAvailableAirAA, iClosestAARef)
            if M28Utilities.IsTableEmpty(tAvailableAirAA) then break end
        end
    end

    if tPriorityEnemyTargets then
        for iEnemyUnit, oEnemyUnit in tPriorityEnemyTargets do
            if M28UnitInfo.IsUnitValid(oEnemyUnit) then --redundancy due to lua message that saw once
                iThreatWanted = EnemyThreat(oEnemyUnit)
                if bLastEnemiesToTarget then iThreatWanted = iThreatWanted * 3 end
                ConsiderAttackingUnit(oEnemyUnit, iThreatWanted)
                if not HaveFighters() then break end
            end
        end
    end

    if HaveFighters() then
        if bDebugMessages == true then LOG(sFunctionRef..': About to cycle through each enemy target, iEnemyTargetSize='..iEnemyTargetSize) end

        local tiDistPerTarget = {}
        for iCurEnemyUnit = 1, iEnemyTargetSize do
            tiDistPerTarget[iCurEnemyUnit] = M28Utilities.GetDistanceBetweenPositions(tEnemyTargets[iCurEnemyUnit]:GetPosition(), tStartPoint)
        end
        for iEntry, iDist in M28Utilities.SortTableByValue(tiDistPerTarget, false) do
            local oEnemyUnit = tEnemyTargets[iEntry]
            iThreatWanted = EnemyThreat(oEnemyUnit)
            --Increase threat to assign to AA units
            if EntityCategoryContains(M28UnitInfo.refCategoryAntiAir + categories.EXPERIMENTAL, oEnemyUnit.UnitId) then
                iThreatWanted = iThreatWanted * 3
                table.insert(tEnemyAirAAAndCargoUnits, oEnemyUnit) --Will want to assign more if have spare AirAA
            elseif visual[oEnemyUnit] and EntityCategoryContains(M28UnitInfo.refCategoryTransport, oEnemyUnit.UnitId) and oEnemyUnit.GetCargo and M28Utilities.IsTableEmpty(oEnemyUnit:GetCargo()) == false then
                iThreatWanted = iThreatWanted * 4
                table.insert(tEnemyAirAAAndCargoUnits, oEnemyUnit) --Will want to assign more if have spare AirAA
            end
            if bLastEnemiesToTarget then
                iThreatWanted = math.max(iThreatWanted, oEnemyUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oEnemyUnit))
                iThreatWanted = iThreatWanted * 3
            end
            if bDebugMessages == true then LOG(sFunctionRef..': Dist based approach, iEntry='..iEntry..'; iDist='..iDist..'; enemy unit='..tEnemyTargets[iEntry].UnitId..M28UnitInfo.GetUnitLifetimeCount(tEnemyTargets[iEntry])..'; iThreatWanted='..iThreatWanted) end

            ConsiderAttackingUnit(oEnemyUnit, iThreatWanted)
            if not HaveFighters() then break end
        end
        if bDebugMessages == true then LOG(sFunctionRef..': Finished initial cycling through enemy targets, is tAvailableAirAA empty='..tostring(M28Utilities.IsTableEmpty(tAvailableAirAA))..'; is tEnemyAirAAAndCargoUnits empty='..tostring(M28Utilities.IsTableEmpty(tEnemyAirAAAndCargoUnits))..'; bLastEnemiesToTarget='..tostring(bLastEnemiesToTarget or false)..'; bSendAllAirAA='..tostring(bSendAllAirAA or false)) end
        if HaveFighters() and M28Utilities.IsTableEmpty(tEnemyAirAAAndCargoUnits) == false then
            --Assign more threat to enemy AirAA units since where there's 1 more are likely to follow, and want to overwhelm; dont bother sorting for performacne reasons (as this means we have already assigned air units to every enemy air unit)
            for iUnit, oUnit in tEnemyAirAAAndCargoUnits do
                iThreatWanted = EnemyThreat(oUnit) * 7 --Will reset the cur assigned threat to 0 when calling below funciton, ehnce doing *3 here is in addition to what assigned before
                ConsiderAttackingUnit(oUnit, iThreatWanted)
                if not HaveFighters() then break end
            end
            if HaveFighters() and (bSendAllAirAA or table.getn(tEnemyAirAAAndCargoUnits) >= 5) then
                for iUnit, oUnit in tEnemyAirAAAndCargoUnits do
                    iThreatWanted = EnemyThreat(oUnit) * 16 --Will reset the cur assigned threat to 0 when calling below funciton, ehnce doing *3 here is in addition to what assigned before
                    ConsiderAttackingUnit(oUnit, iThreatWanted)
                    if not HaveFighters() then break end
                end
            end
            if bDebugMessages == true then LOG(sFunctionRef..': Finished sending at higher threat factors, is tAvailableAirAA empty='..tostring(M28Utilities.IsTableEmpty(tAvailableAirAA))) end
            if bSendAllAirAA and HaveFighters() then
                if bDebugMessages == true then LOG(sFunctionRef..': Will now send at massive threat factor') end
                for iUnit, oUnit in tEnemyAirAAAndCargoUnits do
                    iThreatWanted = EnemyThreat(oUnit) * 100 --Will reset the cur assigned threat to 0 when calling below funciton, ehnce doing *3 here is in addition to what assigned before
                    ConsiderAttackingUnit(oUnit, iThreatWanted)
                    if not HaveFighters() then break end
                end
            end
        end
    end
    if bDebugMessages == true then LOG(sFunctionRef..': End of code, is table of available airaa empty='..tostring(M28Utilities.IsTableEmpty(tAvailableAirAA))) end
    -- Restore the input list in order, once, for the next priority pass.
    if dense and remaining < poolSize then
        local write = 1
        for i = 1, poolSize do
            if not taken[i] then
                tAvailableAirAA[write] = tAvailableAirAA[i]
                write = write + 1
            end
        end
        for i = poolSize, write, -1 do table.remove(tAvailableAirAA) end
    end
    M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerEnd)
end

local function StrikeHullBudget(brain, target, bomber, special)
    local maximum = target:GetMaxHealth()
    if special or M28Map.bIsCampaignMap or not bomber or not brain or not brain.M28AI
            or brain.Human or brain.BrainType ~= 'AI' or bomber[M28UnitInfo.refbEasyBrain]
            or not EntityCategoryContains(categories.STRUCTURE - categories.EXPERIMENTAL - categories.COMMAND, target.UnitId) then
        return maximum
    end
    local army = brain:GetArmyIndex()
    local blip = target.GetBlip and target:GetBlip(army)
    if not blip or blip:IsKnownFake(army) or not blip:IsSeenNow(army)
            or target:GetFractionComplete() < 1 then return maximum end
    local hp = target:GetHealth()
    if hp <= 0 or hp >= maximum then return maximum end
    local bp = target:GetBlueprint()
    local regen = bp.Defense and bp.Defense.RegenRate or 0
    if regen <= 0 then return hp end
    local flight = bomber:GetBlueprint().Air
    if not flight or not flight.MaxAirspeed or flight.MaxAirspeed <= 0 then return maximum end
    local travel = M28Utilities.GetDistanceBetweenPositions(bomber:GetPosition(), target:GetPosition()) / flight.MaxAirspeed
    return math.min(maximum, hp + regen * travel)
end

-- The ordinary strike allowance covers flak losses. A coordinated
-- sortie can double it for a cruiser in a formation.
local cruiserAllowance = 1.5
local navalWaveMinimum = 24
local function CruiserSalvo(target, targets, count)
    if count >= navalWaveMinimum and targets[2] and EntityCategoryContains(M28UnitInfo.refCategoryCruiser, target.UnitId) then
        return 2
    end
end

local function AssignTorpOrBomberTargets(tAvailableBombers, tEnemyTargets, iAirSubteam, bForceGroundFire, bTargetAAAndShieldsFirst, bIgnoreMicro, iOptionalOverkillFactor)
    --NOTE: If want to prioritise by category then do by changing tEnemyTargets and calling this function multiple times
    --iOptionalOverkillFactor - e.g. if 2 then will send twice as many units as normal (intended where we still have available torp bombers after considering targets)

    local bDebugMessages = false if M28Profiler.bGlobalDebugOverride == true then   bDebugMessages = true end
    local sFunctionRef = 'AssignTorpOrBomberTargets'
    M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerStart)

    for i=table.getn(tAvailableBombers),1,-1 do
        if not M28UnitInfo.IsUnitValid(tAvailableBombers[i]) then table.remove(tAvailableBombers,i) end
    end
    local observer = tAvailableBombers[1] and tAvailableBombers[1]:GetAIBrain()
    local contacts = {}
    for _, target in tEnemyTargets or {} do
        if Contact(observer, target, false) then table.insert(contacts, target) end
    end
    tEnemyTargets = contacts
    if not observer or not contacts[1] then
        M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerEnd)
        return
    end
    if bDebugMessages == true then LOG(sFunctionRef..': Start of code at time='..GetGameTimeSeconds()..'; bIgnoreMicro='..tostring(bIgnoreMicro or false)..'; Likely team='..(tAvailableBombers[1]:GetAIBrain().M28Team or 'nil')) end

    if bTargetAAAndShieldsFirst then
        if bDebugMessages == true then LOG(sFunctionRef..': Will split up targets between those iwth AA category and those without; also priority enemy ACUs ahead of all this, mass cost of available bombers='..M28UnitInfo.GetMassCostOfUnits(tAvailableBombers)) end
        if M28Team.tAirSubteamData[iAirSubteam][M28Team.subrefiOurT1ToT3BomberThreat] >= 2000 and EntityCategoryContains(M28UnitInfo.refCategoryBomber, tAvailableBombers[1].UnitId) then
            local tEnemyACU = EntityCategoryFilterDown(categories.COMMAND, tEnemyTargets)
            if bDebugMessages == true then LOG(sFunctionRef..': is table of enemy ACU empty='..tostring(M28Utilities.IsTableEmpty(tEnemyACU))) end
            if M28Utilities.IsTableEmpty(tEnemyACU) == false then
                if M28UnitInfo.GetMassCostOfUnits(tAvailableBombers) >= 15000 then
                    AssignTorpOrBomberTargets(tAvailableBombers, tEnemyACU, iAirSubteam, bForceGroundFire, false, bIgnoreMicro)
                end
            end
        end
        if M28Utilities.IsTableEmpty(tAvailableBombers) == false then
            local iSearchCategory = M28UnitInfo.refCategoryGroundAA + M28UnitInfo.refCategoryFixedShield + M28UnitInfo.refCategoryMobileLandShield + M28UnitInfo.refCategoryShieldBoat
            local tEnemyAAAndShields = EntityCategoryFilterDown(iSearchCategory, tEnemyTargets)
            if M28Utilities.IsTableEmpty(tEnemyAAAndShields) then
                if bDebugMessages == true then LOG(sFunctionRef..': Have no enemy AA so will call this again and assign targets to all enemy units, without order to target AA first') end
                AssignTorpOrBomberTargets(tAvailableBombers, tEnemyTargets, iAirSubteam, bForceGroundFire, false, bIgnoreMicro)
            else
                if bDebugMessages == true then LOG(sFunctionRef..': Will call this function again targeting just the enemy AA units') end
                AssignTorpOrBomberTargets(tAvailableBombers, tEnemyAAAndShields, iAirSubteam, bForceGroundFire, false, bIgnoreMicro)
                if bDebugMessages == true then LOG(sFunctionRef..': Have finished targeting the enemy AA units, is available bombers empty='..tostring(M28Utilities.IsTableEmpty(tAvailableBombers))) end
                if M28Utilities.IsTableEmpty(tAvailableBombers) == false then
                    if bDebugMessages == true then LOG(sFunctionRef..': Still have available bombers so will target all units') end
                    local tOtherTargets = EntityCategoryFilterDown(categories.ALLUNITS - iSearchCategory, tEnemyTargets)
                    if M28Utilities.IsTableEmpty(tOtherTargets) == false then
                        AssignTorpOrBomberTargets(tAvailableBombers, tOtherTargets, iAirSubteam, bForceGroundFire, false, bIgnoreMicro)
                    end
                end
            end
        end
    else

        --Copy of M28Utiliteis function (for speed)
        local function GetRoughDistanceBetweenPositions(tPosition1, tPosition2)
            --If want a rough indication of proximity but it isnt as important as speed
            return math.max(math.abs(tPosition1[1] - tPosition2[1]), math.abs(tPosition1[3] - tPosition2[3]))
        end



        --local iAvailableAirSize = table.getn(tAvailableBombers)
        local iEnemyTargetSize = table.getn(tEnemyTargets)
        local iTotalStrikeDamageWanted
        if bDebugMessages == true then LOG(sFunctionRef..': About to cycle through torp bomber targets, iEnemyTargetSize='..iEnemyTargetSize..'; Time='..GetGameTimeSeconds()) end

        --First order enemy units by distance
        local tRallyPoint = M28Team.tAirSubteamData[iAirSubteam][M28Team.reftAirRallyPoint]
        local toEnemyUnitsByDistance = {}
        for iUnit, oUnit in tEnemyTargets do
            local distance = GetRoughDistanceBetweenPositions(oUnit:GetPosition(), tRallyPoint)
            local value = 1
            if Contact(observer, oUnit, true) then
                local bp = oUnit:GetBlueprint()
                local mass = bp.Economy and bp.Economy.BuildCostMass or 0
                local hull = math.max(1, oUnit:GetHealth() + ShieldBudget(observer, oUnit) - (oUnit[refiStrikeDamageAssigned] or 0))
                -- Prefer effective damage per replacement cost, with existing
                -- priority target groups still defining strategic urgency.
                value = 1 + math.min(4, mass / hull)
            end
            toEnemyUnitsByDistance[iUnit] = (30 + distance) / value
        end

        local aiBrain
        local bTorpBombers = false
        local iUnitTorpDefenceCount
        if tAvailableBombers[1] then
            aiBrain = tAvailableBombers[1]:GetAIBrain()
            if EntityCategoryContains(M28UnitInfo.refCategoryTorpBomber, tAvailableBombers[1].UnitId) then
                bTorpBombers = true
                iUnitTorpDefenceCount = 0
                -- Entries in toEnemyUnitsByDistance are numbers. Read defenses from the actual ships.
                for iUnit, oUnit in tEnemyTargets do
                    if oUnit[M28UnitInfo.refiTorpedoDefenceCount] then iUnitTorpDefenceCount = iUnitTorpDefenceCount + oUnit[M28UnitInfo.refiTorpedoDefenceCount] end
                end
            end
        else
            for iUnit, oUnit in tAvailableBombers do
                aiBrain = oUnit:GetAIBrain()
                break
            end
        end
        local bIssueAttackUnitOrder
        --Go through enemy units by distance to rally point (so target the nearest ones first)
        local bDontCheckPlayableArea = not(M28Map.bIsCampaignMap)
        local iEnemyTorpDefenceCount, bAlreadyRecorded
        local bBlockingShoreline, iAngleToRally

        for iCurEnemyUnit, iDistance in M28Utilities.SortTableByValue(toEnemyUnitsByDistance, false) do
            --for iCurEnemyUnit = iEnemyTargetSize, 1, -1 do
            local oEnemyUnit = tEnemyTargets[iCurEnemyUnit]

            if Contact(aiBrain, oEnemyUnit, false) and (bDontCheckPlayableArea or M28Conditions.IsLocationInPlayableArea(oEnemyUnit:GetPosition())) then
                iTotalStrikeDamageWanted = StrikeHullBudget(aiBrain, oEnemyUnit, tAvailableBombers[1], bForceGroundFire or bIgnoreMicro or iOptionalOverkillFactor)
                iTotalStrikeDamageWanted = iTotalStrikeDamageWanted + ShieldBudget(aiBrain, oEnemyUnit)
                if bTorpBombers then
                    iEnemyTorpDefenceCount = nil
                    if not(iEnemyTorpDefenceCount) then
                        local tCurWZData, tCurWZTeamData = M28Map.GetLandOrWaterZoneData(oEnemyUnit:GetPosition(), true, aiBrain.M28Team)
                        iEnemyTorpDefenceCount = math.max((iUnitTorpDefenceCount or 0), (tCurWZTeamData and tCurWZTeamData[M28Map.refiEnemyTorpDefenceCount] or 0))
                    end
                    if iEnemyTorpDefenceCount > 0 then
                        --Torp bombers seem weakiner in LOUD (and to lesser extent QUIET) so will be even more prudent re how many bombers we need
                        if M28Utilities.bLoudModActive then iTotalStrikeDamageWanted = math.max(math.min(iTotalStrikeDamageWanted * 4, iEnemyTorpDefenceCount * 400), iTotalStrikeDamageWanted * 1.8)
                        elseif M28Utilities.bQuietModActive then iTotalStrikeDamageWanted = math.max(math.min(iTotalStrikeDamageWanted * 3.5, iEnemyTorpDefenceCount * 325), iTotalStrikeDamageWanted * 1.5)
                        else iTotalStrikeDamageWanted = math.max(math.min(iTotalStrikeDamageWanted * 3, iEnemyTorpDefenceCount * 250), iTotalStrikeDamageWanted * 1.25)
                        end
                    else
                        if M28Utilities.bLoudModActive or M28Utilities.bQuietModActive then iTotalStrikeDamageWanted = iTotalStrikeDamageWanted * 1.25 end
                    end
                end

                local tBasePosition = oEnemyUnit:GetPosition()
                --If dealing with an anti-air unit then increase strike damage wanted by 50% to allow for some of the torps dying
                if EntityCategoryContains(M28UnitInfo.refCategoryCruiserCarrier, oEnemyUnit.UnitId) then
                    iTotalStrikeDamageWanted = iTotalStrikeDamageWanted * cruiserAllowance
                elseif EntityCategoryContains(M28UnitInfo.refCategoryStructureAA + categories.COMMAND + M28UnitInfo.refCategoryGroundAA * categories.TECH3, oEnemyUnit.UnitId) then
                    iTotalStrikeDamageWanted = iTotalStrikeDamageWanted * 1.2
                    if EntityCategoryContains(categories.COMMAND, oEnemyUnit.UnitId) and aiBrain then
                        --Check if under a fixed shield
                        local iShieldHealth = M28Logic.IsTargetUnderShield(aiBrain, oEnemyUnit, 0, true, false, true, true)
                        iTotalStrikeDamageWanted = iTotalStrikeDamageWanted + (iShieldHealth or 0)
                    end
                end
                if iOptionalOverkillFactor then iTotalStrikeDamageWanted = iTotalStrikeDamageWanted * iOptionalOverkillFactor end
                if bDebugMessages == true then LOG(sFunctionRef..': Considering targeting oEnemyUnit='..(oEnemyUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oEnemyUnit)..'; oEnemyUnit[refiStrikeDamageAssigned]='..(oEnemyUnit[refiStrikeDamageAssigned] or 'nil')..'; iTotalStrikeDamageWanted='..iTotalStrikeDamageWanted)..'; Can see unit='..tostring(M28UnitInfo.CanSeeUnit(aiBrain, oEnemyUnit))) end
                bAlreadyRecorded = false
                if M28Utilities.IsTableEmpty(M28Team.tAirSubteamData[iAirSubteam][M28Team.reftoActiveBomberTargets]) == false then
                    for iRecorded, oRecorded in M28Team.tAirSubteamData[iAirSubteam][M28Team.reftoActiveBomberTargets] do
                        if oRecorded == oEnemyUnit then bAlreadyRecorded = true break end
                    end
                end
                bBlockingShoreline = false
                if bTorpBombers and (oEnemyUnit[refiStrikeDamageAssigned] or 0) < iTotalStrikeDamageWanted * 1.5 then
                    --Based on basic sandbox test torps looked like most of them dropped their bombs around 12 short of the cruiser (a few were less than 12, and a very small % were a bit more than 12)
                    iAngleToRally = M28Utilities.GetAngleFromAToB(oEnemyUnit:GetPosition(), M28Team.tAirSubteamData[iAirSubteam][M28Team.reftAirRallyPoint])
                    local tLikelyDropPoint = M28Utilities.MoveInDirection(oEnemyUnit:GetPosition(), iAngleToRally, 12)
                    if tLikelyDropPoint and GetTerrainHeight(tLikelyDropPoint[1], tLikelyDropPoint[3]) >= M28Map.iMapWaterHeight then
                        bBlockingShoreline = true
                        iTotalStrikeDamageWanted = iTotalStrikeDamageWanted * 1.5 --some shots may hit shore
                    end
                    if bDebugMessages == true then M28Utilities.DrawLocation(tLikelyDropPoint) end
                end
                if not(bAlreadyRecorded) then table.insert(M28Team.tAirSubteamData[iAirSubteam][M28Team.reftoActiveBomberTargets], oEnemyUnit) end
                -- No yield during assignment. Rank the wing once per target,
                -- using its original order to break equal-distance ties.
                local ranked, distance, sent = {}, {}, {}
                local count = table.getn(tAvailableBombers)
                if (oEnemyUnit[refiStrikeDamageAssigned] or 0) < iTotalStrikeDamageWanted then
                    for index, bomber in tAvailableBombers do
                        if M28UnitInfo.IsUnitValid(bomber) then
                            distance[index] = GetRoughDistanceBetweenPositions(tBasePosition, bomber:GetPosition())
                            table.insert(ranked, index)
                        end
                    end
                    table.sort(ranked, function(a,b)
                        if distance[a] == distance[b] then return a < b end
                        return distance[a] < distance[b]
                    end)
                end
                local attempts = 0
                for _, index in ranked do
                    if attempts >= 200 or (oEnemyUnit[refiStrikeDamageAssigned] or 0) >= iTotalStrikeDamageWanted then break end
                    local oClosestUnit = tAvailableBombers[index]
                    if M28UnitInfo.IsUnitValid(oClosestUnit)
                        and Contact(oClosestUnit:GetAIBrain(), oEnemyUnit, false)
                        and WeaponDamageAgainst(oClosestUnit, oEnemyUnit) > 0 then
                        attempts = attempts + 1
                        local iClosestUnitDist = distance[index]
                        if bBlockingShoreline then
                            --Move until very close (assuming we are coming from the rally point or similar angle)
                            --Tried with >=20 dist and some of the shots would hit the shore; with 18 they seemed ok, same for 17, so will do 17
                            if iClosestUnitDist >= 17 and M28Utilities.GetAngleDifference(iAngleToRally, M28Utilities.GetAngleFromAToB(oClosestUnit:GetPosition(), M28Team.tAirSubteamData[iAirSubteam][M28Team.reftAirRallyPoint])) <= 80 then
                                M28Orders.IssueTrackedMove(oClosestUnit, oEnemyUnit:GetPosition(), 2, false, 'TrpBchBl', false)
                            else
                                M28Orders.IssueTrackedAttack(oClosestUnit, oEnemyUnit, false, 'ATrp', bIgnoreMicro)
                            end
                        else
                            --Attack if we already have an attack order on this unit, or we ahve visibility of it - decided ot comment out as had added  to try and avoid a bug with units not targeting but it was caused by somethign else, left commented out in case want to reintroduce at a later point
                            bIssueAttackUnitOrder = not(bForceGroundFire)
                            --if bIssueAttackUnitOrder then bIssueAttackUnitOrder = M28UnitInfo.CanSeeUnit(aiBrain, oEnemyUnit) end

                            if bIssueAttackUnitOrder then
                                M28Orders.IssueTrackedAttack(oClosestUnit, oEnemyUnit, false, 'ATrp', bIgnoreMicro)
                            else
                                --Bomber - use attackground; torp bomber - use attackmove
                                if EntityCategoryContains(M28UnitInfo.refCategoryTorpBomber, oClosestUnit.UnitId) then
                                    M28Orders.IssueTrackedAggressiveMove(oClosestUnit, oEnemyUnit:GetPosition(), 6, false, 'AMTrp', bIgnoreMicro)
                                else
                                    --Bomber - ground fire
                                    --IssueTrackedGroundAttack(oUnit,      tOrderPosition,         iDistanceToReissueOrder, bAddToExistingQueue, sOptionalOrderDesc, bOverrideMicroOrder, oOptionalLinkedUnitTarget)
                                    M28Orders.IssueTrackedGroundAttack(oClosestUnit, oEnemyUnit:GetPosition(), 1,                       false,              'ABGrn',            bIgnoreMicro,                   oEnemyUnit)
                                    if bDebugMessages == true then LOG(sFunctionRef..': Issued ground attack for oEnemyUnit='..oEnemyUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oEnemyUnit)..' at position '..repru(oEnemyUnit:GetPosition())) end
                                end
                            end
                        end
                        if TrackedAgainst(oClosestUnit, oEnemyUnit) then
                            AddAssignedAttacker(oEnemyUnit, oClosestUnit)
                            sent[index] = true
                        end
                        if bDebugMessages == true then LOG(sFunctionRef..': Will tell oClosestUnit='..oClosestUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oClosestUnit)..' with distance '..iClosestUnitDist..' to attack enemy oEnemyUnit='..oEnemyUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oEnemyUnit)..', strike damage of torp bomber='..oClosestUnit[M28UnitInfo.refiStrikeDamage]..'; assigned strike damage after including this='..oEnemyUnit[refiStrikeDamageAssigned]..'; bIssueAttackUnitOrder='..tostring(bIssueAttackUnitOrder or false)..'; oClosestUnit last order reprs='..reprs(oClosestUnit[M28Orders.reftiLastOrders])..'; target cur layer='..reprs(oEnemyUnit:GetCurrentLayer())..'; Will also remove unit from table of available bombers, iClosestTorpRef='..iClosestTorpRef) end
                    end
                end
                -- Only accepted orders consume an aircraft. Compact in place
                -- so the next target and the caller see the same wing order.
                if next(sent) then
                    local keep = 0
                    for i = 1, count do
                        if not sent[i] then
                            keep = keep + 1
                            tAvailableBombers[keep] = tAvailableBombers[i]
                        end
                    end
                    for i = keep + 1, count do tAvailableBombers[i] = nil end
                end
            end
            if M28Utilities.IsTableEmpty(tAvailableBombers) then break end
        end
    end
    if bDebugMessages == true then LOG(sFunctionRef..': end of code, is table of available bomers empty='..tostring(M28Utilities.IsTableEmpty(tAvailableBombers))) end
end

local Strategy = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua')

-- Intercept expansion workers before they finish their extractors.
-- Use the strike manager's target accounting and leave the original
-- scouting/engineer hunt intact when nothing worthwhile is visible.
local function OpeningRaid(bomber, sub, team)
    if not M28UnitInfo.IsUnitValid(bomber) then return false end
    local now = GetGameTimeSeconds()
    if now >= 390 or now < (bomber.NemesisRaidCheck or 0)
        or M28Map.bIsCampaignMap or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive
        or bomber[M28UnitInfo.refbSpecialMicroActive] or bomber[M28UnitInfo.refbProjectilesMeanShouldRefuel]
        or not (M28Orders.bDontConsiderCombinedArmy or bomber.M28Active)
        or not EntityCategoryContains(categories.TECH1, bomber.UnitId)
        or M28UnitInfo.GetUnitLifetimeCount(bomber) > 2
        or M28UnitInfo.GetUnitHealthPercent(bomber) < 0.8 then return false end
    local brain = bomber:GetAIBrain()
    local fuel = bomber:GetFuelRatio()
    if not brain.NemesisAI or brain.Human or (fuel >= 0 and fuel < 0.5) then return false end
    local from = bomber:GetPosition()
    local p, z = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(from)
    if not p or (z or 0) <= 0 then return false end

    local targets = (M28UnitInfo.refCategoryEngineer + M28UnitInfo.refCategoryMex + M28UnitInfo.refCategoryPower) * categories.TECH1
    local best, value, checked = nil, 0, 0
    for i, target in brain:GetUnitsAroundPoint(targets, from, 320, 'Enemy') do
        if i > 24 or checked >= 4 then break end
        if Visible(brain, target, 'bomber') and not target:IsUnitState('Attached')
            and (target[refiStrikeDamageAssigned] or 0) < target:GetHealth() then
            local point = target:GetPosition()
            local distance = M28Utilities.GetDistanceBetweenPositions(from, point)
            local worker = EntityCategoryContains(M28UnitInfo.refCategoryEngineer, target.UnitId)
            local mex = EntityCategoryContains(M28UnitInfo.refCategoryMex, target.UnitId)
            local weight = worker and 5 or (mex and 3 or 1)
            if worker and target:IsUnitState('Building') then weight = 8 end
            local damage = math.max(1, bomber[M28UnitInfo.refiStrikeDamage] or 200)
            local score = weight / ((120 + distance) * math.max(1, math.ceil(target:GetHealth() / damage)))
            if score > value then
                local area, intel = M28Map.GetLandOrWaterZoneData(point, true, team)
                if area and intel and not area[M28Map.subrefbPacifistArea]
                    and (intel[M28Map.subrefThreatEnemyShield] or 0) <= 0
                    and not IsThereAAInZone(intel, false, 0, 1)
                    and not M28Conditions.IsTargetNearActiveNukeTarget(point, team, 65) then
                    local dp, dz = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(point)
                    checked = checked + 1
                    if dp and (dz or 0) > 0 and not DoesEnemyHaveAAThreatAlongPath(team, p, z, dp, dz,
                        false, 1, 1, false, sub, true, false, from, false, point) then
                        best, value = target, score
                    end
                end
            end
        end
    end
    if best then
        local wing = {bomber}
        AssignTorpOrBomberTargets(wing, {best}, sub, false, false)
        if not wing[1] then return true end
    end
    bomber.NemesisRaidCheck = now + 4
    return false
end

-- Use the same AA estimates as the main manager. Change only how much
-- opposition this idle formation can tolerate, never the shared threat map.
local function VeteranObjective(brain, team, sub, origin, strength, plan, now)
    local p, z = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(origin)
    if not p or (z or 0) <= 0 then return end
    local data = M28Team.tAirSubteamData[sub]
    local ground = math.min(36000, strength * 0.24)
    local air = math.min(90000, strength * (data[M28Team.refbHaveAirControl] and 0.42 or 0.20))
    local function safe(point)
        if not M28Conditions.IsLocationInPlayableArea(point)
            or M28Conditions.IsTargetNearActiveNukeTarget(point, team, 65) then return false end
        local dp, dz = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(point)
        if not dp or (dz or 0) <= 0 then return false end
        local zone, intel = M28Map.GetLandOrWaterZoneData(point, true, team)
        return zone and intel and not zone[M28Map.subrefbPacifistArea]
            and not IsThereAAInZone(intel, false, ground, air)
            and not DoesEnemyHaveAAThreatAlongPath(team, p, z, dp, dz, false, ground, air, false, sub)
    end
    if plan.target and now < plan.expires and Visible(brain, plan.target, 'gunship')
        and safe(plan.target:GetPosition()) then return plan.target end
    local area = M28Map.GetLandOrWaterZoneData(origin)
    local zones = area and area[M28Map.subrefOtherLandAndWaterZonesByDistance]
    local count = zones and table.getn(zones) or 0
    local best, value, checked = nil, 0, 0
    -- Rotate through existing intelligence. Score at most four possible
    -- destinations, even in a multi-hour game with hundreds of contacts.
    for n = 1, math.min(count, 48) do
        plan.cursor = math.mod(plan.cursor or 0, count) + 1
        local entry = zones[plan.cursor]
        local water = entry[M28Map.subrefbIsWaterZone]
        local group = entry[M28Map.subrefiPlateauOrPond]
        local index = entry[M28Map.subrefiLandOrWaterZoneRef]
        local region = water and M28Map.tPondDetails[group] or M28Map.tAllPlateaus[group]
        local list = region and region[water and M28Map.subrefPondWaterZones or M28Map.subrefPlateauLandZones]
        local zone = list and list[index]
        local teams = zone and zone[water and M28Map.subrefWZTeamData or M28Map.subrefLZTeamData]
        local intel = teams and teams[team]
        local contacts = intel and intel[M28Map.subrefTEnemyUnits]
        if contacts and contacts[1] and not zone[M28Map.subrefbPacifistArea] and not IsThereAAInZone(intel, false, ground, air) then
            local pick, score = nil, value
            for i = 1, math.min(24, table.getn(contacts)) do
                local enemy = contacts[i]
                if Visible(brain, enemy, 'gunship') then
                    local bp = enemy:GetBlueprint()
                    local c = bp.CategoriesHash
                    local cost = bp.Economy.BuildCostMass or 0
                    local distance = M28Utilities.GetDistanceBetweenPositions(origin, enemy:GetPosition())
                    local priority = c.COMMAND and 50000 or (c.EXPERIMENTAL and 12000 or (c.FACTORY and 2400 or 0))
                    local payoff = math.min(12000, cost) + 2 * Strategy.Reward(enemy)
                    local rank = (priority + payoff / (1 + enemy:GetHealth() / 15000)) / (1 + distance / 450)
                    if rank > score then pick, score = enemy, rank end
                end
            end
            if pick then
                checked = checked + 1
                if safe(pick:GetPosition()) then best, value = pick, score end
                if checked >= 4 then break end
            end
        end
    end
    plan.expires = now + 30
    return best
end

-- This hook only receives units left over after interception, refuelling,
-- combat and teleport defence. A veteran can lead a smaller supported flight.
local function VeteranFlight(team, sub, available)
    local lead, owner, rank = nil, nil, 0
    local candidates = {}
    for _, unit in available do
        if M28UnitInfo.IsUnitValid(unit) and unit:GetFractionComplete() == 1
            and (M28Orders.bDontConsiderCombinedArmy or unit.M28Active)
            and not unit[M28UnitInfo.refbSpecialMicroActive] and not unit[M28UnitInfo.refbProjectilesMeanShouldRefuel]
            and not unit:IsUnitState('Attached')
            and (unit.UnitId == 'uaa0310' or EntityCategoryContains(M28UnitInfo.refCategoryGunship + M28UnitInfo.refCategoryCzar, unit.UnitId)) then
            local fuel, brain = unit:GetFuelRatio(), unit:GetAIBrain()
            if brain.NemesisAI and not brain.Human and not brain.M28Easy and brain.BrainType == 'AI'
                and (fuel < 0 or fuel >= 0.6) and M28UnitInfo.GetUnitHealthPercent(unit) >= 0.75 then
                local veteran = Strategy.Veteran(unit)
                local weight = veteran * math.max(1, unit:GetBlueprint().Economy.BuildCostMass or 0)
                if weight > rank then lead, owner, rank = unit, brain, weight end
                table.insert(candidates, unit)
            end
        end
    end
    if not lead then return available end
    local origin = lead:GetPosition()
    if M28Conditions.IsTargetNearActiveNukeTarget(origin, team, 65) then return available end
    local active, count, strength = {}, 0, 0
    for _, unit in candidates do
        if unit:GetAIBrain() == owner and M28Utilities.GetDistanceBetweenPositions(unit:GetPosition(), origin) <= 70
            and not M28Conditions.IsTargetNearActiveNukeTarget(unit:GetPosition(), team, 65) then
            active[unit], count = true, count + 1
            local cost = unit:GetBlueprint().Economy.BuildCostMass or 0
            strength = strength + cost * 0.5 * M28UnitInfo.GetUnitHealthPercent(unit) * (1 + Strategy.Veteran(unit))
        end
    end
    if count < 2 or strength < 300 then return available end
    local now = GetGameTimeSeconds()
    local plan = owner.NemesisVeteranFlight or {}
    owner.NemesisVeteranFlight = plan
    if now >= (plan.nextCheck or 0) then
        plan.nextCheck = now + 4
        plan.target = VeteranObjective(owner, team, sub, origin, strength, plan, now)
        plan.strength, plan.lead = strength, lead
    end
    local target = plan.target
    if not target or lead ~= plan.lead or strength < plan.strength * 0.8
        or not Visible(owner, target, 'gunship') then return available end
    local point = target:GetPosition()
    if M28Conditions.IsTargetNearActiveNukeTarget(point, team, 65) then return available end
    local rest = {}
    for _, unit in available do
        if active[unit] then
            if M28Utilities.GetDistanceBetweenPositions(unit:GetPosition(), point) <= 65 then
                M28Orders.IssueTrackedAttack(unit, target, false, 'NemStrike', false)
            else
                M28Orders.IssueTrackedAggressiveMove(unit, point, 12, false, 'NemAdvance', false)
            end
        else
            table.insert(rest, unit)
        end
    end
    return rest
end

-- HitEverything expands the AA weapon, not the fighter's unit categories.
-- Air-layer caps alone also contain Land on unmodified stock fighters.
local hitEverything
local function GroundFireEnabled()
    if hitEverything == nil then
        hitEverything = false
        for _, mod in (__active_mods or {}) do
            if mod.uid == '6b59d216-57bd-4332-ab08-323a0e459e04' and mod.enabled ~= false then
                hitEverything = true
                break
            end
        end
    end
    return hitEverything
end

local fighterTypes = {}
local function CanStrafe(u)
    local id = u.UnitId
    if fighterTypes[id] == nil then
        fighterTypes[id] = false
        if EntityCategoryContains(M28UnitInfo.refCategoryAirAA * categories.TECH3, id) then
            for _, w in u:GetBlueprint().Weapon or {} do
                local caps = w.FireTargetLayerCapsTable and w.FireTargetLayerCapsTable.Air
                if w.WeaponCategory == 'Anti Air' and (w.Damage or 0) > 0 and not w.DummyWeapon
                    and not w.ManualFire and not w.FireOnDeath and w.CannotAttackGround == false
                    and caps and string.find('|'..caps..'|', '|Land|', 1, true)
                    and w.TargetRestrictOnlyAllow == 'AIR,LAND,STRUCTURE'
                    and not string.find(w.TargetRestrictDisallow or '', 'LAND', 1, true) then
                    fighterTypes[id] = true
                    break
                end
            end
        end
    end
    return fighterTypes[id]
end

local strikeLand = categories.LAND * categories.MOBILE - categories.COMMAND - categories.SCOUT
    - categories.ENGINEER - categories.UNTARGETABLE
local function GroundContact(brain, u)
    return Visible(brain, u, 'gunship') and EntityCategoryContains(strikeLand, u.UnitId)
        and u:GetCurrentLayer() == 'Land' and not u:IsUnitState('Attached')
end

-- Use spare aircraft after interception and base defense. For a confirmed
-- firing position we may enter a base, but retain flak, blast and path checks.
local function BatteryRaid(team, sub, role, wing)
    if not wing or not M28UnitInfo.IsUnitValid(wing[1]) or not AirScreenHazards or not AirScreenClear then return end
    local brain = wing[1]:GetAIBrain()
    if not brain.NemesisBatteries or not Strategy.LandOwner(team,M28Team,M28Map,M28Overseer) then return end
    local data = M28Team.tAirSubteamData[sub]
    local fighter = role == 'fighter'
    if data[M28Team.refbFarBehindOnAir] or (fighter and not wing[12]) then return end
    local start = wing[1]:GetPosition()
    local p,z = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(start)
    if not p or (z or 0) <= 0 then return end
    local _, state = M28Map.GetLandOrWaterZoneData(start,true,team)
    local hazards = AirScreenHazards(team,sub,brain,state)
    local strength = M28UnitInfo.GetAirThreatLevel(wing,false,fighter,false,not fighter,false,false)
    if strength <= 0 then return end
    local ground = math.min(4500,strength*(fighter and 0.13 or 0.18))
    local air = strength*(fighter and 0.42 or data[M28Team.refbHaveAirControl] and 0.22 or 0.06)
    return Strategy.BatteryTarget(brain,function(u,record)
        if not Visible(brain,u,role == 'fighter' and 'gunship' or role) or u:GetCurrentLayer() ~= 'Land'
            or u:IsUnitState('Attached') or (u[refiStrikeDamageAssigned] or 0) >= u:GetHealth() then return end
        local pos = u:GetPosition()
        if not M28Conditions.IsLocationInPlayableArea(pos) or M28Conditions.IsTargetNearActiveNukeTarget(pos,team,65)
            or not AirScreenClear(start,pos,hazards,true)
            or (record.priority == 1 and M28Utilities.GetDistanceBetweenPositions(start,pos) > 280) then return end
        local dp,dz = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(pos)
        if not dp or (dz or 0) <= 0 then return end
        local zone,intel = M28Map.GetLandOrWaterZoneData(pos,true,team)
        if not zone or not intel or zone[M28Map.subrefbPacifistArea] or IsThereAAInZone(intel,false,ground,air)
            or DoesEnemyHaveAAThreatAlongPath(team,p,z,dp,dz,false,ground,air,false,sub) then return end
        if fighter then
            local shield = M28Logic.IsTargetUnderShield(brain,u,0,true,false,true,true) or 0
            local damage = 0
            for _, aircraft in wing do damage = damage + WeaponDamageAgainst(aircraft,u,3) end
            return shield + u:GetHealth() - (u[refiStrikeDamageAssigned] or 0) <= damage
        end
        return M28Utilities.IsTableEmpty(brain:GetUnitsAroundPoint(categories.ALLUNITS,pos,10,'Ally'))
    end)
end

-- Find one exposed formation. Use the existing air threat grid and the
-- sweep's blast exclusions, including on the approach to a land target.
local function GroundObjective(team, sub, brain, wing, data)
    local home = M28Map.GetPlayerStartPosition(brain, false)
    local start = wing[1]:GetPosition()
    local p, z = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(start)
    if not p or (z or 0) <= 0 then return end
    local _, state = M28Map.GetLandOrWaterZoneData(home, true, team)
    local hazards = AirScreenHazards(team, sub, brain, state)
    local strength = M28UnitInfo.GetAirThreatLevel(wing, false, true, false, false, false, false)
    local ground, air = math.min(5000, strength * 0.16), strength * 0.42
    local dist = M28Utilities.GetDistanceBetweenPositions
    local function safe(pos)
        if not M28Conditions.IsLocationInPlayableArea(pos) or M28Conditions.IsTargetNearActiveNukeTarget(pos, team, 65)
            or not AirScreenClear(start, pos, hazards, false) then return false end
        local dp, dz = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(pos)
        if not dp or (dz or 0) <= 0 then return false end
        local zone, intel = M28Map.GetLandOrWaterZoneData(pos, true, team)
        return zone and intel and not zone[M28Map.subrefbPacifistArea]
            and not IsThereAAInZone(intel, false, ground, air)
            and not DoesEnemyHaveAAThreatAlongPath(team, p, z, dp, dz, false, ground, air, false, sub)
    end
    local enemies = M28Team.tTeamData[team][M28Team.reftEnemyLandExperimentals]
    local best, score
    local function consider(u)
        if GroundContact(brain, u) and EntityCategoryContains(categories.EXPERIMENTAL, u.UnitId) then
            local pos = u:GetPosition()
            local cost = dist(home, pos) + 0.35 * dist(start, pos)
            if (not score or cost < score) and cost <= 600 then best, score = u, cost end
        end
    end
    for _, u in enemies or {} do consider(u) end
    -- Close contacts can appear between the strategic threat updates.
    for _, u in brain:GetUnitsAroundPoint(strikeLand * categories.EXPERIMENTAL, home, 200, 'Enemy') do consider(u) end
    if best and safe(best:GetPosition()) then return {best}, true end
    local counter = BatteryRaid(team,sub,'fighter',wing)
    if counter then return {counter}, true, counter end
    if data[M28Team.refbFarBehindOnAir] then return end
    -- Cover home and the current front. Do not fly a whole wing at a scout
    -- or an isolated tank. HitEverything also lets ground guns return fire.
    for _, center in {home, data[M28Team.reftAirAsfSupportPoint]} do
        local units = brain:GetUnitsAroundPoint(strikeLand, center, 130, 'Enemy')
        local group = {}
        for i = 1, math.min(40, table.getn(units)) do
            local u = units[i]
            if GroundContact(brain, u) and not EntityCategoryContains(categories.EXPERIMENTAL, u.UnitId)
                and (not group[1] or dist(group[1]:GetPosition(), u:GetPosition()) <= 40) then
                table.insert(group, u)
                if group[12] then break end
            end
        end
        if group[3] and safe(group[1]:GetPosition()) then return group, false end
    end
end

local function Strafe(team, sub, data, ready, plan, now)
    if not ready[6] or not GroundFireEnabled() or not AirScreenHazards or not AirScreenClear then return ready end
    local brain = ready[1]:GetAIBrain()
    for _, u in plan.targets or {} do
        if AirSortieTarget(brain, u, 'fighter') then return ready end
    end
    local wing = {}
    for _, u in ready do
        if CanStrafe(u) and u:GetAIBrain() == brain and not u:IsUnitState('Attached') then table.insert(wing, u) end
    end
    if not wing[6] then return ready end
    if now >= (plan.landCheck or 0) or plan.landOwner ~= brain then
        plan.landCheck, plan.landOwner = now + 3, brain
        plan.ground, plan.heavy, plan.battery = GroundObjective(team, sub, brain, wing, data)
    end
    if not plan.ground then return ready end
    local targets = {}
    for _, u in plan.ground do
        local live = u == plan.battery and Strategy.BatteryContact(brain, u)
            and Visible(brain,u,'gunship') and u:GetCurrentLayer() == 'Land'
        if (live or GroundContact(brain,u)) and not M28Conditions.IsTargetNearActiveNukeTarget(u:GetPosition(), team, 65) then
            table.insert(targets, u)
        end
    end
    if not targets[1] then plan.landCheck = now return ready end
    -- The tracked attack does not claim an air-intercept slot. The next
    -- air pass can recall every fighter for fuel or a higher-priority threat.
    local left, sent, expected, usable = {}, 0, {}, {}
    for _, aircraft in wing do usable[aircraft] = true end
    local limit = math.ceil(table.getn(wing) * 0.65)
    for _, target in targets do
        local shield = ShieldBudget(brain,target)
        if plan.battery and target == plan.battery then
            shield = math.max(shield, M28Logic.IsTargetUnderShield(brain,target,0,true,false,true,true) or 0)
        end
        expected[target] = math.max(0, target:GetHealth() + shield - (target[refiStrikeDamageAssigned] or 0))
    end
    for _, unit in ready do
        local selected, damage
        if sent < limit and usable[unit] then
            for _, target in targets do
                local output = WeaponDamageAgainst(unit,target,3)
                if expected[target] > 0 and output > 0 then selected,damage = target,output break end
            end
        end
        if selected then
            M28Orders.IssueTrackedAttack(unit, selected, false, 'NemStrafe', false)
            if TrackedAgainst(unit,selected) then
                expected[selected] = math.max(0, expected[selected] - damage)
                sent = sent + 1
            else table.insert(left,unit) end
        else table.insert(left,unit) end
    end
    return left
end

-- HitEverything can give even an interceptor a legal land weapon. This
-- flight only sees aircraft the air manager has left over after defense.
local light = categories.LAND * categories.SCOUT * categories.MOBILE
local raid = light + categories.MASSEXTRACTION
local pickets = (categories.LAND * categories.MOBILE + categories.MASSEXTRACTION)
    * categories.TECH1 - categories.COMMAND - categories.ANTIAIR - categories.UNTARGETABLE
local interceptors = M28UnitInfo.refCategoryAirAA * categories.TECH1
    - categories.SCOUT - categories.BOMBER - categories.GROUNDATTACK - categories.TRANSPORTATION

local function approachSafe(team,sub,origin,point,hazards,cleanup)
    if not M28Conditions.IsLocationInPlayableArea(point)
        or M28Conditions.IsTargetNearActiveNukeTarget(point,team,65)
        or not AirScreenClear(origin,point,hazards,cleanup) then return false end
    local p,z = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(origin)
    local dp,dz = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(point)
    if not p or not dp or (z or 0)<=0 or (dz or 0)<=0 then return false end
    local area,intel = M28Map.GetLandOrWaterZoneData(point,true,team)
    return area and intel and not area[M28Map.subrefbPacifistArea]
        and not IsThereAAInZone(intel,false,10,35)
        and not DoesEnemyHaveAAThreatAlongPath(team,p,z,dp,dz,false,10,35,false,sub,true,nil,origin,nil,point)
end

local function ExposedToFighters(brain,target)
    return ShieldBudget(brain,target)<=0
        and (M28Logic.IsTargetUnderShield(brain,target,0,true,false,true,true) or 0)<=0
end

local function PatrolTargets(team,sub,brain,origin,cleanup)
    local candidates = {}
    local home = M28Map.GetPlayerStartPosition(brain)
    local _,state = M28Map.GetLandOrWaterZoneData(home,true,team)
    local hazards = AirScreenHazards(team,sub,brain,state)
    local radius = cleanup and 1.5*M28Map.iMapSize or 260
    local dist = M28Utilities.GetDistanceBetweenPositions
    for _,target in brain:GetUnitsAroundPoint(cleanup and raid or pickets,origin,radius,'Enemy') do
        if Visible(brain,target,'gunship') and not target:IsUnitState('Attached')
            and target:GetCurrentLayer()=='Land' then
            local scout = EntityCategoryContains(light,target.UnitId)
            local point = target:GetPosition()
            local cost = dist(origin,point) + 0.05*target:GetHealth()
            if cleanup then
                if not scout then cost=cost+140 end
            elseif EntityCategoryContains(categories.ENGINEER,target.UnitId) then cost=cost-65
            elseif EntityCategoryContains(categories.MASSEXTRACTION,target.UnitId) then cost=cost-30
            elseif scout then cost=cost+55 end
            table.insert(candidates,{target=target,cost=cost,order=table.getn(candidates)})
        end
    end
    -- A cluster of shielded or unsafe targets must not hide the only
    -- vulnerable scout. Check routes in order until three qualify.
    table.sort(candidates,function(a,b)
        if a.cost==b.cost then return a.order<b.order end
        return a.cost<b.cost
    end)
    local result = {}
    for _,candidate in candidates do
        local target = candidate.target
        local point = target:GetPosition()
        -- During cleanup the lead fighter can be thousands of map
        -- units away or beyond the boundary. Check the destination now
        -- and the approach of each real candidate at dispatch.
        if approachSafe(team,sub,cleanup and point or origin,point,hazards,cleanup)
            and ExposedToFighters(brain,target) then
            table.insert(result,target)
            if result[3] then break end
        end
    end
    return result,hazards
end


-- Spare interceptors may focus a currently visible, exposed commander when
-- the processed weapons really allow it. This is independent of LandDuel:
-- each army supplies its own intel, reserve and flight in multiplayer.
-- Account for turns between passes, target regeneration and a reserve at
-- home. Once committed, recheck for new threats and lost contact every second.
-- Native passes spend much of the turn out of arc. Allow a full attack
-- orbit sequence, without counting continuous theoretical weapon uptime.
local passWindow = 75
local function CommanderRegen(target)
    -- SetRegen updates the simulation stat after enhancements and
    -- veterancy. Only read this for an identified commander in vision.
    local current = target.GetStat and target:GetStat('HitpointsRegeneration', 0)
    local def = target:GetBlueprint().Defense
    return math.max(current and current.Value or 0, def and def.RegenRate or 0,
        0.003 * target:GetMaxHealth())
end
local function StrikeDamage(unit, target)
    return WeaponDamageAgainst(unit, target, passWindow, nil, true) * 0.24
end

local function ACUAttackOwned(unit, flight)
    local queue = unit[M28Orders.reftiLastOrders]
    local order = queue and queue[1]
    return unit.NemesisACUFlight == flight and order
        and order[M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueAttack
        and order[M28Orders.subrefoOrderUnitTarget] == flight.target
end

local function ACUFighterReady(unit, brain, committed)
    if not M28UnitInfo.IsUnitValid(unit) or unit:GetAIBrain() ~= brain
        or not (M28Orders.bDontConsiderCombinedArmy or unit.M28Active)
        or unit[M28UnitInfo.refbSpecialMicroActive] or unit[M28UnitInfo.refbProjectilesMeanShouldRefuel]
        or unit:IsUnitState('Attached') or unit:GetCurrentLayer() ~= 'Air'
        or unit:GetFractionComplete() < 1 or M28UnitInfo.GetUnitHealthPercent(unit) <= (committed and 0.35 or 0.85)
        or not EntityCategoryContains(interceptors, unit.UnitId) then return false end
    local fuel = unit:GetFuelRatio()
    return fuel < 0 or fuel >= (committed and 0.28 or 0.6)
end

local function ACUAirEmergency(brain, sub, origin, now)
    local data = M28Team.tAirSubteamData[sub]
    if not data or data[M28Team.refbFarBehindOnAir]
        or (brain.NemesisScreenUntil or 0) > now or (brain.NemesisAirUntil or 0) > now then return true end
    local plan = data.FARemAirSorties and data.FARemAirSorties.fighter
    for _, target in plan and plan.targets or {} do
        if AirSortieTarget(brain, target, 'fighter') then return true end
    end
    -- Contacts arriving between manager passes also take priority. Never use
    -- the hidden members of GetUnitsAroundPoint's result as threat evidence.
    for _, point in {origin, M28Map.GetPlayerStartPosition(brain, false)} do
        for _, target in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryAirNonScout, point, 180, 'Enemy') do
            if Contact(brain, target, false) and AirSortieTarget(brain, target, 'fighter') then return true end
        end
    end
    return false
end

local function ACUContact(brain, target)
    return Visible(brain, target, 'gunship') and EntityCategoryContains(categories.COMMAND, target.UnitId)
        and target:GetCurrentLayer() == 'Land' and not target:IsUnitState('Attached')
        and ExposedToFighters(brain, target) and (target[refiStrikeDamageAssigned] or 0) <= 0
end

local function ACUHazards(team, sub, brain, target)
    local _, home = M28Map.GetLandOrWaterZoneData(M28Map.GetPlayerStartPosition(brain, false), true, team)
    local point = target:GetPosition()
    local result, omitted = {}, false
    for _, risk in AirScreenHazards(team, sub, brain, home) do
        -- A deliberate commander finish accepts its own death blast. Keep
        -- every other commander, nuclear, bomber and active-snipe exclusion.
        if not omitted and risk[2] == 62 * 62 and M28Utilities.GetDistanceBetweenPositions(risk[1], point) <= 0.1 then
            omitted = true
        else
            table.insert(result, risk)
        end
    end
    return result
end

local function ACURouteSafe(team, sub, origin, point, hazards, strength)
    if not M28Conditions.IsLocationInPlayableArea(point)
        or M28Conditions.IsTargetNearActiveNukeTarget(point, team, 65)
        or not AirScreenClear(origin, point, hazards, true) then return false end
    local p, z = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(origin)
    local dp, dz = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(point)
    if not p or not dp or (z or 0) <= 0 or (dz or 0) <= 0 then return false end
    local area, intel = M28Map.GetLandOrWaterZoneData(point, true, team)
    local ground, air = math.min(1500, strength * 0.08), strength * 0.2
    return area and intel and not area[M28Map.subrefbPacifistArea]
        and not IsThereAAInZone(intel, false, ground, air)
        and not DoesEnemyHaveAAThreatAlongPath(team, p, z, dp, dz, false, ground, air, false,
            sub, true, nil, origin, nil, point)
end

local function ACUCounterfire(brain, target, wing)
    local point = target:GetPosition()
    -- Do not add a commander's death blast to a friendly commander fight.
    for _, ally in brain:GetUnitsAroundPoint(categories.COMMAND, point, 65, 'Ally') do
        if M28UnitInfo.IsUnitValid(ally) then return end
    end
    local damage, escorts, seen = 0, 0, 0
    for _, enemy in brain:GetUnitsAroundPoint(categories.ALLUNITS, point, 80, 'Enemy') do
        if Visible(brain, enemy, 'gunship') or Contact(brain, enemy, false)
            and AirSortieTarget(brain, enemy, 'fighter') then
            if AirSortieTarget(brain, enemy, 'fighter') then return end
            -- Only real sightings authorize hull, position or weapon reads.
            if Contact(brain, enemy, true) then
                seen = seen + 1
                if seen > 48 then return end
                local output = WeaponDamageAgainst(enemy, wing[1], 12, enemy:GetCurrentLayer())
                damage = damage + output
                if enemy ~= target and output > 0 then escorts = escorts + 1 end
            end
        end
    end
    if escorts > (target:GetHealth() <= target:GetMaxHealth() * 0.45 and 3 or 1) then return end
    -- Include the commander even if the spatial query is between updates.
    damage = math.max(damage, WeaponDamageAgainst(target, wing[1], 12, target:GetCurrentLayer()))
    return damage * 1.5
end

local function ReleaseACUFighter(flight, unit)
    local brain = flight.owner
    if M28UnitInfo.IsUnitValid(unit) and unit.NemesisACUFlight == flight then
        -- A recall, transfer, fuel order or special micro owns its orders
        -- immediately. Only retire an attack still owned by this flight.
        if unit:GetAIBrain() == brain and not unit[M28UnitInfo.refbSpecialMicroActive]
            and not unit:IsUnitState('Attached') and ACUAttackOwned(unit, flight) then
            M28Orders.IssueTrackedMove(unit, M28Map.GetPlayerStartPosition(brain, false), 25,
                false, 'NemACUReturn', false)
        end
        unit.NemesisACUFlight = nil
    end
end

local function ACUFlightSafe(flight, now)
    local brain, target = flight.owner, flight.target
    if now >= flight.expires or not GroundFireEnabled() or M28Map.bIsCampaignMap
        or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive
        or not brain.NemesisAI or brain.Human or brain.M28Easy or brain.BrainType ~= 'AI'
        or brain.NemesisRetired or brain.M28IsDefeated or brain.IsDefeated and brain:IsDefeated()
        or brain.M28Team ~= flight.team or not ACUContact(brain, target) then return false end
    local wing, damage, hull, travel = {}, 0, 0, 0
    local point = target:GetPosition()
    for _, unit in flight.units do
        if ACUFighterReady(unit, brain, true) and ACUAttackOwned(unit, flight) then
            table.insert(wing, unit)
            damage = damage + StrikeDamage(unit, target)
            hull = hull + unit:GetHealth()
            local speed = unit:GetBlueprint().Air and unit:GetBlueprint().Air.MaxAirspeed or 0
            if speed <= 0 then return false end
            travel = math.max(travel, M28Utilities.GetDistanceBetweenPositions(unit:GetPosition(), point) / speed)
        else ReleaseACUFighter(flight, unit) end
    end
    if not wing[6] or ACUAirEmergency(brain, flight.sub, wing[1]:GetPosition(), now) then return false end
    local regen = CommanderRegen(target)
    if damage < target:GetHealth() + regen * math.min(travel + passWindow, flight.expires - now) then return false end
    local counter = ACUCounterfire(brain, target, wing)
    if not counter or counter > hull * 0.7 then return false end
    local hazards = ACUHazards(flight.team, flight.sub, brain, target)
    local strength = M28UnitInfo.GetAirThreatLevel(wing, false, true, false, false, false, false)
    for _, unit in wing do
        if not ACURouteSafe(flight.team, flight.sub, unit:GetPosition(), point, hazards, strength) then return false end
    end
    return true
end

local function ReleaseACUFlight(flight)
    local brain = flight.owner
    for _, unit in flight.units do ReleaseACUFighter(flight, unit) end
    if brain.NemesisACUFlight == flight then
        brain.NemesisACUFlight, brain.NemesisACUCheck = nil, GetGameTimeSeconds() + 6
        local data = M28Team.tAirSubteamData[flight.sub]
        local plan = data and data.FARemAirSorties and data.FARemAirSorties.fighter
        if plan then plan.recheck = 0 end
    end
end

local function WatchACUFlight(flight)
    while flight.owner.NemesisACUFlight == flight do
        WaitSeconds(1)
        if not ACUFlightSafe(flight, GetGameTimeSeconds()) then ReleaseACUFlight(flight) end
    end
end

local function InterceptorACUStrike(team, sub, _, available)
    if not GroundFireEnabled() or not AirScreenClear or not AirScreenHazards then return available end
    local now, owners, order = GetGameTimeSeconds(), {}, {}
    for _, unit in available do
        if M28UnitInfo.IsUnitValid(unit) then
            local brain = unit:GetAIBrain()
            if not owners[brain] then owners[brain] = {} table.insert(order, brain) end
            if ACUFighterReady(unit, brain) then table.insert(owners[brain], unit) end
        end
    end
    -- The defensive screen owns all spare fighters while a swarm is inbound.
    for _, brain in order do
        if (brain.NemesisScreenUntil or 0) > now then
            if brain.NemesisACUFlight then ReleaseACUFlight(brain.NemesisACUFlight) end
            return available, true
        end
    end
    local used = {}
    for _, brain in order do
        local wing, flight = owners[brain], brain.NemesisACUFlight
        if flight and not ACUFlightSafe(flight, now) then ReleaseACUFlight(flight) flight = nil end
        if not flight and brain.NemesisAI and not brain.Human and not brain.M28Easy and brain.BrainType == 'AI'
            and not brain.NemesisRetired and not brain.M28IsDefeated and not (brain.IsDefeated and brain:IsDefeated())
            and brain.M28Team == team and wing[12] and now >= (brain.NemesisACUCheck or 0)
            and not ACUAirEmergency(brain, sub, wing[1]:GetPosition(), now) then
            brain.NemesisACUCheck = now + 4
            local limit = math.min(32, table.getn(wing) - math.max(4, math.ceil(table.getn(wing) * 0.25)))
            local targets = {}
            for _, target in brain:GetUnitsAroundPoint(categories.COMMAND, wing[1]:GetPosition(), 450, 'Enemy') do
                if ACUContact(brain, target) then table.insert(targets, target) end
            end
            -- Prefer a nearby finish without mutating the manager's ordering.
            local rank = {}
            for i, target in targets do rank[target] = i end
            table.sort(targets, function(a, b)
                local ac = a:GetHealth() + 12 * M28Utilities.GetDistanceBetweenPositions(wing[1]:GetPosition(), a:GetPosition())
                local bc = b:GetHealth() + 12 * M28Utilities.GetDistanceBetweenPositions(wing[1]:GetPosition(), b:GetPosition())
                if ac == bc then return rank[a] < rank[b] end
                return ac < bc
            end)
            for index, target in targets do
                if index > 8 then break end
                local point, chosen, damage, travel = target:GetPosition(), {}, 0, 0
                local distance, original = {}, {}
                for i, unit in wing do
                    distance[unit], original[unit] = M28Utilities.GetDistanceBetweenPositions(unit:GetPosition(), point), i
                end
                table.sort(wing, function(a, b)
                    if distance[a] == distance[b] then return original[a] < original[b] end
                    return distance[a] < distance[b]
                end)
                local regen = CommanderRegen(target)
                local counter = ACUCounterfire(brain, target, wing)
                local hull = 0
                for _, unit in wing do
                    if not counter or table.getn(chosen) >= limit then break end
                    local output = StrikeDamage(unit, target)
                    local speed = unit:GetBlueprint().Air and unit:GetBlueprint().Air.MaxAirspeed or 0
                    if output > 0 and speed > 0 and distance[unit] / speed <= 30 then
                        table.insert(chosen, unit)
                        damage, travel = damage + output, math.max(travel, distance[unit] / speed)
                        hull = hull + unit:GetHealth()
                        -- Keep adding aircraft until both tests pass. Picking
                        -- the minimum damage wing alone can leave it too small
                        -- to survive even a lone commander's fire.
                        if chosen[8] and counter <= hull * 0.52 and damage >= target:GetHealth() * 1.15 + regen * (travel + passWindow) then break end
                    end
                end
                if chosen[8] and damage >= target:GetHealth() * 1.15 + regen * (travel + passWindow) then
                    local candidate = {owner=brain, team=team, sub=sub, target=target, units=chosen, expires=now+travel+passWindow+6}
                    -- Check the whole wing before issuing its first command.
                    local hazards = ACUHazards(team, sub, brain, target)
                    local strength = M28UnitInfo.GetAirThreatLevel(chosen, false, true, false, false, false, false)
                    local safe = counter and counter <= hull * 0.52
                    for _, unit in chosen do
                        if safe and not ACURouteSafe(team, sub, unit:GetPosition(), point, hazards, strength) then safe = false end
                    end
                    if safe then
                        for _, unit in chosen do
                            M28Orders.IssueTrackedAttack(unit, target, false, 'NemACUStrike', false)
                            if TrackedAgainst(unit, target) then unit.NemesisACUFlight = candidate end
                        end
                        if ACUFlightSafe(candidate, now) then
                            flight, brain.NemesisACUFlight = candidate, candidate
                            ForkThread(WatchACUFlight, candidate)
                            break
                        else ReleaseACUFlight(candidate) end
                    end
                end
            end
        end
        if flight then
            for _, unit in flight.units do if ACUAttackOwned(unit, flight) then used[unit] = true end end
        end
    end
    local rest = {}
    for _, unit in available do if not used[unit] then table.insert(rest, unit) end end
    return rest
end

local function InterceptorPatrol(team,sub,data,available)
    local brain = available[1]:GetAIBrain()
    local now = GetGameTimeSeconds()
    local cleanup = brain.NemesisSweepAt ~= nil and now >= brain.NemesisSweepAt
    -- Use only spare, healthy T1 interceptors on long routes. The manager
    -- has already assigned air defense and may recall this flight next pass.
    if not cleanup and (not available[4] or data[M28Team.refbFarBehindOnAir]
        or (brain[M28Overseer.refiDistanceToNearestEnemyBase] or 0)<600) then return available end
    if not GroundFireEnabled() or not AirScreenClear or not AirScreenHazards
        or brain.M28Team~=team or not Strategy.LandDuel(brain,M28Team,M28Map,M28Overseer,true) then return available end
    local plan = data.FARemAirSorties and data.FARemAirSorties.fighter
    for _,u in plan and plan.targets or {} do
        if AirSortieTarget(brain,u,'fighter') then return available end
    end
    local wing = {}
    for _,u in available do
        if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain()==brain and not u[M28UnitInfo.refbSpecialMicroActive]
            and (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
            and not u[M28UnitInfo.refbProjectilesMeanShouldRefuel] and not u:IsUnitState('Attached')
            and M28UnitInfo.GetUnitHealthPercent(u)>0.85 and (u:GetFuelRatio()<0 or u:GetFuelRatio()>=0.6)
            and EntityCategoryContains(cleanup and (M28UnitInfo.refCategoryAirAA - categories.EXPERIMENTAL - categories.SCOUT)
                or interceptors,u.UnitId) then
            table.insert(wing,u)
        end
    end
    local n = table.getn(wing)
    local limit = math.min(6,math.ceil(n/2))
    if not cleanup then
        if n<4 then return available end
        -- Keep a pair back unless air superiority is established.
        limit = math.min(4,n-(data[M28Team.refbHaveAirControl] and 0 or 2))
    end
    if limit<=0 then return available end
    local targets = brain.NemesisPatrol
    local origin = wing[1]:GetPosition()
    local cached = targets and now<targets.next and targets.cleanup==cleanup
    if not cached then
        local list,hazards = PatrolTargets(team,sub,brain,origin,cleanup)
        targets={list=list,hazards=hazards,next=now+(cleanup and 3 or 6),cleanup=cleanup}
        brain.NemesisPatrol=targets
    end
    if not targets.list[1] then return available end
    local sent, used = 0, {}
    for _,target in targets.list do
        if sent>=limit then break end
        if Visible(brain,target,'gunship') and target:GetCurrentLayer()=='Land' and not target:IsUnitState('Attached')
            and EntityCategoryContains(cleanup and raid or pickets,target.UnitId)
            and (not cached or ExposedToFighters(brain,target)) then
            local remaining = target:GetHealth() - (target[refiStrikeDamageAssigned] or 0)
            local point = target:GetPosition()
            -- Take the closest ready aircraft first. Do not reorder the
            -- manager's reserve, which is used for defense on the next pass.
            if cleanup and remaining>0 and wing[2] then
                local cost,order = {},{}
                for i,u in wing do
                    cost[u]=M28Utilities.GetDistanceBetweenPositions(u:GetPosition(),point)
                    order[u]=i
                end
                table.sort(wing,function(a,b)
                    if cost[a]==cost[b] then return order[a]<order[b] end
                    return cost[a]<cost[b]
                end)
            end
            for _,u in wing do
                if remaining<=0 or sent>=limit then break end
                if not used[u] then
                    local damage = WeaponDamageAgainst(u,target,cleanup and 4 or 2)
                    if damage>0 and approachSafe(team,sub,u:GetPosition(),point,targets.hazards,cleanup) then
                        M28Orders.IssueTrackedAttack(u,target,false,'NemPatrol',false)
                        if TrackedAgainst(u,target) then
                            remaining = remaining-damage
                            used[u],sent=true,sent+1
                        end
                    end
                end
            end
        end
    end
    if sent==0 then return available end
    local rest = {}
    for _,u in available do if not used[u] then table.insert(rest,u) end end
    return rest
end

local function CruiserScreen(brain, point, count)
    -- Adjacent zones can share the same flak umbrella. Check the local
    -- screen once per candidate, including ships across the zone boundary.
    local cruisers = 0
    for _, ship in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryCruiser, point, 130, 'Enemy') do
        if Contact(brain, ship, false) then
            cruisers = cruisers + 1
            if cruisers >= 7 and cruisers * 24 > count then return true end
        end
    end
    return false
end

-- Scan a bounded window of the zone each pass. Prioritize air defense,
-- then visible damaged vessels. Radar and sonar only give a hull ceiling.
local function NavalTargets(team, brain, lead, zone, contacts, now, count)
    local targets, rating, demand = {}, {}, {}
    local screened = false
    local n = table.getn(contacts)
    local offset = n > 64 and math.floor(now / 4) * 64 or 0
    for j = 1, math.min(64, n) do
        local target = contacts[math.mod(j - 1 + offset, n) + 1]
        if Contact(brain, target, false) and AirSortieTarget(brain, target, 'torpedo')
            and not target:IsUnitState('Attached') and WeaponDamageAgainst(lead, target) > 0 then
            local point = target:GetPosition()
            if M28Map.GetWaterZoneFromPosition(point) == zone
                and M28Conditions.IsLocationInPlayableArea(point)
                and not M28Conditions.IsTargetNearActiveNukeTarget(point, team, 65) then
                local aa = EntityCategoryContains(M28UnitInfo.refCategoryCruiserCarrier, target.UnitId)
                screened = screened or aa
                local maximum = math.max(1, target:GetMaxHealth())
                local hull = Contact(brain, target, true) and target:GetHealth() or maximum
                local remaining = hull - (target[refiStrikeDamageAssigned] or 0)
                if remaining > 0 and not demand[target] then
                    demand[target] = remaining
                    rating[target] = (aa and 0 or 2) + hull / maximum
                    table.insert(targets, target)
                end
            end
        end
    end
    if not targets[1] then return end
    if screened and targets[2] then
        -- Attack the near edge of the screen first. A ship 50 units
        -- deeper must have lost another 30% of its hull to take priority.
        local approach = lead:GetPosition()
        for _, target in targets do
            local distance = M28Utilities.GetDistanceBetweenPositions(approach, target:GetPosition())
            rating[target] = rating[target] + 0.006 * distance
        end
    end
    table.sort(targets, function(a, b)
        if rating[a] == rating[b] then return a:GetEntityId() < b:GetEntityId() end
        return rating[a] < rating[b]
    end)
    -- Only hulls inside the dispatch radius can absorb this
    -- wave. Base the AA check on how many planes can actually attack.
    local point = targets[1]:GetPosition()
    local needed = 0
    for _, target in targets do
        if M28Utilities.GetDistanceBetweenPositions(point, target:GetPosition()) <= 55 then
            -- Use only the unassigned hull. A cruiser group can absorb the
            -- larger opening salvo even without a battleship in its zone.
            local extra = CruiserSalvo(target, targets, count)
            needed = needed + demand[target] * (extra and cruiserAllowance * extra or 1)
        end
    end
    return point, targets, needed
end

-- The shared sortie planner caps surface AA tolerance at 4500. Allow
-- a large, ready wave to challenge more guns. Keep its fighter veto.
local function NavalWave(team, sub, ready, plan, now)
    local lead = ready[1]
    local brain = lead:GetAIBrain()
    local data = M28Team.tAirSubteamData[sub]
    if not brain.NemesisAI or brain.NemesisFallback or data[M28Team.refbFarBehindOnAir]
        or table.getn(ready) < navalWaveMinimum then return end
    local strength = M28UnitInfo.GetAirThreatLevel(ready, false, false, false, false, false, true)
    local damage = 0
    for _, plane in ready do damage = damage + (plane[M28UnitInfo.refiStrikeDamage] or 0) end
    if damage <= 0 then return end
    local ground = math.min(32000, strength * 0.8)
    local air = strength * (data[M28Team.refbHaveAirControl] and 0.22 or 0.06)
    if ground <= 0 then return end
    local start = lead:GetPosition()
    local p, z = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(start)
    if not p or not z or z <= 0 then return end
    local area = M28Map.GetLandOrWaterZoneData(data[M28Team.reftAirRallyPoint] or start, true, team)
    local zones = area and area[M28Map.subrefOtherLandAndWaterZonesByDistance]
    if not zones then return end
    local checked = 0
    local count = table.getn(zones)
    for i = 1, math.min(count, 80) do
        plan.seaCursor = math.mod(plan.seaCursor or 0, count) + 1
        local entry = zones[plan.seaCursor]
        if entry[M28Map.subrefbIsWaterZone] then
            local pond = M28Map.tPondDetails[entry[M28Map.subrefiPlateauOrPond]]
            local zone = entry[M28Map.subrefiLandOrWaterZoneRef]
            local dest = pond and pond[M28Map.subrefPondWaterZones][zone]
            local teams = dest and dest[M28Map.subrefWZTeamData]
            local intel = teams and teams[team]
            local contacts = intel and intel[M28Map.subrefTEnemyUnits]
            if contacts and contacts[1] and not IsThereAAInZone(intel, false, ground, air) then
                local point, targets, needed = NavalTargets(team, brain, lead, zone, contacts, now, table.getn(ready))
                if point then
                    checked = checked + 1
                    local share = math.min(1, needed / damage)
                    local surfaceLimit = math.min(32000, strength * share * 0.8)
                    local airLimit = air * share
                    if not IsThereAAInZone(intel, false, surfaceLimit, airLimit)
                        and not CruiserScreen(brain, point, table.getn(ready) * share)
                        and not DoesEnemyHaveAAThreatAlongPath(team, p, z, 0, zone, false, surfaceLimit, airLimit, false, sub) then
                        -- Revisit this fleet first while its approach remains viable.
                        plan.seaCursor = plan.seaCursor - 1
                        plan.expires = now + 35
                        return point, targets
                    end
                    if checked >= 3 then break end
                end
            end
        end
    end
end

local function CommitIdleAirSortie(team, sub, role, available)
    local fighter = role == 'fighter'
    local minimum = fighter and 8 or 5
    if not available or not available[1] or M28Map.bIsCampaignMap
            or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive then return available end
    local data = M28Team.tAirSubteamData[sub]
    if not data then return available end
    -- Follow-up bombers reach this point only after defense and priority strikes.
    if role == 'bomber' and GetGameTimeSeconds() < 390 then
        for i = math.min(2, table.getn(available)), 1, -1 do
            if OpeningRaid(available[i], sub, team) then table.remove(available, i) end
        end
    end
    if role == 'gunship' and available[2] and Strategy.Active() then
        available = VeteranFlight(team, sub, available)
    end
    if not fighter and not data[M28Team.refbFarBehindOnAir] and Strategy.Vampirism() then minimum = 4 end
    if fighter then
        local hold
        available, hold = InterceptorACUStrike(team,sub,data,available)
        if hold or not available[1] then return available end
        available = InterceptorPatrol(team,sub,data,available)
    end
    if table.getn(available) < minimum then return available end
    local now = GetGameTimeSeconds()
    data.FARemAirSorties = data.FARemAirSorties or {}
    local plan = data.FARemAirSorties[role] or {}
    data.FARemAirSorties[role] = plan
    local ready, rest = {}, {}
    for _, unit in available do
        local owner = unit:GetAIBrain()
        local fuel = unit:GetFuelRatio()
        if owner.M28AI and owner.BrainType == 'AI' and not owner.Human and (M28Orders.bDontConsiderCombinedArmy or unit.M28Active)
                and not unit[M28UnitInfo.refbSpecialMicroActive] and not unit[M28UnitInfo.refbProjectilesMeanShouldRefuel]
                and (fuel < 0 or fuel >= 0.6) and M28UnitInfo.GetUnitHealthPercent(unit) > 0.85
                and not EntityCategoryContains(categories.EXPERIMENTAL + categories.SCOUT, unit.UnitId)
                and (role ~= 'gunship' or EntityCategoryContains(M28UnitInfo.refCategoryGunship, unit.UnitId)) then
            table.insert(ready, unit)
        else
            table.insert(rest, unit)
        end
    end
    local n = table.getn(ready)
    if fighter then data.FARemReadyFighters = n end
    if n < minimum then return available end
    local reserve = math.max(fighter and 4 or 2, math.ceil(n * (data[M28Team.refbFarBehindOnAir] and 0.4 or 0.2)))
    if fighter then
        local owner = ready[1]:GetAIBrain()
        -- Keep up to ten fighters close enough to intercept a bomber run.
        -- Leave at least four ready to escort a strike or contest the coast.
        if owner.NemesisAirUntil and now < owner.NemesisAirUntil then
            reserve = math.max(reserve, math.min(10, n - 4))
        end
    end
    for i = n, n - reserve + 1, -1 do table.insert(rest, table.remove(ready)) end
    if now >= (plan.recheck or 0) then
        plan.recheck = now + 4
        local counter = role == 'bomber' and BatteryRaid(team,sub,role,ready)
        if counter then
            plan.point, plan.targets = counter:GetPosition(), {counter}
        else
            plan.point, plan.targets = PlanAirSortie(team, sub, role, ready, plan, now)
            if role == 'torpedo' and not plan.point then
                plan.point, plan.targets = NavalWave(team, sub, ready, plan, now)
            end
        end
        -- Let the normal planner choose the safe route, then favour a
        -- visible, inexpensive finish in that zone. Preserve strike budgets.
        if not fighter and role ~= 'gunship' and plan.targets and Strategy.Vampirism() then
            local owner = ready[1]:GetAIBrain()
            local pick, best = nil, 0
            for i, target in plan.targets do
                if Visible(owner, target, role) then
                    local payoff = Strategy.Reward(target) / math.max(500, target:GetHealth())
                    if payoff > best then pick, best = i, payoff end
                end
            end
            if pick and pick > 1 then plan.targets[1], plan.targets[pick] = plan.targets[pick], plan.targets[1] end
        end
    end
    local active = plan.point and not M28Conditions.IsTargetNearActiveNukeTarget(plan.point, team, 65)
    if fighter then
        -- The normal ASF support point follows attacking units. Split off a real
        -- home screen at each owner's start instead of sending the reserve there.
        local bases = {}
        for i = 1, reserve do
            local unit = table.remove(rest)
            local owner = unit:GetAIBrain()
            bases[owner] = bases[owner] or M28Map.GetPlayerStartPosition(owner, false)
            M28Orders.IssueTrackedMove(unit, bases[owner], 25, false, 'ASFHome', false)
        end
        -- Keep part of the sweep at the existing AA-aware moving support
        -- point when it covers a completed mobile experimental.
        local support = data[M28Team.reftAirAsfSupportPoint]
        if support and (active or GroundFireEnabled()) then
            for _, unit in data[M28Team.reftACUExpAndPriorityDefenceOnSubteam] or {} do
                if M28UnitInfo.IsUnitValid(unit) and EntityCategoryContains(categories.EXPERIMENTAL * categories.MOBILE, unit.UnitId)
                    and unit:GetAIBrain().NemesisAI and unit:GetFractionComplete() == 1
                    and M28Utilities.GetDistanceBetweenPositions(support, unit:GetPosition()) <= 85 then
                    local count = math.min(12, math.ceil(table.getn(ready) / 3))
                    for i = 1, count do table.insert(rest, table.remove(ready)) end
                    break
                end
            end
        end
        ready = Strafe(team, sub, data, ready, plan, now)
        if not active then
            for _, unit in ready do table.insert(rest, unit) end
            return rest
        end
        data.FARemSweptFighters = table.getn(ready)
    elseif not active then return available end
    if fighter or role == 'gunship' then
        -- Tracked attack-moves acquire suitable targets on the way and do not chase
        -- an aircraft back under its SAMs. The tracker suppresses duplicate orders.
        local lanes = fighter and plan.lanes or {plan.point}
        if not lanes or not lanes[1] then
            for _, unit in ready do table.insert(rest, unit) end
            plan.recheck = now
            return rest
        end
        local width = table.getn(lanes)
        for i, unit in ready do
            local dest = lanes[math.mod(i - 1, width) + 1]
            M28Orders.IssueTrackedAggressiveMove(unit, dest, 15, false, fighter and 'ASFSweep' or 'GSRaid', false)
        end
    else
        -- Keep M28's strike damage accounting and shoreline checks. Feed it small
        -- flights to bound its nearest-bomber search even with hundreds at rally.
        -- Assign in bounded flights and carry uncommitted aircraft forward.
        -- A batch that needs just one bomber must not strand the other seven.
        local nextUnit, flight = 1, {}
        local activeCount = n - reserve
        local leadBrain = ready[1]:GetAIBrain()
        local homePlateau, homeZone = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(plan.point)
        for _, target in plan.targets do
            if AirSortieTarget(leadBrain, target, role) then
                local point = target:GetPosition()
                local plateau, zone = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(point)
                if plateau == homePlateau and zone == homeZone and M28Utilities.GetDistanceBetweenPositions(plan.point, point) <= 55
                        and M28Conditions.IsLocationInPlayableArea(point)
                        and not M28Conditions.IsTargetNearActiveNukeTarget(point, team, 65) then
                    -- Share the cruiser budget across all eight-plane flights.
                    local overkill = role == 'torpedo' and CruiserSalvo(target, plan.targets, activeCount)
                    while nextUnit <= activeCount or flight[1] do
                        while nextUnit <= activeCount and table.getn(flight) < 8 do
                            table.insert(flight, ready[nextUnit])
                            nextUnit = nextUnit + 1
                        end
                        AssignTorpOrBomberTargets(flight, {target}, sub, false, false, false, overkill)
                        if flight[1] then break end
                    end
                end
            end
            if nextUnit > activeCount and not flight[1] then break end
        end
        for _, spare in flight do table.insert(rest, spare) end
        for i = nextUnit, activeCount do table.insert(rest, ready[i]) end
    end
    return rest
end

return AssignAirAATargets, AssignTorpOrBomberTargets, CommitIdleAirSortie, VeteranFlight, OpeningRaid
end
