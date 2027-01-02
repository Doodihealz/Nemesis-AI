-- Generated from the Nemesis fork of M28AI v326 by maudlin27, CC BY-NC-SA 4.0.
-- A retreating experimental can occupy the same sector as an assault.
-- Count it only while closing on the objective or actively attacking.
local function Advancing(unit, target, now)
    if unit.Dead or unit.NemesisRecovery or (unit[M28UnitInfo.refiDFRange] or 0) <= 0
        or unit:GetHealth() < unit:GetMaxHealth() * 0.70 or unit:GetFractionComplete() < 1
        or now - (unit[M28UnitInfo.refiTimeLastTriedRetreating] or -100) < 8
        or unit:IsUnitState('Attached') or unit:IsIdleState() then return false end
    local queue = unit[M28Orders.reftiLastOrders]
    local order = queue and queue[1]
    local kind = order and order[M28Orders.subrefiOrderType]
    if kind == M28Orders.refiOrderIssueAttack then return now - (unit[M28UnitInfo.refiLastWeaponEvent] or -100) <= 5 end
    -- Long-range experimentals use ordinary moves to close to firing range.
    -- Do not count troop transfers as support for a siege.
    if kind == M28Orders.refiOrderIssueMove then
        if unit[M28UnitInfo.refiDFRange] < 60 or not EntityCategoryContains(categories.EXPERIMENTAL, unit.UnitId) then return false end
    elseif kind ~= M28Orders.refiOrderIssueAggressiveMove then return false end
    local goal = order[M28Orders.subreftOrderPosition]
    return goal and M28Utilities.GetDistanceBetweenPositions(goal, target)
        < M28Utilities.GetDistanceBetweenPositions(unit:GetPosition(), target)
end

local function ForwardSupport(origin, plateau, zone, target, team, formation)
    local index = origin[M28Map.subrefLZPathingToOtherLZEntryRef]
    local routes = origin[M28Map.subrefLZPathingToOtherLandZones]
    local entry = index and index[target]
    local route = entry and routes and routes[entry]
    local path = route and route[M28Map.subrefLZNumber] == target and route[M28Map.subrefLZPath]
    if not path or not path[2] then return 0 end
    local zones = M28Map.tAllPlateaus[plateau][M28Map.subrefPlateauLandZones]
    local point = zones[target] and zones[target][M28Map.subrefMidpoint]
    if not point then return 0 end
    -- Adjacent zones can lend units to this formation. Exclude those
    -- units and count each reinforcing unit once, even during transfers.
    local committed, counted
    local resistance = 0
    local now = GetGameTimeSeconds()
    for _, id in path do
        if id ~= zone and id ~= target then
            local data = zones[id] and zones[id][M28Map.subrefLZTeamData]
            local state = data and data[team]
            if not state then return 0 end
            resistance = resistance + (state[M28Map.subrefTThreatEnemyCombatTotal] or 0)
            for _, unit in (state[M28Map.subrefLZTAlliedCombatUnits] or {}) do
                if Advancing(unit, point, now) then
                    if not counted then
                        counted, committed = {}, {}
                        for _, member in formation do counted[member] = true end
                    end
                    if not counted[unit] then
                        counted[unit] = true
                        table.insert(committed, unit)
                    end
                end
            end
        end
    end
    if not committed or not committed[1] then return 0 end
    return math.max(0, M28UnitInfo.GetCombatThreatRating(committed, false) - resistance)
end

-- A second position can share the first route. Estimate both without
-- crediting the same force twice or letting a weak position mask a strong one.
local function FirebasePressure(count, total, strongest, support)
    if count ~= 1 then return total, strongest, false end
    return math.max(0, total - support), math.max(0, strongest - support), support >= 4000
end

-- Zone danger and ACU membership are refreshed separately. A stale zone flag
-- must not request cover for a dead ACU or one outside our land pathing group.
local function CanProtectACU(acu, team, plateau, island)
    if not M28UnitInfo.IsUnitValid(acu) or IsDestroyed(acu) then return false end
    local assignments = acu[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam]
    local assigned = assignments and assignments[team]
    if not assigned or assigned[1] ~= plateau then return false end
    local region = M28Map.tAllPlateaus[plateau]
    local zones = region and region[M28Map.subrefPlateauLandZones]
    local zone = zones and zones[assigned[2]]
    return zone and zone[M28Map.subrefLZIslandRef] == island or false
end

local function NemesisManageCombatUnitsInLandZone(tLZData, tLZTeamData, iTeam, iPlateau, iLandZone, tAvailableCombatUnits, iFriendlyBestMobileDFRange, iFriendlyBestMobileIndirectRange, bWantIndirectReinforcements, tUnavailableUnitsInThisLZ, bDelayOrdersForHover, tbAdjZoneWithFriendlyCombatAndAdjacentDFEnemies)
    --Handles logic for main combat units (direct and indirect fire mobile units) that are noted as available to the land zone
    local bDebugMessages = false if M28Profiler.bGlobalDebugOverride == true then   bDebugMessages = true end
    local sFunctionRef = 'ManageCombatUnitsInLandZone'
    M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerStart)



    if bDebugMessages == true then
        LOG(sFunctionRef..': start of code, iTeam='..iTeam..'; iPlateau='..iPlateau..'; iLandZone='..iLandZone..'; Is table of available combat units empty='..tostring(M28Utilities.IsTableEmpty(tAvailableCombatUnits))..'; iFriendlyBestMobileDFRange='..iFriendlyBestMobileDFRange..'; iFriendlyBestMobileIndirectRange='..iFriendlyBestMobileIndirectRange..'; Are there enemy units in this or adjacent LZ='..tostring(tLZTeamData[M28Map.subrefbEnemiesInThisOrAdjacentLZ])..'; bWantIndirectReinforcements='..tostring(bWantIndirectReinforcements or false)..'; tLZTeamData[M28Map.subrefLZTThreatAllyCombatTotal]='..tLZTeamData[M28Map.subrefLZTThreatAllyCombatTotal]..'; subrefLZThreatAllyMobileIndirectByRange='..repru(tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectByRange])..'; subrefLZThreatAllyMobileDFByRange='..repru(tLZTeamData[M28Map.subrefLZThreatAllyMobileDFByRange])..'; Enemy mobile DF='..repru(tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFByRange])..'; Threat of tAvailableCombatUnits='..M28UnitInfo.GetCombatThreatRating(tAvailableCombatUnits, false, false, false)..'; subrefiAvailableMobileShieldThreat='..(tLZTeamData[M28Map.subrefiAvailableMobileShieldThreat] or 0)..'; LZ value='..tLZTeamData[M28Map.subrefLZTValue]..'; refiModDistancePercent='..tLZTeamData[M28Map.refiModDistancePercent]..'; Time='..GetGameTimeSeconds())
        for iUnit, oUnit in tAvailableCombatUnits do
            LOG(sFunctionRef..': Threat of unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'='..M28UnitInfo.GetCombatThreatRating({ oUnit }, false, false, false))
        end
    end

    function ProceedWithUnitOrder(oUnit, bWeOutrangeEnemy)
        if bDelayOrdersForHover and EntityCategoryContains(categories.HOVER, oUnit.UnitId) then
            if bWeOutrangeEnemy then
                if GetGameTimeSeconds() - (oUnit[M28UnitInfo.refiTimeOfLastHoverLandCombatOrder] or -10) <= 6 then
                    return false
                end
            else
                if GetGameTimeSeconds() - (oUnit[M28UnitInfo.refiTimeOfLastHoverLandCombatOrder] or -10) <= 8 then
                    return false
                end
            end
            oUnit[M28UnitInfo.refiTimeOfLastHoverLandCombatOrder] = GetGameTimeSeconds()
        end
        return true
    end
    local iCurTime = math.floor(GetGameTimeSeconds())
    function IgnoreOrderDueToStuckUnit(oUnit, tOptionalTargetConsideringAttacking)
        --tOptionalTargetConsideringAttacking - if specified, and our shot isnt blocked, then ignore being stuck
        if oUnit[M28UnitInfo.refbUnitStuckAlternating] then
            if not(tOptionalTargetConsideringAttacking) or oUnit[M28UnitInfo.refbLastShotBlocked] or M28Utilities.GetDistanceBetweenPositions(tOptionalTargetConsideringAttacking, oUnit:GetPosition()) > (oUnit[M28UnitInfo.refiCombatRange] or 0) + 3 then
                if (not(oUnit[M28UnitInfo.refbEasyBrain]) or EntityCategoryContains(M28UnitInfo.refCategoryExperimentalLevel, oUnit.UnitId)) and oUnit[M28Orders.reftiLastOrders][1][M28Orders.subreftOrderPosition] and M28Utilities.GetDistanceBetweenPositions(oUnit[M28Orders.reftiLastOrders][1][M28Orders.subreftOrderPosition], oUnit:GetPosition()) >= 15 then
                    if oUnit[M28Orders.reftiLastOrders][1][M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueGroundAttack then
                        --We wont reach destination with a ground attack so need new orders
                        return false
                    else
                        --Do nothing - want unit to reach its destination before it gets new orders
                        if bDebugMessages == true then LOG(sFunctionRef..': Unit is stuck so will ignore orders') end
                        return true
                    end
                end
            end
        end
    end

    local bWantReinforcements = false
    local bIgnoreEnemiesInThisZone = false
    local tbAdjacentZoneEnemiesToIgnoreByZone = {}
    local bConsiderEnemiesInAtLeastOneAdjacentZone = true
    local tUnitsNearFatboyInFurtherAwayZones

    --First record the range of enemy units, and which units in adjacent zones are nearest to us:
    UpdateBestEnemyRangesForThisLandZone(tLZData, tLZTeamData, iPlateau, iLandZone, iTeam)
    local iEnemyBestMobileDFRange, iEnemyBestStructureDFRange, iEnemyBestMobileIndirectRange = RecordClosestAdjacentEnemiesAndGetBestEnemyRange(tLZData, tLZTeamData, iPlateau, iLandZone, iTeam)
    local tRallyPoint = GetNearestLandRallyPoint(tLZData, iTeam, iPlateau, iLandZone, 2) --Get a LZ up to 3 land zones away to retreat to (i.e. will pick rally point and then move 2 towards it)
    local tAmphibiousRallyPoint = GetNearestLandRallyPoint(tLZData, iTeam, iPlateau, iLandZone, 2, true)
    local iAngleTowardsBase = M28Utilities.GetAngleFromAToB(tLZData[M28Map.subrefMidpoint], tLZTeamData[M28Map.reftClosestFriendlyBase])
    local iDistTowardsBase = M28Utilities.GetDistanceBetweenPositions(tLZData[M28Map.subrefMidpoint], tLZTeamData[M28Map.reftClosestFriendlyBase])
    local tMoveTowardsBaseRetreatPoint = M28Utilities.MoveInDirection(tLZData[M28Map.subrefMidpoint], iAngleTowardsBase, math.min(50, iDistTowardsBase), true, false, M28Map.bIsCampaignMap)
    if bDebugMessages == true then LOG(sFunctionRef..': tMoveTowardsBaseRetreatPoint='..repru(tMoveTowardsBaseRetreatPoint)..'; iAngleTowardsBase='..iAngleTowardsBase..'; iDistTowardsBase from LZ midpoint='..iDistTowardsBase..'; Midpoint='..(NavUtils.GetTerrainLabel(M28Map.refPathingTypeLand, tMoveTowardsBaseRetreatPoint) or 'nil')..'; tLZData[M28Map.subrefLZIslandRef]='..(tLZData[M28Map.subrefLZIslandRef] or 'nil')) end
    if tMoveTowardsBaseRetreatPoint then
        if not(NavUtils.GetTerrainLabel(M28Map.refPathingTypeLand, tMoveTowardsBaseRetreatPoint) == tLZData[M28Map.subrefLZIslandRef]) then
            tMoveTowardsBaseRetreatPoint = nil
        else
            local iAngleToRallyPoint = M28Utilities.GetAngleFromAToB(tLZData[M28Map.subrefMidpoint], tRallyPoint)
            if bDebugMessages == true then LOG(sFunctionRef..': iAngleToRallyPoint='..iAngleToRallyPoint..'; Angle dif='..M28Utilities.GetAngleDifference(iAngleToRallyPoint, iAngleTowardsBase)..'; Dist between rally point and bsae='..M28Utilities.GetDistanceBetweenPositions(tRallyPoint, tLZTeamData[M28Map.reftClosestFriendlyBase])) end
            if M28Utilities.GetAngleDifference(iAngleToRallyPoint, iAngleTowardsBase) <= 20 then
                tMoveTowardsBaseRetreatPoint = nil
            elseif M28Utilities.GetDistanceBetweenPositions(tRallyPoint, tLZTeamData[M28Map.reftClosestFriendlyBase]) <= 20 then
                tMoveTowardsBaseRetreatPoint = nil
            end
        end
    end

    if bDebugMessages == true then LOG(sFunctionRef..': tAmphibiousRallyPoint='..repru(tAmphibiousRallyPoint)..'; tRallyPoint='..repru(tRallyPoint)) end
    local iIndirectRunFigureNormal = 10
    local iIndirectRunFigureDeployedAdjust = 15
    local iIndirectRunFigureSynchronisation = 11
    local iIndirectDistanceInsideRangeThreshold

    local oClosestFriendlyUnitToAnEnemyFirebase --For simplicity will be the closest unit to the last firebase checked (where multiple firebases)
    local iClosestFriendlyUnitToAnEnemyFirebase = 100000

    local iFirebaseThreatAdjust = 0
    local iFirebaseCloseCombatThreat = 0

    local iAvailableCombatUnitThreat = M28UnitInfo.GetMassCostOfUnits(tAvailableCombatUnits)
    iAvailableCombatUnitThreat = iAvailableCombatUnitThreat + math.min(iAvailableCombatUnitThreat, tLZTeamData[M28Map.subrefiAvailableMobileShieldThreat])



    local bHaveSignificantCombatCloserToFirebase = false
    local iClosestFirebaseDist = 100000
    local oClosestUnitFromAllFirebases
    local oNearestFirebaseUnit

    if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftEnemyFirebasesInRange]) == false then
        --Is the firebase not in range of a core LZ?
        local bFirebaseInCoreLZRange = false
        local oOurNearestUnitToFirebase
        local tEnemyT2ArtiAndShields
        local iCurDist
        local iClosestDist
        local iCurFirebaseThreat
        local firebaseCount, cover = 0, 0
        local iDistToFirebase
        local iClosestDistFromAllFirebases = 100000

        for iEntry, tPlateauAndLZ in tLZTeamData[M28Map.subreftEnemyFirebasesInRange] do
            if M28Map.tAllPlateaus[tPlateauAndLZ[1]][M28Map.subrefPlateauLandZones][tPlateauAndLZ[2]][M28Map.subrefLZTeamData][iTeam][M28Map.subrefLZbCoreBase] then
                bFirebaseInCoreLZRange = true
                iFirebaseThreatAdjust = 0
                break
            else
                --Ignore firebase in the LZ we are already in
                if not(iLandZone == tPlateauAndLZ[2]) then
                    local tFirebaseLZData = M28Map.tAllPlateaus[tPlateauAndLZ[1]][M28Map.subrefPlateauLandZones][tPlateauAndLZ[2]]
                    local tFirebaseLZTeamData = tFirebaseLZData[M28Map.subrefLZTeamData][iTeam]
                    tEnemyT2ArtiAndShields = EntityCategoryFilterDown(M28UnitInfo.refCategoryFixedT2Arti + M28UnitInfo.refCategoryFixedShield, tFirebaseLZTeamData[M28Map.subrefTEnemyUnits])
                    if M28Utilities.IsTableEmpty(tEnemyT2ArtiAndShields) == false then
                        iClosestDist = 100000
                        for iUnit, oUnit in tEnemyT2ArtiAndShields do
                            iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase])
                            if iCurDist < iClosestDist then
                                iClosestDist = iCurDist
                                oNearestFirebaseUnit = oUnit
                                if iCurDist < iClosestDistFromAllFirebases then
                                    iClosestDistFromAllFirebases = iCurDist
                                    oClosestUnitFromAllFirebases = oUnit
                                end
                            end
                        end
                        iClosestDist = 100000
                        local tFirebaseMidpoint = tFirebaseLZData[M28Map.subrefMidpoint]
                        for iUnit, oUnit in tAvailableCombatUnits do
                            iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tFirebaseMidpoint)
                            if iCurDist < iClosestDist then
                                iClosestDist = iCurDist
                                oOurNearestUnitToFirebase = oUnit
                                if iClosestDist < iClosestFriendlyUnitToAnEnemyFirebase then
                                    oClosestFriendlyUnitToAnEnemyFirebase = oUnit
                                    iClosestFriendlyUnitToAnEnemyFirebase = iClosestDist
                                end
                            end
                        end
                        if bDebugMessages == true then LOG(sFunctionRef..': oOurNearestUnitToFirebase='..oOurNearestUnitToFirebase.UnitId..M28UnitInfo.GetUnitLifetimeCount(oOurNearestUnitToFirebase)..'; oNearestFirebaseUnit='..oNearestFirebaseUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestFirebaseUnit)..'; Dist between them='..M28Utilities.GetDistanceBetweenPositions(oOurNearestUnitToFirebase:GetPosition(), oNearestFirebaseUnit:GetPosition())) end

                        if oOurNearestUnitToFirebase and oNearestFirebaseUnit then
                            iCurFirebaseThreat = 0
                            iDistToFirebase = M28Utilities.GetDistanceBetweenPositions(oOurNearestUnitToFirebase:GetPosition(), oNearestFirebaseUnit:GetPosition())
                            iClosestFirebaseDist = math.min(iClosestFirebaseDist, iDistToFirebase)
                            if iDistToFirebase <= 140 then
                                iCurFirebaseThreat = M28UnitInfo.GetMassCostOfUnits(tEnemyT2ArtiAndShields, true)
                                if iCurFirebaseThreat > 0 then
                                    local combat = tFirebaseLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 0
                                    local shields = tFirebaseLZTeamData[M28Map.subrefThreatEnemyShield] or 0
                                    iFirebaseCloseCombatThreat = math.max(iFirebaseCloseCombatThreat, combat + math.min(combat * 1.5, shields))
                                    firebaseCount = firebaseCount + 1
                                    if firebaseCount == 1 and tPlateauAndLZ[1] == iPlateau then
                                        cover = ForwardSupport(tLZData, iPlateau, iLandZone, tPlateauAndLZ[2], iTeam, tAvailableCombatUnits)
                                    end
                                end
                            end
                            iFirebaseThreatAdjust = iFirebaseThreatAdjust + math.max(iCurFirebaseThreat, 0)
                        end
                    end
                else
                    iClosestFirebaseDist = 0
                end
            end
        end
        iFirebaseThreatAdjust, iFirebaseCloseCombatThreat, bHaveSignificantCombatCloserToFirebase =
            FirebasePressure(firebaseCount, iFirebaseThreatAdjust, iFirebaseCloseCombatThreat, cover)
    end

    --If enemy has a firebase, then retreat if we dont have enough threat to beat it and we dont have significant indirect force
    local bRunFromFirebase = false
    if bDebugMessages == true then LOG(sFunctionRef..': If enemy has nearby firebase will check if we have enough units to try and attack it, iFirebaseThreatAdjust='..iFirebaseThreatAdjust..'; bHaveSignificantCombatCloserToFirebase='..tostring(bHaveSignificantCombatCloserToFirebase or false)..'; iFirebaseCloseCombatThreat='..iFirebaseCloseCombatThreat..'; is subreftEnemyFirebasesInRange empty='..tostring(M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftEnemyFirebasesInRange]))..'; is subreftoAllNearbyEnemyT2ArtiUnits empty='..tostring(M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]))) end
    if iFirebaseThreatAdjust > 0 and not(bHaveSignificantCombatCloserToFirebase) then
        if iAvailableCombatUnitThreat < math.min(20000, iFirebaseThreatAdjust) or (iAvailableCombatUnitThreat < iFirebaseThreatAdjust * 2) then
            --Retreat by default then check if have enough threat to attack
            bRunFromFirebase = true
            --Exception if we have fatboys or megaliths in which case compare to enemy long range threat as well
            if iAvailableCombatUnitThreat >= 8000 then
                local tFriendlyExperimental = EntityCategoryFilterDown(M28UnitInfo.refCategoryLandExperimental, tAvailableCombatUnits)
                if bDebugMessages == true then LOG(sFunctionRef..': Will consider running from firebase, is table of firendly experimentals empty='..tostring(M28Utilities.IsTableEmpty(tFriendlyExperimental))) end
                if M28Utilities.IsTableEmpty(tFriendlyExperimental) == false then
                    local iLRExpThreat = 0
                    local bHaveDamagedFatboys = false
                    local bHaveFatboys = false
                    local iSRExpThreat = 0
                    local bHaveSRExpNearFirebaseUnit = false
                    for iUnit, oUnit in tFriendlyExperimental do
                        if (oUnit[M28UnitInfo.refiCombatRange] or 0) >= 60 then
                            local iCurShield, iMaxShield = M28UnitInfo.GetCurrentAndMaximumShield(oUnit, false)
                            if iMaxShield > 0 then
                                bHaveFatboys = true
                                if iCurShield > 0 then
                                    iLRExpThreat = iLRExpThreat + (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) * iCurShield / iMaxShield
                                    if iCurShield < iMaxShield * 0.7 then bHaveDamagedFatboys = true end
                                else bHaveDamagedFatboys = true
                                end
                            else
                                iLRExpThreat = iLRExpThreat + (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) * M28UnitInfo.GetUnitHealthPercent(oUnit)
                            end
                        end
                        --Include megalith in both LR and SR threats
                        if (oUnit[M28UnitInfo.refiDFRange] or 0) <= 80 and not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryFatboy + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId)) then
                            iSRExpThreat = iSRExpThreat + (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) * M28UnitInfo.GetUnitHealthPercent(oUnit)
                            if not(bHaveSRExpNearFirebaseUnit) and oClosestUnitFromAllFirebases and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestUnitFromAllFirebases:GetPosition()) <= oUnit[M28UnitInfo.refiCombatRange] + 10 then
                                bHaveSRExpNearFirebaseUnit = true
                            end
                        end
                    end
                    if bDebugMessages == true then LOG(sFunctionRef..': iLRExpThreat='..iLRExpThreat..'; iSRExpThreat='..iSRExpThreat..'; bHaveSRExpNearFirebaseUnit='..tostring(bHaveSRExpNearFirebaseUnit or false)) end
                    if bHaveSRExpNearFirebaseUnit and (iAvailableCombatUnitThreat >= iFirebaseCloseCombatThreat * 0.8 or iSRExpThreat >= 8000) then
                        bRunFromFirebase = false
                    elseif iLRExpThreat > 0 then
                        local iEnemyT2ArtiThreat = 0
                        if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]) == false then
                            --Treat T2 arti as being worth twice their mass cost since we may be dealing with a fatboy
                            iEnemyT2ArtiThreat = M28UnitInfo.GetMassCostOfUnits(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits], true)
                            if bHaveFatboys then iEnemyT2ArtiThreat = iEnemyT2ArtiThreat * 1.25 end
                            if bHaveDamagedFatboys then iEnemyT2ArtiThreat = iEnemyT2ArtiThreat * 1.25 end
                        end
                        if bDebugMessages == true then LOG(sFunctionRef..': iLRExpThreat='..iLRExpThreat..'; tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat]='..tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat]..'; iEnemyT2ArtiThreat='..iEnemyT2ArtiThreat..'; bHaveFatboys='..tostring(bHaveFatboys or false)..'; iFirebaseCloseCombatThreat='..iFirebaseCloseCombatThreat) end
                        if iLRExpThreat > tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] + iEnemyT2ArtiThreat or (not(bHaveDamagedFatboys) and math.max(iAvailableCombatUnitThreat, iLRExpThreat) >= iFirebaseCloseCombatThreat * 2) then
                            bRunFromFirebase = false
                        end
                    end
                    if bRunFromFirebase and iSRExpThreat > 0 then
                        if iSRExpThreat > math.max(8000, iFirebaseCloseCombatThreat * 3) or ((iClosestFirebaseDist <= 80 or bHaveSignificantCombatCloserToFirebase) and iSRExpThreat >= math.max(7000, iFirebaseCloseCombatThreat * 2)) then
                            if bDebugMessages == true then LOG(sFunctionRef..': Have enough short range experimental threat to press the attack') end
                            bRunFromFirebase = false
                        end
                    end
                end
            end
            if bRunFromFirebase and iClosestFirebaseDist <= 100 then
                local tFriendlyIndirect = EntityCategoryFilterDown(M28UnitInfo.refCategoryIndirect, tAvailableCombatUnits)
                if M28Utilities.IsTableEmpty( tFriendlyIndirect) == false then
                    local iFriendlyIndirect = table.getn(tFriendlyIndirect)
                    if bDebugMessages == true then LOG(sFunctionRef..': Friendly indirect of all tech level='..iFriendlyIndirect) end
                    if iFriendlyIndirect >= 20 then
                        if bDebugMessages == true then LOG(sFunctionRef..': Exception to decision to run from firebase') end
                        bRunFromFirebase = false
                        --if the firebase is close to a core base or we have MMLs in this zone or other zones that have recently damaged it then consider attacking anyway
                    else
                        local tFriendlyT2PlusIndirect = EntityCategoryFilterDown(categories.ALLUNITS - categories.TECH1, tFriendlyIndirect)
                        if M28Utilities.IsTableEmpty(tFriendlyT2PlusIndirect) == false then
                            iFriendlyIndirect = table.getn(tFriendlyT2PlusIndirect)
                            if iFriendlyIndirect >= 2 and M28UnitInfo.IsUnitValid(oClosestUnitFromAllFirebases) then
                                local iFirebasePlateau, iFirebaseZone = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(oClosestUnitFromAllFirebases:GetPosition())
                                if (iFirebaseZone or 0) > 0 and (iFirebasePlateau or 0) > 0 then
                                    --If firebase direct fire range
                                    local tFirebaseLZTeamData = M28Map.tAllPlateaus[iFirebasePlateau][M28Map.subrefPlateauLandZones][iFirebaseZone][M28Map.subrefLZTeamData][iTeam]
                                    --Check enemy doesnt have ravager/equivalent that makes MML bad, or (if they do) that we have lots of T3+ MML
                                    if math.max((tFirebaseLZTeamData[M28Map.subrefLZThreatEnemyBestMobileDFRange] or 0), tFirebaseLZTeamData[M28Map.subrefLZThreatEnemyBestStructureDFRange] or 0) < 60 or iFriendlyIndirect >= 15 then

                                        if bDebugMessages == true then LOG(sFunctionRef..': Time since last had MML in this zone firing near TMD or shield='..(GetGameTimeSeconds() - (tLZTeamData[M28Map.subrefiTimeOfMMLFiringNearTMDOrShield] or -30))..'; Dist from nearest firebase unit to base='..M28Utilities.GetDistanceBetweenPositions(oClosestUnitFromAllFirebases:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase])..'; Time since firebase zone had a shield or TMD face a missile='..(GetGameTimeSeconds() - (tFirebaseLZTeamData[M28Map.subrefiTimeOfMMLFiringNearTMDOrShield] or -30))) end
                                        --If have MMLs that have recently damaged the firebase shields or been intercepted by TMD, consider if we have enough MMLs to overwhelm the firebase
                                        if GetGameTimeSeconds() - (tLZTeamData[M28Map.subrefiTimeOfMMLFiringNearTMDOrShield] or -30) <= 30 or GetGameTimeSeconds() - (tFirebaseLZTeamData[M28Map.subrefiTimeOfMMLFiringNearTMDOrShield] or -10) <= 30 or (oClosestUnitFromAllFirebases and M28Utilities.GetDistanceBetweenPositions(oClosestUnitFromAllFirebases:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase]) <= 200) then
                                            local iEnemyTMDCount = 0
                                            local iEnemyT2ArtiCount = 0
                                            local iOurMMLCount = 0
                                            local iOurNonMMLCount = 0
                                            local tOurMML = EntityCategoryFilterDown(M28UnitInfo.refCategoryMML, tFriendlyT2PlusIndirect)
                                            if M28Utilities.IsTableEmpty(tOurMML) == false then
                                                iOurMMLCount = table.getn(tOurMML)
                                            end
                                            iOurNonMMLCount = iFriendlyIndirect - iOurMMLCount
                                            if M28Utilities.IsTableEmpty(tFirebaseLZTeamData[M28Map.subreftoEnemyTMD]) == false then
                                                iEnemyTMDCount = table.getn(tFirebaseLZTeamData[M28Map.subreftoEnemyTMD])
                                            end
                                            if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]) == false then
                                                iEnemyT2ArtiCount = table.getn(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits])
                                            end
                                            if bDebugMessages == true then LOG(sFunctionRef..': iEnemyTMDCount='..iEnemyTMDCount..'; iOurMMLCount='..iOurMMLCount..'; iOurNonMMLCount='..iOurNonMMLCount..'; iEnemyT2ArtiCount='..iEnemyT2ArtiCount..'; Enemy shield threat='..(tFirebaseLZTeamData[M28Map.subrefThreatEnemyShield] or 0)) end
                                            if iEnemyT2ArtiCount == 0 or (iEnemyT2ArtiCount * 1.5 + (tFirebaseLZTeamData[M28Map.subrefThreatEnemyShield] or 0) / 1000 < (iOurNonMMLCount + math.max(0,(iOurMMLCount - iEnemyTMDCount)))) then
                                                bRunFromFirebase = false
                                                if bDebugMessages == true then LOG(sFunctionRef..': WIll try and attack firebase') end
                                            end
                                            if bRunFromFirebase and iOurMMLCount > 0 and M28Utilities.IsTableEmpty( tLZData[M28Map.subrefLZAdjacentLandZones]) == false then
                                                --Revise MML count to factor in all adjacent zones
                                                local tThisZoneMML = EntityCategoryFilterDown(M28UnitInfo.refCategoryMML, tLZTeamData[M28Map.subreftoLZOrWZAlliedUnits])
                                                local iAltMMLCount = 0
                                                if M28Utilities.IsTableEmpty(tThisZoneMML) == false then
                                                    iAltMMLCount = table.getn(tThisZoneMML)
                                                end
                                                for iEntry, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                                                    local tAdjLZTeamData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam]
                                                    if M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.subreftoLZOrWZAlliedUnits]) == false then
                                                        tThisZoneMML = EntityCategoryFilterDown(M28UnitInfo.refCategoryMML, tAdjLZTeamData[M28Map.subreftoLZOrWZAlliedUnits])
                                                        if M28Utilities.IsTableEmpty(tThisZoneMML) == false then
                                                            iAltMMLCount = iAltMMLCount + table.getn(tThisZoneMML)
                                                        end
                                                    end
                                                end
                                                if bDebugMessages == true then LOG(sFunctionRef..': iAltMMLCount='..iAltMMLCount..'; iOurMMLCount='..iOurMMLCount..'; iEnemyT2ArtiCount='..iEnemyT2ArtiCount..'; Enemy shield threat='..(tFirebaseLZTeamData[M28Map.subrefThreatEnemyShield] or 0)..'; iEnemyTMDCount='..iEnemyTMDCount) end
                                                if iAltMMLCount > iOurMMLCount then
                                                    if (iEnemyT2ArtiCount * 1.5 + (tFirebaseLZTeamData[M28Map.subrefThreatEnemyShield] or 0) / 1000 < (iOurNonMMLCount + math.max(0,(iAltMMLCount - iEnemyTMDCount)))) then
                                                        bRunFromFirebase = false
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Hvae enough MML to attack') end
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
                if bRunFromFirebase then
                    if iAvailableCombatUnitThreat >= math.max(12000, iFirebaseCloseCombatThreat * 3) or (bHaveSignificantCombatCloserToFirebase and  iAvailableCombatUnitThreat >= math.max(7000, iFirebaseCloseCombatThreat * 2)) then
                        bRunFromFirebase = false

                    end
                end
            end
        end
    end

    --Flag that we are attacking this firebase so other zones can also attack it instead of running if they are in scenario 1
    if oClosestUnitFromAllFirebases and (iFriendlyBestMobileIndirectRange or 0) > math.max(tLZTeamData[M28Map.subrefLZThreatEnemyBestMobileDFRange] or 0, tLZTeamData[M28Map.subrefLZThreatEnemyBestStructureDFRange] or 0) then
        local _, tClosestFirebaseTeamData = M28Map.GetLandOrWaterZoneData(oClosestUnitFromAllFirebases:GetPosition(), true, iTeam)
        if tClosestFirebaseTeamData then
            if bDebugMessages == true then LOG(sFunctionRef..': Time since we last had a zone wanting to attack this firebase zone='..(tClosestFirebaseTeamData[M28Map.refiTimeOfLastIndirectFirebaseAttack] or 'nil')) end
            if bRunFromFirebase == false then
                tClosestFirebaseTeamData[M28Map.refiTimeOfLastIndirectFirebaseAttack] = GetGameTimeSeconds()
            elseif GetGameTimeSeconds() - (tClosestFirebaseTeamData[M28Map.refiTimeOfLastIndirectFirebaseAttack] or -100) <= 3 then
                bRunFromFirebase = false
            end
        end
    end

    local bSuicideIntoFatboyOrACU = false
    local oClosestFatboyOrACUInIslandToSuicideInto
    if M28Utilities.IsTableEmpty(M28Team.tTeamData[iTeam][M28Team.toActiveSnipeTargets]) == false then
        local iCurACUDist
        local iClosestACUDist = 150 --Wont try and suicide if are further away than this
        local bSuicideIntoCurACU, bIgnoreDistanceToMidpointCheck
        for iACU, oACU in M28Team.tTeamData[iTeam][M28Team.toActiveSnipeTargets] do
            if M28UnitInfo.IsUnitValid(oACU) and not(M28UnitInfo.IsUnitUnderwater(oACU)) and not(oACU:IsUnitState('Attached')) then
                --Require enemy health to be < 5*our available combat threat (prev did 2x, but since 20 tanks is about 1k threat, that means we are running when enemy is at 3k health and we have 20 tanks), or sub-1k
                if bDebugMessages == true then LOG(sFunctionRef..': Considering whether to charge into enemy ACU, ACU health='..oACU:GetHealth()..'; iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat..'; Dist to LZ midpoint='..M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), tLZData[M28Map.subrefMidpoint])) end
                bSuicideIntoCurACU = false
                if oACU:GetHealth() < math.max(1000, iAvailableCombatUnitThreat * 2) then
                    bSuicideIntoCurACU = true
                elseif iAvailableCombatUnitThreat >= 400 and oACU:GetHealth() < math.max(1000, iAvailableCombatUnitThreat * 5) then
                    --Check threat around enemy ACU vs our threat based on our closest available unit to the enemy ACU (so if we have a bunch of tanks nearby we will consider pushing, but if we just have 1-2 tanks we wont)
                    local toUnitsAlmostInRangeOfACU = {}
                    local toUnitsModeratelyFarAway = {}
                    local toUnitsFarAway = {}
                    local iModeratelyFarThreshold = 40
                    local oClosestAvailableCombatToACU
                    local iClosestAvailableCombatToACU = 10000
                    local iCurDistLessRange
                    for iUnit, oUnit in tAvailableCombatUnits do
                        iCurDistLessRange = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oACU:GetPosition()) - oUnit[M28UnitInfo.refiCombatRange]
                        if iCurDistLessRange < iClosestAvailableCombatToACU then
                            iClosestAvailableCombatToACU = iCurDistLessRange
                            oClosestAvailableCombatToACU = oUnit
                        end
                        if iCurDistLessRange <= 6 then
                            table.insert(toUnitsAlmostInRangeOfACU, oUnit)
                        elseif iCurDistLessRange <= iModeratelyFarThreshold then
                            table.insert(toUnitsModeratelyFarAway, oUnit)
                        else
                            table.insert(toUnitsFarAway, oUnit)
                        end
                    end
                    if bDebugMessages == true then LOG(sFunctionRef..': iClosestAvailableCombatToACU='..iClosestAvailableCombatToACU..'; iModeratelyFarThreshold='..iModeratelyFarThreshold) end
                    if iClosestAvailableCombatToACU <= iModeratelyFarThreshold then
                        local iNearbyThreat = M28UnitInfo.GetCombatThreatRating(toUnitsAlmostInRangeOfACU, false, false)
                        local iEnemyACUThreat = M28UnitInfo.GetCombatThreatRating({ oACU }, true)
                        if bDebugMessages == true then LOG(sFunctionRef..': iClosestAvailableCombatToACU='..iClosestAvailableCombatToACU..'; iNearbyThreat='..iNearbyThreat..'; iEnemyACUThreat='..iEnemyACUThreat) end
                        if iNearbyThreat >= iEnemyACUThreat then
                            bSuicideIntoCurACU = true
                            bIgnoreDistanceToMidpointCheck = true
                        else
                            local iMediumThreat = M28UnitInfo.GetCombatThreatRating(toUnitsModeratelyFarAway, false, false)
                            if bDebugMessages == true then LOG(sFunctionRef..': iMediumThreat='..iMediumThreat) end
                            if iNearbyThreat + iMediumThreat > iEnemyACUThreat then
                                --Do detailed calculation
                                local toFriendlyNearbyCombat = {}
                                for iUnit, oUnit in toUnitsModeratelyFarAway do
                                    if M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestAvailableCombatToACU:GetPosition()) <= 20 then
                                        table.insert(  toFriendlyNearbyCombat, oUnit)
                                    end
                                end
                                local iNearbyFriendlyCombatThreat = M28UnitInfo.GetCombatThreatRating(toFriendlyNearbyCombat, false, false)
                                if iNearbyThreat + iNearbyFriendlyCombatThreat > iEnemyACUThreat then
                                    local toNearbyEnemyThreat = {}
                                    local iDistanceThreshold = math.max(10, iClosestAvailableCombatToACU + 15)
                                    function IncludeDFEnemiesNearby(tCurLZTeamData, bCheckIfAlreadyRecorded)
                                        if M28Utilities.IsTableEmpty(tCurLZTeamData[M28Map.reftoNearestDFEnemies]) == false then
                                            for iUnit, oUnit in tCurLZTeamData[M28Map.reftoNearestDFEnemies] do
                                                if M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oACU:GetPosition()) - (oUnit[M28UnitInfo.refiDFRange] or 0) <= iDistanceThreshold
                                                        or M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestAvailableCombatToACU:GetPosition()) - (oUnit[M28UnitInfo.refiDFRange] or 0) <= iDistanceThreshold then
                                                    if not(bCheckIfAlreadyRecorded) then
                                                        table.insert(toNearbyEnemyThreat, oUnit)
                                                    else
                                                        local bAlreadyRecorded = false
                                                        for iRecorded, oRecorded in toNearbyEnemyThreat do
                                                            if oRecorded == oUnit then
                                                                bAlreadyRecorded = true
                                                                break
                                                            end
                                                        end
                                                        if not(bAlreadyRecorded) then
                                                            table.insert(toNearbyEnemyThreat, oUnit)
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end
                                    IncludeDFEnemiesNearby(tLZTeamData)
                                    if not(oACU[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone) and oACU[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1] == iPlateau then
                                        local tACUTeamData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][oACU[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2]][M28Map.subrefLZTeamData][iTeam]
                                        IncludeDFEnemiesNearby(tACUTeamData, not(M28Utilities.IsTableEmpty(toNearbyEnemyThreat)))
                                    end
                                    local iNearbyEnemyThreat = M28UnitInfo.GetCombatThreatRating(toNearbyEnemyThreat, true)
                                    if bDebugMessages == true then LOG(sFunctionRef..': iNearbyEnemyThreat='..iNearbyEnemyThreat..'; iNearbyFriendlyCombatThreat='..iNearbyFriendlyCombatThreat..'; iNearbyThreat='..iNearbyThreat) end
                                    if iNearbyFriendlyCombatThreat + iNearbyThreat > iNearbyEnemyThreat then
                                        bSuicideIntoCurACU = true
                                        bIgnoreDistanceToMidpointCheck = true
                                    end
                                end
                            end
                        end
                    end
                end
                if bSuicideIntoCurACU then
                    iCurACUDist = M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), tLZData[M28Map.subrefMidpoint])
                    if iCurACUDist <= iClosestACUDist then bIgnoreDistanceToMidpointCheck = true
                    elseif not(bIgnoreDistanceToMidpointCheck) then
                        --If we have enough combat units almost in range of the ACU then still suicide into it
                        local aiBrain = ArmyBrains[tLZTeamData[M28Map.reftiClosestFriendlyM28BrainIndex]]
                        local toFriendlyUnitsNearACU = aiBrain:GetUnitsAroundPoint(M28UnitInfo.refCategoryLandCombat, oACU:GetPosition(), 35, 'Ally')
                        if bDebugMessages == true then LOG(sFunctionRef..': ACU is quite far from this zone midpoint, do we have significant combat threat near the ACU? is toFriendlyUnitsNearACU empty='..tostring(M28Utilities.IsTableEmpty(toFriendlyUnitsNearACU))) end
                        if M28Utilities.IsTableEmpty(toFriendlyUnitsNearACU) == false and M28UnitInfo.GetCombatThreatRating({ oACU }, true) < M28UnitInfo.GetCombatThreatRating(toFriendlyUnitsNearACU, false) then
                            bIgnoreDistanceToMidpointCheck = true
                        end
                    end
                    if bIgnoreDistanceToMidpointCheck and oACU[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1] == iPlateau then
                        oClosestFatboyOrACUInIslandToSuicideInto = oACU
                        bSuicideIntoFatboyOrACU = true
                        iClosestACUDist = iCurACUDist
                        if bDebugMessages == true then LOG(sFunctionRef..': Want to suicide into enemy ACU') end
                    end
                end
            end
        end
        if bDebugMessages == true then LOG(sFunctionRef..': Finished considering if there is an ACU we should try and snipe, bSuicideIntoFatboyOrACU='..tostring(bSuicideIntoFatboyOrACU)..'; oClosestFatboyOrACUInIslandToSuicideInto='..(oClosestFatboyOrACUInIslandToSuicideInto.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oClosestFatboyOrACUInIslandToSuicideInto) or 'nil')..'; Time='..GetGameTimeSeconds()) end
    end
    if not(oClosestFatboyOrACUInIslandToSuicideInto) and iAvailableCombatUnitThreat >= 5000 and iFriendlyBestMobileDFRange > 15 and tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] >= 1000 and M28Conditions.IsTableOfUnitsStillValid(tLZTeamData[M28Map.subrefoNearbyEnemyLongRangeDFThreats]) then
        local tEnemyFatboy = EntityCategoryFilterDown(M28UnitInfo.refCategoryFatboy, tLZTeamData[M28Map.subrefoNearbyEnemyLongRangeDFThreats])
        if bDebugMessages == true then LOG(sFunctionRef..': Is table of enemy fatboy empty='..tostring(M28Utilities.IsTableEmpty(tEnemyFatboy))) end
        if M28Utilities.IsTableEmpty(tEnemyFatboy) == false then
            local iClosestDistToMidpoint = 100000
            local iCurDist
            for iUnit, oUnit in tEnemyFatboy do
                if M28UnitInfo.IsUnitValid(oUnit) then
                    if bDebugMessages == true then LOG(sFunctionRef..': Fatboy='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; land label='..(NavUtils.GetLabel(M28Map.refPathingTypeLand, oUnit:GetPosition()) or 'nil')..'; LZ island ref='..(tLZData[M28Map.subrefLZIslandRef] or 'nil')..'; Dist to midpoint='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tLZData[M28Map.subrefMidpoint])) end
                    --Add to skirmisher enemies
                    if NavUtils.GetLabel(M28Map.refPathingTypeLand, oUnit:GetPosition()) == tLZData[M28Map.subrefLZIslandRef] and oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1] == iPlateau then
                        iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase])
                        if iCurDist < iClosestDistToMidpoint then
                            iClosestDistToMidpoint = iCurDist
                            oClosestFatboyOrACUInIslandToSuicideInto = oUnit
                        end
                    end
                end
            end
            if oClosestFatboyOrACUInIslandToSuicideInto then
                --Cycle through available DF units (if we have any)
                local tT3PlusDF = EntityCategoryFilterDown(categories.DIRECTFIRE - categories.TECH1 - categories.TECH2, tAvailableCombatUnits)
                if bDebugMessages == true then LOG(sFunctionRef..': Is table of T3PlusDF units empty='..tostring(M28Utilities.IsTableEmpty(tT3PlusDF))) end
                if M28Utilities.IsTableEmpty(tT3PlusDF) == false then
                    local oClosestFriendlyDFUnitToFatboy = M28Utilities.GetNearestUnit(tT3PlusDF, oClosestFatboyOrACUInIslandToSuicideInto:GetPosition())
                    if bDebugMessages == true then LOG(sFunctionRef..': oClosestFriendlyDFUnitToFatboy='..(oClosestFriendlyDFUnitToFatboy.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oClosestFriendlyDFUnitToFatboy) or 'nil')..'; oClosestFatboyOrACUInIslandToSuicideInto='..oClosestFatboyOrACUInIslandToSuicideInto.UnitId..M28UnitInfo.GetUnitLifetimeCount(oClosestFatboyOrACUInIslandToSuicideInto)..'; Dist between them='..M28Utilities.GetDistanceBetweenPositions(oClosestFriendlyDFUnitToFatboy:GetPosition(), oClosestFatboyOrACUInIslandToSuicideInto:GetPosition())..'; oClosestFriendlyDFUnitToFatboy='..(oClosestFriendlyDFUnitToFatboy[M28UnitInfo.refiDFRange] or 'nil')) end
                    if oClosestFriendlyDFUnitToFatboy then
                        local iDistUntilDFReachesFatboy = M28Utilities.GetDistanceBetweenPositions(oClosestFriendlyDFUnitToFatboy:GetPosition(), oClosestFatboyOrACUInIslandToSuicideInto:GetPosition())
                        if iDistUntilDFReachesFatboy <= math.max(25 + iFriendlyBestMobileDFRange, 35 + (oClosestFriendlyDFUnitToFatboy[M28UnitInfo.refiDFRange] or 0)) then
                            --Much lower threshold if enemy has multiple fatboys or we dont have a big combat threat
                            if iDistUntilDFReachesFatboy <= 5 +  (oClosestFriendlyDFUnitToFatboy[M28UnitInfo.refiDFRange] or 0) or (iDistUntilDFReachesFatboy <= 60 and (oClosestFriendlyDFUnitToFatboy[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oClosestFriendlyDFUnitToFatboy)) >= 10000) then
                                bSuicideIntoFatboyOrACU = true
                                if bDebugMessages == true then LOG(sFunctionRef..': Have a friendly T3 DF unit in range or almost in range of enemy fatboy so will suicide into it') end
                            elseif iAvailableCombatUnitThreat < 10000 or tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] >= 30000 then
                                --More refined check as either enemy has multiple fatboys or we have only a small level of threat so might struggle to chase down the fatboy
                                if bDebugMessages == true then LOG(sFunctionRef..': tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat]='..tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat]..'; oClosestFriendlyDFUnitToFatboy[M28UnitInfo.refiUnitMassCost]='..(oClosestFriendlyDFUnitToFatboy[M28UnitInfo.refiUnitMassCost] or 'nil')) end
                                if tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] >= 30000 then
                                    --If enemy has multiple fatboys then require T2 arti to be in range to consider suiciding into it
                                    if tLZTeamData[M28Map.refiTimeOurT2ArtiLastFired] and GetGameTimeSeconds() - tLZTeamData[M28Map.refiTimeOurT2ArtiLastFired] <= 20 then
                                        --We have fired T2 arti recently, so is the fatboy in range of friendly T2 arti to the point of being able to shoot them? if so, then attack
                                        local tFixedT2Arti = EntityCategoryFilterDown(M28UnitInfo.refCategoryFixedT2Arti, tLZTeamData[M28Map.subreftoLZOrWZAlliedUnits])
                                        if M28Utilities.IsTableEmpty(tFixedT2Arti) == false then
                                            for iArti, oArti in tFixedT2Arti do
                                                if oArti:GetFractionComplete() == 1 and M28Utilities.GetDistanceBetweenPositions(oArti:GetPosition(), oClosestFatboyOrACUInIslandToSuicideInto:GetPosition()) <= oClosestFatboyOrACUInIslandToSuicideInto[M28UnitInfo.refiCombatRange] then
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Fatboy is in combat range of friendly t2 arti so will attack') end
                                                    bSuicideIntoFatboyOrACU = true
                                                    break
                                                end
                                            end
                                        end
                                    end
                                elseif (oClosestFriendlyDFUnitToFatboy[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oClosestFriendlyDFUnitToFatboy)) >= 5000 and iDistUntilDFReachesFatboy - (oClosestFriendlyDFUnitToFatboy[M28UnitInfo.refiDFRange] or 0) <= 35 then
                                    bSuicideIntoFatboyOrACU = true
                                    if bDebugMessages == true then LOG(sFunctionRef..': Nearest unit close to being in range and is high value so will continue with suicide approach') end
                                else
                                    --Likely only 1 fatboy but our threat is low - only consider suiciding in if we have at least 5k in mass of units close to being in range of the fatboy
                                    local toUnitsCloseToBeingAbleToShootFatboy = {}
                                    for iUnit, oUnit in tT3PlusDF do
                                        if M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestFatboyOrACUInIslandToSuicideInto:GetPosition()) - (oUnit[M28UnitInfo.refiDFRange] or 0) <= 35 then
                                            table.insert(toUnitsCloseToBeingAbleToShootFatboy, oUnit)
                                        end
                                    end
                                    if bDebugMessages == true then LOG(sFunctionRef..': Mass cost of DF units almost able to shoot fatboy='.. M28UnitInfo.GetMassCostOfUnits(toUnitsCloseToBeingAbleToShootFatboy, false)) end
                                    if M28UnitInfo.GetMassCostOfUnits(toUnitsCloseToBeingAbleToShootFatboy, false) then
                                        bSuicideIntoFatboyOrACU = true
                                        if bDebugMessages == true then LOG(sFunctionRef..': We have enough combat units in range to be able to target the fatboy') end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    local bRunFromEnemyAir = false
    if bDebugMessages == true then LOG(sFunctionRef..': Wondering if we want to run from enemy air, iFirebaseThreatAdjust='..iFirebaseThreatAdjust..'; tLZTeamData[M28Map.refiModDistancePercent]='..tLZTeamData[M28Map.refiModDistancePercent]..'; tLZTeamData[M28Map.subrefLZMAAThreatWanted]='..tLZTeamData[M28Map.subrefLZMAAThreatWanted]..'; Have air control='..tostring(M28Team.tAirSubteamData[ArmyBrains[tLZTeamData[M28Map.reftiClosestFriendlyM28BrainIndex]].M28AirSubteam][M28Team.refbHaveAirControl])..'; Enemy air to ground='..(M28Team.tTeamData[iTeam][M28Team.refiEnemyAirToGroundThreat] or 'nil')) end
    if iFirebaseThreatAdjust == 0 and not(bSuicideIntoFatboyOrACU) and tLZTeamData[M28Map.refiModDistancePercent] <= 0.75 and tLZTeamData[M28Map.subrefLZMAAThreatWanted] >= 50 and not(M28Team.tAirSubteamData[ArmyBrains[tLZTeamData[M28Map.reftiClosestFriendlyM28BrainIndex]].M28AirSubteam][M28Team.refbHaveAirControl]) and M28Team.tTeamData[iTeam][M28Team.refiEnemyAirToGroundThreat] >= 400 then
        local iNetEnemyAirToGroundThreat = tLZTeamData[M28Map.refiEnemyAirToGroundThreat] - tLZTeamData[M28Map.subrefLZOrWZThreatAllyGroundAA] * 2 - tLZTeamData[M28Map.subrefLZThreatAllyMAA] * 4
        local iNearbyMAA = (tLZTeamData[M28Map.subrefLZOrWZThreatAllyGroundAA] or 0)
        if M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZAdjacentLandZones]) == false then
            for _, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                local tAdjLZTeamData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam]
                iNetEnemyAirToGroundThreat = iNetEnemyAirToGroundThreat + math.max(0, tAdjLZTeamData[M28Map.refiEnemyAirToGroundThreat] - tAdjLZTeamData[M28Map.subrefLZOrWZThreatAllyGroundAA] * 2) - tAdjLZTeamData[M28Map.subrefLZThreatAllyMAA] * 4
                iNearbyMAA = iNearbyMAA + (tAdjLZTeamData[M28Map.subrefLZThreatAllyMAA] or 0)
            end
        end
        if bDebugMessages == true then LOG(sFunctionRef..': iNetEnemyAirToGroundThreat in adjacent zones='..iNetEnemyAirToGroundThreat) end
        if iNetEnemyAirToGroundThreat >= math.max(200, iAvailableCombatUnitThreat * 0.1) then
            bRunFromEnemyAir = true
            --If in enemy base/threatening enemy buildings then dont run
            local iNearbyEnemyBuildingValue = 0
            if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefTEnemyUnits]) == false then
                local tNearbyEnemyBuildings = EntityCategoryFilterDown(M28UnitInfo.refCategoryStructure - M28UnitInfo.refCategoryPD, tLZTeamData[M28Map.subrefTEnemyUnits])
                iNearbyEnemyBuildingValue = M28UnitInfo.GetMassCostOfUnits(tNearbyEnemyBuildings, true)
            end
            if iNearbyEnemyBuildingValue >= math.min(2000, iAvailableCombatUnitThreat * 0.2) then
                bRunFromEnemyAir = false
            end
        end
        --Be more cautious with experimental level land forces
        if bDebugMessages == true then LOG(sFunctionRef..': Run from a global enemy air to ground threat if relevant, tLZTeamData[M28Map.refiModDistancePercent]='..tLZTeamData[M28Map.refiModDistancePercent]..'; iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat..'; iNearbyMAA='..iNearbyMAA..'; Far behind on air='..tostring(M28Team.tAirSubteamData[ArmyBrains[tLZTeamData[M28Map.reftiClosestFriendlyM28BrainIndex]].M28AirSubteam][M28Team.refbFarBehindOnAir] or false)..'; Enemy air to ground='..M28Team.tTeamData[iTeam][M28Team.refiEnemyAirToGroundThreat]..'; LZSvalue='..tLZTeamData[M28Map.subrefLZSValue]..'; Enemy structure mass='..tLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass]..'; Dist to closest friendly base='..M28Utilities.GetDistanceBetweenPositions(tLZData[M28Map.subrefMidpoint], tLZTeamData[M28Map.reftClosestFriendlyBase])..'; iFriendlyBestMobileDFRange='..iFriendlyBestMobileDFRange) end
        if not(bRunFromEnemyAir) and tLZTeamData[M28Map.refiModDistancePercent] >= 0.25 and iAvailableCombatUnitThreat >= 8000 and iNearbyMAA < 3000 and iAvailableCombatUnitThreat > iNearbyMAA * 5 and M28Team.tAirSubteamData[ArmyBrains[tLZTeamData[M28Map.reftiClosestFriendlyM28BrainIndex]].M28AirSubteam][M28Team.refbFarBehindOnAir] and M28Team.tTeamData[iTeam][M28Team.refiEnemyAirToGroundThreat] > iAvailableCombatUnitThreat * 0.35 then
            --Check dont have enemies in our range, or enemies we are in range of, or high value friendly units, and we dont ahve a long range unit (that is likely a fatboy that can build its own MAA)
            if tLZTeamData[M28Map.subrefLZSValue] <= 3000 and tLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass] <= 3000 and M28Utilities.GetDistanceBetweenPositions(tLZData[M28Map.subrefMidpoint], tLZTeamData[M28Map.reftClosestFriendlyBase]) >= 150 and iFriendlyBestMobileDFRange <= 90 then
                --Check for experimentals in this zone, and if we have any, if they are in range of any enemies (or about to be)
                local tLandExp = EntityCategoryFilterDown(M28UnitInfo.refCategoryLandExperimental, tAvailableCombatUnits)
                if bDebugMessages == true then LOG(sFunctionRef..': Is friendly tLandExp empty='..tostring(M28Utilities.IsTableEmpty(tLandExp))) end
                if M28Utilities.IsTableEmpty(tLandExp) == false then
                    local bInRangeOfEnemyDFUnit = false
                    if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.reftoNearestDFEnemies]) == false then
                        local iEnemyDFRange = math.max(tLZTeamData[M28Map.subrefLZThreatEnemyBestMobileDFRange] or 0, tLZTeamData[M28Map.subrefLZThreatEnemyBestStructureDFRange] or 0)
                        for iExp, oExp in tLandExp do
                            if bDebugMessages == true then LOG(sFunctionRef..': Does the enemy have df units in range of our exp, based on enemy unit range='..tostring(M28Conditions.CloseToEnemyUnit(oExp:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], 5, iTeam, true, nil, nil, nil, nil, nil))..'; Exp DF range='..(oExp[M28UnitInfo.refiDFRange] or 'nil')) end
                            if (oExp[M28UnitInfo.refiDFRange] or 0) > iEnemyDFRange then
                                if M28Conditions.CloseToEnemyUnit(oExp:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], (oExp[M28UnitInfo.refiDFRange] or 0) + 5, iTeam, false, nil, nil, nil, nil, nil) then
                                    if bDebugMessages == true then LOG(sFunctionRef..': Exp is in range of enemy DF unit') end
                                    bInRangeOfEnemyDFUnit = true
                                    break
                                end
                            else
                                if M28Conditions.CloseToEnemyUnit(oExp:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], 5, iTeam, true, nil, nil, nil, nil, nil) then
                                    if bDebugMessages == true then LOG(sFunctionRef..': Enemy DF unit is in range of our experimental') end
                                    bInRangeOfEnemyDFUnit = true
                                    break
                                end
                            end
                        end
                    end
                    if not(bInRangeOfEnemyDFUnit) then
                        if bDebugMessages == true then LOG(sFunctionRef..': Are too far from base without sufficient groundAA support so will retreat from enemy potential air threat') end
                        bRunFromEnemyAir = true
                    end
                end
            end
        end
    end
    local oNearestEnemyToFriendlyBase
    local bConsiderAttackingACU = false
    local toEnemyACUsNearZone --will set this later on
    function GetManualAttackTargetIfWantManualAttack(oUnit, oOptionalPrimaryTarget)
        if bDebugMessages == true then LOG(sFunctionRef..': GetManualAttackTargetIfWantManualAttack - start of code') end
        --Returns the unit, and returns true if should move towards it instead of a manual attack order (will want to move towards it if we are in range of a dangerous unit but we cant attack it yet)
        local oManualAttackTarget
        local bMoveTowardsTarget = false
        local oPreviousManualAttackTargetStillInRange --So can consider keeping current target if we cant see the intended target
        if oUnit[M28Orders.reftiLastOrders][1][M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueAttack and M28UnitInfo.IsUnitValid(oUnit[M28Orders.reftiLastOrders][1][M28Orders.subrefoOrderUnitTarget]) and M28Utilities.GetDistanceBetweenPositions(oUnit[M28Orders.reftiLastOrders][1][M28Orders.subrefoOrderUnitTarget]:GetPosition(), oUnit:GetPosition()) - (oUnit[M28UnitInfo.refiDFRange] or 0) <= 0 then
            oPreviousManualAttackTargetStillInRange = oUnit[M28Orders.reftiLastOrders][1][M28Orders.subrefoOrderUnitTarget]
        end
        if bDebugMessages == true then LOG(sFunctionRef..': GetManualAttackTargetIfWantManualAttack - Considering if want oUnit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' to pick a target for a manual attack, unit DF range='..(oUnit[M28UnitInfo.refiDFRange] or 0)..'; Is table of nearby enemy units empty='..tostring(M28Utilities.IsTableEmpty(tLZTeamData[M28Map.reftoNearestDFEnemies]))..'; Can we see nearest enemy to midpoint='..tostring(M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oNearestEnemyToFriendlyBase))..'; Dist to nearest enemy='..M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oUnit:GetPosition())..'; Is unit shot blocked='..tostring(oUnit[M28UnitInfo.refbLastShotBlocked] or false)..'; refiTimeOfLastUnblockedShot='..GetGameTimeSeconds() - (oUnit[M28UnitInfo.refiTimeOfLastUnblockedShot] or 0)..'; Unit DF range='..(oUnit[M28UnitInfo.refiDFRange] or 'nil')..'; Mass cost='..(oUnit[M28UnitInfo.refiUnitMassCost] or 'nil')..'; bConsiderAttackingACU='..tostring(bConsiderAttackingACU)) end

        --Monkeylord, GC and Ythotha - prioritise enemy ACUs that we are clsoe to being in range of, unless the ACU is very powerful
        if (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) >= 15000 and oUnit[M28UnitInfo.refiCombatRange] <= 64 and (oUnit[M28UnitInfo.refiDFRange] <= 50 or oUnit.UnitId == 'url0402') and oUnit:GetMaxHealth() >= 40000 then --IF CHANGING HERE THEN CHANGE BELOW AS WELL
            if not(oClosestFatboyOrACUInIslandToSuicideInto) and (oUnit[M28UnitInfo.refiDFRange] or 0) > 0 then
                --Consider suiciding into enemy ACU with experimentals only
                local iClosestACU
                if bConsiderAttackingACU and M28Utilities.IsTableEmpty(toEnemyACUsNearZone) == false then iClosestACU = oUnit[M28UnitInfo.refiDFRange] + math.min(30, math.max(20, oUnit[M28UnitInfo.refiDFRange]))
                else iClosestACU = oUnit[M28UnitInfo.refiDFRange] + 14
                end
                local iCurDist
                local oClosestACUNearUnit
                if M28Utilities.IsTableEmpty(M28Team.tTeamData[iTeam][M28Team.reftEnemyACUs]) == false then
                    for iACU, oACU in M28Team.tTeamData[iTeam][M28Team.reftEnemyACUs] do
                        if M28UnitInfo.IsUnitValid(oACU) then
                            iCurDist = M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), oUnit:GetPosition())
                            if bDebugMessages == true then LOG(sFunctionRef..': Dist to ACU owned by '..oACU:GetAIBrain().Nickname..'='..iCurDist) end
                            if iCurDist < iClosestACU and not(M28UnitInfo.IsUnitUnderwater(oACU)) and not(oACU:IsUnitState('Attached')) then
                                --Check this isnt a deadly ACU (i.e. 10k+ of mass upgrades)
                                if (oACU[M28UnitInfo.refiDFMassThreatOverride] or 0) < 10000 and not(oACU[M28UnitInfo.refbUnitIsCloaked]) then
                                    --Check on same plateau as us
                                    local iACUPlateau, iACUZone = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(oACU:GetPosition())
                                    if iACUPlateau == iPlateau then
                                        iClosestACU = iCurDist
                                        oClosestACUNearUnit = oACU
                                    end
                                end
                            end
                        end
                    end
                end
                if oClosestACUNearUnit then
                    if bDebugMessages == true then LOG(sFunctionRef..': GetManualAttackTargetIfWantManualAttack Will launch micro logic to suicide into enemy ACU') end
                    --Suicide into this ACU as special micro logic (so dont get given new orders)
                    ForkThread(M28Micro.SuicideExperimentalIntoEnemyACU, oUnit, oClosestACUNearUnit, iClosestACU)
                    return oClosestACUNearUnit, true
                end
            end
        end

        --ACU snipe target that are in range of
        if bSuicideIntoFatboyOrACU and oClosestFatboyOrACUInIslandToSuicideInto and ((oUnit[M28UnitInfo.refiDFRange] or 0) > 0 or ((oUnit[M28UnitInfo.refiIndirectRange] or 0) > 0 and EntityCategoryContains(M28UnitInfo.refCategoryLandCombat, oUnit.UnitId))) then
            --Are we almost 5 within range of the ACU/fatboy target, and it is an ACU (as for a fatboy t might be good to get close so we are under the shield)? if so then have as manual attack target
            if bDebugMessages == true then LOG(sFunctionRef..': GetManualAttackTargetIfWantManualAttack Dist to oClosestFatboyOrACUInIslandToSuicideInto='..M28Utilities.GetDistanceBetweenPositions(oClosestFatboyOrACUInIslandToSuicideInto:GetPosition(), oUnit:GetPosition())..'; Combat range='..oUnit[M28UnitInfo.refiCombatRange]) end
            if M28Utilities.GetDistanceBetweenPositions(oClosestFatboyOrACUInIslandToSuicideInto:GetPosition(), oUnit:GetPosition()) < (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) - 5 then
                return oClosestFatboyOrACUInIslandToSuicideInto, false
            end
        end

        -- Use the main laser on a valuable contact already inside its range.
        -- ACU assault and special micro above keep ownership of their orders.
        if oUnit.UnitId == 'url0402' then
            local laserTarget = import('/mods/nemesis-ai/lua/AI/NemesisExperimental.lua').MonkeyTarget(
                oUnit, M28Team, M28Map, M28Overseer, M28UnitInfo, M28Orders, M28Utilities, M28Logic)
            if laserTarget then return laserTarget, false end
        end

        --Note - in some cases the nearest enemy unit to the midpoint may be much further away than our units, if our units are from an adjacent zone or have just entered the cur zone, therefore if dealing with an experimental friendly unit want to do more detailed check of all nearby enemy units
        if bDebugMessages == true then LOG(sFunctionRef..': Is reftoNearestDFEnemies empty='..tostring(M28Utilities.IsTableEmpty(tLZTeamData[M28Map.reftoNearestDFEnemies]))..'; Can we see oOptionalPrimaryTarget or oNearestEnemyToFriendlyBase='..tostring(M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), (oOptionalPrimaryTarget or oNearestEnemyToFriendlyBase)))) end
        if (oUnit[M28UnitInfo.refiDFRange] or 0) > 0 and M28Utilities.IsTableEmpty(tLZTeamData[M28Map.reftoNearestDFEnemies]) == false then --and (EntityCategoryContains(categories.EXPERIMENTAL + categories.TECH3, oUnit.UnitId) or M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oUnit:GetPosition()) < (oUnit[M28UnitInfo.refiDFRange] or 0)) then
            --Nearest enemy is inside our range, is there another high value target that we should target?
            if EntityCategoryContains(categories.TECH3 + categories.EXPERIMENTAL, oUnit.UnitId) then

                local iCategoryToSearch = M28UnitInfo.refCategoryLandExperimental + categories.COMMAND + M28UnitInfo.refCategoryDestroyer --I.e. salems on land should be attacked if we are in range of them
                --Ythotha - also consider enemy T3 land combat to try and avoid it constantly changing targets

                --Below is if wanted to generalise, however concerned about riks of overkill
                --[[
                local iCategoryToSearch = M28UnitInfo.refCategoryMobileDFLand + M28UnitInfo.refCategoryPD
                local iUnitTechLevel = M28UnitInfo.GetUnitTechLevel(oUnit)
                if iUnitTechLevel == 2 then
                    iCategoryToSearch = iCategoryToSearch - categories.TECH1
                elseif iUnitTechLevel == 3 then
                    iCategoryToSearch = iCategoryToSearch - categories.TECH1 - categories.TECH2
                elseif iUnitTechLevel == 4 then
                    iCategoryToSearch = iCategoryToSearch * categories.EXPERIMENTAL
                end--]]
                local tNearbyEnemiesOfCategory = EntityCategoryFilterDown(iCategoryToSearch, tLZTeamData[M28Map.reftoNearestDFEnemies])
                local iClosestEnemyOfCategory = 10000
                local iCurDistOfCategory
                local iCurHealth
                local iLowestHealth = 10000000
                local oEnemyWeAreInRangeOf
                local iClosestEnemyWeAreInRangeOf = 100000
                if bDebugMessages == true then LOG(sFunctionRef..': GetManualAttackTargetIfWantManualAttack - Is tNearbyEnemiesOfCategory empty='..tostring(M28Utilities.IsTableEmpty(tNearbyEnemiesOfCategory))) end
                if M28Utilities.IsTableEmpty(tNearbyEnemiesOfCategory) == false then
                    for iEnemy, oEnemy in tNearbyEnemiesOfCategory do
                        if bDebugMessages == true then LOG(sFunctionRef..': GetManualAttackTargetIfWantManualAttack - Considering oEnemy='..oEnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oEnemy)..'; Is this the same as nearest enemy to midpoint='..tostring(oEnemy == oNearestEnemyToFriendlyBase)..'; Fraction complete='..oEnemy:GetFractionComplete()) end
                        if oEnemy:GetFractionComplete() == 1 then
                            iCurHealth = oEnemy:GetHealth()
                            if oUnit.MyShield.GetHealth then
                                iCurHealth = iCurHealth + oUnit.MyShield:GetHealth()
                            end
                            if bDebugMessages == true then LOG(sFunctionRef..': GetManualAttackTargetIfWantManualAttack -  Considering if we want to manually attack enemy unit '..oEnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oEnemy)..'; iCurHelath='..iCurHealth..'; iLowestHealth='..iLowestHealth..'; Can see unit='..tostring(M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oEnemy))..'; Distance ot unit='..M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), oUnit:GetPosition())..'; iCurHealth < iLowestHealth ='..tostring(iCurHealth < iLowestHealth )..'; Both conditions='..tostring(iCurHealth < iLowestHealth and M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oEnemy, true))) end
                            --if iCurHealth < iLowestHealth and M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oEnemy) then
                            iCurDistOfCategory = M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), oUnit:GetPosition())
                            iClosestEnemyOfCategory = math.min(iClosestEnemyOfCategory, iCurDistOfCategory)
                            if iCurDistOfCategory <= oUnit[M28UnitInfo.refiDFRange] + 2 and iCurHealth < iLowestHealth and M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oEnemy) then
                                iLowestHealth = iCurHealth
                                oManualAttackTarget = oEnemy
                                if bDebugMessages == true then LOG(sFunctionRef..': GetManualAttackTargetIfWantManualAttack - Setting manual attack target to this enemy') end
                            elseif iCurDistOfCategory <= (oEnemy[M28UnitInfo.refiDFRange] or 0) and iCurDistOfCategory < iClosestEnemyWeAreInRangeOf and (oEnemy[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oEnemy)) > 2000 then
                                if bDebugMessages == true then LOG(sFunctionRef..': Enemy unit can attack us and has a notable mass cost so will move towards it, time since last weapon event='..(GetGameTimeSeconds() - (oEnemy[M28UnitInfo.refiLastWeaponEvent] or 0))) end
                                oEnemyWeAreInRangeOf = oEnemy
                                iClosestEnemyWeAreInRangeOf = iCurDistOfCategory
                            end
                            --elseif bDebugMessages == true then LOG(sFunctionRef..': Enemy is too high health or we cant see it')
                            --end
                        end
                    end
                end

                if bDebugMessages == true then LOG(sFunctionRef..': GetManualAttackTargetIfWantManualAttack -  Finished searhcing but before overrides for oManualAttackTarget='..(oManualAttackTarget.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oManualAttackTarget) or 'nil')) end
                if not(oManualAttackTarget) and oEnemyWeAreInRangeOf then oManualAttackTarget = oEnemyWeAreInRangeOf bMoveTowardsTarget = true end
                --non-kiting experimental specific (i.e. GC, Ythotha, Megalith) - if are in a dif zone to the assigned zone then do getunitsaroundpoint to check no enemy experimentals or ACUs almost within range
                if not(oManualAttackTarget) then
                    if not(oUnit[M28UnitInfo.refbCanKite]) and EntityCategoryContains(M28UnitInfo.refCategoryLandExperimental, oUnit.UnitId) and not(oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone) then
                        local tNearbyEnemyExperimentals = oUnit:GetAIBrain():GetUnitsAroundPoint(M28UnitInfo.refCategoryLandExperimental + categories.COMMAND, oUnit:GetPosition(), oUnit[M28UnitInfo.refiDFRange] + 2, 'Enemy')
                        if M28Utilities.IsTableEmpty(tNearbyEnemyExperimentals) == false then
                            for iEnemy, oEnemy in tNearbyEnemyExperimentals do
                                if oEnemy:GetFractionComplete() == 1 then
                                    iCurHealth = oEnemy:GetHealth()
                                    if bDebugMessages == true then LOG(sFunctionRef..': GetManualAttackTargetIfWantManualAttack exp backup search -  Considering if we want to manually attack enemy unit '..oEnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oEnemy)..'; iCurHelath='..iCurHealth..'; iLowestHealth='..iLowestHealth..'; Can see unit='..tostring(M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oEnemy))..'; Distance ot unit='..M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), oUnit:GetPosition())..'; iCurHealth < iLowestHealth ='..tostring(iCurHealth < iLowestHealth )..'; Both conditions='..tostring(iCurHealth < iLowestHealth and M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oEnemy, true))) end
                                    if iCurHealth < iLowestHealth and M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oEnemy) then
                                        iCurDistOfCategory = M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), oUnit:GetPosition())
                                        iClosestEnemyOfCategory = math.min(iClosestEnemyOfCategory, iCurDistOfCategory)
                                        if iCurDistOfCategory <= oUnit[M28UnitInfo.refiDFRange] + 2 then
                                            iLowestHealth = iCurHealth
                                            oManualAttackTarget = oEnemy
                                            bMoveTowardsTarget = false
                                            if bDebugMessages == true then LOG(sFunctionRef..': GetManualAttackTargetIfWantManualAttack exp backup search - Setting manual attack target to this enemy') end
                                        elseif bDebugMessages == true then LOG(sFunctionRef..': exp backup Enemy is too far away')
                                        end
                                    elseif bDebugMessages == true then LOG(sFunctionRef..': exp backup Enemy is too high health or we cant see it')
                                    end
                                end
                            end
                        end
                    end

                    --Consider targeting T3 land for ythotha - will do by doing attack move
                    if not(oManualAttackTarget) and iClosestEnemyOfCategory >= math.max(oUnit[M28UnitInfo.refiDFRange] + 10, 70) and EntityCategoryContains(M28UnitInfo.refCategoryYthotha, oUnit.UnitId) then
                        --If we alreayd have a target that is in range then stick with this if we are near it
                        local iCurAngleDif
                        local iClosestAngleDif = 1000
                        local iYthothaAngle = M28UnitInfo.GetUnitFacingAngle(oUnit)

                        local oExistingAttackTarget = oPreviousManualAttackTargetStillInRange or oUnit[M28Orders.reftiLastOrders][M28Orders.refiOrderCount][M28Orders.subrefoOrderUnitTarget]
                        if M28UnitInfo.IsUnitValid(oExistingAttackTarget) and M28Utilities.GetDistanceBetweenPositions(oExistingAttackTarget:GetPosition(), oUnit:GetPosition()) <= oUnit[M28UnitInfo.refiDFRange] + 1 then
                            --Record closest angle dif and reduce by 15 so we wont switch targets to another unit if it wouldnt be that much of an improvement
                            iClosestAngleDif = math.max(0, M28Utilities.GetAngleDifference(iYthothaAngle, M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oExistingAttackTarget:GetPosition())) - 15)
                        end
                        if iClosestAngleDif > 30 then --i.e. 45+ angle dif since we reduce it by 15 in the above step
                            local tOtherPriorityTargets = EntityCategoryFilterDown(M28UnitInfo.refCategoryMobileDFLand * categories.TECH3 - M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryT3PD, tLZTeamData[M28Map.reftoNearestDFEnemies])
                            if bDebugMessages == true then LOG(sFunctionRef..': Is tOtherPriorityTargets empty='..tostring(M28Utilities.IsTableEmpty(  tOtherPriorityTargets))) end
                            if M28Utilities.IsTableEmpty(  tOtherPriorityTargets) == false then
                                for iEnemy, oEnemy in tOtherPriorityTargets do
                                    if bDebugMessages == true then LOG(sFunctionRef..': GetManualAttackTargetIfWantManualAttack - Considering ythotha t3 oEnemy='..oEnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oEnemy)..'; Is this the same as nearest enemy to midpoint='..tostring(oEnemy == oNearestEnemyToFriendlyBase)..'; Fraction complete='..oEnemy:GetFractionComplete()..'; Unit max health='..oEnemy:GetMaxHealth()..'; Can see unit='..tostring(M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oEnemy))..'; Dist to us='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oEnemy:GetPosition())..'; Angle dif='..M28Utilities.GetAngleDifference(iYthothaAngle, M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oEnemy:GetPosition()))..'; Closest dif='..iClosestAngleDif) end
                                    if oEnemy:GetFractionComplete() == 1 then
                                        if oEnemy:GetMaxHealth() >= 2000 and M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oEnemy) then
                                            iCurDistOfCategory = M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), oUnit:GetPosition())
                                            iClosestEnemyOfCategory = math.min(iClosestEnemyOfCategory, iCurDistOfCategory)
                                            if iCurDistOfCategory <= oUnit[M28UnitInfo.refiDFRange] then
                                                iCurAngleDif = M28Utilities.GetAngleDifference(iYthothaAngle, M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oEnemy:GetPosition()))
                                                if iCurAngleDif < iClosestAngleDif then
                                                    iClosestAngleDif = iCurAngleDif
                                                    oManualAttackTarget = oEnemy
                                                    bMoveTowardsTarget = false
                                                    if bDebugMessages == true then LOG(sFunctionRef..': GetManualAttackTargetIfWantManualAttack - Setting ythotha manual attack target to this enemy') end
                                                end

                                            elseif bDebugMessages == true then LOG(sFunctionRef..': Enemy is too far away for ythotha to target')
                                            end
                                        end
                                    end
                                end
                            end
                        elseif bDebugMessages == true then LOG(sFunctionRef..': Will stick with existing manual attack target')
                        end
                    end
                end
                if oManualAttackTarget then
                    --Is nearest enemy to midpoitn a better target?
                    local aiBrain = oUnit:GetAIBrain()
                    if not(oManualAttackTarget == oNearestEnemyToFriendlyBase) and EntityCategoryContains(iCategoryToSearch, oNearestEnemyToFriendlyBase.UnitId) and oNearestEnemyToFriendlyBase:GetFractionComplete() == 1 then
                        if oNearestEnemyToFriendlyBase:GetHealth() < iLowestHealth and M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oUnit:GetPosition()) <= oUnit[M28UnitInfo.refiDFRange] + 2 then
                            if M28UnitInfo.CanSeeUnit(aiBrain, oNearestEnemyToFriendlyBase) then
                                oManualAttackTarget = oNearestEnemyToFriendlyBase
                                bMoveTowardsTarget = false
                            elseif oPreviousManualAttackTargetStillInRange then
                                oManualAttackTarget = oPreviousManualAttackTargetStillInRange
                                bMoveTowardsTarget = false
                            else
                                oManualAttackTarget = nil
                            end
                        end
                        if bDebugMessages == true then LOG(sFunctionRef..':GetManualAttackTargetIfWantManualAttack - Finished checking if nearest enemy to midpoint is better target, oManualAttackTarget='..(oManualAttackTarget.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oManualAttackTarget) or 'nil')..'; Nearest enemy to midpoint health='.. oNearestEnemyToFriendlyBase:GetHealth()) end
                    end
                    if oManualAttackTarget then
                        --Look for shields that are covering this
                        local tShieldsCoveringTarget = M28Logic.IsTargetUnderShield(aiBrain, oManualAttackTarget, 0, false, false, false, false, true)
                        if M28Utilities.IsTableEmpty(tShieldsCoveringTarget) == false then
                            local iLowestHealthShield = 1000000
                            local oLowestHealthShield, iCurShieldHealth, iMaxShieldHealth

                            for iShield, oShield in tShieldsCoveringTarget do
                                if bDebugMessages == true then LOG(sFunctionRef..': Considering oShield='..oShield.UnitId..M28UnitInfo.GetUnitLifetimeCount(oShield)..'; Is valid='..tostring(M28UnitInfo.IsUnitValid(oShield))..'; Can see unit='..tostring( M28UnitInfo.CanSeeUnit(aiBrain, oShield))) end
                                if M28UnitInfo.IsUnitValid(oShield) and M28UnitInfo.CanSeeUnit(aiBrain, oShield) then
                                    iCurShieldHealth, iMaxShieldHealth = M28UnitInfo.GetCurrentAndMaximumShield(oShield, false)
                                    if bDebugMessages == true then LOG(sFunctionRef..': iCurShieldHealth='..iCurShieldHealth..'; iMaxShieldHealth='..iMaxShieldHealth) end
                                    if iMaxShieldHealth >= 5000 and iCurShieldHealth < iLowestHealthShield and not(M28UnitInfo.IsUnitUnderwater(oShield)) then
                                        oLowestHealthShield = oShield
                                        iLowestHealthShield = iCurShieldHealth
                                    end
                                end
                            end
                            if bDebugMessages == true then LOG(sFunctionRef..': oLowestHealthShield='..(oLowestHealthShield.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oLowestHealthShield) or 'nil')) end
                            if oLowestHealthShield then
                                --Switch target to the shield
                                oManualAttackTarget = oLowestHealthShield
                                if M28Utilities.GetDistanceBetweenPositions(oLowestHealthShield:GetPosition(), oUnit:GetPosition()) > oUnit[M28UnitInfo.refiDFRange] + 4 then
                                    bMoveTowardsTarget = true
                                end
                            end
                        end
                    elseif oPreviousManualAttackTargetStillInRange then
                        oManualAttackTarget = oPreviousManualAttackTargetStillInRange
                    end
                end
            end
        end
        if not(oManualAttackTarget) and iAvailableCombatUnitThreat <= 120 and oUnit[M28UnitInfo.refiUnitMassCost] <= 60 and oNearestEnemyToFriendlyBase:GetHealth() >= 300 and ((oNearestEnemyToFriendlyBase[M28UnitInfo.refiCombatRange] or 0) == 0 or oNearestEnemyToFriendlyBase:GetFractionComplete() < 0.8) and M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefTEnemyUnits]) == false and not(EntityCategoryContains(M28UnitInfo.refCategoryEngineer + M28UnitInfo.refCategoryRadar + categories.VOLATILE, oNearestEnemyToFriendlyBase.UnitId)) then
            --if nearest enemy has lots of health consider vulnerable nearby targets such as engineers and radar (e.g. one scenario to avoid is a LAB attack-moving at a land factory, when there is an engineer building the factory behind it)
            local tPotentiallyVulnerableEnemyUnits = EntityCategoryFilterDown(M28UnitInfo.refCategoryRadar + M28UnitInfo.refCategoryEngineer + categories.VOLATILE, tLZTeamData[M28Map.subrefTEnemyUnits])
            if bDebugMessages == true then LOG(sFunctionRef..': Considering vulnerable units as have low threat, is tPotentiallyVulnerableEnemyUnits empty='..tostring(M28Utilities.IsTableEmpty(tPotentiallyVulnerableEnemyUnits))) end
            local iClosestDist = 40
            if M28Utilities.IsTableEmpty(tPotentiallyVulnerableEnemyUnits) == false then
                -- A foundation does not reveal its builder. Use current contacts
                -- for mobile targets and permit known fixed targets in this zone.
                local army = oUnit:GetAIBrain():GetArmyIndex()
                for _, candidate in tPotentiallyVulnerableEnemyUnits do
                    local blip = candidate:GetBlip(army)
                    if blip and not blip:IsKnownFake(army) and blip:IsSeenNow(army) then
                        local d = M28Utilities.GetDistanceBetweenPositions(candidate:GetPosition(), oUnit:GetPosition())
                        if d < iClosestDist then
                            oManualAttackTarget = candidate
                            iClosestDist = d
                        end
                    end
                end
            end

            if oManualAttackTarget then
                if iClosestDist > oUnit[M28UnitInfo.refiDFRange] or not(M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oUnit, false)) then
                    bMoveTowardsTarget = true
                end
            end
        end
        --Blocked longer ranged non-exp but still valuable DF units (since exp already run more detailed logic above I think) - consider manual target on dangerous enemy in range of us; example that prompted this was salems ignoring enemy SACUs (nearst non-combat unit had cliff blockign shots, salems wanted to advance to enemy nearby exp that wasnt yet in range, allowing sacus to get free kill)
        if not(oManualAttackTarget) and (oUnit[M28UnitInfo.refiDFRange] or 0) > 35 and (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) < 15000 and oUnit[M28UnitInfo.refiUnitMassCost] >= 400 then
            if bDebugMessages == true then LOG(sFunctionRef..': Longer ranged non-Exp DF unit - considering if it is in range of an enemy unit, in which case consider manually attacking that enemy unit') end
            local iDistToEnemy
            if M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) then
                iDistToEnemy = M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition())
                if bDebugMessages == true then LOG(sFunctionRef..': Considering refoClosestEnemyFromLastCloseToEnemyUnitCheck, iDistToEnemy='..iDistToEnemy) end
                if ((iDistToEnemy < oUnit[M28UnitInfo.refiCombatRange] - 10) or (iDistToEnemy < oUnit[M28UnitInfo.refiCombatRange] and iDistToEnemy <= 2 + (oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiCombatRange] or 0))) and oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiCombatRange] > 0 and not(M28Logic.IsShotBlocked(oUnit, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck], false, nil)) then
                    oManualAttackTarget = oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]
                end
            end
            if not(oManualAttackTarget) and oNearestEnemyToFriendlyBase and not(oNearestEnemyToFriendlyBase == oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) then
                iDistToEnemy = M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oUnit:GetPosition())
                if bDebugMessages == true then LOG(sFunctionRef..': Considering oNearestEnemyToFriendlyBase, iDistToEnemy='..iDistToEnemy) end
                if ((iDistToEnemy < oUnit[M28UnitInfo.refiCombatRange] - 10) or (iDistToEnemy < oUnit[M28UnitInfo.refiCombatRange] and iDistToEnemy <= 2 + (oNearestEnemyToFriendlyBase[M28UnitInfo.refiCombatRange] or 0))) and oNearestEnemyToFriendlyBase[M28UnitInfo.refiCombatRange] > 0 and not(M28Logic.IsShotBlocked(oUnit, oNearestEnemyToFriendlyBase, false, nil)) then
                    oManualAttackTarget = oNearestEnemyToFriendlyBase
                end
                if bDebugMessages == true then LOG(sFunctionRef..': oManualAttackTarget after check='..(oManualAttackTarget.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oManualAttackTarget) or 'nil')) end
            end
        end
        --Cant see unit and its mobile and not under construction - move towards target
        if bDebugMessages == true then
            if oManualAttackTarget then
                LOG(sFunctionRef..': Extra check to make sure we can see oManualAttackTarget if we have it, before visibility check oManualAttackTarget='..(oManualAttackTarget.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oManualAttackTarget) or 'nil')..'; CanSeeUnit='..tostring(M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oManualAttackTarget, false))..'; Fraction complete='..oManualAttackTarget:GetFractionComplete()..'; is oManualAttackTarget mobile='..tostring(EntityCategoryContains(categories.MOBILE, oManualAttackTarget.UnitId))..'; bMoveTowardsTarget='..tostring(bMoveTowardsTarget))
            else
                LOG(sFunctionRef..': Dont have oManualAttackTarget')
            end
        end
        if oManualAttackTarget and not(bMoveTowardsTarget) and EntityCategoryContains(categories.MOBILE, oManualAttackTarget.UnitId) and not(M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oManualAttackTarget, false)) and oManualAttackTarget:GetFractionComplete() == 1 and (not(oUnit[M28Orders.reftiLastOrders][1][M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueAttack) or not(oUnit[M28Orders.reftiLastOrders][1][M28Orders.subrefoOrderUnitTarget] == oManualAttackTarget)) then
            if bDebugMessages == true then LOG(sFunctionRef..': We cant see the target we want to manually attack so will flag we want to move towards target') end
            bMoveTowardsTarget = true
        end
        return oManualAttackTarget, bMoveTowardsTarget
    end

    if tLZTeamData[M28Map.subreftiLandZoneTargetedByOurCombat] then RecordDFLandZoneTarget(tLZTeamData, iPlateau, iLandZone, iTeam, nil) end
    if tLZTeamData[M28Map.subreftiWaterZoneTargetedByOurSurfaceCombat] then M28Navy.RecordWaterZoneTarget(tLZTeamData, iLandZone, iTeam, false, nil) end
    if tLZTeamData[M28Map.subreftiWaterZoneTargetedByOurSubmersibleCombat] then M28Navy.RecordWaterZoneTarget(tLZTeamData, iLandZone, iTeam, true, nil) end

    local bGivenCombatUnitsOrders = false

    if bDebugMessages == true then LOG(sFunctionRef..': iFirebaseThreatAdjust='..iFirebaseThreatAdjust..'; bRunFromFirebase='..tostring(bRunFromFirebase)..'; tLZTeamData[M28Map.subreftEnemyFirebasesInRange]='..reprs(tLZTeamData[M28Map.subreftEnemyFirebasesInRange])..'; subrefiNearbyEnemyLongRangeDFThreat='..tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat]..'; Enemies in adj wZ='..tostring(tLZTeamData[M28Map.subrefbEnemiesInThisOrAdjacentWZ])..'; iFirebaseCloseCombatThreat='..iFirebaseCloseCombatThreat..'; bRunFromEnemyAir='..tostring(bRunFromEnemyAir)..'; bSuicideIntoFatboyOrACU='..tostring(bSuicideIntoFatboyOrACU)) end


    --Consider retreating if dangerous enemy gunship force that our MAA are retreating from, and no enemy buildings to threaten, or friendly buildings to defend
    if not(oClosestFatboyOrACUInIslandToSuicideInto) and tLZTeamData[M28Map.refiModDistancePercent] <= 0.5 and tLZTeamData[M28Map.subrefLZTimeMAARetreatedFromGunships] and GetGameTimeSeconds() - tLZTeamData[M28Map.subrefLZTimeMAARetreatedFromGunships] <= math.max(20, iTicksPerLandCycle * 0.3) and tLZTeamData[M28Map.subrefLZSValue] <= 1000 and not(tLZTeamData[M28Map.subrefLZbCoreBase]) and M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftEnemyFirebasesInRange]) and (tLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass] or 0) == 0 then
        --Retreat all units in this zone, unless the unit is unable to kite and has enemies in its range
        bRunFromEnemyAir = true
        if bDebugMessages == true then LOG(sFunctionRef..': Will retreat due to recent gunship threat and nothing significant to defend or attack, unless we have units unable to kite that have enemies in their range') end
    end
    if bDebugMessages == true then LOG(sFunctionRef..': bRunFromEnemyAir before checking if in range of enemy units='..tostring(bRunFromEnemyAir)) end
    if bRunFromEnemyAir then
        --Check if we want to cancel the run order e.g. if in range of enemy units                
        local bHaveNonKitingUnitsInCombat = false
        local toEnemiesToConsider
        function AddEnemiesToConsider(tEnemies)
            if M28Utilities.IsTableEmpty(tEnemies) == false then
                if not(toEnemiesToConsider) then toEnemiesToConsider = {} end
                for iEnemy, oEnemy in tLZTeamData[M28Map.subrefTEnemyUnits] do
                    if not(oEnemy.Dead) and (oEnemy[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oEnemy)) >= 30 then
                        table.insert(toEnemiesToConsider, oEnemy)
                    end
                end
            end
        end
        for iUnit, oUnit in tAvailableCombatUnits do
            if oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone and ProceedWithUnitOrder(oUnit) then
                if not(oUnit[M28UnitInfo.refbCanKite]) then
                    if not(toEnemiesToConsider) then
                        AddEnemiesToConsider(tLZTeamData[M28Map.subrefTEnemyUnits])
                        if M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZAdjacentLandZones]) == false then
                            for _, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                                AddEnemiesToConsider(M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam][M28Map.subrefTEnemyUnits])
                            end
                        end
                    end
                    --                                                                                                  CloseToEnemyUnit(tStartPosition, tUnitsToCheck,             iDistThreshold, iTeam, bIncludeEnemyDFRange, iAltThresholdToDFRange, oUnitIfConsideringAngleAndLastShot, oOptionalFriendlyUnitToRecordClosestEnemy, iOptionalDistThresholdForStructure, bIncludeEnemyAntiNavyRange, bIncludeEnemyIndirectRangeIfNoDFRange, iIndirectDistThresholdOverride)
                    if toEnemiesToConsider and M28Utilities.IsTableEmpty(toEnemiesToConsider) == false and M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), toEnemiesToConsider, 1,              iTeam, true,                oUnit[M28UnitInfo.refiCombatRange], nil,                        oUnit                                   ,       nil,                            false,                      true,                                      0 ) then
                        bHaveNonKitingUnitsInCombat = true
                        break
                    end
                end
            end
        end
        if bDebugMessages == true then LOG(sFunctionRef..': bHaveNonKitingUnitsInCombat='..tostring(bHaveNonKitingUnitsInCombat)) end
        if bHaveNonKitingUnitsInCombat then bRunFromEnemyAir = false end
        --[[if not(bHaveNonKitingUnitsInCombat) then
            for iUnit, oUnit in tAvailableCombatUnits do
                if oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone and ProceedWithUnitOrder(oUnit) then
                    oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                    ForkThread(BackupUnitTowardsRallyIfAvailable, oUnit, tRallyPoint, tLZData[M28Map.subrefLZIslandRef],'GunShR'..iLandZone)
                end
            end
        end--]]
        if bRunFromEnemyAir then
            bConsiderEnemiesInAtLeastOneAdjacentZone = false
        end
    end


    if not(bGivenCombatUnitsOrders) then

        --If we have a fatboy in our available combat units, then do getunitsaroundpoint to check for signficant threats that might not be in an adjacent zone, and then add them as direct fire units against this zone so they get incorporated into checks for nearby enemies
        local iVisibleLandCombatMassInFatboyRange = 0
        if iFriendlyBestMobileDFRange >= 90 then
            --Get fatboy closest to enemy base
            local tFriendlyFatboys = EntityCategoryFilterDown(M28UnitInfo.refCategoryFatboy, tAvailableCombatUnits)
            if bDebugMessages == true then LOG(sFunctionRef..': Is table of friendly fatboys empty='..tostring(M28Utilities.IsTableEmpty(tFriendlyFatboys))) end
            if M28Utilities.IsTableEmpty(tFriendlyFatboys) == false then
                local oClosestFatboyToEnemy
                if not(tFriendlyFatboys[2]) then
                    oClosestFatboyToEnemy = tFriendlyFatboys[1]
                else
                    oClosestFatboyToEnemy = M28Utilities.GetNearestUnit(tFriendlyFatboys, tLZTeamData[M28Map.reftClosestEnemyBase])
                end
                if bDebugMessages == true then LOG(sFunctionRef..': oClosestFatboyToEnemy='..oClosestFatboyToEnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oClosestFatboyToEnemy)) end
                if oClosestFatboyToEnemy then
                    local tAllDangerousCombatNearFatboy = oClosestFatboyToEnemy:GetAIBrain():GetUnitsAroundPoint(M28UnitInfo.refCategoryLandCombat * categories.TECH3 + M28UnitInfo.refCategoryIndirectT3 + M28UnitInfo.refCategoryLandExperimental + M28UnitInfo.refCategoryDestroyer + M28UnitInfo.refCategoryBattleship + M28UnitInfo.refCategoryBattlecruiser -M28UnitInfo.refCategoryLandScout, oClosestFatboyToEnemy:GetPosition(), (oClosestFatboyToEnemy[M28UnitInfo.refiCombatRange] or 0), 'Enemy')
                    if bDebugMessages == true then LOG(sFunctionRef..': is tAllDangerousCombatNearFatboy empty='..tostring(M28Utilities.IsTableEmpty(tAllDangerousCombatNearFatboy))..'; Fatboy range='..(oClosestFatboyToEnemy[M28UnitInfo.refiDFRange] or 0)) end
                    if M28Utilities.IsTableEmpty(tAllDangerousCombatNearFatboy) == false then
                        iVisibleLandCombatMassInFatboyRange = M28UnitInfo.GetMassCostOfUnits(tAllDangerousCombatNearFatboy, true)
                        local tbAdjacentLZ = {}
                        tUnitsNearFatboyInFurtherAwayZones = {}
                        for _, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                            tbAdjacentLZ[iAdjLZ] = true
                        end
                        tbAdjacentLZ[iLandZone] = true
                        for iEnemy, oEnemy in tAllDangerousCombatNearFatboy do
                            if bDebugMessages == true and M28UnitInfo.IsUnitValid(oEnemy) then LOG(sFunctionRef..': Have dangerous enemy '..oEnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oEnemy)..' owned by '..oEnemy:GetAIBrain().Nickname..'; Assigned plateau and LZ='..repru(oEnemy[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam])..'; Adjacent LZs='..repru(tbAdjacentLZ)..'; Assigned WZ='..(oEnemy[M28UnitInfo.reftAssignedWaterZoneByTeam][iTeam] or 'nil')..'; Dist from this enemy to closest fatboy='..M28Utilities.GetDistanceBetweenPositions(oClosestFatboyToEnemy:GetPosition(), oEnemy:GetPosition())..'; Fatboy range='..(oClosestFatboyToEnemy[M28UnitInfo.refiDFRange] or 'nil')) end
                            if not(tbAdjacentLZ[oEnemy[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2]]) or not(oEnemy[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1] == iPlateau) then
                                if M28UnitInfo.IsUnitValid(oEnemy) then
                                    if oEnemy[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] then tLZTeamData[M28Map.subrefbEnemiesInThisOrAdjacentLZ] = true
                                    elseif oEnemy[M28UnitInfo.reftAssignedWaterZoneByTeam][iTeam] then tLZTeamData[M28Map.subrefbEnemiesInThisOrAdjacentWZ] = true
                                    end
                                    table.insert(tLZTeamData[M28Map.reftoNearestDFEnemies], oEnemy)
                                    table.insert(tUnitsNearFatboyInFurtherAwayZones, oEnemy)
                                    if bDebugMessages == true then LOG(sFunctionRef..': Adding enemy to table of nearest DF units and to units near fatboy in further away zones') end
                                end
                                --Sometimes the nearest enemy to our midpoint might be a dif unit, but this unit might still be closer to the fatboy, so want to include if its in range of the fatboy to be safe
                            elseif not(oEnemy[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone) and oEnemy[M28UnitInfo.refiUnitMassCost] >= 500 then
                                if M28UnitInfo.IsUnitValid(oEnemy) then
                                    table.insert(tLZTeamData[M28Map.reftoNearestDFEnemies], oEnemy)
                                    if bDebugMessages == true then LOG(sFunctionRef..': Unit in adj zone, will add to table of nearest DF enemies to be safe in case it isnt already recorded (will lead to some doublecounting') end
                                end
                            end
                        end
                    end
                end
            end
        end

        --Only consider if we have a fairly large force for our tech level; in which case will only send a small part of our army to deal with the enemy
        if iAvailableCombatUnitThreat >= 300 * M28Team.tTeamData[iTeam][M28Team.subrefiHighestFriendlyFactoryTech] * M28Team.tTeamData[iTeam][M28Team.subrefiHighestFriendlyFactoryTech] then
            --Consider this zone first (no point ignoring enemies in adj zone if wont be ignoring in this zone); no cap as we will just send a smaller (but still large enough) force to deal with enemy threats if ignoring
            if iAvailableCombatUnitThreat >= tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] * 10 and iAvailableCombatUnitThreat >= (tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] + tLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass]) * 6 then
                bIgnoreEnemiesInThisZone = true
                --Record which units in adjacent zones we should ignore
                bConsiderEnemiesInAtLeastOneAdjacentZone = false
                for _, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                    local tAdjLZTeamData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam]
                    if (tAdjLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 0) <= 15000 and iAvailableCombatUnitThreat >= (tAdjLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 0) * 10 and iAvailableCombatUnitThreat >= (tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] + (tLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass] or 0)) * 6 then
                        if bDebugMessages == true then LOG(sFunctionRef..': Ignoring iAdjLZ='..iAdjLZ..' due to it having too low a threat, enemy combat total for adj LZ='..(tAdjLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 0)..'; iAvailableCombatUnitThreat='..(iAvailableCombatUnitThreat or 'nil')) end
                        tbAdjacentZoneEnemiesToIgnoreByZone[iAdjLZ] = true
                    else
                        bConsiderEnemiesInAtLeastOneAdjacentZone = true
                    end
                end
            end
        end

        --If enemy has units in this or adjacent LZ, then decide what to do
        --FA Remastered variant: held here by ships alone that this army cannot reach: do not run up and down before them, go where the army is wanted (M28Conditions.VariantPinnedByShipsOnly)
        local bVariantLeaveShips = not(bSuicideIntoFatboyOrACU) and M28Conditions.VariantPinnedByShipsOnly(iTeam, iPlateau, tLZData, tLZTeamData, iAvailableCombatUnitThreat, iFriendlyBestMobileDFRange or 0)
        if (tLZTeamData[M28Map.subrefbEnemiesInThisOrAdjacentLZ] or tLZTeamData[M28Map.subrefbEnemiesInThisOrAdjacentWZ]) and (bSuicideIntoFatboyOrACU or not(bRunFromFirebase) and not(bRunFromEnemyAir)) and not(bVariantLeaveShips) then --FA Remastered variant: bVariantLeaveShips
            local tFriendlyNearbyExperimentals --used lateron if we want to assess if there is negligible neemy threat
            local iDFRangeOverrideForScenario1
            --Cloaked units - flag we want spy plane if we have any land experimentals
            if bDebugMessages == true then LOG(sFunctionRef..': Considering if have nearby cloaked enemy units if we have a large threat, iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat..'; Is table of cloaked enemy units empty='..tostring(M28Utilities.IsTableEmpty(M28Team.tTeamData[iTeam][M28Team.reftCloakedEnemyUnits]))..'; iVisibleLandCombatMassInFatboyRange='..iVisibleLandCombatMassInFatboyRange) end
            if iAvailableCombatUnitThreat >= 10000 and M28Conditions.IsTableOfUnitsStillValid(M28Team.tTeamData[iTeam][M28Team.reftCloakedEnemyUnits]) then
                local tFriendlyLandExperimentals = EntityCategoryFilterDown(M28UnitInfo.refCategoryLandExperimental, tAvailableCombatUnits)
                if bDebugMessages == true then LOG(sFunctionRef..': Is table of friendly land experimentals empty='..tostring(M28Utilities.IsTableEmpty(tFriendlyLandExperimentals))) end
                if M28Utilities.IsTableEmpty(tFriendlyLandExperimentals) == false then
                    local toExperimentalsNearCloakedUnit = {}
                    for iCloaked, oCloaked in M28Team.tTeamData[iTeam][M28Team.reftCloakedEnemyUnits] do
                        for iExperimental, oExperimental in tFriendlyLandExperimentals do
                            if bDebugMessages == true then LOG(sFunctionRef..': oExperimental='..oExperimental.UnitId..M28UnitInfo.GetUnitLifetimeCount(oExperimental)..'; oCloaked='..oCloaked.UnitId..M28UnitInfo.GetUnitLifetimeCount(oCloaked)..'; Dist from experimental to cloaked='..M28Utilities.GetDistanceBetweenPositions(oExperimental:GetPosition(), oCloaked:GetPosition())) end
                            if M28Utilities.GetDistanceBetweenPositions(oExperimental:GetPosition(), oCloaked:GetPosition()) <= 80 then
                                table.insert(toExperimentalsNearCloakedUnit, oExperimental)
                            end
                        end
                    end
                    if bDebugMessages == true then LOG(sFunctionRef..': Is toExperimentalsNearCloakedUnit empty='..tostring(M28Utilities.IsTableEmpty(toExperimentalsNearCloakedUnit))) end
                    if M28Utilities.IsTableEmpty(toExperimentalsNearCloakedUnit) == false then
                        for iUnit, oUnit in toExperimentalsNearCloakedUnit do
                            M28Air.AddUnitWantingPriorityScout(oUnit)
                        end
                    end
                end
            end

            local bEnemyHasNoDFUnits
            if tLZTeamData[M28Map.subrefbEnemiesInThisOrAdjacentLZ] or tLZTeamData[M28Map.subrefbDangerousEnemiesInAdjacentWZ] then bEnemyHasNoDFUnits = false
            else
                bEnemyHasNoDFUnits = M28Utilities.IsTableEmpty(tLZTeamData[M28Map.reftoNearestDFEnemies])
            end

            toEnemyACUsNearZone = EntityCategoryFilterDown(categories.COMMAND, tLZTeamData[M28Map.reftoNearestDFEnemies])
            if bDebugMessages == true then LOG(sFunctionRef..': Checking for nearest enemy to midpoint, bEnemyHasNoDFUnits='..tostring(bEnemyHasNoDFUnits)..'; Is table of enemy units empty='..tostring(M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefTEnemyUnits]))..'; is toEnemyACUsNearZone empty='..tostring(M28Utilities.IsTableEmpty(toEnemyACUsNearZone))) end
            local oNearestEnemyStructureToMidpoint
            local iClosestDist = 100000
            local iClosestStructureDist = 100000
            local iCurDist
            local iEnemyBestDFRange = math.max(iEnemyBestMobileDFRange, iEnemyBestStructureDFRange)
            local bNotCloseToAdjacentPD = false
            --If enemy DF structures are in an adjacent zone then only include their range for this decision if they are near enough
            if (tLZTeamData[M28Map.subrefLZThreatEnemyBestStructureDFRange] or 0) < iEnemyBestStructureDFRange and iEnemyBestStructureDFRange > iEnemyBestMobileDFRange and M28Utilities.IsTableEmpty(tLZTeamData[M28Map.reftoAdjacentStructuresWithHighRange]) == false then
                --Adjacent structures are providing the best enemy DF range; would we outrange the enemy if it wasnt for these?
                if M28Utilities.IsTableEmpty(tAvailableCombatUnits) == false and math.max((iFriendlyBestMobileDFRange or 0), (iFriendlyBestMobileIndirectRange or 0)) > math.max(iEnemyBestMobileDFRange, (tLZTeamData[M28Map.subrefLZThreatEnemyBestStructureDFRange] or 0)) then
                    --Get enemy longer range PD in adjacent zone closest to this zone midpoint, so can see if it is almost in range of any allied units
                    local oClosestPD
                    for iUnit, oUnit in tLZTeamData[M28Map.reftoAdjacentStructuresWithHighRange] do
                        if (oUnit[M28UnitInfo.refiDFRange] or 0) > 0 then --redundancy
                            iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tLZData[M28Map.subrefMidpoint]) - oUnit[M28UnitInfo.refiDFRange]
                            if iCurDist < iClosestDist then
                                iClosestDist = iCurDist
                                oClosestPD = oUnit
                            end
                        end
                    end
                    bNotCloseToAdjacentPD = true
                    if oClosestPD and iClosestDist <= 200 then
                        local iThreshold = 10 --If within 10 of being in range then recognise the range on the unit
                        for iUnit, oUnit in tAvailableCombatUnits do
                            if M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestPD:GetPosition()) - oClosestPD[M28UnitInfo.refiDFRange] - iThreshold <= 0 then
                                bNotCloseToAdjacentPD = false
                                break
                            end
                        end
                    end
                    if bNotCloseToAdjacentPD then
                        iEnemyBestStructureDFRange =     (tLZTeamData[M28Map.subrefLZThreatEnemyBestStructureDFRange] or 0)
                        iEnemyBestDFRange = math.max(iEnemyBestMobileDFRange, iEnemyBestStructureDFRange)
                        if bDebugMessages == true then LOG(sFunctionRef..': Closest PD is far enough away from our units that we can ignore its range when deciding what scenario we are in, oClosestPD='..(oClosestPD.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oClosestPD) or 'nil')..'; iPlateau='..iPlateau..'; iLandZone='..iLandZone..'; iEnemyBestDFRange after update='..iEnemyBestDFRange..'; Time='..GetGameTimeSeconds()) end
                    end
                    iClosestDist = 100000
                end

            end


            local bNearestEnemyNeedsManualAttack = false --If nearest enemy is below water with its base but still visible on the top then units wont fire at it unless given a specific attack order
            local bAreInScenario1 = false --true if are in scenario 1
            local tEnemyEngineers = {} --So can avoid getting in reclaim range, and consider targeting as a priority
            local tSkirmisherDFEnemies = {}
            local tHiddenIFEnemies --If have any IF units that we lack visibility of, will add here so we can avoid with skirmishers
            local tSkirmisherEnemyT3MobileArti = {} --for e.g. sniperbots to avoid unless they have shield coverage
            local aiBrain = ArmyBrains[tLZTeamData[M28Map.reftiClosestFriendlyM28BrainIndex]]

            if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefTEnemyUnits]) == false then
                if bDebugMessages == true then LOG(sFunctionRef..': Going through all enemy units in this zone to determine skirmisher enemies, nearest enemy to friendly base, and nearest structure') end
                if M28Utilities.IsTableEmpty(tLZData[M28Map.subrefMidpoint]) then
                    --Got an error in coop so put in below as a redundancy in case had no midpoint (but couldve been another reason)
                    M28Utilities.ErrorHandler('Dont have midpoint for P'..iPlateau..'Z'..iLandZone..'; will try and rerecord')
                    M28Map.RecordMidpointAndOtherDataForZone(iPlateau, iLandZone, tLZData)
                end
                tEnemyEngineers = EntityCategoryFilterDown(M28UnitInfo.refCategoryEngineer, tLZTeamData[M28Map.subrefTEnemyUnits])
                if not(tEnemyEngineers) then tEnemyEngineers = {} end
                for iUnit, oUnit in tLZTeamData[M28Map.subrefTEnemyUnits] do
                    if not(bIgnoreEnemiesInThisZone) then
                        if oUnit.UnitId == 'xsl0101' and M28UnitInfo.GetUnitSpeed(oUnit) < 0.2 and not(M28UnitInfo.CanSeeUnit(aiBrain, oUnit, false)) then
                            --Ignore selen
                        else
                            iCurDist = M28Utilities.GetDistanceBetweenPositions(tLZTeamData[M28Map.reftClosestFriendlyBase], (oUnit[M28UnitInfo.reftLastKnownPositionByTeam][iTeam] or oUnit:GetPosition()))
                            if iCurDist < iClosestDist and not(EntityCategoryContains(M28UnitInfo.refCategoryLandScout - categories.SERAPHIM, oUnit.UnitId)) then
                                iClosestDist = iCurDist
                                oNearestEnemyToFriendlyBase = oUnit
                            end
                            if iCurDist < iClosestStructureDist and EntityCategoryContains(M28UnitInfo.refCategoryStructure, oUnit.UnitId) and oUnit:GetFractionComplete() >= 0.5 then
                                iClosestStructureDist = iCurDist
                                oNearestEnemyStructureToMidpoint = oUnit
                            end
                            if (oUnit[M28UnitInfo.refiDFRange] or 0) > 0 then
                                table.insert(tSkirmisherDFEnemies, oUnit)
                                if bDebugMessages == true then LOG(sFunctionRef..': Recording enemy unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' with name '..(__blueprints[oUnit.UnitId].General.UnitName or 'nil')..' with DF range='..(oUnit[M28UnitInfo.refiDFRange] or 'nil')..' against tSkirmisherDFEnemies') end
                            elseif (oUnit[M28UnitInfo.refiIndirectRange] or 0) > 10 then
                                if oUnit[M28UnitInfo.refiIndirectRange] > 60 and oUnit[M28UnitInfo.refiIndirectRange] < 130 and EntityCategoryContains(M28UnitInfo.refCategoryT3MobileArtillery, oUnit.UnitId) then
                                    table.insert(tSkirmisherEnemyT3MobileArti, oUnit)
                                    if bDebugMessages == true then LOG(sFunctionRef..': Recording enemy unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' with name '..(__blueprints[oUnit.UnitId].General.UnitName or 'nil')..' with DF range='..(oUnit[M28UnitInfo.refiDFRange] or 'nil')..' against tSkirmisherEnemyT3MobileArti') end
                                end
                                --Also check for hidden IF enemies
                                if not(M28UnitInfo.CanSeeUnit(aiBrain, oUnit, false)) then
                                    if not(tHiddenIFEnemies) then tHiddenIFEnemies = {} end
                                    table.insert(tHiddenIFEnemies, oUnit)
                                end
                            end
                        end
                    end
                end
                if not(oNearestEnemyToFriendlyBase) and M28Utilities.IsTableEmpty(toEnemyACUsNearZone) == false then
                    for iACU, oACU in toEnemyACUsNearZone do
                        iCurDist = M28Utilities.GetDistanceBetweenPositions(tLZTeamData[M28Map.reftClosestFriendlyBase], oACU[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])
                        if iCurDist < iClosestDist then
                            iClosestDist = iCurDist
                            oNearestEnemyToFriendlyBase = oACU
                        end
                    end
                end
            end
            --More detailed check of nearby ACUs if we have an experimental, as sometimes an ACU can be in an adjacent zone near to our unit
            if M28Utilities.IsTableEmpty(toEnemyACUsNearZone) and iAvailableCombatUnitThreat >= 5000 and M28Utilities.IsTableEmpty(M28Team.tTeamData[iTeam][M28Team.reftEnemyACUs]) == false then
                for iACU, oACU in M28Team.tTeamData[iTeam][M28Team.reftEnemyACUs] do
                    if bDebugMessages == true then LOG(sFunctionRef..': ACU doublecheck, ACU brain='..oACU:GetAIBrain().Nickname..'; dist to this zone midpoint='..M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), tLZData[M28Map.subrefMidpoint])) end
                    if not(oACU.Dead) and M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), tLZData[M28Map.subrefMidpoint]) <= 150 then
                        table.insert(toEnemyACUsNearZone, oACU)
                    end
                end
            end
            if M28Utilities.IsTableEmpty(toEnemyACUsNearZone) == false and (iAvailableCombatUnitThreat >= 500 or (tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal] >= 3000)) then
                --if iEnemyBestDFRange >= 30 then
                local iMobileDFWanted = math.min(M28UnitInfo.GetCombatThreatRating(toEnemyACUsNearZone, true), 8000)
                if bDebugMessages == true then LOG(sFunctionRef..': Threat of enemy ACUs in zone (or nearest ACU to the zone that is in adj zone)='..M28UnitInfo.GetCombatThreatRating(toEnemyACUsNearZone, true)..'; tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal]='..tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal]) end
                if iMobileDFWanted <= 500 or iAvailableCombatUnitThreat > iMobileDFWanted then
                    --Check that the threat of our forces near the enemy ACU is high enough to handle it as well
                    local oClosestACUToMidpoint
                    local iClosestACUDist = 10000
                    for iACU, oACU in toEnemyACUsNearZone do
                        iCurDist = M28Utilities.GetDistanceBetweenPositions(tLZTeamData[M28Map.reftClosestFriendlyBase], oACU[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])
                        if iCurDist < iClosestACUDist then
                            iClosestACUDist = iCurDist
                            oClosestACUToMidpoint = oACU
                        end
                    end
                    if bDebugMessages == true then
                        LOG(sFunctionRef..': oClosestACUToMidpoint='..(oClosestACUToMidpoint.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oClosestACUToMidpoint) or 'nil'))
                        if oClosestACUToMidpoint then LOG(sFunctionRef..': ACU dist to midpoint='..M28Utilities.GetDistanceBetweenPositions(oClosestACUToMidpoint:GetPosition(), tLZData[M28Map.subrefMidpoint])) end
                    end
                    if oClosestACUToMidpoint and M28Utilities.GetDistanceBetweenPositions(oClosestACUToMidpoint:GetPosition(), tLZData[M28Map.subrefMidpoint]) <= 200 then
                        --Include T1 arti in the threat calculation
                        --Get the closest friendly combat unit to this
                        iClosestACUDist = 10000
                        local oClosestCombatUnitToEnemyACU
                        for iUnit, oUnit in tAvailableCombatUnits do
                            iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestACUToMidpoint:GetPosition())
                            if iCurDist < iClosestACUDist then
                                iClosestACUDist = iCurDist
                                oClosestCombatUnitToEnemyACU = oUnit
                            end
                        end
                        if bDebugMessages == true then LOG(sFunctionRef..': oClosestCombatUnitToEnemyACU='..(oClosestCombatUnitToEnemyACU.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oClosestCombatUnitToEnemyACU) or 'nil')) end
                        if oClosestCombatUnitToEnemyACU then
                            local tFriendlyCombatNearACU = aiBrain:GetUnitsAroundPoint(M28UnitInfo.refCategoryLandCombat, oClosestCombatUnitToEnemyACU:GetPosition(), 40, 'Ally')
                            local iFriendlyFrontlineCombatThreat = M28UnitInfo.GetCombatThreatRating(tFriendlyCombatNearACU, true)
                            if iFriendlyFrontlineCombatThreat >= iMobileDFWanted then
                                --Check if enemy has significant force
                                if iFriendlyFrontlineCombatThreat >= 15000 then bConsiderAttackingACU = true
                                else
                                    local tEnemiesNearACU = aiBrain:GetUnitsAroundPoint(M28UnitInfo.refCategoryLandCombat, oClosestACUToMidpoint:GetPosition(), 35, 'Enemy')
                                    local iThreatOfEnemies = M28UnitInfo.GetCombatThreatRating(tEnemiesNearACU)
                                    if bDebugMessages == true then LOG(sFunctionRef..': iThreatOfEnemies using getunitsaroundpoint='..iThreatOfEnemies) end
                                    if iFriendlyFrontlineCombatThreat >= iThreatOfEnemies then
                                        if tLZTeamData[M28Map.refiRadarCoverage] >= 100 then
                                            bConsiderAttackingACU = true --no need for more detailed memory based check as we have good intel coverage
                                        else
                                            local tEnemyACULZData, tEnemyACULZTeamData = M28Map.GetLandOrWaterZoneData(oClosestACUToMidpoint:GetPosition(), true, iTeam)
                                            if M28Utilities.IsTableEmpty(tEnemyACULZTeamData[M28Map.reftoNearestDFEnemies]) == false then
                                                --We might not have intel of enemy threat - do more detailed calculation based on enemy DF units
                                                local toNearbyOtherDFEnemies = {}
                                                --Include enemies almost in range of the enemy ACU's position
                                                for iUnit, oUnit in tEnemyACULZTeamData[M28Map.reftoNearestDFEnemies] do
                                                    if not(oUnit.Dead) and not(oUnit == oClosestACUToMidpoint) and oUnit[M28UnitInfo.refiDFRange] and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestACUToMidpoint:GetPosition()) - oUnit[M28UnitInfo.refiDFRange] <= 10 then
                                                        table.insert(toNearbyOtherDFEnemies, oUnit)
                                                    end
                                                end
                                                iThreatOfEnemies = M28UnitInfo.GetCombatThreatRating(toNearbyOtherDFEnemies) + iMobileDFWanted
                                                if bDebugMessages == true then LOG(sFunctionRef..': iThreatOfEnemies based on mroe detailed memory based check='..iThreatOfEnemies) end
                                                if iFriendlyFrontlineCombatThreat >= iThreatOfEnemies * 0.95 then
                                                    bConsiderAttackingACU = true
                                                end
                                            else
                                                bConsiderAttackingACU = true
                                            end
                                        end
                                    end
                                end
                            end
                            if bDebugMessages == true then LOG(sFunctionRef..': iFriendlyFrontlineCombatThreat='..iFriendlyFrontlineCombatThreat..'; iClosestACUDist='..iClosestACUDist..'; oClosestCombatUnitToEnemyACU='..oClosestCombatUnitToEnemyACU.UnitId..M28UnitInfo.GetUnitLifetimeCount(oClosestCombatUnitToEnemyACU)..'; Closest enemy ACU is owned by '..oClosestACUToMidpoint:GetAIBrain().Nickname) end
                        end
                    end
                end
                --[[else
                    bConsiderAttackingACU = true
                    if bDebugMessages == true then LOG(sFunctionRef..': iEnemyBestDFRange isnt at least 30 so will consider attacking ACU, iEnemyBestDFRange='..iEnemyBestDFRange) end
                end--]]
            end
            if bDebugMessages == true then LOG(sFunctionRef..': Finished deciding if we want to try and attack enemy ACU, bConsiderAttackingACU='..tostring(bConsiderAttackingACU or false)..'; Is table of enemy ACUs near zone empty='..tostring(M28Utilities.IsTableEmpty(toEnemyACUsNearZone))) end

            local bOnlyCheckForStructureOrDF = true
            if not(oNearestEnemyToFriendlyBase) then bOnlyCheckForStructureOrDF = false end



            function GetUnitToAttackNearestACUOrOverrideUnit(oUnit, oACUOverride)
                local oClosestACUToAttack
                local iClosestACU = 100000
                local iCurACUDist
                local iDistToBeInRange = 5
                if oClosestFatboyOrACUInIslandToSuicideInto and EntityCategoryContains(categories.COMMAND, oClosestFatboyOrACUInIslandToSuicideInto.UnitId) then iDistToBeInRange = 12 end
                if oACUOverride then
                    oClosestACUToAttack = oACUOverride
                    iClosestACU = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oACUOverride:GetPosition())
                else
                    for iACU, oACU in toEnemyACUsNearZone do
                        iCurACUDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oACU:GetPosition())
                        if iCurACUDist < iClosestACU then
                            iClosestACU = iCurACUDist
                            oClosestACUToAttack = oACU
                        end
                    end
                end
                if EntityCategoryContains(M28UnitInfo.refCategoryLandExperimental, oUnit.UnitId) then RecordAttackingExperimental(tLZTeamData, oUnit) end
                if bDebugMessages == true then LOG(sFunctionRef..': Considering if unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' should do attack order on ACU or move to it, iClosestACU='..iClosestACU..'; oUnit[M28UnitInfo.refiDFRange]='..oUnit[M28UnitInfo.refiDFRange]..'; oUnit[M28UnitInfo.refbLastShotBlocked]='..tostring(oUnit[M28UnitInfo.refbLastShotBlocked] or false)..'; Do we expect shot to be blocked='..tostring(M28Logic.IsShotBlocked(oUnit, oClosestACUToAttack))..'; iDistToBeInRange='..iDistToBeInRange) end

                if (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) >= 15000 and oUnit[M28UnitInfo.refiCombatRange] <= 64 and (oUnit[M28UnitInfo.refiDFRange] <= 50 or oUnit.UnitId == 'url0402') and oUnit:GetMaxHealth() >= 40000 then --IF CHANGING HERE THEN CHANGE ABOVE AS WELL
                    if bDebugMessages == true then LOG(sFunctionRef..': Will suicide experimental into ACU') end
                    ForkThread(M28Micro.SuicideExperimentalIntoEnemyACU, oUnit, oClosestACUToAttack, iClosestACU)
                end
                if not(oUnit[M28UnitInfo.refbSpecialMicroActive]) then
                    if (oUnit[M28UnitInfo.refiCombatRange] or 0) - iClosestACU >= iDistToBeInRange and (not(oUnit[M28UnitInfo.refbLastShotBlocked]) and (not(EntityCategoryContains(M28UnitInfo.refCategoryLandExperimental, oUnit.UnitId)) or (oUnit[M28UnitInfo.refiDFRange] or 0) == 0 or not(M28Logic.IsShotBlocked(oUnit, oClosestACUToAttack)))) then --ACU more than 5 inside our range - attack it unless our shot is blocked
                        M28Orders.IssueTrackedAttack(oUnit, oClosestACUToAttack, false, 'ACUEAt', false)
                    else
                        M28Orders.IssueTrackedMove(oUnit, oClosestACUToAttack:GetPosition(), (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.4, false, 'ACUEMv'..iLandZone, false)
                    end
                end
            end

            function SuicideUnitIntoEnemyStructure(oUnit)
                --Consider running from nearby enemy engineers
                local bRunningFromEngi = false
                if M28Utilities.IsTableEmpty(tEnemyEngineers) == false and oUnit[M28UnitInfo.refiLastWeaponEvent] then
                    if bDebugMessages == true then LOG(sFunctionRef..': Time since unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' fired its weapon last='..GetGameTimeSeconds() -oUnit[M28UnitInfo.refiLastWeaponEvent]..'; Time between IF shots='..oUnit[M28UnitInfo.refiTimeBetweenIFShots]) end
                    if GetGameTimeSeconds() - oUnit[M28UnitInfo.refiLastWeaponEvent] < oUnit[M28UnitInfo.refiTimeBetweenIFShots] - 2.1 then
                        local oNearestEngineerToUnit = M28Utilities.GetNearestUnit(tEnemyEngineers, oUnit:GetPosition())
                        local iEngiBuildRange = math.max(4, (oNearestEngineerToUnit:GetBlueprint().Economy.MaxBuildDistance or 5)) + 1 --+1 to allow for unit sizes
                        local iDistToNearestEngi = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEngineerToUnit:GetPosition())
                        if bDebugMessages == true then LOG(sFunctionRef..': oNearestEngineerToUnit='..oNearestEngineerToUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEngineerToUnit)..'; iEngiBuildRange='..iEngiBuildRange..'; iDistToNearestEngi='..iDistToNearestEngi) end
                        if iDistToNearestEngi <= 3 + iEngiBuildRange then --to allow for engi to move inbetween firing
                            local iAngleFromEngiToUnit = M28Utilities.GetAngleFromAToB(oNearestEngineerToUnit:GetPosition(), oUnit:GetPosition())
                            local tPotentialMoveLocation = M28Utilities.MoveInDirection(oNearestEngineerToUnit:GetPosition(), iAngleFromEngiToUnit, iEngiBuildRange + 6, true, true, M28Map.bIsCampaignMap)
                            if bDebugMessages == true then LOG(sFunctionRef..': Plateau label of tPotentialMoveLocation='..(NavUtils.GetLabel(M28Map.refPathingTypeHover, tPotentialMoveLocation) or 'nil')..'; iPlateau='..iPlateau) end
                            if tPotentialMoveLocation and NavUtils.GetLabel(M28Map.refPathingTypeHover, tPotentialMoveLocation) == iPlateau then
                                bRunningFromEngi = true
                                if bDebugMessages == true then LOG(sFunctionRef..': Will try and run from the engineer') end
                                M28Orders.IssueTrackedMove(oUnit, tPotentialMoveLocation, 1, false, 'ArtRnFrE', false)
                            end
                        end
                    end
                end
                if not(bRunningFromEngi) then
                    --Get closest unit of preferred category
                    local tBuildingsOfInterestInZone = EntityCategoryFilterDown(M28UnitInfo.refCategoryStructure, tLZTeamData[M28Map.subrefTEnemyUnits])
                    local oUnitToAttack
                    if M28Utilities.IsTableEmpty(tBuildingsOfInterestInZone) == false then
                        --Get units iwthin range, and then pick the preferred one
                        local iCurValue, iValueFactor
                        local iBestValue = 0
                        for iEnemy, oEnemy in tBuildingsOfInterestInZone do
                            iCurDist = M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), oUnit:GetPosition())
                            if iCurDist <= oUnit[M28UnitInfo.refiCombatRange] + 16 then
                                --Adjust value based on category
                                if EntityCategoryContains(categories.VOLATILE - M28UnitInfo.refCategoryT1Power, oEnemy.UnitId) then
                                    iValueFactor = 4
                                elseif EntityCategoryContains(M28UnitInfo.refCategoryPD, oEnemy.UnitId) then
                                    iValueFactor = 1.5
                                elseif EntityCategoryContains(M28UnitInfo.refCategoryMex + M28UnitInfo.refCategoryPower - M28UnitInfo.refCategoryT1Power, oEnemy.UnitId) then
                                    iValueFactor = 2.1 --so a T1 mex should have more value than a T1 pgen
                                    if oEnemy:GetWorkProgress() >= 0.05 then --Reason for htis is that a human palyer will usually be able ot use intuition to target upgraidng mexes, since players typically upgrade mexes in order, and are likely to have engineers near an upgrading mex, as well as some being at T2 some at T1, but want to avoid the significant cpu load from trying to mathematically approximate such intuition
                                        if EntityCategoryContains(M28UnitInfo.refCategoryT1Mex, oEnemy.UnitId) then
                                            iValueFactor = 2 + 40 * oEnemy:GetWorkProgress() --T2 mex costs roughly 25 times a t1 mex, but we are treating eco damage as worth twice as much
                                            if bDebugMessages == true then LOG(sFunctionRef..': T1 mex upgrading to t2 so greater priority, oEnemy:GetWorkProgress()='..oEnemy:GetWorkProgress()) end
                                        elseif EntityCategoryContains(M28UnitInfo.refCategoryT2Mex, oEnemy.UnitId) then
                                            iValueFactor = 2 + 7 * oEnemy:GetWorkProgress() --T3 mex costs 5 times t2 mex, but we are valuing eco damage at double rate
                                        else
                                            iValueFactor = 2 + 3 * oEnemy:GetWorkProgress() --e.g. support for mods with upgradable pgens
                                        end
                                    end
                                else
                                    iValueFactor = 1
                                end
                                --Reduce value if not actually in range
                                if iCurDist > oUnit[M28UnitInfo.refiCombatRange] then
                                    iValueFactor = iValueFactor * 0.25
                                end
                                --Reduce value if covered by shields
                                if M28Utilities.IsTableEmpty(oEnemy[M28Building.reftoShieldsProvidingCoverage]) == false then
                                    iValueFactor = iValueFactor * 0.05
                                end
                                --Reduce value if owned by civilian
                                if M28Conditions.IsCivilianBrain(oEnemy:GetAIBrain()) then iValueFactor = iValueFactor * 0.05 end
                                --Reduce value if we'd have to move a bit to get in range
                                if iCurDist > oUnit[M28UnitInfo.refiCombatRange] + 6 then
                                    iValueFactor = iValueFactor * 0.2
                                end

                                iCurValue = iValueFactor * oEnemy:GetFractionComplete() * (oEnemy[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oEnemy))
                                --Now figure out how quickly we can kill the unit, and adjust the value by that
                                local iShotsToKill = math.floor(oEnemy:GetHealth() / (oUnit[M28UnitInfo.refiStrikeDamage] or 200)) + 1
                                iCurValue = iCurValue / math.max(2, iShotsToKill) --2 shots to kill min since likely we have multiple t1 arti in the zone, so want to avoid e.g. all of them trying to focus down an enemy t1 radar
                                if bDebugMessages == true then LOG(sFunctionRef..': Considering oEnemy='..oEnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oEnemy)..'; iCurValue='..iCurValue..'; iValueFactor='..iValueFactor..'; Mass cost='..oEnemy[M28UnitInfo.refiUnitMassCost]..'; iShotsToKill='..iShotsToKill..'; ICurDist='..iCurDist..'; Unit combat range='..oUnit[M28UnitInfo.refiCombatRange]..'; Work progress='..(oEnemy:GetWorkProgress() or 'nil')..'; Fraction complete='..oEnemy:GetFractionComplete()..'; Is table of shields providing coverage empty='..tostring(M28Utilities.IsTableEmpty(oEnemy[M28Building.reftoShieldsProvidingCoverage]))) end
                                if iCurValue > iBestValue then
                                    iBestValue = iCurValue
                                    oUnitToAttack = oEnemy
                                end
                            end
                        end
                        if bDebugMessages == true then LOG(sFunctionRef..': Finsihed considering all buildings in zone, iBestValue='..iBestValue) end
                    end
                    if not(oUnitToAttack) then oUnitToAttack = oNearestEnemyStructureToMidpoint end
                    if M28Utilities.GetDistanceBetweenPositions(oUnitToAttack:GetPosition(), oUnit:GetPosition()) <= oUnit[M28UnitInfo.refiCombatRange] + 2 then
                        M28Orders.IssueTrackedAttack(oUnit, oUnitToAttack, false, 'ISDrAtc'..iLandZone, false)
                    else
                        M28Orders.IssueTrackedAggressiveMove(oUnit, oUnitToAttack[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], 15, false, 'IKADrMve'..iLandZone)
                    end
                    if bDebugMessages == true then LOG(sFunctionRef..': T1 arti drop or similar, oUnitToAttack='..(oUnitToAttack.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oUnitToAttack) or 'nil')) end
                end
            end

            if bDebugMessages == true then LOG(sFunctionRef..': Deciding whether to search adjacent land zones for enemies closer to the midpoint; bOnlyCheckForStructureOrDF='..tostring(bOnlyCheckForStructureOrDF)..'; oNearestEnemyToFriendlyBase='..(oNearestEnemyToFriendlyBase.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase) or 'nil')..'; oNearestEnemyStructureToMidpoint='..(oNearestEnemyStructureToMidpoint.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyStructureToMidpoint) or 'nil')) end
            local bEnemyHasFixedShieldsInThisOrAdjacentZone = false
            if (tLZTeamData[M28Map.subrefThreatEnemyShield] or 0) > 0 then bEnemyHasFixedShieldsInThisOrAdjacentZone = true end

            local iModifiedHighestEnemyValue
            if iAvailableCombatUnitThreat >= 300 then
                iModifiedHighestEnemyValue = (tLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass] or 0) + (tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 0) + (tLZTeamData[M28Map.subrefLZThreatEnemyMobileIndirectTotal] or 0)
                for _, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                    local tAdjLZTeamData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam]
                    iModifiedHighestEnemyValue = math.max(1, iModifiedHighestEnemyValue, (tAdjLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass] or 0) + (tAdjLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 0) + (tAdjLZTeamData[M28Map.subrefLZThreatEnemyMobileIndirectTotal] or 0))
                end
            end
            if iModifiedHighestEnemyValue then iModifiedHighestEnemyValue = iModifiedHighestEnemyValue * 0.75 end --dont worry about adjusting distances if have locations similar in value
            if bDebugMessages == true then LOG(sFunctionRef..': iModifiedHighestEnemyValue='..(iModifiedHighestEnemyValue or 'nil')) end
            local iDistMod
            function UpdateForUnitsInAdjacentZone(tAdjLZTeamData, bOnlyConsiderDFEnemies)
                if bDebugMessages == true then LOG(sFunctionRef..': Will update enemy engineers, skirmisher enemies, and in some casese nearest enemy unit, for units in adjacent zone') end
                if iModifiedHighestEnemyValue and iAvailableCombatUnitThreat >= 3000 and iModifiedHighestEnemyValue >= 1500 and (iModifiedHighestEnemyValue >= 5000 or (tAdjLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass] or 0) < 1800) then --primarily want the logic for things like experimentals
                    iDistMod = math.max(1,3 - 2 * ((tAdjLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass] or 0) + (tAdjLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 0) + (tAdjLZTeamData[M28Map.subrefLZThreatEnemyMobileIndirectTotal] or 0)) / iModifiedHighestEnemyValue) --i.e. no adjust for highest value zone, down to x3 (i.e. +200%) distance for 0 value structure zone
                    if iDistMod == 1 then iDistMod = nil end
                else
                    iDistMod = nil
                end
                local tEnemyUnits
                for iUnit, oUnit in tAdjLZTeamData[M28Map.subrefTEnemyUnits] do
                    if M28UnitInfo.IsUnitValid(oUnit) then
                        if not(bOnlyConsiderDFEnemies) or ((oUnit[M28UnitInfo.refiDFRange] or 0) > 0 and not(EntityCategoryContains(M28UnitInfo.refCategoryLandScout - categories.SERAPHIM, oUnit.UnitId))) then
                            if EntityCategoryContains(M28UnitInfo.refCategoryEngineer, oUnit.UnitId) then
                                table.insert(tEnemyEngineers, oUnit)
                            elseif oUnit.UnitId == 'xsl0101' and M28UnitInfo.GetUnitSpeed(oUnit) < 0.2 and not(M28UnitInfo.CanSeeUnit(aiBrain, oUnit, false)) then
                                --Ignore selen that is potentially cloaked
                            elseif (oUnit[M28UnitInfo.refiDFRange] or 0) > 0 then
                                if not(EntityCategoryContains(M28UnitInfo.refCategoryLandScout - categories.SERAPHIM, oUnit.UnitId)) then
                                    table.insert(tSkirmisherDFEnemies, oUnit)
                                    if bDebugMessages == true then LOG(sFunctionRef..': recording in tSkirmisherDFEnemies the adj zone enemy unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' with name '..(__blueprints[oUnit.UnitId].General.UnitName or 'nil')) end
                                end
                            elseif (oUnit[M28UnitInfo.refiIndirectRange] or 0) > 10 then
                                if oUnit[M28UnitInfo.refiIndirectRange] > 60 and oUnit[M28UnitInfo.refiIndirectRange] < 130 and EntityCategoryContains(M28UnitInfo.refCategoryT3MobileArtillery, oUnit.UnitId) then
                                    table.insert(tSkirmisherEnemyT3MobileArti, oUnit)
                                    if bDebugMessages == true then LOG(sFunctionRef..': Recording adj zone enemy unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' with name '..(__blueprints[oUnit.UnitId].General.UnitName or 'nil')..' with DF range='..(oUnit[M28UnitInfo.refiDFRange] or 'nil')..' against tSkirmisherEnemyT3MobileArti') end
                                end --we might be controlling untis in an adjacent zone that have an enemy unit/engeiner near them
                                if not(M28UnitInfo.CanSeeUnit(aiBrain, oUnit, false)) then
                                    if not(tHiddenIFEnemies) then tHiddenIFEnemies = {} end
                                    table.insert(tHiddenIFEnemies, oUnit)
                                end
                            end
                            if bDebugMessages == true then LOG(sFunctionRef..': Considering enemy unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; iCurdist='..M28Utilities.GetDistanceBetweenPositions(tLZTeamData[M28Map.reftClosestFriendlyBase], oUnit[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])..'; iClosestDist='..iClosestDist..'; iClosestStructureDist='..iClosestStructureDist..'; iDistMod='..(iDistMod or 'nil')..'; bOnlyCheckForStructureOrDF='..tostring(bOnlyCheckForStructureOrDF)..'; DF range='..(oUnit[M28UnitInfo.refiDFRange] or 'nil')..'; Mass cost='..(oUnit[M28UnitInfo.refiUnitMassCost] or 'nil')..'; iDistMod='..(iDistMod or 'nil')) end
                            if bOnlyCheckForStructureOrDF then
                                if (((oUnit[M28UnitInfo.refiDFRange] or 0) > 0 and (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) >= 50) or EntityCategoryContains(M28UnitInfo.refCategoryStructure, oUnit.UnitId)) and oUnit:GetFractionComplete() >= 0.5 then
                                    iCurDist = M28Utilities.GetDistanceBetweenPositions(tLZTeamData[M28Map.reftClosestFriendlyBase], oUnit[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])
                                    if iDistMod and not(EntityCategoryContains(M28UnitInfo.refCategoryLandCombat * categories.TECH3 + M28UnitInfo.refCategoryLandCombat * categories.EXPERIMENTAL, oUnit.UnitId)) then
                                        iCurDist = iCurDist * iDistMod
                                    end
                                    if EntityCategoryContains(M28UnitInfo.refCategoryStructure, oUnit.UnitId) then
                                        if iCurDist < iClosestStructureDist then
                                            iClosestStructureDist = iCurDist
                                            oNearestEnemyStructureToMidpoint = oUnit
                                        end
                                    end
                                    if iCurDist < iClosestDist then
                                        iClosestDist = iCurDist
                                        oNearestEnemyToFriendlyBase = oUnit
                                        if bDebugMessages == true then LOG(sFunctionRef..': Updated oNearestEnemyToFriendlyBase for this enemy') end
                                    end
                                end
                            else
                                iCurDist = M28Utilities.GetDistanceBetweenPositions(tLZTeamData[M28Map.reftClosestFriendlyBase], oUnit[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])
                                if iDistMod then iCurDist = iCurDist * iDistMod end
                                if iCurDist < iClosestDist then
                                    if not(EntityCategoryContains(M28UnitInfo.refCategoryLandScout - categories.SERAPHIM, oUnit.UnitId)) then
                                        iClosestDist = iCurDist
                                        oNearestEnemyToFriendlyBase = oUnit
                                        if bDebugMessages == true then LOG(sFunctionRef..': Updating oNearestEnemyToFriendlyBase to be this unit') end
                                    end
                                end
                                if iCurDist < iClosestStructureDist and EntityCategoryContains(M28UnitInfo.refCategoryStructure, oUnit.UnitId) and oUnit:GetFractionComplete() >= 0.5 then
                                    iClosestStructureDist = iCurDist
                                    oNearestEnemyStructureToMidpoint = oUnit
                                end
                            end
                        end
                    end
                end
                if not(bEnemyHasFixedShieldsInThisOrAdjacentZone) and (tAdjLZTeamData[M28Map.subrefThreatEnemyShield] or 0) > 0 then bEnemyHasFixedShieldsInThisOrAdjacentZone = true end
            end
            function GetCombatThreatFromAdjacentZone(tAdjLZTeamData, bAdjustStructureThreat)
                local iAdjCombatThreat = math.max((tAdjLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 0) * 0.5, (tAdjLZTeamData[M28Map.subrefThreatEnemyDFStructures] or 0) + (tAdjLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal] or 0))
                if bAdjustStructureThreat and M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.subrefLZThreatEnemyStructureDFByRange]) == false then
                    if bDebugMessages == true then LOG(sFunctionRef..': Will reduce adjacent threat by structure threat, tAdjLZTeamData[M28Map.subrefLZThreatEnemyStructureDFByRange]='..repru(tAdjLZTeamData[M28Map.subrefLZThreatEnemyStructureDFByRange])) end
                    for iRange, iThreat in tAdjLZTeamData[M28Map.subrefLZThreatEnemyStructureDFByRange] do
                        if iRange <= 65 then
                            iAdjCombatThreat = iAdjCombatThreat - iThreat * 0.8
                        end
                    end
                end
                return iAdjCombatThreat
            end
            local tbCurOrAdjacentZones = {[iLandZone]=true}
            if M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZAdjacentLandZones]) == false then
                for _, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                    tbCurOrAdjacentZones[iAdjLZ] = true
                    if bDebugMessages == true then LOG(sFunctionRef..': Considering iAdjLZ='..iAdjLZ..'; Is table of enemy units empty='..tostring(M28Utilities.IsTableEmpty(M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam][M28Map.subrefTEnemyUnits]))..'; tbAdjacentZoneEnemiesToIgnoreByZone='..tostring(tbAdjacentZoneEnemiesToIgnoreByZone[iAdjLZ] or false)) end
                    if not(tbAdjacentZoneEnemiesToIgnoreByZone[iAdjLZ]) then
                        if M28Utilities.IsTableEmpty(M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam][M28Map.subrefTEnemyUnits]) == false then
                            UpdateForUnitsInAdjacentZone(M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam])
                        end

                    end
                end
            end
            if M28Utilities.IsTableEmpty(tbAdjZoneWithFriendlyCombatAndAdjacentDFEnemies) == false then
                for iAdjLZ, _ in tbAdjZoneWithFriendlyCombatAndAdjacentDFEnemies do
                    local tAdjLZData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ]
                    if M28Utilities.IsTableEmpty(tAdjLZData[M28Map.subrefLZAdjacentLandZones]) == false then
                        for _, iOtherLZ in tAdjLZData[M28Map.subrefLZAdjacentLandZones] do
                            if not(tbCurOrAdjacentZones[iOtherLZ]) then
                                tbCurOrAdjacentZones[iOtherLZ] = true
                                if bDebugMessages == true then LOG(sFunctionRef..': Considering other LZ (second adjacency), iOtherLZ='..iOtherLZ) end
                                UpdateForUnitsInAdjacentZone(M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iOtherLZ][M28Map.subrefLZTeamData][iTeam], true)
                            end
                        end
                    end
                end
            end

            if tLZData[M28Map.subrefDangerousNearbyPlateauAndZones] then
                for iEntry, tPlateauAndZone in tLZData[M28Map.subrefDangerousNearbyPlateauAndZones] do
                    UpdateForUnitsInAdjacentZone(M28Map.tAllPlateaus[tPlateauAndZone[1]][M28Map.subrefPlateauLandZones][tPlateauAndZone[2]][M28Map.subrefLZTeamData][iTeam])
                end
            end

            --Include long range DF enemies that arent in an adjacent zone into skirmisher enemies
            if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefoNearbyEnemyLongRangeDFThreats]) == false then
                local bUpdateNearestEnemy = false
                if not(oNearestEnemyToFriendlyBase) then bUpdateNearestEnemy = true end
                for iLREnemy, oLREnemy in tLZTeamData[M28Map.subrefoNearbyEnemyLongRangeDFThreats] do
                    if bDebugMessages == true then LOG(sFunctionRef..': Considering if should add oLREnemy to skirmisher enemies, oLREnemy='..oLREnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oLREnemy)..'; Cur assigned P='..(oLREnemy[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1] or 'nil')..'Z'..(oLREnemy[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] or 'nil')) end
                    if not(oLREnemy.Dead) then --redundancy
                        if oLREnemy[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] and(not(tbCurOrAdjacentZones[oLREnemy[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2]]) or not(oLREnemy[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1] == iPlateau)) then
                            table.insert(tSkirmisherDFEnemies, oLREnemy)
                            if bDebugMessages == true then LOG(sFunctionRef..': Will add oLREnemy to tSkirmisherDFEnemies') end
                        end
                        --If enemy is close to nearestenemytofriendlybase then also update enemy range
                        if oLREnemy[M28UnitInfo.refiDFRange] > iEnemyBestDFRange then
                            if bUpdateNearestEnemy or (oNearestEnemyToFriendlyBase and (M28Utilities.GetDistanceBetweenPositions(oLREnemy:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition()) - oLREnemy[M28UnitInfo.refiDFRange] <= -10 or M28Utilities.GetDistanceBetweenPositions(oLREnemy:GetPosition(), tLZData[M28Map.subrefMidpoint]) <= 50)) then
                                iEnemyBestDFRange = oLREnemy[M28UnitInfo.refiDFRange]
                                if bUpdateNearestEnemy and oLREnemy[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1] == iPlateau then
                                    iCurDist = M28Utilities.GetDistanceBetweenPositions(oLREnemy:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase])
                                    if iCurDist < iClosestDist then
                                        iClosestDist = iCurDist
                                        oNearestEnemyToFriendlyBase = oLREnemy
                                    end
                                end
                                if bDebugMessages == true then LOG(sFunctionRef..': Increasing iEnemyBestDFRange to reflect LR enemy DF unit') end
                            end
                        end
                    end
                end
            end

            if bDebugMessages == true then LOG(sFunctionRef..': Do we have a valid oNearestEnemyToFriendlyBase='..tostring(M28UnitInfo.IsUnitValid(oNearestEnemyToFriendlyBase))..'; Are there enemies in adjacnet WZ='..tostring(tLZTeamData[M28Map.subrefbEnemiesInThisOrAdjacentWZ])..'; tLZTeamData[M28Map.subrefbEnemiesInThisOrAdjacentWZ]='..tostring(tLZTeamData[M28Map.subrefbEnemiesInThisOrAdjacentWZ])..'; oNearestEnemyToFriendlyBase='..(oNearestEnemyToFriendlyBase.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase) or 'nil')) end

            if not(oNearestEnemyToFriendlyBase) and tLZTeamData[M28Map.subrefbEnemiesInThisOrAdjacentWZ] and M28Utilities.IsTableEmpty(tLZData[M28Map.subrefAdjacentWaterZones]) == false then
                --Consider adjacent water zone enemies (will only consider mobile - i.e. wont update nearest structure unless we're already considering the WZ for a nearest enemy to midpoint)
                local iCurWZ, iCurPond
                for iEntry, tSubtable in tLZData[M28Map.subrefAdjacentWaterZones] do
                    iCurWZ = tSubtable[M28Map.subrefAWZRef]
                    iCurPond = M28Map.tiPondByWaterZone[iCurWZ]
                    local tWZTeamData = M28Map.tPondDetails[iCurPond][M28Map.subrefPondWaterZones][iCurWZ][M28Map.subrefWZTeamData][iTeam]
                    if bDebugMessages == true then LOG(sFunctionRef..': iCurWZ='..(iCurWZ or 'nil')..'; iCurPond='..(iCurPond or 'nil')..'; tWZTeamData[M28Map.subrefTThreatEnemyCombatTotal]='..(tWZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 'nil')) end
                    if tWZTeamData[M28Map.subrefTThreatEnemyCombatTotal] > 0 or tWZTeamData[M28Map.subrefiThreatEnemyGroundAA] > 0 then
                        for iUnit, oUnit in tWZTeamData[M28Map.subrefTEnemyUnits] do
                            if bDebugMessages == true then LOG(sFunctionRef..': Considering whether to add oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; to nearest enemy to midpoint; Is it valid='..tostring(M28UnitInfo.IsUnitValid(oUnit))..'; Is it underwater='..tostring(M28UnitInfo.IsUnitUnderwater(oUnit))..'; iClosestDist='..iClosestDist) end
                            if M28UnitInfo.IsUnitValid(oUnit) and not(M28UnitInfo.IsUnitUnderwater(oUnit)) and not(EntityCategoryContains(M28Utilities.VariantCategoryChain('Land6131', M28Utilities.bVariantVerifyNative and function() return M28UnitInfo.refCategoryEngineer + M28UnitInfo.refCategoryMex + M28UnitInfo.refCategoryHydro + M28UnitInfo.refCategoryLandScout end, '+++', M28UnitInfo.refCategoryEngineer, M28UnitInfo.refCategoryMex, M28UnitInfo.refCategoryHydro, M28UnitInfo.refCategoryLandScout), oUnit.UnitId)) then --FA Remastered variant: category kept per call site (M28Utilities.VariantCategoryChain)
                                --Do based on dist to zone midpoint instead of closest friendly base, since it coudl be really far away from this zone (but closer to our base)
                                iCurDist = M28Utilities.GetDistanceBetweenPositions(tLZData[M28Map.subrefMidpoint], oUnit[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])
                                if iCurDist < iClosestDist then
                                    iClosestDist = iCurDist
                                    oNearestEnemyToFriendlyBase = oUnit
                                end
                                --Note - below effectively means are only considering structures in water if the WZ has combat units in it and there are no enemy units on land nearby (so isn't 100% accurate)
                                if iCurDist < iClosestStructureDist and EntityCategoryContains(M28UnitInfo.refCategoryStructure, oUnit.UnitId) and oUnit:GetFractionComplete() >= 0.5 then
                                    iClosestStructureDist = iCurDist
                                    oNearestEnemyStructureToMidpoint = oUnit
                                end
                            end
                        end
                        if oNearestEnemyToFriendlyBase then
                            --Check if need manual attack order
                            if EntityCategoryContains(M28UnitInfo.refCategoryAmphibious, oNearestEnemyToFriendlyBase.UnitId) then bNearestEnemyNeedsManualAttack = true end
                        end
                    end
                end
                if not(oNearestEnemyToFriendlyBase) and bSuicideIntoFatboyOrACU and oClosestFatboyOrACUInIslandToSuicideInto then oNearestEnemyToFriendlyBase = oClosestFatboyOrACUInIslandToSuicideInto end
                if bDebugMessages == true then LOG(sFunctionRef..': Finished checking adjacent water zones for enemy units, iClosestDist='..iClosestDist..'; oNearestEnemyToFriendlyBase='..(oNearestEnemyToFriendlyBase.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase) or 'nil')) end
            end

            if not(oNearestEnemyToFriendlyBase) and M28Utilities.IsTableEmpty(tUnitsNearFatboyInFurtherAwayZones) == false then
                for iUnit, oUnit in tUnitsNearFatboyInFurtherAwayZones do
                    --Do based on dist to this midpoint instead of closest friendly base since not dealing with units in this zone
                    iCurDist = M28Utilities.GetDistanceBetweenPositions(tLZData[M28Map.subrefMidpoint], oUnit[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])
                    if iCurDist < iClosestDist then
                        iClosestDist = iCurDist
                        oNearestEnemyToFriendlyBase = oUnit
                    end
                end
            end
            if not(oNearestEnemyToFriendlyBase) then
                if not(bIgnoreEnemiesInThisZone) or bConsiderEnemiesInAtLeastOneAdjacentZone then
                    if bDebugMessages == true then LOG(sFunctionRef..': LZ has flagged it has enemies here or in adjacent LZ but couldnt find any; iPlateau='..iPlateau..'; LZ='..iLandZone) end
                    tLZTeamData[M28Map.subrefbEnemiesInThisOrAdjacentLZ] = false
                end
            end

            --Update enemy best DF range to reflect closest unit (which might be a DF unit)
            if (oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 0) >= 10 then
                if oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] > iEnemyBestDFRange then
                    iEnemyBestDFRange = oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange]
                    --If this is in a different zone then get the best enemy ranges from that zone
                    if not(oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone) then
                        local tNearestEnemyLZTeamData = M28Map.tAllPlateaus[oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1]][M28Map.subrefPlateauLandZones][oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2]][M28Map.subrefLZTeamData][iTeam]
                        if tNearestEnemyLZTeamData then
                            iEnemyBestMobileDFRange = math.max(iEnemyBestMobileDFRange, (tNearestEnemyLZTeamData[M28Map.subrefLZThreatEnemyBestMobileDFRange] or 0))
                            iEnemyBestStructureDFRange = math.max(iEnemyBestStructureDFRange, (tNearestEnemyLZTeamData[M28Map.subrefLZThreatEnemyBestStructureDFRange] or 0))
                        end
                    end
                end
                if EntityCategoryContains(categories.MOBILE, oNearestEnemyToFriendlyBase.UnitId) then
                    iEnemyBestMobileDFRange = math.max(iEnemyBestMobileDFRange, oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange])
                    if oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedWaterZoneByTeam][iTeam] and M28Utilities.IsTableEmpty(tLZData[M28Map.subrefAdjacentWaterZones]) == false then
                        local iAdjWZ = oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedWaterZoneByTeam][iTeam]
                        local tAdjWZTeamData = M28Map.tPondDetails[M28Map.tiPondByWaterZone[iAdjWZ]][M28Map.subrefPondWaterZones][iAdjWZ][M28Map.subrefWZTeamData][iTeam]
                        if (tAdjWZTeamData[M28Map.subrefWZBestEnemyDFRange] or -1) > iEnemyBestMobileDFRange then iEnemyBestMobileDFRange = tAdjWZTeamData[M28Map.subrefWZBestEnemyDFRange] end
                    end
                else iEnemyBestStructureDFRange = math.max(iEnemyBestStructureDFRange, oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange])
                end
                if bDebugMessages == true then LOG(sFunctionRef..': Updated iEnemyBestDFRange for oNearestEnemyToFriendlyBase, oNearestEnemyToFriendlyBase DF range='..(oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 'nil')..'; iEnemyBestStructureDFRange='..iEnemyBestStructureDFRange..'; iEnemyBestMobileDFRange='..iEnemyBestMobileDFRange) end
            end

            if bDebugMessages == true then LOG(sFunctionRef..': Finished checking for nearest enemy unit, is it valid='..tostring(M28UnitInfo.IsUnitValid(oNearestEnemyToFriendlyBase))..'; Zone it is assigned to='..(oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] or 'nil')..'; Is table of enemy units in this zone empty='..tostring(M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefTEnemyUnits]))) end
            local iAdjacentDistGeneralMod = math.min(tLZData[M28Map.subrefLZMaxSegX] - tLZData[M28Map.subrefLZMinSegX], tLZData[M28Map.subrefLZMaxSegZ] - tLZData[M28Map.subrefLZMinSegZ]) * M28Map.iLandZoneSegmentSize
            if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefTEnemyUnits]) then iAdjacentDistGeneralMod = iAdjacentDistGeneralMod + 25 end
            local iDistToClosestEnemyThreshold --If nil then will ignore this check
            local oClosestFriendlyUnitToCompareTo --If nil will ignore this check; if set, then when deciding whether to include units in adajcent zones we will assess if they are likely close enough (relative to the nearest enemy unit) to be of concern to our closest friendly unit
            local iDistToClosestFriendlyThreshold
            if oNearestEnemyToFriendlyBase then
                if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefTEnemyUnits]) == false and oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone then
                    iDistToClosestEnemyThreshold = 30 --Include units within 30 of being in range of the closest enemy
                elseif M28Utilities.IsTableEmpty(tLZTeamData[M28Map.reftoNearestDFEnemies]) == false and tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] == 0 and not(M28Utilities.bCPUPerformanceMode) then
                    local iClosestFriendlyToEnemyBaseDist = 100000
                    local iCurFriendlyDist
                    for iFriendly, oFriendly in tAvailableCombatUnits do
                        iCurFriendlyDist = M28Utilities.GetDistanceBetweenPositions(oFriendly:GetPosition(), tLZTeamData[M28Map.reftClosestEnemyBase]) - (oFriendly[M28UnitInfo.refiCombatRange] or 0)
                        if iCurFriendlyDist < iClosestFriendlyToEnemyBaseDist then
                            iClosestFriendlyToEnemyBaseDist = iCurFriendlyDist
                            oClosestFriendlyUnitToCompareTo = oFriendly
                        end
                    end
                    if oClosestFriendlyUnitToCompareTo then
                        iDistToClosestFriendlyThreshold = M28Utilities.GetDistanceBetweenPositions(oClosestFriendlyUnitToCompareTo:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition()) - math.max((oNearestEnemyToFriendlyBase[M28UnitInfo.refiCombatRange] or 0), (oClosestFriendlyUnitToCompareTo[M28UnitInfo.refiCombatRange] or 0)) + 20
                    end
                    if bDebugMessages == true then LOG(sFunctionRef..': oClosestFriendlyUnitToCompareTo='..oClosestFriendlyUnitToCompareTo.UnitId..M28UnitInfo.GetUnitLifetimeCount(oClosestFriendlyUnitToCompareTo)..'; iClosestFriendlyToEnemyBaseDist='..iClosestFriendlyToEnemyBaseDist..'; iDistToClosestFriendlyThreshold=;..iDistToClosestFriendlyThreshold') end

                end
            end
            function AddUnitFromAdjacentZoneToTableIfCloseEnough(tAdjLZTeamData, tNearbyAdjacentEnemies, iAdjacentDistThreshold, iStructureFurtherDistAdjust, iAngleFromClosestFriendlyUnitToMidpoint)
                --Only include units in the threat calculation if they are close enough to this LZ, or we have a firebase threat adjust
                if tAdjLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] > 10 then
                    iEnemyBestStructureDFRange = math.max(iEnemyBestStructureDFRange, (tAdjLZTeamData[M28Map.subrefLZThreatEnemyBestStructureDFRange] or 0))
                    local tPotentialEnemyUnits = EntityCategoryFilterDown(M28UnitInfo.refCategoryLandCombat + M28UnitInfo.refCategoryPD, tAdjLZTeamData[M28Map.subrefTEnemyUnits])
                    if M28Utilities.IsTableEmpty(tPotentialEnemyUnits) == false then
                        local iDistUntilInRangeOfMidpointOrClosestEnemy
                        local bAdd = false
                        for iUnit, oUnit in tPotentialEnemyUnits do
                            bAdd = false
                            if oUnit:GetFractionComplete() >= 0.95 and M28UnitInfo.IsUnitValid(oUnit) then
                                iDistUntilInRangeOfMidpointOrClosestEnemy = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tLZData[M28Map.subrefMidpoint])
                                if oNearestEnemyToFriendlyBase then iDistUntilInRangeOfMidpointOrClosestEnemy = math.min(iDistUntilInRangeOfMidpointOrClosestEnemy, M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition())) end
                                iDistUntilInRangeOfMidpointOrClosestEnemy = iDistUntilInRangeOfMidpointOrClosestEnemy - math.max((oUnit[M28UnitInfo.refiDFRange] or 0), (oUnit[M28UnitInfo.refiIndirectRange] or 0))
                                if bDebugMessages == true then LOG(sFunctionRef..': AddUnitFromAdjacentZoneToTableIfCloseEnough: Deciding whether to add enemy unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; Dist to midpoint='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tLZData[M28Map.subrefMidpoint])..'; Dist to closest enemy='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition())..'; DF range='..(oUnit[M28UnitInfo.refiDFRange] or 'nil')..'; iDistToClosestEnemyThreshold='..(iDistToClosestEnemyThreshold or 'nil')..'; iDistUntilInRangeOfMidpointOrClosestEnemy='..iDistUntilInRangeOfMidpointOrClosestEnemy) end
                                if EntityCategoryContains(M28UnitInfo.refCategoryStructure, oUnit.UnitId) then
                                    if iDistUntilInRangeOfMidpointOrClosestEnemy  <= iAdjacentDistThreshold + iStructureFurtherDistAdjust + iAdjacentDistGeneralMod then
                                        if iDistUntilInRangeOfMidpointOrClosestEnemy <= iAdjacentDistGeneralMod then
                                            if bDebugMessages == true then LOG(sFunctionRef..': PD is almost within its DF range of the midpoint of target zone, oUnit[M28UnitInfo.refiDFRange]='..(oUnit[M28UnitInfo.refiDFRange] or 'nil')..'; iDistUntilInRangeOfMidpointOrClosestEnemy='..iDistUntilInRangeOfMidpointOrClosestEnemy) end
                                            bAdd = true
                                        elseif iDistUntilInRangeOfMidpointOrClosestEnemy * 2 <= math.min(40, iAdjacentDistThreshold + iStructureFurtherDistAdjust) then
                                            if bDebugMessages == true then LOG(sFunctionRef..': PD is within half of the target range even after applying structure dist adj, iAdjacentDistThreshold + iStructureFurtherDistAdjust='..iAdjacentDistThreshold + iStructureFurtherDistAdjust) end
                                            bAdd = true
                                        elseif M28Utilities.GetAngleDifference(M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tLZData[M28Map.subrefMidpoint]), iAngleFromClosestFriendlyUnitToMidpoint) <= 50 then
                                            bAdd = true
                                            if bDebugMessages == true then LOG(sFunctionRef..': Angle dif is low enough that we are including PD, angle dif='..M28Utilities.GetAngleDifference(M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tLZData[M28Map.subrefMidpoint]), iAngleFromClosestFriendlyUnitToMidpoint)) end
                                        end
                                    end
                                    if bAdd and (oUnit[M28UnitInfo.refiDFRange] or 0) > iEnemyBestStructureDFRange then iEnemyBestStructureDFRange = oUnit[M28UnitInfo.refiDFRange] end

                                else
                                    if iDistUntilInRangeOfMidpointOrClosestEnemy  <= iAdjacentDistThreshold + iAdjacentDistGeneralMod then
                                        bAdd = true
                                        if (oUnit[M28UnitInfo.refiDFRange] or 0) > iEnemyBestMobileDFRange then iEnemyBestMobileDFRange = oUnit[M28UnitInfo.refiDFRange] end
                                    end
                                end
                                if bAdd then
                                    --NOTE: Added in v226 to cover scenario where ACU in AdjZB meant our tanks wouldnt attack AdjZA (in scenario 2 position)
                                    --if this leads to skirmishers suiciding into nearby enemies then may want to refine so we figure out based on the previous cycle if we were in scenario 1, 2 or 3, and we only add this check if we were in scenarios 2 or 3
                                    if not(bAreInScenario1) and iDistToClosestEnemyThreshold and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition()) - (oUnit[M28UnitInfo.refiDFRange] or 0) >= iDistToClosestEnemyThreshold then
                                        if bDebugMessages == true then LOG(sFunctionRef..': We are actually too far from the nearest enemy to friendly base so will ignore') end
                                        bAdd = false
                                    end
                                    if not(bAreInScenario1) and oClosestFriendlyUnitToCompareTo and bAdd then
                                        if bDebugMessages == true then LOG(sFunctionRef..': Dist to closest friendly unit='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestFriendlyUnitToCompareTo:GetPosition())..'; Unit combat range='..(oUnit[M28UnitInfo.refiCombatRange] or 0)..'; iDistToClosestFriendlyThreshold='..iDistToClosestFriendlyThreshold) end
                                        if M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestFriendlyUnitToCompareTo:GetPosition()) - (oUnit[M28UnitInfo.refiCombatRange] or 0) > iDistToClosestFriendlyThreshold then
                                            bAdd = false
                                            if bDebugMessages == true then LOG(sFunctionRef..': We are too far from the closest friendly unit with this enemy unit to consider at this stage') end
                                        end
                                    end
                                end
                                if bDebugMessages == true then
                                    LOG(sFunctionRef..': Considering whether to add enemy unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' to adjacent enemies, bAdd='..tostring(bAdd)..'; iDistUntilInRangeOfMidpointOrClosestEnemy='..iDistUntilInRangeOfMidpointOrClosestEnemy..'; iAdjacentDistGeneralMod='..iAdjacentDistGeneralMod..'; iAdjacentDistThreshold='..iAdjacentDistThreshold)
                                    LOG('threat of this unit='..M28UnitInfo.GetCombatThreatRating({oUnit}, true)..'; Fraction complete='..oUnit:GetFractionComplete()..'; iDistUntilInRangeOfMidpointOrClosestEnemy of midpoint='..iDistUntilInRangeOfMidpointOrClosestEnemy..'; Is unit valid='..tostring(M28UnitInfo.IsUnitValid(oUnit))..'; Angle to midpoint='..M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tLZData[M28Map.subrefMidpoint])..'; iAngleFromClosestFriendlyUnitToMidpoint='..(iAngleFromClosestFriendlyUnitToMidpoint or 'nil'))
                                end
                                if bAdd then
                                    table.insert(tNearbyAdjacentEnemies, oUnit)
                                    --If this is an ACU then consider adding to table of ACUs
                                    if EntityCategoryContains(categories.COMMAND, oUnit.UnitId) then
                                        --Is it already in the table?
                                        local bAlreadyInTable = false
                                        if M28Utilities.IsTableEmpty(toEnemyACUsNearZone) == false then
                                            for iACU, oACU in toEnemyACUsNearZone do
                                                if oACU == oUnit then
                                                    bAlreadyInTable = true
                                                    break
                                                end
                                            end
                                        end
                                        if not(bAlreadyInTable) then
                                            table.insert(toEnemyACUsNearZone, oUnit)
                                            if bConsiderAttackingACU then
                                                --Do we still want to do this?
                                                local iMobileDFWanted = math.min(7500, M28UnitInfo.GetCombatThreatRating(toEnemyACUsNearZone, true))
                                                if iMobileDFWanted <= 3000 or tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal] > iMobileDFWanted then
                                                    --Will continue attacking
                                                else
                                                    bConsiderAttackingACU = false
                                                end
                                                if bDebugMessages == true then LOG(sFunctionRef..': Have ACU in an adjacent zone that is near enough to include, iMobileDFWanted to consider attacking it='..iMobileDFWanted..'; bConsiderAttackingACU after update='..tostring(bConsiderAttackingACU)) end
                                            end
                                        end
                                    end
                                    --Also make sure the best enemy range includes any units added from adjacent zones that are close enough to be relevant (as the more general range method used isn't 100% accurate)
                                    if (oUnit[M28UnitInfo.refiDFRange] or 0) > iEnemyBestDFRange then
                                        --If this exceeds our best DF range and is close to the nearest enemy to our base, then are no longer in scenario1
                                        if bAreInScenario1 and not(iDFRangeOverrideForScenario1) and (iEnemyBestDFRange <= iFriendlyBestMobileDFRange or iEnemyBestDFRange < iFriendlyBestMobileIndirectRange) and oUnit[M28UnitInfo.refiDFRange] >= iFriendlyBestMobileDFRange and oUnit[M28UnitInfo.refiDFRange] >= iFriendlyBestMobileIndirectRange and ((oUnit[M28UnitInfo.refiDFRange] > iFriendlyBestMobileDFRange or (oUnit[M28UnitInfo.refiDFRange] == iFriendlyBestMobileDFRange and oUnit[M28UnitInfo.refiDFRange] > iFriendlyBestMobileIndirectRange)))  then
                                            if EntityCategoryContains(categories.MOBILE, oUnit.UnitId) and (not(M28UnitInfo.IsUnitValid(oNearestEnemyToFriendlyBase)) or M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oUnit:GetPosition()) - (oUnit[M28UnitInfo.refiCombatRange] - iEnemyBestDFRange) < 20 or M28Utilities.GetDistanceBetweenPositions(tLZData[M28Map.subrefMidpoint], oUnit:GetPosition()) - oUnit[M28UnitInfo.refiCombatRange] < 20 + M28Utilities.GetDistanceBetweenPositions(tLZData[M28Map.subrefMidpoint], oNearestEnemyToFriendlyBase:GetPosition()) - iEnemyBestDFRange) then
                                                bAreInScenario1 = false
                                                if bDebugMessages == true then LOG(sFunctionRef..': Are no longer in scenario 1 as have nearby enemy that outranges (or equals and outranges IF) our best range') end
                                            elseif bDebugMessages == true then LOG(sFunctionRef..': Unit is either immobile or far enoguh away from both nearest enemy and LZMidpoint that we wont change if we are in scenario1')
                                            end
                                        end
                                        iEnemyBestDFRange = oUnit[M28UnitInfo.refiDFRange]
                                        if bDebugMessages == true then LOG(sFunctionRef..': Updated iEnemyBestDFRange for adjacent unit range='..(oUnit[M28UnitInfo.refiDFRange] or 'nil')..'; bAreInScenario1='..tostring(bAreInScenario1)) end

                                    end

                                end
                            end
                        end
                    end
                    if bDebugMessages == true then LOG(sFunctionRef..': AddUnitFromAdjacentZoneToTableIfCloseEnough - Threat of all enemy units='..M28UnitInfo.GetCombatThreatRating(tAdjLZTeamData[M28Map.subrefTEnemyUnits], true)..'; Threat of tPotentialEnemyUnits='..M28UnitInfo.GetCombatThreatRating(tPotentialEnemyUnits, true)..'; Threat of tNearbyAdjacentEnemies (which includes cumulative htreat of other adj zones before this one)='..M28UnitInfo.GetCombatThreatRating(tNearbyAdjacentEnemies, true)) end
                end
            end

            function DoManualAttack(oUnit, oTargetToManuallyAttack, sOrderDesc)
                if oUnit.UnitId == 'xsl0401' and EntityCategoryContains(M28UnitInfo.refCategoryLandCombat * categories.TECH3, oTargetToManuallyAttack.UnitId) and M28Utilities.GetDistanceBetweenPositions(oTargetToManuallyAttack:GetPosition(), oUnit:GetPosition()) <= oUnit[M28UnitInfo.refiCombatRange] then
                    local tTargetLocation = M28Utilities.MoveInDirection(oUnit:GetPosition(), M28UnitInfo.GetUnitFacingAngle(oUnit), 6, true)
                    M28Orders.IssueTrackedAggressiveMove(oUnit, tTargetLocation, math.min(20, oUnit[M28UnitInfo.refiCombatRange]), false, sOrderDesc..'YAM', false)
                else
                    M28Orders.IssueTrackedAttack(oUnit, oTargetToManuallyAttack, false, sOrderDesc, false)
                end
            end

            local iEnemyNearbyCombatThreatIfRelevant
            function GetEnemyCombatThreatInAdjacentZones()
                if not(iEnemyNearbyCombatThreatIfRelevant) then
                    local iCurAndAdjCombat = math.max((tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 0) * 0.5, (tLZTeamData[M28Map.subrefThreatEnemyDFStructures] or 0) + (tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal] or 0))
                    if bDebugMessages == true then LOG(sFunctionRef..': Getting enemy combat threat, threat in this zone='..iCurAndAdjCombat) end

                    if M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZAdjacentLandZones]) == false then
                        for _, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                            local tAdjLZTeamData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam]
                            if bDebugMessages == true then LOG(sFunctionRef..': Considering iAdjLZ='..iAdjLZ..'; Is table of enemy units empty='..tostring(M28Utilities.IsTableEmpty(M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam][M28Map.subrefTEnemyUnits]))..'; Enemy combat='..(tAdjLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 0)..'; Enemy DF Structure='..(tAdjLZTeamData[M28Map.subrefThreatEnemyDFStructures] or 0)..'; Enemy DF Mobile='..(tAdjLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal] or 0)) end
                            iCurAndAdjCombat = iCurAndAdjCombat + math.max((tAdjLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 0) * 0.5, (tAdjLZTeamData[M28Map.subrefThreatEnemyDFStructures] or 0) + (tAdjLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal] or 0))
                        end
                    end
                    if M28Utilities.IsTableEmpty(tLZData[M28Map.subrefAdjacentWaterZones]) == false then
                        iCurAndAdjCombat = math.max(iCurAndAdjCombat, M28UnitInfo.GetCombatThreatRating(tLZTeamData[M28Map.reftoNearestDFEnemies], true))
                    end
                    iEnemyNearbyCombatThreatIfRelevant = iCurAndAdjCombat
                    if bDebugMessages == true then LOG(sFunctionRef..': Setting iEnemyNearbyCombatThreatIfRelevant=iCurAndAdjCombat='..(iCurAndAdjCombat or 'nil')) end
                end
                return iEnemyNearbyCombatThreatIfRelevant
            end
            local iEnemyCombatThreat
            local bHaveACUInTroubleAndRecentlyInCombat = nil --updated as part of CalculateNearbyEnemyCombatThreatFriendlyDFAndIfFriendlyACUInCombat, and also ProtectFriendlyACUInTroubleIfRelevant if is nil
            local bACUInCombatButProbablySafe
            local iOurDFAndT1ArtiCombatThreat
            local tbFriendlyACUsConsidered = {}
            local tOurDFAndT1ArtiUnits
            function IncreaseCombatThreatForACU(oACU, iFarAwayFactorOverride)
                if not(tbFriendlyACUsConsidered[oACU.EntityId]) and M28UnitInfo.IsUnitValid(oACU) then
                    tbFriendlyACUsConsidered[oACU.EntityId] = true
                    if (not(oACU:IsUnitState('Upgrading')) and GetGameTimeSeconds() - (oACU[M28ACU.refiTimeLastWantedToRun] or -100) >= 10) or (tLZTeamData[M28Map.subrefLZbCoreBase] and (GetGameTimeSeconds() - (oACU[M28UnitInfo.refiLastWeaponEvent] or 0) <= 15)) then
                        if bDebugMessages == true then LOG(sFunctionRef..': Have ACU that isnt upgrading, and doesnt want to run, in this zone, so will include unless far behind; altenratively ACU is in core base and recently fired its weapon') end
                        local iACUFactor = 1
                        if M28Map.iMapSize > 256 then iACUFactor = 0.9 end
                        if iEnemyBestStructureDFRange >= 50 then iACUFactor = 0.5 end
                        local iCurACUFactor
                        iCurACUFactor = iACUFactor
                        if not(M28Conditions.CloseToEnemyUnit(oACU:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], (oACU[M28UnitInfo.refiDFRange] or 0) + 6, iTeam, false, nil, nil, oACU, nil, false)) or (oACU:IsUnitState('Building') or oACU:IsUnitState('Repairing')) then
                            --If it has been a while since the ACU last fired its gun then treat it as not being in combat
                            if bDebugMessages == true then LOG(sFunctionRef..': ACU isnt close to nearest enemy, if last weapon event more than 5s then will reduce ACU value, time since last weapon event='..GetGameTimeSeconds() - (oACU[M28Events.refiLastWeaponEvent] or -100)) end
                            if GetGameTimeSeconds() - (oACU[M28Events.refiLastWeaponEvent] or -100) >= 5 then
                                iCurACUFactor = iCurACUFactor * (iFarAwayFactorOverride or 0.25)
                                --Reduce even further if ACU is quite far away
                                if not(M28UnitInfo.IsUnitValid(oACU[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])) or M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), oACU[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition()) >= 15 + (oACU[M28UnitInfo.refiDFRange] or 0) then
                                    iCurACUFactor = iCurACUFactor * 0.3 --i.e. apply almost no value to the ACU
                                end
                            end
                        end
                        iOurDFAndT1ArtiCombatThreat = iOurDFAndT1ArtiCombatThreat + M28UnitInfo.GetCombatThreatRating({ oACU}, false) * iCurACUFactor
                        if bDebugMessages == true then LOG(sFunctionRef..': iACUFactor='..iACUFactor..'; iCurACUFactor='..iCurACUFactor..'; Threat of ACU='..M28UnitInfo.GetCombatThreatRating({ oACU }, false) * iACUFactor..'; Closest enemy unit to ACU='..(oACU[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oACU[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) or 'nil')..'; Close to enemy DF units='..tostring(M28Conditions.CloseToEnemyUnit(oACU:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], (oACU[M28UnitInfo.refiDFRange] or 0) + 6, iTeam, false)))
                            if oACU[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck] then
                                LOG(sFunctionRef..': Dist form ACU to nearest enemy='..M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), oACU[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition()))
                            end
                        end
                    end
                end
            end
            local tNearbyAdjacentEnemies = {}
            function CalculateNearbyEnemyCombatThreatFriendlyDFAndIfFriendlyACUInCombat(tAvailableUnitOverride)
                --tAvailableUnitOverride is so we can just send short range units here to calculate threat in scenario 1 to decide if we want to attack with them
                local bUpdateEnemyCombatThreat = false
                if not(iEnemyCombatThreat) then bUpdateEnemyCombatThreat = true end
                iEnemyCombatThreat = math.max((iEnemyCombatThreat or 0), tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] * 0.5, tLZTeamData[M28Map.subrefThreatEnemyDFStructures] + tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal]) --we end up only including nearby enemy threats in adj zones, not all adj zone threats
                local bAdjustStructureThreat = false

                --First calculate our DF threat (recalulate if already done this, as may be dealing with SR units)
                if bDebugMessages == true then LOG(sFunctionRef..': CalculateNearbyEnemyCombatThreatFriendlyDFAndIfFriendlyACUInCombat start of code, bUpdateEnemyCombatThreat='..tostring(bUpdateEnemyCombatThreat)) end
                tOurDFAndT1ArtiUnits = EntityCategoryFilterDown(M28UnitInfo.refCategoryLandCombat, tAvailableUnitOverride or tAvailableCombatUnits)
                if M28Utilities.IsTableEmpty(tOurDFAndT1ArtiUnits) == false then
                    iOurDFAndT1ArtiCombatThreat = M28UnitInfo.GetCombatThreatRating(tOurDFAndT1ArtiUnits, false)

                    if not(tAvailableUnitOverride) and M28Utilities.IsTableEmpty(tUnavailableUnitsInThisLZ) == false then
                        local tUnavailableDFAndT1Arti = EntityCategoryFilterDown(M28UnitInfo.refCategoryLandCombat, tUnavailableUnitsInThisLZ)
                        if M28Utilities.IsTableEmpty(tUnavailableDFAndT1Arti) == false then
                            if bDebugMessages == true then LOG(sFunctionRef..'; Combat threat before including unavailable units='..iOurDFAndT1ArtiCombatThreat..'; Threat of unavailable units in this LZ='..M28UnitInfo.GetCombatThreatRating(tUnavailableDFAndT1Arti, false)) end
                            iOurDFAndT1ArtiCombatThreat = iOurDFAndT1ArtiCombatThreat + M28UnitInfo.GetCombatThreatRating(tUnavailableDFAndT1Arti, false)
                        end
                    end
                else
                    --T1DFAndT1Arti is empty
                    if bUpdateEnemyCombatThreat then --use placeholder value so we dont do lots of calculations when it doesnt really matter (and we just want a rough guide of how big a threat there is here)
                        bUpdateEnemyCombatThreat = false
                        if not(iEnemyNearbyCombatThreatIfRelevant) then GetEnemyCombatThreatInAdjacentZones() end
                        iEnemyCombatThreat = math.max(iEnemyNearbyCombatThreatIfRelevant, (iEnemyCombatThreat or 0), tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal])
                    end
                end

                if bUpdateEnemyCombatThreat then
                    if (tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] or 0) > 0 and M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefoNearbyEnemyLongRangeDFThreats]) == false then
                        --If enemy LR threat is buildings rather than mobile units then increase enemy combat threat by this, so we are less likely to engage unless confident we will win
                        local bHaveDFBuildingsInLRThreat = false
                        for iUnit, oUnit in tLZTeamData[M28Map.subrefoNearbyEnemyLongRangeDFThreats] do
                            if (oUnit[M28UnitInfo.refiDFRange] or 0) > 0 and EntityCategoryContains(M28UnitInfo.refCategoryStructure, oUnit.UnitId) then
                                bHaveDFBuildingsInLRThreat = true
                                break
                            end
                        end
                        if bHaveDFBuildingsInLRThreat then
                            if tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] > 20000 then --at very high exp counts sometimes just want to push in; also warrants more detailed calculation
                                local iLRThreat = 0
                                local toEnemyLRThreats = {}
                                local iOurDFRangeToUse = math.min(iFriendlyBestMobileDFRange, 45)
                                if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefoNearbyEnemyLongRangeDFThreats]) == false and oNearestEnemyToFriendlyBase then
                                    for iUnit, oUnit in tLZTeamData[M28Map.subrefoNearbyEnemyLongRangeDFThreats] do
                                        if not(oUnit.Dead) and (oUnit[M28UnitInfo.refiDFRange] or 0) >= iOurDFRangeToUse then
                                            if bDebugMessages == true then LOG(sFunctionRef..': Assessing enemy LR DF that are actually in range, considering oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' with DFRange='..(oUnit[M28UnitInfo.refiDFRange] or 0)..'; iOurDFRangeToUse='..iOurDFRangeToUse..'; Dist until unit in range of nearest enemy='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition())..'; Overall margin before DF able to shoot at our units adjusted for our and their range='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition()) - (oUnit[M28UnitInfo.refiDFRange] or 0) + iOurDFRangeToUse..'; Unit threat='..M28UnitInfo.GetCombatThreatRating({ oUnit }, true, false)) end
                                            if M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition()) - (oUnit[M28UnitInfo.refiDFRange] or 0) + iOurDFRangeToUse < 10 then --if our units get within firing range, they will almost be in range of enemy LR DF threat
                                                table.insert(toEnemyLRThreats, oUnit)
                                            end
                                        end

                                    end
                                    if M28Utilities.IsTableEmpty(toEnemyLRThreats) == false then
                                        iLRThreat = M28UnitInfo.GetCombatThreatRating(toEnemyLRThreats , true, false)
                                    end
                                end
                                if bDebugMessages == true then LOG(sFunctionRef..': iLRThreat before adjustments='..iLRThreat) end
                                iLRThreat = math.max(tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] * 0.2, math.min(iLRThreat, tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat]))
                                if iLRThreat > 100000 then iLRThreat =  100000 + (iLRThreat - 100000) * 0.6 end
                                iEnemyCombatThreat = iEnemyCombatThreat + iLRThreat
                                if bDebugMessages == true then LOG(sFunctionRef..': iLRThreat after adjustments='..iLRThreat..'; iEnemyCombatThreat after increase='..iEnemyCombatThreat) end
                            else
                                iEnemyCombatThreat = iEnemyCombatThreat + tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat]
                            end
                            if bDebugMessages == true then LOG(sFunctionRef..': Increasing enemy LR threat for long range building threat, tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat]='..tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat]..'; iEnemyCombatThreat after increase='..iEnemyCombatThreat) end
                        end
                    end
                    local tbOtherZonesConsidered = {[iLandZone] = true}
                    if M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZAdjacentLandZones]) == false then
                        if bDebugMessages == true then LOG(sFunctionRef..': Calculating enemy threat, iFirebaseThreatAdjust='..iFirebaseThreatAdjust) end
                        if iFirebaseThreatAdjust == 0 then
                            local iAdjacentDistThreshold = 0
                            local iCurDist
                            local iMinDist = 1000
                            local oClosestFriendlyUnit
                            --If dealing with PD, then will only include as a 'close enough' threat if the dist is closer than mobile units, factoring in range

                            for iUnit, oUnit in tOurDFAndT1ArtiUnits do --have already confirmed this isnt empty earlier
                                iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tLZData[M28Map.subrefMidpoint])
                                if iCurDist > iAdjacentDistThreshold then iAdjacentDistThreshold = iCurDist end
                                if iCurDist < iMinDist then
                                    iMinDist = iCurDist
                                    oClosestFriendlyUnit = oUnit
                                end
                            end
                            local iAngleFromClosestFriendlyUnit = 0
                            if oClosestFriendlyUnit then iAngleFromClosestFriendlyUnit = M28Utilities.GetAngleFromAToB(oClosestFriendlyUnit:GetPosition(), tLZData[M28Map.subrefMidpoint]) end
                            iAdjacentDistThreshold = iAdjacentDistThreshold + 20
                            local iStructureUnitDistThresholdAdjust = math.max(-30, -iAdjacentDistThreshold + 15)
                            if iAdjacentDistThreshold + iStructureUnitDistThresholdAdjust > iMinDist + 10 then
                                iStructureUnitDistThresholdAdjust = iMinDist + 10 - iAdjacentDistThreshold
                            end
                            if iEnemyBestStructureDFRange >= 50 then iAdjacentDistThreshold = math.max(iAdjacentDistThreshold + math.max(0, 5 + iEnemyBestStructureDFRange - (iFriendlyBestMobileDFRange or 0)), 35) end
                            --we adjust the distsances more generally based on the current zone size, so reduce the adj dist threshold based on this
                            if iAdjacentDistThreshold > 10 then iAdjacentDistThreshold = math.max(10, iAdjacentDistThreshold - iAdjacentDistGeneralMod) end
                            bACUInCombatButProbablySafe = false
                            for iEntry, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                                if bHaveACUInTroubleAndRecentlyInCombat == nil then bHaveACUInTroubleAndRecentlyInCombat = false end --so we know we have considered this
                                if bDebugMessages == true then LOG(sFunctionRef..': Considering enemy threat in adjacent zone '..iAdjLZ..'; tbAdjacentZoneEnemiesToIgnoreByZone[iAdjLZ]='..tostring(tbAdjacentZoneEnemiesToIgnoreByZone[iAdjLZ] or false)..'; tbOtherZonesConsidered[iAdjLZ]='..tostring(tbOtherZonesConsidered[iAdjLZ] or false)) end
                                if not(tbAdjacentZoneEnemiesToIgnoreByZone[iAdjLZ]) and not(tbOtherZonesConsidered[iAdjLZ]) then
                                    tbOtherZonesConsidered[iAdjLZ] = true
                                    --If dealing with a core base or an ACU that is in combat then include friendly ACUs
                                    local tAdjLZTeamData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam]
                                    if bDebugMessages == true then LOG(sFunctionRef..': Is table of allied ACUs empty='..tostring(M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.subrefAlliedACU]))..'; tAdjLZTeamData[M28Map.refbACUInTrouble]='..tostring(tAdjLZTeamData[M28Map.refbACUInTrouble] or false)..'; Enemy mobile DF in AdjLZ='..(tAdjLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal] or 0)..'; Is table of enemy DF units for AdjLZ empty='..tostring(M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.reftoNearestDFEnemies]))) end
                                    if M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.subrefAlliedACU]) == false then
                                        if not(bHaveACUInTroubleAndRecentlyInCombat) and tAdjLZTeamData[M28Map.refbACUInTrouble] and M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.reftoNearestDFEnemies]) == false then
                                            for iACU, oACU in tAdjLZTeamData[M28Map.subrefAlliedACU] do
                                                if CanProtectACU(oACU, iTeam, iPlateau, tLZData[M28Map.subrefLZIslandRef])
                                                    and GetGameTimeSeconds() - (oACU[M28UnitInfo.refiLastWeaponEvent] or 0) <= 10 then
                                                    bHaveACUInTroubleAndRecentlyInCombat = true
                                                    break
                                                end
                                            end
                                        end
                                        for iACU, oACU in tAdjLZTeamData[M28Map.subrefAlliedACU] do
                                            if not(oACU.Dead) then
                                                if bDebugMessages == true then LOG(sFunctionRef..': About to consider whether to incrase threat for friendly ACU in adjacent zone') end
                                                IncreaseCombatThreatForACU(oACU, 0.1)
                                                if not(bACUInCombatButProbablySafe) and GetGameTimeSeconds() - (oACU[M28UnitInfo.refiLastWeaponEvent] or 0) <= 2 and M28UnitInfo.GetUnitHealthPercent(oACU) <= 0.95 then
                                                    bACUInCombatButProbablySafe = true
                                                end
                                            end
                                        end
                                    end
                                    AddUnitFromAdjacentZoneToTableIfCloseEnough(tAdjLZTeamData, tNearbyAdjacentEnemies, iAdjacentDistThreshold, iStructureUnitDistThresholdAdjust, iAngleFromClosestFriendlyUnit)
                                    if bDebugMessages == true then LOG(sFunctionRef..': Cumulative threat of tNearbyAdjacentEnemies after updating for iAdjLZ='..iAdjLZ..'='..M28UnitInfo.GetCombatThreatRating(tNearbyAdjacentEnemies, false)..'; Mass cost='..M28UnitInfo.GetMassCostOfUnits(tNearbyAdjacentEnemies, true)) end
                                end
                            end

                            if M28Utilities.IsTableEmpty(tUnitsNearFatboyInFurtherAwayZones) == false then
                                for iEnemy, oEnemy in tUnitsNearFatboyInFurtherAwayZones do
                                    table.insert(tNearbyAdjacentEnemies, oEnemy)
                                end
                            end
                            iEnemyCombatThreat = iEnemyCombatThreat + M28UnitInfo.GetCombatThreatRating(tNearbyAdjacentEnemies, false)
                        else
                            if tLZTeamData[M28Map.subrefLZTThreatAllyCombatTotal] >= 5000 then bAdjustStructureThreat = true end
                            for iEntry, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                                --Only include 20% of enemy structure threat in adjacent zones if we have high threat value
                                if not(tbAdjacentZoneEnemiesToIgnoreByZone[iAdjLZ]) then
                                    local tAdjLZTeamData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam]
                                    iEnemyCombatThreat = iEnemyCombatThreat + math.max((tAdjLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 0)*0.5, (tAdjLZTeamData[M28Map.subrefThreatEnemyDFStructures] or 0) + (tAdjLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal] or 0))
                                    if bAdjustStructureThreat and M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.subrefLZThreatEnemyStructureDFByRange]) == false then
                                        if bDebugMessages == true then LOG(sFunctionRef..': Will reduce adjacent threat by structure threat, tAdjLZTeamData[M28Map.subrefLZThreatEnemyStructureDFByRange]='..repru(tAdjLZTeamData[M28Map.subrefLZThreatEnemyStructureDFByRange])) end
                                        for iRange, iThreat in tAdjLZTeamData[M28Map.subrefLZThreatEnemyStructureDFByRange] do
                                            if iRange <= 65 then
                                                iEnemyCombatThreat = iEnemyCombatThreat - iThreat * 0.8
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end

                    --Update for water zones with threats
                    if M28Utilities.IsTableEmpty(tLZData[M28Map.subrefAdjacentWaterZones]) == false then
                        local iAdjWZ, iPond
                        for iEntry, tSubtable in tLZData[M28Map.subrefAdjacentWaterZones] do
                            iAdjWZ = tSubtable[M28Map.subrefAWZRef]
                            iPond = M28Map.tiPondByWaterZone[iAdjWZ]
                            local tAdjWZTeamData = M28Map.tPondDetails[iPond][M28Map.subrefPondWaterZones][iAdjWZ][M28Map.subrefWZTeamData][iTeam]
                            if (tAdjWZTeamData[M28Map.subrefWZThreatEnemyVsSurface] or 0) > 20 then
                                iEnemyCombatThreat = iEnemyCombatThreat + math.max(0, tAdjWZTeamData[M28Map.subrefWZThreatEnemyVsSurface] - (tAdjWZTeamData[M28Map.subrefWZTThreatAllyCombatTotal] or 0))
                                if bDebugMessages == true then LOG(sFunctionRef..': Factoring in enemy naval threat in iAdjWZ='..iAdjWZ..'; subrefWZThreatEnemyVsSurface='..tAdjWZTeamData[M28Map.subrefWZThreatEnemyVsSurface]..' less subrefWZTThreatAllyCombatTotal='..(tAdjWZTeamData[M28Map.subrefWZTThreatAllyCombatTotal] or 'nil')) end
                            end
                        end
                    end

                    --Update for nearby plateaus with threats
                    if tLZData[M28Map.subrefDangerousNearbyPlateauAndZones] then
                        for iEntry, tPlateauAndZone in tLZData[M28Map.subrefDangerousNearbyPlateauAndZones] do
                            if not(tbOtherZonesConsidered[tPlateauAndZone[2]]) or not(tPlateauAndZone[1] == iPlateau) then --redundancy, in theory shoudlnt be possible for adjacent zone to be recorded as dangerous nearby zone
                                if tPlateauAndZone[1] == iPlateau then
                                    tbOtherZonesConsidered[tPlateauAndZone[2]] = true
                                end
                                iEnemyCombatThreat = iEnemyCombatThreat + GetCombatThreatFromAdjacentZone(M28Map.tAllPlateaus[tPlateauAndZone[1]][M28Map.subrefPlateauLandZones][tPlateauAndZone[2]][M28Map.subrefLZTeamData][iTeam], bAdjustStructureThreat)
                            end
                        end
                    end
                    --If not considered the zone the nearest enemy is in then update for this
                    if oNearestEnemyToFriendlyBase and not(tbOtherZonesConsidered[oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2]]) and oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2]
                    and not(iLandZone == oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2])
                    then
                        if bDebugMessages == true then LOG(sFunctionRef..': Increasing enemy combat threat as nearest enemy isnt in a zone we have considered, iEnemyCombatThreat before adjustment='..iEnemyCombatThreat) end
                        if not(tbOtherZonesConsidered) then
                            tbOtherZonesConsidered = {[iLandZone] = true}
                        end
                        tbOtherZonesConsidered[oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2]] = true
                        iEnemyCombatThreat = iEnemyCombatThreat + GetCombatThreatFromAdjacentZone(M28Map.tAllPlateaus[oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1]][M28Map.subrefPlateauLandZones][oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2]][M28Map.subrefLZTeamData][iTeam], false)
                        if bDebugMessages == true then LOG(sFunctionRef..': iEnemyCombatThreat after adjustment='..iEnemyCombatThreat) end
                    end
                end
            end

            function GetAdjacentNearbyMobileDFThreatWithSameZoneTarget(iLikelyTargetZone)
                local tLikelyTargetLZTeamData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iLikelyTargetZone][M28Map.subrefLZTeamData][iTeam]
                local iAdjacentMobileDFThreat = 0
                if bDebugMessages == true then LOG(sFunctionRef..': We are likely to be targeting nearest enemy in LZ='..(iLikelyTargetZone or 'nil')..'; is subreftiLandZonesTargetingThisWithOurDF empty='..tostring(M28Utilities.IsTableEmpty(tLikelyTargetLZTeamData[M28Map.subreftiLandZonesTargetingThisWithOurDF]))) end
                if tLikelyTargetLZTeamData then
                    local tbAdjZoneUnitsInAvailableCombatUnits
                    if M28Utilities.IsTableEmpty(tLikelyTargetLZTeamData[M28Map.subreftiLandZonesTargetingThisWithOurDF]) == false and M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZAdjacentLandZones]) == false then
                        local tbZonesAdjacentToThis = {}
                        for _, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                            tbZonesAdjacentToThis[iAdjLZ] = true
                        end
                        local bIncludeCurZoneDF = false
                        for iOtherLZ, iAttackingType in tLikelyTargetLZTeamData[M28Map.subreftiLandZonesTargetingThisWithOurDF] do
                            if bDebugMessages == true then LOG(sFunctionRef..': Considering iOtherLZ='..iOtherLZ..'; tbZonesAdjacentToThis[iOtherLZ]='..tostring(tbZonesAdjacentToThis[iOtherLZ] or false)..'; iLikelyTargetZone='..iLikelyTargetZone) end
                            if tbZonesAdjacentToThis[iOtherLZ] and not(iLikelyTargetZone == iOtherLZ) then
                                local tAdjLZTeamData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iOtherLZ][M28Map.subrefLZTeamData][iTeam]
                                if bDebugMessages == true then LOG(sFunctionRef..': subrefLZThreatAllyMobileDFTotal for otherLZ='..(tAdjLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal] or 'nil')..'; OtherLZ subrefLZTValue='..(tAdjLZTeamData[M28Map.subrefLZTValue] or 'nil')..'; ThisLandZone subrefLZTValue='..(tLZTeamData[M28Map.subrefLZTValue] or 'nil')) end
                                if tAdjLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal] > 0 then
                                    --Include this zone unless we think we are giving orders to its units in availablecombatunits
                                    bIncludeCurZoneDF = true
                                    if tAdjLZTeamData[M28Map.subrefLZTValue] < tLZTeamData[M28Map.subrefLZTValue] then
                                        --Higher risk we may be giving orders to units in the adjacent zone
                                        if not(tbAdjZoneUnitsInAvailableCombatUnits) then
                                            tbAdjZoneUnitsInAvailableCombatUnits = {}
                                            for iUnit, oUnit in tAvailableCombatUnits do
                                                if oUnit[refiCurrentAssignmentPlateauAndLZ][2] == iLandZone and not(oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone) then tbAdjZoneUnitsInAvailableCombatUnits[oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2]] = true end
                                            end
                                        end
                                        if bDebugMessages == true then LOG(sFunctionRef..': tbAdjZoneUnitsInAvailableCombatUnits='..repru(tbAdjZoneUnitsInAvailableCombatUnits)) end
                                        if tbAdjZoneUnitsInAvailableCombatUnits[iOtherLZ] then bIncludeCurZoneDF = false end
                                    end
                                    if bIncludeCurZoneDF then

                                        if iAttackingType == M28Map.subrefiLZOrWZTMovingToOtherZone then
                                            --We might have units that are far away, so only include if they are relatively close to our available units, and arent skirmishers
                                            local toUnitsToInclude = {}
                                            local toPotentialUnits = EntityCategoryFilterDown(M28UnitInfo.refCategoryMobileDFLand - M28UnitInfo.refCategorySkirmisher, tAdjLZTeamData[M28Map.subrefLZTAlliedCombatUnits])
                                            if M28Utilities.IsTableEmpty(toPotentialUnits) == false then
                                                local iClosestFriendlyToOtherZoneDist = 10000
                                                local oClosestFriendlyToOtherZone
                                                local tOtherZoneMidpoint = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iOtherLZ][M28Map.subrefMidpoint]
                                                for iUnit, oUnit in tAvailableCombatUnits do
                                                    iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tOtherZoneMidpoint)
                                                    if iCurDist < iClosestFriendlyToOtherZoneDist then
                                                        iClosestFriendlyToOtherZoneDist = iCurDist
                                                        oClosestFriendlyToOtherZone = oUnit
                                                    end
                                                end
                                                if oClosestFriendlyToOtherZone then
                                                    for iUnit, oUnit in toPotentialUnits do
                                                        if not(oUnit.Dead) then
                                                            --Are we within 50 of being in range? then include
                                                            if bDebugMessages == true then LOG(sFunctionRef..': Dist between units='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestFriendlyToOtherZone:GetPosition())..'; CombatRange='..oUnit[M28UnitInfo.refiCombatRange]..'; Dist until in range='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestFriendlyToOtherZone:GetPosition()) - oUnit[M28UnitInfo.refiCombatRange]) end
                                                            if M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestFriendlyToOtherZone:GetPosition()) - oUnit[M28UnitInfo.refiCombatRange] <= 30 then
                                                                table.insert(toUnitsToInclude, oUnit)
                                                            end
                                                        end
                                                    end
                                                    if M28Utilities.IsTableEmpty(toUnitsToInclude) == false then
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Combat threat of units that are including='..M28UnitInfo.GetCombatThreatRating(toUnitsToInclude, false)) end
                                                        iAdjacentMobileDFThreat = iAdjacentMobileDFThreat + M28UnitInfo.GetCombatThreatRating(toUnitsToInclude, false)
                                                    end
                                                end
                                            end
                                        else
                                            iAdjacentMobileDFThreat = iAdjacentMobileDFThreat + (tAdjLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal] or 0)
                                        end
                                        if bDebugMessages == true then LOG(sFunctionRef..': Including threat of friendly DF units in iOtherLZ='..iOtherLZ..', iAdjacentMobileDFThreat after this='..iAdjacentMobileDFThreat) end
                                    end
                                end
                            end
                        end
                    end
                    --Include any units already in the target zone as well
                    if tLikelyTargetLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal] > 0 and not(iLikelyTargetZone == iLandZone) then
                        if not(tbAdjZoneUnitsInAvailableCombatUnits) then
                            tbAdjZoneUnitsInAvailableCombatUnits = {}
                            for iUnit, oUnit in tAvailableCombatUnits do
                                if oUnit[refiCurrentAssignmentPlateauAndLZ][2] == iLandZone and not(oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone) then tbAdjZoneUnitsInAvailableCombatUnits[oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2]] = true end
                            end
                        end
                        if not(tbAdjZoneUnitsInAvailableCombatUnits[iLikelyTargetZone]) then
                            iAdjacentMobileDFThreat = iAdjacentMobileDFThreat + (tLikelyTargetLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal] or 0)
                            if bDebugMessages == true then LOG(sFunctionRef..': Including threat of friendly DF units in iLikelyTargetZone, iAdjacentMobileDFThreat after this='..iAdjacentMobileDFThreat) end
                        end
                    end
                    if bDebugMessages == true then LOG(sFunctionRef..': iAdjacentMobileDFThreat after including adj zones with the same targetLZ as us='..iAdjacentMobileDFThreat) end


                    --Include hover and amphibious units from an adjacent water zone
                    if M28Utilities.IsTableEmpty(tLikelyTargetLZTeamData[M28Map.subreftiWaterZonesTargetingThisWithAmphibious]) == false and M28Utilities.IsTableEmpty(tLZData[M28Map.subrefAdjacentWaterZones]) == false then
                        local tbWaterZonesAdjacentToThis = {}
                        for iEntry, tSubtable in tLZData[M28Map.subrefAdjacentWaterZones] do
                            tbWaterZonesAdjacentToThis[tSubtable[M28Map.subrefAWZRef]] = true
                        end
                        for iOtherWZ, iAttackingType in tLikelyTargetLZTeamData[M28Map.subreftiWaterZonesTargetingThisWithAmphibious] do
                            if bDebugMessages == true then LOG(sFunctionRef..': Considering iOtherWZ='..iOtherWZ..'; tbWaterZonesAdjacentToThis[iOtherWZ]='..tostring(tbWaterZonesAdjacentToThis[iOtherWZ] or false)..'; iLikelyTargetZone='..iLikelyTargetZone) end
                            if tbWaterZonesAdjacentToThis[iOtherWZ] then
                                local tAdjWZTeamData = M28Map.tPondDetails[M28Map.tiPondByWaterZone[iOtherWZ]][M28Map.subrefPondWaterZones][iOtherWZ][M28Map.subrefWZTeamData][iTeam]
                                if bDebugMessages == true then LOG(sFunctionRef..': subrefWZThreatAlliedSurface for otherLZ='..(tAdjWZTeamData[M28Map.subrefWZThreatAlliedSurface] or 'nil')..'; is subrefWZTAlliedSurfaceCombatUnits empty='..tostring(M28Utilities.IsTableEmpty(tAdjWZTeamData[M28Map.subrefWZTAlliedSurfaceCombatUnits]))) end
                                if tAdjWZTeamData[M28Map.subrefWZThreatAlliedSurface] > 0 and M28Utilities.IsTableEmpty(tAdjWZTeamData[M28Map.subrefWZTAlliedSurfaceCombatUnits]) == false then
                                    --Include this zone unless we think we are giving orders to its units in availablecombatunits
                                    if iAttackingType == M28Map.subrefiLZOrWZTMovingToOtherZone then
                                        --We might have units that are far away, so only include if they are relatively close to our available units, and arent skirmishers
                                        local toUnitsToInclude = {}
                                        local toPotentialUnits = EntityCategoryFilterDown(M28UnitInfo.refCategoryAmphibiousCombat, tAdjWZTeamData[M28Map.subrefWZTAlliedSurfaceCombatUnits])
                                        if M28Utilities.IsTableEmpty(toPotentialUnits) == false then
                                            local iClosestFriendlyToOtherZoneDist = 10000
                                            local oClosestFriendlyToOtherZone
                                            local tOtherZoneMidpoint = M28Map.tPondDetails[M28Map.tiPondByWaterZone[iOtherWZ]][M28Map.subrefPondWaterZones][iOtherWZ][M28Map.subrefMidpoint]
                                            for iUnit, oUnit in tAvailableCombatUnits do
                                                iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tOtherZoneMidpoint)
                                                if iCurDist < iClosestFriendlyToOtherZoneDist then
                                                    iClosestFriendlyToOtherZoneDist = iCurDist
                                                    oClosestFriendlyToOtherZone = oUnit
                                                end
                                            end
                                            if oClosestFriendlyToOtherZone then
                                                for iUnit, oUnit in toPotentialUnits do
                                                    if not(oUnit.Dead) then
                                                        --Are we within 50 of being in range? then include
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Dist between WZ unit='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestFriendlyToOtherZone:GetPosition())..'; CombatRange='..oUnit[M28UnitInfo.refiCombatRange]..'; Dist until in range='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestFriendlyToOtherZone:GetPosition()) - oUnit[M28UnitInfo.refiCombatRange]) end
                                                        if M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestFriendlyToOtherZone:GetPosition()) - oUnit[M28UnitInfo.refiCombatRange] <= 30 then
                                                            table.insert(toUnitsToInclude, oUnit)
                                                        end
                                                    end
                                                end
                                                if M28Utilities.IsTableEmpty(toUnitsToInclude) == false then
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Combat threat of units that are including='..M28UnitInfo.GetCombatThreatRating(toUnitsToInclude, false)) end
                                                    iAdjacentMobileDFThreat = iAdjacentMobileDFThreat + M28UnitInfo.GetCombatThreatRating(toUnitsToInclude, false)
                                                end
                                            end
                                        end
                                    else
                                        --Get threat of hover/amphibious units
                                        local tHoverAndAmphibiousUnits = EntityCategoryFilterDown(M28UnitInfo.refCategoryAmphibiousCombat, tAdjWZTeamData[M28Map.subrefWZTAlliedSurfaceCombatUnits])
                                        if M28Utilities.IsTableEmpty(tHoverAndAmphibiousUnits) == false then
                                            iAdjacentMobileDFThreat = iAdjacentMobileDFThreat + M28UnitInfo.GetCombatThreatRating(tHoverAndAmphibiousUnits, false, false)
                                        end
                                    end
                                    if bDebugMessages == true then LOG(sFunctionRef..': Including threat of friendly DF units in iOtherWZ='..iOtherWZ..', iAdjacentMobileDFThreat after this='..iAdjacentMobileDFThreat) end
                                end
                            end
                        end
                    end

                end
                return iAdjacentMobileDFThreat
            end

            if oNearestEnemyToFriendlyBase and M28Conditions.IsLocationInPlayableArea(oNearestEnemyToFriendlyBase:GetPosition()) then
                if tLZTeamData[M28Map.subrefLZbCoreBase] then
                    --Adjust rally points for core base if nearby enemy in case we end up going closer to the enemy instead of furhter away
                    if M28Utilities.GetDistanceBetweenPositions(tAmphibiousRallyPoint, tLZData[M28Map.subrefMidpoint]) <= 5 then
                        tAmphibiousRallyPoint = M28Utilities.MoveInDirection(tLZData[M28Map.subrefMidpoint], M28Utilities.GetAngleFromAToB(oNearestEnemyToFriendlyBase:GetPosition(), tLZData[M28Map.subrefMidpoint]), 40, true, false, true)
                    end
                    if M28Utilities.GetDistanceBetweenPositions(tRallyPoint, tLZData[M28Map.subrefMidpoint]) <= 5 then
                        tRallyPoint = M28Utilities.MoveInDirection(tLZData[M28Map.subrefMidpoint], M28Utilities.GetAngleFromAToB(oNearestEnemyToFriendlyBase:GetPosition(), tLZData[M28Map.subrefMidpoint]), 40, true, false, true)
                    end
                end


                --Do we have shot blocked on non-skirmisher units, no indirect fire units, and have signficantly more threat than the enemy or are on an island beachhead? If so then move instead of attakc-moving when attacking
                local bMoveBlockedNotAttackMove = false

                if (iFriendlyBestMobileIndirectRange == 0 or tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal] < tLZTeamData[M28Map.subrefLZTThreatAllyCombatTotal] * 0.2 or iAvailableCombatUnitThreat > GetEnemyCombatThreatInAdjacentZones() * 3) and (iAvailableCombatUnitThreat > GetEnemyCombatThreatInAdjacentZones() * 1.75 or tLZTeamData[M28Map.refbIslandBeachhead] or (M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]) == false and iAvailableCombatUnitThreat > GetEnemyCombatThreatInAdjacentZones() * 0.9)) then
                    bMoveBlockedNotAttackMove = true
                elseif iAvailableCombatUnitThreat > GetEnemyCombatThreatInAdjacentZones() * 1.25 and iAvailableCombatUnitThreat >= 10000 and tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal] < tLZTeamData[M28Map.subrefLZTThreatAllyCombatTotal] * 0.25 then
                    if M28Team.tTeamData[iTeam][M28Team.refiConstructedExperimentalCount] > 0 and not(tFriendlyNearbyExperimentals) then tFriendlyNearbyExperimentals = EntityCategoryFilterDown(M28UnitInfo.refCategoryLandExperimental, tAvailableCombatUnits) end
                    if iFriendlyBestMobileDFRange < 65 or (iFriendlyBestMobileDFRange < 75 and M28Utilities.IsTableEmpty(tFriendlyNearbyExperimentals) == false) then
                        bMoveBlockedNotAttackMove = true
                    end
                end
                if bDebugMessages == true then LOG(sFunctionRef..': Finished deciding whether to move units whose shot is blocked, tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal]='..tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal]..'; tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal]='..tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal]..'; Is table of nearby t2 arti empty='..tostring(M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]))..'; iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat..'; Adjacent zone enemy threat='..GetEnemyCombatThreatInAdjacentZones()..'; iFirebaseThreatAdjust='..iFirebaseThreatAdjust..'; iFriendlyBestMobileDFRange='..iFriendlyBestMobileDFRange) end

                local bConsiderSpecialMMLLogic = false --if this is true then will consider synchronising MML shots and adjusting who they will target from the default
                local tMMLForSynchronisation = {}
                local bOnlyRetreatIndirectIfEnemyDFAlmostInRange = false --if this is true (e.g. dealing with t2 arti and dont want T3 mobile arti to run from low level enemy threats) then indirect fire units should only run from nearest enemy if it is almost in range of them
                if iFriendlyBestMobileIndirectRange > 0 then
                    local iAvailableMMLThreat = 0
                    local tFriendlyMML = EntityCategoryFilterDown(M28UnitInfo.refCategoryMML, tAvailableCombatUnits)
                    if M28Utilities.IsTableEmpty(tFriendlyMML) == false then
                        iAvailableMMLThreat = M28UnitInfo.GetMassCostOfUnits(tFriendlyMML)
                    end

                    bConsiderSpecialMMLLogic = M28Conditions.DoWeWantToSynchroniseMMLShots(iPlateau, iLandZone, tLZData, tLZTeamData, iTeam, iFriendlyBestMobileIndirectRange, iEnemyBestDFRange, iAvailableMMLThreat, oClosestUnitFromAllFirebases)
                    if iAvailableCombatUnitThreat >= 2500 and M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]) == false and iFriendlyBestMobileIndirectRange >= 40 then
                        --How much available DF threat do we have?
                        local iRoughAvailableDFThreat = 0
                        for iUnit, oUnit in tAvailableCombatUnits do
                            if (oUnit[M28UnitInfo.refiDFRange] or 0) > 0 and EntityCategoryContains(M28UnitInfo.refCategoryLandCombat - M28UnitInfo.refCategorySkirmisher - M28UnitInfo.refCategoryAbsolver, oUnit.UnitId) then
                                iRoughAvailableDFThreat = iRoughAvailableDFThreat + (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit))
                                if iRoughAvailableDFThreat >= 1000 then
                                    bOnlyRetreatIndirectIfEnemyDFAlmostInRange = true
                                    break
                                end
                            end
                        end
                        if bDebugMessages == true then LOG(sFunctionRef..': iRoughAvailableDFThreat (to max of 1k)='..iRoughAvailableDFThreat..'; bOnlyRetreatIndirectIfEnemyDFAlmostInRange='..tostring(bOnlyRetreatIndirectIfEnemyDFAlmostInRange)) end
                    end
                end

                local bAttackWithSameRange = false
                if ((tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] or 0) == 0 or iFriendlyBestMobileDFRange >= 100) and --No long range enemy threat (i.e. t2 arti); and
                        (iFirebaseThreatAdjust == 0 or (iFriendlyBestMobileDFRange >= 100 and iFirebaseThreatAdjust < 6000 and tLZTeamData[M28Map.subrefLZTThreatAllyCombatTotal] >= 8000) or (not(bRunFromFirebase) and (iFriendlyBestMobileDFRange >= 60 or iFriendlyBestMobileIndirectRange >= 60))) and --No enemy firebase or we have large threat that should be able to overwhelm it; and
                        ((iFriendlyBestMobileDFRange or 0) > (iEnemyBestDFRange or 0) + 2 or --we outrange enemy with our direct fire, or
                                --Important to not increase more than +4 range without more complicated logic, as T1 arti need to engage T1 PD, and outrange T1 PD by 4
                                ((iFriendlyBestMobileIndirectRange or 0) >= (iEnemyBestDFRange or 0) + 4 and ((iEnemyBestStructureDFRange or 0) > 0 or (tLZTeamData[M28Map.subrefLZThreatEnemyStructureIndirect] or 0) > 0 or (tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal] or 0) > 1.4 * (tLZTeamData[M28Map.subrefLZThreatEnemyMobileIndirectTotal] or 0)))) then --we have indirect fire with better range than enemy direct fire, and the enemy has structures in this LZ such that we want to attack

                    bAreInScenario1 = true
                    if (tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] or 0) > 0 or iFirebaseThreatAdjust > 0 then
                        bAttackWithSameRange = true
                    end
                    if bDebugMessages == true then LOG(sFunctionRef..': Normal scenario 1 criteria satisfied, iFriendlyBestMobileDFRange='..(iFriendlyBestMobileDFRange or 'nil')..'; iEnemyBestDFRange='..(iEnemyBestDFRange or 'nil')..'; iFirebaseThreatAdjust='..(iFirebaseThreatAdjust or 'nil')..'; subrefiNearbyEnemyLongRangeDFThreat='..(tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] or 0)..'; iFriendlyBestMobileIndirectRange='..(iFriendlyBestMobileIndirectRange or 'nil')..'; iEnemyBestStructureDFRange='..(iEnemyBestStructureDFRange or 'nil')..'; subrefLZThreatAllyMobileIndirectTotal='..(tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal] or 'nil')) end
                elseif iFirebaseThreatAdjust == 0 and (iFriendlyBestMobileDFRange or 0) >= math.max(10, (iEnemyBestDFRange or 0) - 3) then
                    --NOTE: THis isnt the main 'if we outrange closest enemy' logic (which is further on below)
                    -- The numeric threat score cannot tell us which guns outrange us.
                    local outranged = false
                    local threats = tLZTeamData[M28Map.subrefoNearbyEnemyLongRangeDFThreats]
                    if threats then
                        for _, enemy in threats do
                            if (enemy[M28UnitInfo.refiCombatRange] or 0) > iFriendlyBestMobileDFRange then
                                outranged = true
                                break
                            end
                        end
                    end
                    if outranged then
                        if bDebugMessages == true then LOG(sFunctionRef..': We dont match or beat nearest enemy DF range') end
                        --If we significantly outrange the closest enemy unit then should try and kill it
                    elseif  iFriendlyBestMobileDFRange > (oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 0) + 5 and iFriendlyBestMobileDFRange >= iEnemyBestDFRange then --e.g. gattling bots vs hoplites
                        bAreInScenario1 = true
                        bAttackWithSameRange = true
                        if bDebugMessages == true then LOG(sFunctionRef..': We significantly outrange nearest enemy unit and have equivalent DF range overall so will act as though in scenario 1') end
                    elseif not(EntityCategoryContains(M28UnitInfo.refCategoryStructure, oNearestEnemyToFriendlyBase.UnitId)) then --i.e. nearest enemy is a mobile enemy with (likely) the same or slightly better range than us
                        --Do we have significantly more threat than enemy at the highest range?
                        local iEnemyBestRangeDFThreat = 0
                        local iOurBestRangeDFThreat = 0
                        local iRangeThreshold = math.min(iFriendlyBestMobileDFRange, iEnemyBestDFRange)
                        if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefLZThreatAllyMobileDFByRange]) == false then
                            for iRange, iThreat in tLZTeamData[M28Map.subrefLZThreatAllyMobileDFByRange] do
                                if iRange >= iRangeThreshold then
                                    iOurBestRangeDFThreat = iThreat
                                end
                            end
                        end
                        if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFByRange]) == false then
                            for iRange, iThreat in tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFByRange] do
                                if iRange >= iRangeThreshold then
                                    iEnemyBestRangeDFThreat = iThreat
                                end
                            end
                        end
                        --Consider enemy LR threat in adjacent zones if we might have enough threat
                        if iOurBestRangeDFThreat > 1.5 * iEnemyBestRangeDFThreat then
                            if M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZAdjacentLandZones]) == false then
                                for _, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                                    local tAdjLZTeamData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam]
                                    if M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.subrefLZThreatEnemyMobileDFByRange]) == false then
                                        for iRange, iThreat in tAdjLZTeamData[M28Map.subrefLZThreatEnemyMobileDFByRange] do
                                            if iRange >= iRangeThreshold then
                                                iEnemyBestRangeDFThreat = iEnemyBestRangeDFThreat + iThreat
                                            end
                                        end
                                    end
                                end
                            end
                            if iOurBestRangeDFThreat > 1.5 * iEnemyBestRangeDFThreat then
                                bAreInScenario1 = true
                                if bDebugMessages == true then LOG(sFunctionRef..': We have significantly more threat than enemy at the longer rnage so will act as though are in scenario 1 so we just attack with our longer ranged units, iRangeThreshold='..iRangeThreshold) end
                                iDFRangeOverrideForScenario1 = iFriendlyBestMobileDFRange
                                bAttackWithSameRange = true
                            end
                        end
                    end
                end
                if bDebugMessages == true then LOG(sFunctionRef..': If are in scenario 1 will consider disabling if we cant see the nearest enemy, or if it is a naval unit and we dont significantly outrange it, bAreInScenario1='..tostring(bAreInScenario1)..'; oNearestEnemyToFriendlyBase='..(oNearestEnemyToFriendlyBase.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase) or 'nil')..'; iFirebaseThreatAdjust='..iFirebaseThreatAdjust..'; tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat]='..(tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] or 'nil')..'; iFriendlyBestMobileDFRange='..iFriendlyBestMobileDFRange..'; iEnemyBestDFRange='..iEnemyBestDFRange..'; iFriendlyBestMobileIndirectRange='..iFriendlyBestMobileIndirectRange..'; iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat)
                    if oNearestEnemyToFriendlyBase then LOG(sFunctionRef..': Can see oNearestEnemyToFriendlyBase='..tostring(M28UnitInfo.CanSeeUnit(ArmyBrains[tLZTeamData[M28Map.reftiClosestFriendlyM28BrainIndex]], oNearestEnemyToFriendlyBase, false))..'; tLZTeamData[M28Map.refiRadarCoverage]='..tLZTeamData[M28Map.refiRadarCoverage]) end
                end
                if bAreInScenario1 and oNearestEnemyToFriendlyBase then
                    local iUnitSegmentX, iUnitSegmentZ = M28Map.GetPathingSegmentFromPosition(oNearestEnemyToFriendlyBase:GetPosition())
                    if M28Map.tWaterZoneBySegment[iUnitSegmentX][iUnitSegmentZ] then
                        bAreInScenario1 = false
                        local iBestRange = math.max(iFriendlyBestMobileDFRange, iFriendlyBestMobileIndirectRange)
                        local tLandPoint = M28Utilities.MoveInDirection(oNearestEnemyToFriendlyBase:GetPosition(), M28Utilities.GetAngleFromAToB(oNearestEnemyToFriendlyBase:GetPosition(), tLZData[M28Map.subrefMidpoint]), iBestRange, true, false, not(M28Map.bIsCampaignMap))
                        if tLandPoint and NavUtils.GetLabel(M28Map.refPathingTypeLand, tLandPoint) == tLZData[M28Map.subrefLZIslandRef] then
                            bAreInScenario1 = true
                        else
                            --Check if we have hover units or antinavy units that outrange them
                            local tFriendlyHover = EntityCategoryFilterDown(categories.HOVER + categories.ANTINAVY, tAvailableCombatUnits)

                            if M28Utilities.IsTableEmpty(tFriendlyHover) == false then
                                for iHover, oHover in tFriendlyHover do
                                    if bDebugMessages == true then LOG(sFunctionRef..': oHover or antinavy='..oHover.UnitId..M28UnitInfo.GetUnitLifetimeCount(oHover)..' with antinavy range='.. (oHover[M28UnitInfo.refiAntiNavyRange] or 0)..' and DF range='..(oHover[M28UnitInfo.refiDFRange] or 'nil')) end
                                    if (oHover[M28UnitInfo.refiAntiNavyRange] or 0) > iEnemyBestDFRange or ((oHover[M28UnitInfo.refiDFRange] or 0) > iEnemyBestDFRange and EntityCategoryContains(categories.HOVER, oHover.UnitId)) then
                                        bAreInScenario1 = true
                                        break
                                    end
                                end
                            end
                            if not(bAreInScenario1) then
                                --Do we have units with a better range than enemy navy range? in which case change the nearest enemy to be a land unit if is one, or clear altogether so we can reinforce other zones
                                local iWaterZone = M28Map.tWaterZoneBySegment[iUnitSegmentX][iUnitSegmentZ]
                                local tWZData = M28Map.tPondDetails[M28Map.tiPondByWaterZone[iWaterZone]][M28Map.subrefPondWaterZones][iWaterZone]
                                local tWZTeamData = tWZData[M28Map.subrefWZTeamData][iTeam]
                                if iBestRange > tWZTeamData[M28Map.subrefWZBestEnemyDFRange] then
                                    bAreInScenario1 = true
                                    --ignore navy and look for other targets
                                    if bDebugMessages == true then LOG(sFunctionRef..': clearing nearest enemy as it is a naval unit we outrange but cant reach, will look for land based targets instead') end
                                    oNearestEnemyToFriendlyBase = nil
                                    if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefTEnemyUnits]) == false then
                                        oNearestEnemyToFriendlyBase = M28Utilities.GetNearestUnit(tLZTeamData[M28Map.subrefTEnemyUnits], tLZTeamData[M28Map.reftClosestFriendlyBase])
                                        if bDebugMessages == true then LOG(sFunctionRef..': Changing oNearestEnemyToFriendlyBase to a unit in the current zone='..oNearestEnemyToFriendlyBase.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase)) end
                                    elseif M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZAdjacentLandZones]) == false then
                                        for _, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                                            local tAdjLZData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ]
                                            local tAdjLZTeamData = tAdjLZData[M28Map.subrefLZTeamData][iTeam]
                                            if M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.subrefTEnemyUnits]) == false then
                                                oNearestEnemyToFriendlyBase = M28Utilities.GetNearestUnit(tAdjLZTeamData[M28Map.subrefTEnemyUnits], tLZTeamData[M28Map.reftClosestFriendlyBase])
                                                if bDebugMessages == true then LOG(sFunctionRef..': CHanging oNearestEnemyToFriendlyBase to a unit in iAdjLZ='..iAdjLZ..'; unit='..oNearestEnemyToFriendlyBase.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase)) end
                                                break
                                            end
                                        end
                                    end
                                end
                            end
                        end
                        if bDebugMessages == true then LOG(sFunctionRef..': We think we are in scenario 1 but nearest enemy is in the water, checking if we can hit them if we move towards them, Island ref (if is one)='..(NavUtils.GetLabel(M28Map.refPathingTypeLand, tLandPoint) or 'nil')..'; This zone island ref='..(tLZData[M28Map.subrefLZIslandRef] or 'nil')..'; bAreInScenario1 after checking this='..tostring(bAreInScenario1)) end

                    end
                    if bAreInScenario1 and oNearestEnemyToFriendlyBase and not(M28UnitInfo.CanSeeUnit(ArmyBrains[tLZTeamData[M28Map.reftiClosestFriendlyM28BrainIndex]], oNearestEnemyToFriendlyBase, false)) and not(EntityCategoryContains(M28UnitInfo.refCategoryStructure, oNearestEnemyToFriendlyBase.UnitId)) then
                        if bDebugMessages == true then LOG(sFunctionRef..': we dont have intel of the closest enemy so dont want to be in scenario 1 afterall (unless we have friendly ACU  or land scout in this zone or the zone with the nearest enemy, and not dealing with very long range units), will flag that we lack intel, nearest enemy combat range='..(oNearestEnemyToFriendlyBase[M28UnitInfo.refiCombatRange] or 'nil')..'; Dist between last known position and actual position='..M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])..'; iFriendlyBestMobileIndirectRange='..iFriendlyBestMobileIndirectRange..'; iEnemyBestDFRange='..(iEnemyBestDFRange or 'nil')) end
                        bAreInScenario1 = false
                        if tLZTeamData[M28Map.refiRadarCoverage] < iIntelThresholdForPriorityScout then
                            tLZTeamData[M28Map.refiTimeLastFailedToKiteDueToScoutIntel] = GetGameTimeSeconds()
                        end
                        if M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam]) <= 3 then
                            bAreInScenario1 = true
                            if bDebugMessages == true then LOG(sFunctionRef..': Unit hasnt moved much from when we last had intel so reasonable to assume AI would infer roughly where it is') end
                        else
                            if iFriendlyBestMobileIndirectRange > (iEnemyBestDFRange or 0) then
                                local iActualDistToMidpoint = M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), tLZData[M28Map.subrefMidpoint])
                                local iExpectedDistToMidpoint = M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], tLZData[M28Map.subrefMidpoint])
                                if bDebugMessages == true then LOG(sFunctionRef..': iActualDistToMidpoint='..iActualDistToMidpoint..'; iExpectedDistToMidpoint='..iExpectedDistToMidpoint) end
                                if iActualDistToMidpoint >= iExpectedDistToMidpoint then
                                    bAreInScenario1 = true
                                    if bDebugMessages == true then LOG(sFunctionRef..': We have indirect fire units, and enemy isnt any closer to our midpoint than we would expect from the last known position, so a chance we can get some lucky hits on other units based on where we recalled them being since we outrange them') end
                                end
                            end
                            if not(bAreInScenario1) and oNearestEnemyToFriendlyBase[M28UnitInfo.refiCombatRange] <= 45 then

                                local iNearestEnemyPlateau, iNearestEnemyZone = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(oNearestEnemyToFriendlyBase:GetPosition())
                                if not(iNearestEnemyZone == iLandZone) and iNearestEnemyPlateau == iPlateau then
                                    local tNearestEnemyTeamData = M28Map.tAllPlateaus[iNearestEnemyPlateau][M28Map.subrefPlateauLandZones][iNearestEnemyZone][M28Map.subrefLZTeamData][iTeam]
                                    if M28Utilities.IsTableEmpty(tNearestEnemyTeamData[M28Map.subrefAlliedACU]) == false then
                                        if bDebugMessages == true then LOG(sFunctionRef..': Have friendly ACU in the same zone as nearest enemy so will actually stick to being scenario 1') end
                                        bAreInScenario1 = true
                                    end --subrefLZTAlliedCombatUnits
                                elseif M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefAlliedACU]) == false and iNearestEnemyZone == iLandZone then
                                    if bDebugMessages == true then LOG(sFunctionRef..': Have friendly ACU in this zone which enemy is in, so will actually stick to being scenario 1') end
                                    bAreInScenario1 = true
                                end
                                if bDebugMessages == true then LOG(sFunctionRef..': bAreInScenario1 before checking for short range nearest enemy='..tostring(bAreInScenario1)..'; refiCombatRange of nearest enemy='.. oNearestEnemyToFriendlyBase[M28UnitInfo.refiCombatRange]..'; Do we have 24+ radar or visual range='..tostring(M28Conditions.HaveMinimumVisualOrRadarRange(tAvailableCombatUnits, 24))) end
                                if not(bAreInScenario1) and oNearestEnemyToFriendlyBase[M28UnitInfo.refiCombatRange] <= 20 and (oNearestEnemyToFriendlyBase[M28UnitInfo.refiCombatRange] <= 18 or M28Conditions.HaveMinimumVisualOrRadarRange(tAvailableCombatUnits, 24)) then
                                    --Good chance we can get visual on the nearest enemy, check if are other enemies that are close to it who do have a decent combat range, and which we cant see
                                    bAreInScenario1 = true
                                    if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.reftoNearestDFEnemies]) == false then
                                        local iThresholdForNearbyEnemyDFRange = (oNearestEnemyToFriendlyBase[M28UnitInfo.refiCombatRange] or 0) + 3
                                        local iNearestEnemyRange = (oNearestEnemyToFriendlyBase[M28UnitInfo.refiCombatRange] or 0)
                                        if iThresholdForNearbyEnemyDFRange > 24 and not(M28Conditions.HaveMinimumVisualOrRadarRange(tAvailableCombatUnits, iThresholdForNearbyEnemyDFRange))  then  iThresholdForNearbyEnemyDFRange = math.max(24, oNearestEnemyToFriendlyBase[M28UnitInfo.refiCombatRange] + 5) end
                                        if bDebugMessages == true then LOG(sFunctionRef..': Checking for longer ranged nearby enemy units, iThresholdForNearbyEnemyDFRange='..iThresholdForNearbyEnemyDFRange) end
                                        for iEnemy, oEnemy in tLZTeamData[M28Map.reftoNearestDFEnemies] do
                                            if not(oEnemy == oNearestEnemyToFriendlyBase) and (oEnemy[M28UnitInfo.refiDFRange] or 0) >= iThresholdForNearbyEnemyDFRange and M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition()) - oEnemy[M28UnitInfo.refiDFRange] + iNearestEnemyRange <= 2 and not(M28UnitInfo.CanSeeUnit(aiBrain, oEnemy)) then
                                                if bDebugMessages == true then LOG(sFunctionRef..': oEnemy='..oEnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oEnemy)..'; Dist to nearestenemytofriendlybase='..M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition())..'; iNearestEnemyRange='..iNearestEnemyRange..'; This unit range='..oEnemy[M28UnitInfo.refiDFRange]..' so since cant see nearest enemy will exit scenario 1') end
                                                bAreInScenario1 = false
                                                break
                                            end
                                        end
                                    end

                                end
                            end
                        end
                    end
                end
                --If we outrange nearest enemy unit (both DF and IF), then lower the DF range requirement for units to try and kite it, and consider going into scenario 1 even if we wouldnt normally
                if oNearestEnemyToFriendlyBase and (iFriendlyBestMobileDFRange > (oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 0) or (oNearestEnemyToFriendlyBase:IsUnitState('Upgrading') and (bAreInScenario1 or iFriendlyBestMobileIndirectRange > oNearestEnemyToFriendlyBase[M28UnitInfo.refiCombatRange])) or (iFriendlyBestMobileIndirectRange > iEnemyBestDFRange + 10 and iFriendlyBestMobileIndirectRange > oNearestEnemyToFriendlyBase[M28UnitInfo.refiCombatRange] and M28UnitInfo.CanSeeUnit(ArmyBrains[tLZTeamData[M28Map.reftiClosestFriendlyM28BrainIndex]], oNearestEnemyToFriendlyBase, false)))
                        and (not(bAreInScenario1) or math.max(iFriendlyBestMobileDFRange, iFriendlyBestMobileIndirectRange) > (oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 0) + 6) and oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1] == iPlateau and iFirebaseThreatAdjust == 0
                        and ((oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 0) < iEnemyBestDFRange or (oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 0) < iFriendlyBestMobileIndirectRange)
                then
                    --If enemy has LR threat then get range of this
                    local iBestEnemyLRThreatCombatRange = 0
                    local iEnemyRangeThreshold = (oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 5)
                    if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefoNearbyEnemyLongRangeDFThreats]) == false then
                        for iUnit, oUnit in tLZTeamData[M28Map.subrefoNearbyEnemyLongRangeDFThreats] do
                            if oUnit[M28UnitInfo.refiCombatRange] and oUnit[M28UnitInfo.refiCombatRange] > iBestEnemyLRThreatCombatRange then iBestEnemyLRThreatCombatRange = oUnit[M28UnitInfo.refiCombatRange] end
                        end
                    end
                    --Get the zone the nearest enemy is in (so we can reference DF units in that zone)
                    local tNearestEnemyLZTeamData
                    if oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone then
                        tNearestEnemyLZTeamData = tLZTeamData
                    else
                        tNearestEnemyLZTeamData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2]][M28Map.subrefLZTeamData][iTeam]
                    end
                    --How close is an enemy unit to being in range of the nearest enemy (i.e. negative value means it can attack our units once they get this distance away)
                    local iClosestDistLessRange = 10000
                    local iCurDistToClosestEnemy, iCurDistToFriendlyBase, iCurModDistLessRange
                    local iClosestEnemyDistToFriendlyBase = M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase])
                    if M28Utilities.IsTableEmpty(tNearestEnemyLZTeamData[M28Map.reftoNearestDFEnemies]) == false then
                        for iEnemy, oEnemy in tNearestEnemyLZTeamData[M28Map.reftoNearestDFEnemies] do
                            --Only consider enemies that outrange the nearest enemy (since if they're the same or less range then we can kite them with the same units that can kite the nearest enemy)
                            if bDebugMessages == true then LOG(sFunctionRef..': considering how close nearby DF units are to closest enemy, factoring in their range, oEnemy='..oEnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oEnemy)..'; DF range='..(oEnemy[M28UnitInfo.refiDFRange] or 'nil')..'; iEnemyRangeThreshold='..(iEnemyRangeThreshold or 'nil')..'; Dist between positions='..M28Utilities.GetDistanceBetweenPositions(oEnemy[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], oNearestEnemyToFriendlyBase:GetPosition())..'; iClosestDistLessRange before update='..(iClosestDistLessRange or 'nil')) end
                            if (oEnemy[M28UnitInfo.refiDFRange] or 0) > iEnemyRangeThreshold then
                                iCurDistToClosestEnemy = M28Utilities.GetDistanceBetweenPositions(oEnemy[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], oNearestEnemyToFriendlyBase:GetPosition())
                                iCurDistToFriendlyBase = M28Utilities.GetDistanceBetweenPositions(oEnemy[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], tLZTeamData[M28Map.reftClosestFriendlyBase])
                                --Enemy unit might be say 30 to the nearest enemy, but a friendly unit attacking the nearest enemy might be less than 30 additional distance to the enemy; as a rough proxy will therefore go with 50% of this (so double the differential in dist to closest base)
                                iCurModDistLessRange = math.min(iCurDistToClosestEnemy, math.max(1, iCurDistToClosestEnemy - (oEnemy[M28UnitInfo.refiDFRange] or 0), (iClosestEnemyDistToFriendlyBase - iCurDistToFriendlyBase) * 2)) - oEnemy[M28UnitInfo.refiDFRange]
                                if iCurModDistLessRange < iClosestDistLessRange then iClosestDistLessRange = iCurModDistLessRange end
                            end
                        end
                    end
                    --Check nearby IF threats
                    if not(bAreInScenario1) and iClosestDistLessRange > 0 and M28Utilities.IsTableEmpty(tNearestEnemyLZTeamData[M28Map.subrefTEnemyUnits]) == false then
                        for iEnemy, oEnemy in tNearestEnemyLZTeamData[M28Map.subrefTEnemyUnits] do
                            --Only consider enemies that outrange the nearest enemy (since if they're the same or less range then we can kite them with the same units that can kite the nearest enemy)
                            if bDebugMessages == true then LOG(sFunctionRef..': considering how close nearby IF units are to closest enemy, factoring in their range, oEnemy='..oEnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oEnemy)..'; DF range='..(oEnemy[M28UnitInfo.refiDFRange] or 'nil')..'; iEnemyRangeThreshold='..(iEnemyRangeThreshold or 'nil')..'; Dist between positions='..M28Utilities.GetDistanceBetweenPositions(oEnemy[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], oNearestEnemyToFriendlyBase:GetPosition())..'; iClosestDistLessRange before update='..(iClosestDistLessRange or 'nil')) end
                            if oEnemy[M28UnitInfo.refiIndirectRange] and oEnemy[M28UnitInfo.refiIndirectRange] > iEnemyRangeThreshold and oEnemy[M28UnitInfo.refiIndirectRange] > (oEnemy[M28UnitInfo.refiDFRange] or 0) then
                                iCurDistToClosestEnemy = M28Utilities.GetDistanceBetweenPositions(oEnemy[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], oNearestEnemyToFriendlyBase:GetPosition())
                                iCurDistToFriendlyBase = M28Utilities.GetDistanceBetweenPositions(oEnemy[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], tLZTeamData[M28Map.reftClosestFriendlyBase])
                                --Enemy unit might be say 30 to the nearest enemy, but a friendly unit attacking the nearest enemy might be less than 30 additional distance to the enemy; as a rough proxy will therefore go with 50% of this (so double the differential in dist to closest base)
                                iCurModDistLessRange = math.min(iCurDistToClosestEnemy, math.max(1, iCurDistToClosestEnemy - oEnemy[M28UnitInfo.refiCombatRange], (iClosestEnemyDistToFriendlyBase - iCurDistToFriendlyBase) * 2)) - oEnemy[M28UnitInfo.refiCombatRange]
                                if iCurModDistLessRange < iClosestDistLessRange then iClosestDistLessRange = iCurModDistLessRange end
                            end
                        end
                    end
                    --Check LR threats
                    if iBestEnemyLRThreatCombatRange > 0 and iBestEnemyLRThreatCombatRange + 3 >= iFriendlyBestMobileDFRange and M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefoNearbyEnemyLongRangeDFThreats]) == false then
                        for iEnemy, oEnemy in tLZTeamData[M28Map.subrefoNearbyEnemyLongRangeDFThreats] do
                            iCurDistToClosestEnemy = M28Utilities.GetDistanceBetweenPositions(oEnemy[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], oNearestEnemyToFriendlyBase:GetPosition())
                            iCurDistToFriendlyBase = M28Utilities.GetDistanceBetweenPositions(oEnemy[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], tLZTeamData[M28Map.reftClosestFriendlyBase])
                            --Enemy unit might be say 30 to the nearest enemy, but a friendly unit attacking the nearest enemy might be less than 30 additional distance to the enemy; as a rough proxy will therefore go with 50% of this (so double the differential in dist to closest base)
                            iCurModDistLessRange = math.min(iCurDistToClosestEnemy, math.max(1, iCurDistToClosestEnemy - (oEnemy[M28UnitInfo.refiDFRange] or 0), (iClosestEnemyDistToFriendlyBase - iCurDistToFriendlyBase) * 2)) - oEnemy[M28UnitInfo.refiCombatRange]
                            if iCurModDistLessRange < iClosestDistLessRange then iClosestDistLessRange = iCurModDistLessRange end
                        end
                    end
                    if bDebugMessages == true then LOG(sFunctionRef..': iClosestDistLessRange after checking DF, IF and LR units='..iClosestDistLessRange) end
                    local iFriendlyDFRangeThresholdBasedOnAbove
                    if iClosestDistLessRange * -1 + 8 > (oNearestEnemyToFriendlyBase[M28UnitInfo.refiCombatRange] or 0) then
                        iFriendlyDFRangeThresholdBasedOnAbove = iClosestDistLessRange * -1 + 8
                        if bDebugMessages == true then LOG(sFunctionRef..': Updating range threshold for +8, iFriendlyDFRangeThresholdBasedOnAbove='..iFriendlyDFRangeThresholdBasedOnAbove..'; iClosestDistLessRange='..iClosestDistLessRange) end
                    else
                        iFriendlyDFRangeThresholdBasedOnAbove = (oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 0) + 3
                        if bDebugMessages == true then LOG(sFunctionRef..': Updating range threshold for +3, iFriendlyDFRangeThresholdBasedOnAbove='..iFriendlyDFRangeThresholdBasedOnAbove..'; iClosestDistLessRange='..iClosestDistLessRange) end
                    end

                    if iDFRangeOverrideForScenario1 then
                        if bDebugMessages == true then LOG(sFunctionRef..': Updating threshold to the lower of iDFRangeOverrideForScenario1 and iFriendlyDFRangeThresholdBasedOnAbove, iDFRangeOverrideForScenario1='..iDFRangeOverrideForScenario1..'; iFriendlyDFRangeThresholdBasedOnAbove='..iFriendlyDFRangeThresholdBasedOnAbove) end
                        iDFRangeOverrideForScenario1 = math.min(iDFRangeOverrideForScenario1, iFriendlyDFRangeThresholdBasedOnAbove)
                    elseif bAreInScenario1 and iFriendlyBestMobileDFRange > iEnemyBestDFRange + 2 then
                        iDFRangeOverrideForScenario1 = math.min(iFriendlyDFRangeThresholdBasedOnAbove, iEnemyBestDFRange + 2)
                        if bDebugMessages == true then LOG(sFunctionRef..': Are in scenario 1 so making lower of enemy range and the other values, iDFRangeOverrideForScenario1='..(iDFRangeOverrideForScenario1 or 'nil')..'; iFriendlyBestMobileDFRange='..iFriendlyBestMobileDFRange..'; iEnemyBestDFRange='..iEnemyBestDFRange) end
                    elseif bAreInScenario1 and iFriendlyBestMobileIndirectRange > iEnemyBestDFRange + 3 then
                        iDFRangeOverrideForScenario1 = math.min(iFriendlyDFRangeThresholdBasedOnAbove, iFriendlyBestMobileIndirectRange)
                    else
                        iDFRangeOverrideForScenario1 = iFriendlyDFRangeThresholdBasedOnAbove
                        --Disable scenario1 flag as althoguh we outrange the enemy it isnt by much and so we could end up in scenario where we have no units better than this
                        if iDFRangeOverrideForScenario1 > iFriendlyBestMobileIndirectRange and iDFRangeOverrideForScenario1 > iFriendlyBestMobileDFRange then
                            bAreInScenario1 = false
                            if bDebugMessages == true then LOG(sFunctionRef..': Disabling the scenario 1 flag given we dont outrange enemy by much and not by enough for the desired override') end
                        end
                    end
                    if not(bAreInScenario1) then
                        --If enemy has nearby DF or IF units that are within range of the closest enemy unit, then check that we still have units that significantly outrange these to switch to scenario 1
                        if iClosestDistLessRange < 0 and iClosestDistLessRange * -1 > math.max(iFriendlyBestMobileIndirectRange + 10, iFriendlyBestMobileDFRange + 5) then
                            if bDebugMessages == true then LOG(sFunctionRef..': Enemy ahs DF or IF that are too close to the nearest enemy so we cant safely attack nearest enemy') end
                        elseif iFriendlyBestMobileDFRange > iDFRangeOverrideForScenario1 then
                            bAreInScenario1 = true
                        elseif iFriendlyBestMobileIndirectRange > iDFRangeOverrideForScenario1 + 5 then
                            if bDebugMessages == true then LOG(sFunctionRef..': Our indirectfire outranges their units so will proceed with scenario 1 logic') end
                            bAreInScenario1 = true
                        end
                    end
                    if bDebugMessages == true then LOG(sFunctionRef..': Finished checking if we think closest enemy unit is vulnerable to a kiting attack, bAreInScenario1='..tostring(bAreInScenario1 or false)..'; iDFRangeOverrideForScenario1='..(iDFRangeOverrideForScenario1 or 'nil')..'; nearest enemy unit state='..M28UnitInfo.GetUnitState(oNearestEnemyToFriendlyBase)) end
                end

                function ConsiderManualAttackInsteadOfAttackMove(oUnit, oUnitTarget, tAttackMovePosition, iOrderDistanceReassess, sOrderBaseDesc)
                    --Intended where units have an attackmove range that is shorter than their main combat range
                    local bGivenManualAttack = false
                    local toPotentialTargets = {}
                    local iDistToTarget = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oUnitTarget:GetPosition())
                    local aiBrain = oUnit:GetAIBrain()
                    if iDistToTarget <= oUnit[M28UnitInfo.refiCombatRange] and iDistToTarget > oUnit[M28UnitInfo.refiWeaponScanRange] and M28UnitInfo.CanSeeUnit(aiBrain, oUnitTarget, false) then
                        table.insert(toPotentialTargets, oUnitTarget)
                    end
                    if M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and not(oUnitTarget == oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) then
                        iDistToTarget = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition())
                        if iDistToTarget <= oUnit[M28UnitInfo.refiCombatRange] and  iDistToTarget > oUnit[M28UnitInfo.refiWeaponScanRange] and M28UnitInfo.CanSeeUnit(aiBrain, oUnitTarget, false) then
                            table.insert(toPotentialTargets, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])
                        end
                    end
                    --Consider each unit weapon and its current target, if there is one
                    if oUnit.WeaponInstances then
                        for iWeapon, oWeapon in oUnit.WeaponInstances do
                            if oWeapon.GetCurrentTarget then
                                local oCurTarget = oWeapon:GetCurrentTarget()
                                if M28UnitInfo.IsUnitValid(oCurTarget) and EntityCategoryContains(categories.ALLUNITS - M28UnitInfo.refCategoryAllAir - M28UnitInfo.refCategorySubmarine, oCurTarget.UnitId) then
                                    table.insert(toPotentialTargets, oCurTarget)
                                end
                            end
                        end
                    end
                    --If we had an attack order before consider this as well
                    local oLastUnitTarget = oUnit[M28Orders.reftiLastOrders][oUnit[M28Orders.refiOrderCount]][M28Orders.subrefoOrderUnitTarget]
                    if M28UnitInfo.IsUnitValid(oLastUnitTarget) then
                        iDistToTarget = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oLastUnitTarget:GetPosition())
                        if iDistToTarget <= oUnit[M28UnitInfo.refiCombatRange] and  iDistToTarget > oUnit[M28UnitInfo.refiWeaponScanRange] and M28UnitInfo.CanSeeUnit(aiBrain, oLastUnitTarget, false) then
                            table.insert(toPotentialTargets, oLastUnitTarget)
                        end
                    end
                    if M28Utilities.IsTableEmpty(toPotentialTargets) == false then
                        --Target the highest mass cost unit in potential targets
                        local iHighestMassCost = 30 --dont bother manual attacks for cheaper units than this
                        local oUnitToManuallyAttack
                        for iPotentialUnit, oPotentialUnit in toPotentialTargets do
                            if oPotentialUnit[M28UnitInfo.refiUnitMassCost] > iHighestMassCost then
                                oUnitToManuallyAttack = oPotentialUnit
                                iHighestMassCost = oPotentialUnit[M28UnitInfo.refiUnitMassCost]
                            end
                        end
                        if oUnitToManuallyAttack then
                            bGivenManualAttack = true
                            M28Orders.IssueTrackedAttack(oUnit, oUnitToManuallyAttack, false, sOrderBaseDesc..'mA', false)
                        end
                    end
                    if not(bGivenManualAttack) then
                        M28Orders.IssueTrackedAttackMove(oUnit, tAttackMovePosition, iOrderDistanceReassess, false, sOrderBaseDesc..'m'..iLandZone, false)
                    end
                end

                function ProtectFriendlyACUInTroubleIfRelevant(tUnitsToConsiderAndUpdate)
                    --If have an ACU in trouble then sends non-skrimisher DF units in tUnitsToConsiderAndUpdate to protect the ACU
                    local toFriendlyACUsNearby = {}
                    if bDebugMessages == true then LOG(sFunctionRef..': ProtectFriendlyACUInTroubleIfRelevant: bHaveACUInTroubleAndRecentlyInCombat==nil='..tostring(bHaveACUInTroubleAndRecentlyInCombat==nil)..'; bHaveACUInTroubleAndRecentlyInCombat == true='..tostring(bHaveACUInTroubleAndRecentlyInCombat or false)..'; oNearestEnemyToFriendlyBase='..(oNearestEnemyToFriendlyBase.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase) or 'nil')) end
                    if not oNearestEnemyToFriendlyBase then return end
                    if bHaveACUInTroubleAndRecentlyInCombat == nil or bHaveACUInTroubleAndRecentlyInCombat then
                        -- Rebuild local danger from live, reachable candidates rather than
                        -- reasserting it from independently refreshed zone flags.
                        bHaveACUInTroubleAndRecentlyInCombat = false
                        --Check this and adjacent zones for if ACU in trouble, and if so then populate
                        if tLZTeamData[M28Map.refbACUInTrouble] and M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefAlliedACU]) == false then
                            for iACU, oACU in tLZTeamData[M28Map.subrefAlliedACU] do
                                if CanProtectACU(oACU, iTeam, iPlateau, tLZData[M28Map.subrefLZIslandRef]) then
                                    table.insert(toFriendlyACUsNearby, oACU)
                                    bHaveACUInTroubleAndRecentlyInCombat = true
                                end
                            end
                        end
                        --Consider adjacent zones
                        if M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZAdjacentLandZones]) == false then --and M28Utilities.IsTableEmpty(toFriendlyACUsNearby) then
                            for _, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                                local tAdjLZTeamData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam]
                                if tAdjLZTeamData[M28Map.refbACUInTrouble] and M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.subrefAlliedACU]) == false then
                                    for iACU, oACU in tAdjLZTeamData[M28Map.subrefAlliedACU] do
                                        if CanProtectACU(oACU, iTeam, iPlateau, tLZData[M28Map.subrefLZIslandRef]) then
                                            table.insert(toFriendlyACUsNearby, oACU)
                                            bHaveACUInTroubleAndRecentlyInCombat = true
                                        end
                                    end
                                end
                            end
                        end
                    else
                        if bDebugMessages == true then LOG(sFunctionRef..': ProtectFriendlyACUInTroubleIfRelevant: Is table of ACUs in this LZ empty='..tostring(M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefAlliedACU]))..'; Is bACUInCombatButProbablySafe nil='..tostring(bACUInCombatButProbablySafe == nil)..'; bACUInCombatButProbablySafe='..tostring(bACUInCombatButProbablySafe or false)) end
                        if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefAlliedACU]) == false then
                            for iACU, oACU in tLZTeamData[M28Map.subrefAlliedACU] do
                                if bDebugMessages == true then LOG(sFunctionRef..': Time since ACU owned by '..oACU:GetAIBrain().Nickname..' time since fired weapon='..GetGameTimeSeconds() - (oACU[M28UnitInfo.refiLastWeaponEvent] or 0)..'; Health%='..M28UnitInfo.GetUnitHealthPercent(oACU)) end
                                if CanProtectACU(oACU, iTeam, iPlateau, tLZData[M28Map.subrefLZIslandRef]) and GetGameTimeSeconds() - (oACU[M28UnitInfo.refiLastWeaponEvent] or 0) <= 2 and M28UnitInfo.GetUnitHealthPercent(oACU) <= 0.95 then
                                    bACUInCombatButProbablySafe = true
                                    table.insert(toFriendlyACUsNearby, oACU)
                                end
                            end
                        end
                        if (bACUInCombatButProbablySafe == nil or bACUInCombatButProbablySafe) and M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZAdjacentLandZones]) == false then
                            for _, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                                local tAdjLZTeamData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam]
                                if bDebugMessages == true then LOG(sFunctionRef..': Is ACUs in iAdjLZ='..iAdjLZ..'empty='..tostring(M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.subrefAlliedACU]))) end
                                if M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.subrefAlliedACU]) == false then
                                    for iACU, oACU in tAdjLZTeamData[M28Map.subrefAlliedACU] do
                                        if bDebugMessages == true then LOG(sFunctionRef..': Adj zone ACU, owned by '..oACU:GetAIBrain().Nickname..' time since fired weapon='..GetGameTimeSeconds() - (oACU[M28UnitInfo.refiLastWeaponEvent] or 0)..'; Health%='..M28UnitInfo.GetUnitHealthPercent(oACU)) end
                                        if CanProtectACU(oACU, iTeam, iPlateau, tLZData[M28Map.subrefLZIslandRef]) and GetGameTimeSeconds() - (oACU[M28UnitInfo.refiLastWeaponEvent] or 0) <= 2 and M28UnitInfo.GetUnitHealthPercent(oACU) <= 0.95 then
                                            table.insert(toFriendlyACUsNearby, oACU)
                                            bACUInCombatButProbablySafe = true
                                        end
                                    end
                                end
                            end
                        end
                    end
                    if bDebugMessages == true then LOG(sFunctionRef..': bHaveACUInTroubleAndRecentlyInCombat='..tostring(bHaveACUInTroubleAndRecentlyInCombat)..'; Is table of friendly ACUs nearby='..tostring(M28Utilities.IsTableEmpty(toFriendlyACUsNearby))..'; bACUInCombatButProbablySafe='..tostring(bACUInCombatButProbablySafe)) end
                    local oACUToProtect
                    local oOptionalEnemyToBeCloserTo
                    local iACUDistToEnemy
                    if bHaveACUInTroubleAndRecentlyInCombat and M28Utilities.IsTableEmpty(toFriendlyACUsNearby) == false then
                        local iLowestHealthACU
                        for iACU, oACU in toFriendlyACUsNearby do
                            --Get lowest health ACU in this or adj zone that we can path to
                            local health = oACU:GetHealth()
                            if not iLowestHealthACU or health < iLowestHealthACU then
                                iLowestHealthACU = health
                                oACUToProtect = oACU
                            end
                        end
                    elseif bACUInCombatButProbablySafe and M28Utilities.IsTableEmpty(toFriendlyACUsNearby) == false then
                        --Get closest DF enemy to the ACU; if it's relatively close to being in range of the ACU then attack-move with units that are a bit further away
                        local oNearestACUToEnemy
                        local iCurDist
                        local iClosestACUToEnemy = 10000
                        for iACU, oACU in toFriendlyACUsNearby do
                            iCurDist = M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition())
                            if iCurDist < iClosestACUToEnemy then
                                iClosestACUToEnemy = iCurDist
                                oNearestACUToEnemy = oACU
                            end
                        end
                        local oEnemyNearACU
                        --Get the closest DF enemy to enemy ACU
                        if iClosestACUToEnemy < (oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 0) + 1 then
                            oEnemyNearACU = oNearestEnemyToFriendlyBase
                        elseif M28Utilities.IsTableEmpty(tSkirmisherDFEnemies) == false then
                            local iClosestDFEnemyDistLessRange = 1 --i.e. attack if enemy is within 1 of being in range of our ACU                            for iEnemy, oEnemy in tSkirmisherDFEnemies do
                            for iEnemy, oEnemy in tSkirmisherDFEnemies do
                                iCurDist = M28Utilities.GetDistanceBetweenPositions(oNearestACUToEnemy:GetPosition(), oEnemy:GetPosition()) - (oEnemy[M28UnitInfo.refiDFRange] or 0)
                                if bDebugMessages == true then LOG(sFunctionRef..': Considering oEnemy='..oEnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oEnemy)..' with DF range='..(oEnemy[M28UnitInfo.refiDFRange] or 0)..'; Dist to ACU='..M28Utilities.GetDistanceBetweenPositions(oNearestACUToEnemy:GetPosition(), oEnemy:GetPosition())) end
                                if iCurDist < iClosestDFEnemyDistLessRange then
                                    iClosestDFEnemyDistLessRange = iCurDist
                                    oEnemyNearACU = oEnemy
                                end
                            end
                        end
                        if bDebugMessages == true then LOG(sFunctionRef..': oNearestACUToEnemy owner='..oNearestACUToEnemy:GetAIBrain().Nickname..'; oEnemyNearACU='..(oEnemyNearACU.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oEnemyNearACU) or 'nil')) end
                        if oEnemyNearACU then
                            oACUToProtect = oNearestACUToEnemy
                            oOptionalEnemyToBeCloserTo = oEnemyNearACU

                            if bDebugMessages == true then LOG(sFunctionRef..': Will send DF units to attack as our ACU is in combat and not on full health, but will attack-move and try and stay behind our ACU, oACUToProtect owner='..oACUToProtect:GetAIBrain().Nickname..'; oOptionalEnemyToBeCloserTo='..oOptionalEnemyToBeCloserTo.UnitId..M28UnitInfo.GetUnitLifetimeCount(oOptionalEnemyToBeCloserTo)) end
                        end
                    end
                    if oACUToProtect then
                        local iCombatUnitsTableSize = table.getn(tUnitsToConsiderAndUpdate)
                        local iDistInfrontOfACUWanted
                        local tProtectiveMovePoint
                        local iOptionalMinDistToNearestEnemy
                        if oOptionalEnemyToBeCloserTo then
                            iACUDistToEnemy = M28Utilities.GetDistanceBetweenPositions(oACUToProtect:GetPosition(), oOptionalEnemyToBeCloserTo:GetPosition())
                            iOptionalMinDistToNearestEnemy = iACUDistToEnemy + 4
                            iDistInfrontOfACUWanted = math.max(5, iACUDistToEnemy - 5)
                            tProtectiveMovePoint = M28Utilities.MoveInDirection(oACUToProtect:GetPosition(), M28Utilities.GetAngleFromAToB(oACUToProtect:GetPosition(), oOptionalEnemyToBeCloserTo:GetPosition()), iDistInfrontOfACUWanted, true, false, M28Map.bIsCampaignMap)
                        else
                            iDistInfrontOfACUWanted = math.min(20, 5 + iCombatUnitsTableSize * 0.25)
                            tProtectiveMovePoint = M28Utilities.MoveInDirection(oACUToProtect:GetPosition(), M28Utilities.GetAngleFromAToB(tLZTeamData[M28Map.reftClosestFriendlyBase], oACUToProtect:GetPosition()), iDistInfrontOfACUWanted, true, false, M28Map.bIsCampaignMap)
                        end
                        local iAltPlateau, iAltLandZone
                        if tProtectiveMovePoint then iAltPlateau, iAltLandZone = M28Map.GetPlateauAndLandZoneReferenceFromPosition(tProtectiveMovePoint) end
                        if not(iAltPlateau == iPlateau) then
                            --GetPositionAtOrNearTargetInPathingGroup(tStartPos,                 tTargetPos,            iDistanceFromTargetToStart, iAngleAdjust, oPathingUnit, bMoveCloserBeforeFurtherIfBlocked, bCheckIfExistingTargetIsBetter, iMinDistanceFromExistingCommandTarget)
                            tProtectiveMovePoint = M28Map.GetPositionAtOrNearTargetInPathingGroup(tProtectiveMovePoint,         oACUToProtect:GetPosition(),        iDistInfrontOfACUWanted,  0,    oACUToProtect,       true,                              false,                           nil)
                            if not(tProtectiveMovePoint) then tProtectiveMovePoint = oACUToProtect:GetPosition() end
                        end
                        local iACUDistToAlliedBase = M28Utilities.GetDistanceBetweenPositions(oACUToProtect:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase])
                        if bDebugMessages == true then LOG(sFunctionRef..': Want to try and protect ACU owned by brain '..oACUToProtect:GetAIBrain().Nickname..', iACUDistToAlliedBase='..iACUDistToAlliedBase..'; tProtectiveMovePoint='..repru(tProtectiveMovePoint)..'; ACU position='..repru(oACUToProtect:GetPosition())) end
                        bGivenCombatUnitsOrders = true
                        for iCurUnit = iCombatUnitsTableSize, 1, -1 do
                            local oUnit = tUnitsToConsiderAndUpdate[iCurUnit]
                            if (oUnit[M28UnitInfo.refiDFRange] or 0) > 0 and not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher, oUnit.UnitId)) and (bHaveACUInTroubleAndRecentlyInCombat or (oOptionalEnemyToBeCloserTo and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oOptionalEnemyToBeCloserTo:GetPosition()) >= iOptionalMinDistToNearestEnemy)) then
                                --If further from allied base than ACU then move to the move point, otherwise attack-move
                                if bHaveACUInTroubleAndRecentlyInCombat and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase]) > iACUDistToAlliedBase then
                                    oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                    M28Orders.IssueTrackedMove(oUnit, tProtectiveMovePoint, 3, false, 'RetPrACUM', false)
                                else
                                    if bHaveACUInTroubleAndRecentlyInCombat then oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime end
                                    M28Orders.IssueTrackedAttackMove(oUnit, tProtectiveMovePoint, 3, false, 'RetPrACUA', false)
                                end
                                if bDebugMessages == true then LOG(sFunctionRef..': sending unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' to protect our ACU, bHaveACUInTroubleAndRecentlyInCombat='..tostring(bHaveACUInTroubleAndRecentlyInCombat)) end
                                table.remove(tUnitsToConsiderAndUpdate, iCurUnit)
                            end
                        end
                    elseif bHaveACUInTroubleAndRecentlyInCombat then
                        M28Utilities.ErrorHandler('Thought we would be protecting an ACU but no ACU to protect, will clear flag as might be the ACU died')
                        tLZTeamData[M28Map.refbACUInTrouble] = false
                    end
                end

                if bDebugMessages == true then LOG(sFunctionRef..': Finished checking if should move blocked units, bMoveBlockedNotAttackMove='..tostring(bMoveBlockedNotAttackMove)..'; iFriendlyBestMobileIndirectRange='..(iFriendlyBestMobileIndirectRange or 'nil')..';  tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal]='..(tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 'nil')..'; Enemy DF structure='..(tLZTeamData[M28Map.subrefThreatEnemyDFStructures] or 0)..'; Enemy DF mobile='..(tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal] or 0)..'; tLZTeamData[M28Map.subrefLZTThreatAllyCombatTotal]='..(tLZTeamData[M28Map.subrefLZTThreatAllyCombatTotal] or 'nil')..'; iFriendlyBestMobileDFRange='..(iFriendlyBestMobileDFRange or 'nil')..'; Enemy best DF range='..iEnemyBestDFRange..'; iFriendlyBestMobileIndirectRange='..(iFriendlyBestMobileIndirectRange or 'nil')..'; iEnemyBestStructureDFRange='..(iEnemyBestStructureDFRange or 'nil')..'; Enemy structure threat indirect='..(tLZTeamData[M28Map.subrefLZThreatEnemyStructureIndirect] or 'nil')..'; bEnemyHasNoDFUnits='..tostring(bEnemyHasNoDFUnits or false)..'; iEnemyBestDFRange='..(iEnemyBestDFRange or 'nil')..'; tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal]='..(tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal] or 'nil')..'; tLZTeamData[M28Map.subrefLZThreatEnemyMobileIndirectTotal]='..(tLZTeamData[M28Map.subrefLZThreatEnemyMobileIndirectTotal] or 'nil')..'; iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat..'; subrefiNearbyEnemyLongRangeDFThreat='..(tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] or 0)..'; bAreInScenario1='..tostring(bAreInScenario1)) end
                local iShorterRangeThreat --used for fatboys to be less cautious if we have a large SR threat
                --SCENARIO 1 - We outrange enemy DF units (mobile and fix), or have equal range but with either significantly more threat at that range, or nearest enemy lacks that range
                if bAreInScenario1 then
                    --ARE IN SCENARIO 1
                    if oNearestEnemyToFriendlyBase then --In one scenario above there is a nearby naval unit that we cant reach by land so we clear nearest enemy value, and keep us in scenario 1, so we want to flag we havent given orders so units will then look for a zone to reinforce

                        if bDebugMessages == true then LOG(sFunctionRef..': In scenario 1, so we either outrange enemy, or we have significantly more threat at their best range - i.e. equal range, bAttackWithSameRange='..tostring(bAttackWithSameRange)) end
                        local tOutrangedCombatUnits = {}
                        local tUnitsToSupport = {}
                        local tFriendlyT2Arti --keep as nil, as will update if we think it is relevant
                        local bAttackWithOutrangedDFUnits = false
                        local iAngleThresholdForRally --i.e. what angle dif need between us and nearest enemy to just retreat in opposite direction instead of going to rally
                        local iSkirmisherDistToNearestEnemy
                        local bNearestEnemyIsACU = false
                        local bConsiderAttackingAdjacentZoneEnemyWithOutrangedUnits --if we have outranged IF like t1 arti and they outrange enemy in adjacent zone (but not this zone) then consider having them attack that zone; nil if not considered yet, otherwise true or false
                        local oAdjacentZoneEnemyToAttackWithOutrangedIF
                        if EntityCategoryContains(categories.COMMAND, oNearestEnemyToFriendlyBase.UnitId) then
                            bNearestEnemyIsACU = true
                        end
                        if bDebugMessages == true then LOG(sFunctionRef..': About to consider whether to attack with outranged units, is this core base='..tostring(tLZTeamData[M28Map.subrefLZbCoreBase])..'; are there dangerous enemies in this LZ='..tostring(tLZTeamData[M28Map.subrefbDangerousEnemiesInThisLZ])..'; Our mobile DF threat='..tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal]..'; Enemy combat total for this zone='..tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal]..'; iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat..'; Enemy threat in adj zones='..GetEnemyCombatThreatInAdjacentZones()) end
                        if tLZTeamData[M28Map.subrefLZbCoreBase] and tLZTeamData[M28Map.subrefbDangerousEnemiesInThisLZ] then
                            if bDebugMessages == true then LOG(sFunctionRef..': Are in core base so want to attack with outranged units if enemy is in this zone, subrefbDangerousEnemiesInThisLZ='..tostring(tLZTeamData[M28Map.subrefbDangerousEnemiesInThisLZ])) end
                            bAttackWithOutrangedDFUnits = true
                        else
                            local iLikelyTargetZone = oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2]
                            local iAdjMobileDFThreat
                            iAdjMobileDFThreat = GetAdjacentNearbyMobileDFThreatWithSameZoneTarget(iLikelyTargetZone)

                            if bDebugMessages == true then LOG(sFunctionRef..': iAdjMobileDFThreat='..iAdjMobileDFThreat..'; see above log for other info') end
                            if (tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal] + iAdjMobileDFThreat > 1.3 * math.max(20, tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] * 0.5, tLZTeamData[M28Map.subrefThreatEnemyDFStructures] + tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal]) and iAvailableCombatUnitThreat + iAdjMobileDFThreat > GetEnemyCombatThreatInAdjacentZones() * 1.1) then
                                bAttackWithOutrangedDFUnits = true

                                --Change to false if we are likeyl to have outranged DF units and enemy has significant nearby threat
                                local bExpectToHaveOutrangedDF = false
                                if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefLZThreatAllyMobileDFByRange]) == false then
                                    for iRange, iThreat in tLZTeamData[M28Map.subrefLZThreatAllyMobileDFByRange] do
                                        if iThreat > 0 and iRange <= iEnemyBestDFRange then
                                            bExpectToHaveOutrangedDF = true
                                        end
                                    end
                                end
                                if bDebugMessages == true then LOG(sFunctionRef..': Our DF Threat '..tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal]..' exceeds enemy total combat threat '..tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal]..' so want to attack with outranged DF units if this is also the case factoring in adjacent enemy zone threat, bExpectToHaveOutrangedDF='..tostring(bExpectToHaveOutrangedDF)) end
                                CalculateNearbyEnemyCombatThreatFriendlyDFAndIfFriendlyACUInCombat() --Updates iEnemyCombatThreat to reflect this zone, and also includes adjacent zones where enemis are close enough to join combat

                                if not(iOurDFAndT1ArtiCombatThreat) then CalculateNearbyEnemyCombatThreatFriendlyDFAndIfFriendlyACUInCombat()
                                    if not( iOurDFAndT1ArtiCombatThreat) then iOurDFAndT1ArtiCombatThreat = 0 end
                                end
                                if iEnemyCombatThreat > iOurDFAndT1ArtiCombatThreat + iAdjMobileDFThreat or (iEnemyCombatThreat * 1.25 > iOurDFAndT1ArtiCombatThreat + iAdjMobileDFThreat and (iEnemyCombatThreat > GetEnemyCombatThreatInAdjacentZones() * 0.8 or iOurDFAndT1ArtiCombatThreat + iAdjMobileDFThreat <= 5000 or (iFriendlyBestMobileDFRange >= 60 and iEnemyBestDFRange < 60) or (tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal] >= (iOurDFAndT1ArtiCombatThreat + iAdjMobileDFThreat) * 0.3 and tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal] >= tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal] * 0.75))) then
                                    bAttackWithOutrangedDFUnits = false
                                    --Dont charge into PD unless have overwhelming force
                                elseif iEnemyBestStructureDFRange > 0 and iOurDFAndT1ArtiCombatThreat + iAdjMobileDFThreat < 5000 and (tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal] > iEnemyCombatThreat * 0.15 or (iEnemyBestStructureDFRange < 50 and iOurDFAndT1ArtiCombatThreat + iAdjMobileDFThreat <= 2000 and tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal] > 0)) and iEnemyCombatThreat * 3 > iOurDFAndT1ArtiCombatThreat + iAdjMobileDFThreat then
                                    bAttackWithOutrangedDFUnits = false
                                    if bDebugMessages == true then LOG(sFunctionRef..': Dont ahve overwhelming mobile DF threat and have some indirect fire forces so wont launch all out attack just yet') end
                                end
                                if bDebugMessages == true then LOG(sFunctionRef..': iEnemyCombatThreat after factoring in nearby zones='..iEnemyCombatThreat..'; tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal]='..tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal]..'; bAttackWithOutrangedDFUnits='..tostring(bAttackWithOutrangedDFUnits)..'; tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal]='..tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal]..'; iEnemyBestStructureDFRange='..iEnemyBestStructureDFRange) end
                            end
                        end
                        --Want to avoid scenarios where e.g. lots of t3 mobile arti all fire at an enemy t1 engineer - if closest enemy is a non-combat unit or LAB and we have more threat generally then consider engaging logic
                        local bIFAttackNearestSignificantEnemy = false
                        if tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal] >= 3000 and oNearestEnemyToFriendlyBase[M28UnitInfo.refiUnitMassCost] <= 150 then
                            CalculateNearbyEnemyCombatThreatFriendlyDFAndIfFriendlyACUInCombat() --in case not already calculated
                            if (bAttackWithOutrangedDFUnits or (tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal] >= 8000 and iOurDFAndT1ArtiCombatThreat >= 1000) or (iOurDFAndT1ArtiCombatThreat >= iEnemyCombatThreat * 0.8 and tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal] >= iEnemyCombatThreat) and (EntityCategoryContains(categories.MOBILE - M28UnitInfo.refCategoryLandCombat, oNearestEnemyToFriendlyBase.UnitId) or (oNearestEnemyToFriendlyBase[M28UnitInfo.refCategoryLandCombat] <= 42 and not(EntityCategoryContains(categories.MOBILE, oNearestEnemyToFriendlyBase.UnitId)))))  then
                                bIFAttackNearestSignificantEnemy = true
                            end
                        end

                        local toAdjacentEnemyMexes = GetMexesInThisOrAdjacentLandZone(tLZData, tLZTeamData, iTeam, iPlateau)--mexes in this or adjacent zones (so we can consider if one of these is closer to our unit than the nearest enemy)

                        if bDebugMessages == true then LOG(sFunctionRef..' Finished deciding if IF units should attack nearest significant enemy, bIFAttackNearestSignificantEnemy='..tostring(bIFAttackNearestSignificantEnemy)..'; Indirect total for this zone='..tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal]..'; iOurDFAndT1ArtiCombatThreat='..(iOurDFAndT1ArtiCombatThreat or 'nil')..'; iEnemyCombatThreat if calculated='..(iEnemyCombatThreat or 'nil')..'; Nearest enemy mass value='..oNearestEnemyToFriendlyBase[M28UnitInfo.refiUnitMassCost]..'; UnitId='..oNearestEnemyToFriendlyBase.UnitId..'; oNearestEnemyToFriendlyBase DF range='..(oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 'nil')..'; Combat range='..(oNearestEnemyToFriendlyBase[M28UnitInfo.refiCombatRange] or 'nil')..'; Is toAdjacentEnemyMexes empty='..tostring(M28Utilities.IsTableEmpty(toAdjacentEnemyMexes))) end


                        local bUpdateNearestUnit = false
                        local bCheckIfNearestUnitVisible = false
                        if M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam]) >= 10 then bCheckIfNearestUnitVisible = true end
                        if oNearestEnemyToFriendlyBase[M28UnitInfo.refiCombatRange] >= 10 then
                            if bDebugMessages == true then LOG(sFunctionRef..': Adding nearest enemy unit '..oNearestEnemyToFriendlyBase.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase)..' to skirmisher enemies') end
                            table.insert(tSkirmisherDFEnemies, oNearestEnemyToFriendlyBase)
                            if oNearestEnemyToFriendlyBase[M28UnitInfo.refiIndirectRange] > 60 and oNearestEnemyToFriendlyBase[M28UnitInfo.refiIndirectRange] < 130 and EntityCategoryContains(M28UnitInfo.refCategoryT3MobileArtillery, oNearestEnemyToFriendlyBase.UnitId) then
                                table.insert(tSkirmisherEnemyT3MobileArti, oNearestEnemyToFriendlyBase)
                                if bDebugMessages == true then LOG(sFunctionRef..': Also adding enemy against tSkirmisherEnemyT3MobileArti') end
                            end
                        end
                        local bMoveToStopPDConstruction = false
                        local bMoveTowardsEngineers = false
                        if bDebugMessages == true then LOG(sFunctionRef..': In scenario 1, checking if enemy engineers, Is table of enemy engineers empty='..tostring(M28Utilities.IsTableEmpty(tEnemyEngineers))..'; enemy combat='..(tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 'nil')..'; iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat) end
                        if M28Utilities.IsTableEmpty(tEnemyEngineers) == false and tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] <= 100 and (iAvailableCombatUnitThreat or 0) >= math.min(40, tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] * 3) and iAvailableCombatUnitThreat <= 1500 and GetEnemyCombatThreatInAdjacentZones() <= 500  then
                            local tEnemyPD = EntityCategoryFilterDown(M28UnitInfo.refCategoryPD, tLZTeamData[M28Map.subrefTEnemyUnits])
                            if bDebugMessages == true then LOG(sFunctionRef..': Is table of enemy PD empty='..tostring(M28Utilities.IsTableEmpty(tEnemyPD))) end
                            if M28Utilities.IsTableEmpty(tEnemyPD) == false then
                                bMoveToStopPDConstruction = true
                                for iPD, oPD in tEnemyPD do
                                    if oPD:GetFractionComplete() == 1 then
                                        bMoveToStopPDConstruction = false
                                        break
                                    end
                                end
                                if bDebugMessages == true then LOG(sFunctionRef..': bMoveToStopPDConstruction before doublechecking threats='..tostring(bMoveToStopPDConstruction)) end
                                if bMoveToStopPDConstruction then
                                    --Check we have significantly more threat if excluding under-construction PD
                                    bMoveToStopPDConstruction = false
                                    local iPDThreat = M28UnitInfo.GetCombatThreatRating(tEnemyPD, true)
                                    if bDebugMessages == true then LOG(sFunctionRef..': iPDThreat='..iPDThreat) end
                                    if (iAvailableCombatUnitThreat or 0) > 2 * tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] - iPDThreat and iAvailableCombatUnitThreat > GetEnemyCombatThreatInAdjacentZones() then
                                        bMoveToStopPDConstruction = true
                                    end
                                end
                            else
                                --do we have engineers to attack instead?
                                if iAvailableCombatUnitThreat <= 400 and iAvailableCombatUnitThreat <= 300 then
                                    bMoveTowardsEngineers = true
                                end
                            end
                        end

                        local iDistFromNearestEnemyToFriendlyBase = 10000 --used in some niche scenarios so we attack nearest unit e.g. mex instead of further away one
                        if oNearestEnemyToFriendlyBase then iDistFromNearestEnemyToFriendlyBase = M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], tLZTeamData[M28Map.reftClosestFriendlyBase]) end

                        function GivenIndirectAdjacentZoneKitingOrder(oUnit)
                            local bGivenOrder = false
                            if oAdjacentZoneEnemyToAttackWithOutrangedIF then
                                if bDebugMessages == true then LOG(sFunctionRef..': GivenIndirectAdjacentZoneKitingOrder is the unit close to reftoNearestDFEnemies='..tostring(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], 25, iTeam, true, nil, nil, oUnit, 15, false))) end
                                if not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], 25, iTeam, true, nil, nil, oUnit, 15, false)) then
                                    --Get the zone the enemy unit is in
                                    local tTargetZoneTeamData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][oAdjacentZoneEnemyToAttackWithOutrangedIF[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2]][M28Map.subrefLZTeamData][iTeam]
                                    if bDebugMessages == true then LOG(sFunctionRef..': GivenIndirectAdjacentZoneKitingOrder is the unit close to the target zone reftoNearestDFEnemies='..tostring(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tTargetZoneTeamData[M28Map.reftoNearestDFEnemies], 5, iTeam, true, nil, nil, oUnit, 3, false))) end
                                    if oAdjacentZoneEnemyToAttackWithOutrangedIF[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone or M28Utilities.IsTableEmpty(tTargetZoneTeamData[M28Map.reftoNearestDFEnemies]) or not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tTargetZoneTeamData[M28Map.reftoNearestDFEnemies], 5, iTeam, true, nil, nil, oUnit, 3, false)) then
                                        --We can advance
                                        M28Orders.IssueTrackedAttackMove(oUnit, oAdjacentZoneEnemyToAttackWithOutrangedIF:GetPosition(), 3, false, 'SRIFAdjZ', false)
                                        bGivenOrder = true
                                    end
                                end
                            else
                                M28Utilities.ErrorHandler('Running code without valid unit to consider attacking')
                            end
                            return bGivenOrder
                        end


                        if bDebugMessages == true then LOG(sFunctionRef..': Scenario 1 - will cycle through available combat units, is tSkirmisherDFEnemies empty='..tostring(M28Utilities.IsTableEmpty(tSkirmisherDFEnemies))..'; oNearestEnemyToFriendlyBase='..(oNearestEnemyToFriendlyBase.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase) or 'nil')..'; bAreInScenario1 after potential update while in Scenario1='..tostring(bAreInScenario1)) end
                        bGivenCombatUnitsOrders = true
                        local bFiringAtNegligibleThreatInLRExperimentalRange = false --used for megalith and fatboy so won't attack-move towards enemy

                        if bAreInScenario1 then --Recheck as we might have changed to false if on checking adjacent zones an enemy outranges us
                            tLZTeamData[M28Map.subrefbLandInScenario2PrevCycle] = false
                            local bHaveSRExperimentalsInCombat = false
                            local oUpgradingACU
                            if M28Utilities.IsTableEmpty(toEnemyACUsNearZone) == false then
                                local iClosestUpgradingACUDist = 10000
                                for iACU, oACU in toEnemyACUsNearZone do
                                    if not(oACU.Dead) and oACU:IsUnitState('Upgrading') then
                                        local iCurDist = M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition())
                                        if iCurDist < iClosestUpgradingACUDist then
                                            iClosestUpgradingACUDist = iCurDist
                                            oUpgradingACU = oACU
                                        end
                                    end
                                end
                            end
                            for iUnit, oUnit in tAvailableCombatUnits do
                                if bDebugMessages == true then
                                    LOG(sFunctionRef..': Considering orders to give for scenario 1, oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; DF range='..(oUnit[M28UnitInfo.refiDFRange] or 'nil')..'; iEnemyBestDFRange='..(iEnemyBestDFRange or 'nil')..'; bEnemyHasNoDFUnits='..tostring(bEnemyHasNoDFUnits or false)..'; Close to enemy unit (DF only) ='..tostring(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], (oUnit[M28UnitInfo.refiDFRange] or 0) * 0.94, iTeam, false))..'; Was last shot blocked='..tostring(oUnit[M28UnitInfo.refbLastShotBlocked] or false)..'; Is unit underwtaer='..tostring(M28UnitInfo.IsUnitUnderwater(oUnit))..'; Can unit kite='..tostring(oUnit[M28UnitInfo.refbCanKite] or false)..'; Is table of enemy engineers empty='..tostring(M28Utilities.IsTableEmpty(tEnemyEngineers))..'; Time since last weapon event='..GetGameTimeSeconds() - (oUnit[M28UnitInfo.refiLastWeaponEvent] or 0)..'; Time between DF shots='..(oUnit[M28UnitInfo.refiTimeBetweenDFShots] or 'nil')..'; IF range='..(oUnit[M28UnitInfo.refiIndirectRange] or 0)..'; Time since last dropped='..'Time since last dropped='..(GetGameTimeSeconds() - (oUnit[M28Air.refiTimeLastDropped] or 0)))
                                    if oUnit[M28UnitInfo.refiUnitMassCost] >= 10000 then LOG(sFunctionRef..': Have high value unit, does it have significant enemy threat if it was to attack the nearest enemy unit even if it is outranged? signif threat='..tostring(M28Conditions.HaveSignificantEnemyThreatWithinRange(tLZData, tLZTeamData, iPlateau, iTeam, M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition()) + 15, oNearestEnemyToFriendlyBase:GetPosition(), math.min(oUnit[M28UnitInfo.refiUnitMassCost] * 0.75, M28UnitInfo.GetCombatThreatRating({ oUnit }) * 0.8), nil,                       nil,                    true,               true,                           oUnit:GetBlueprint().Physics.MaxSpeed, math.min(150, 0.05 * (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)))))..'; Unit threat rating='..M28UnitInfo.GetCombatThreatRating({ oUnit })..'; Dist to nearest enemy unit (actual dist)='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition())) end
                                end

                                --If we are close to the last known position such that we will be able to see there is no longer a unit there, then update this unit's position for next cycle
                                if bCheckIfNearestUnitVisible and not(bUpdateNearestUnit) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam]) <= 18 then bUpdateNearestUnit = true end

                                --if bCheckIfNearLocationToAvoid and EntityCategoryContains(categories.TECH1 + categories.TECH2 - categories.COMMAND, oUnit.UnitId) and not(oUnit[M28UnitInfo.refbSpecialMicroActive]) and M28Conditions.HaveSentOrderToRunAwayFromLocationToAvoid(oUnit, tLZTeamData[M28Map.reftiLocationsToAvoid], 4) then
                                --if bDebugMessages == true then LOG(sFunctionRef..': Told unit to avoid a location to avoid') end
                                if oUnit[M28UnitInfo.refiDFRange] > iEnemyBestDFRange or (bAttackWithSameRange and oUnit[M28UnitInfo.refiDFRange] >= iEnemyBestDFRange) or (iDFRangeOverrideForScenario1 and (oUnit[M28UnitInfo.refiDFRange] or 0) >= iDFRangeOverrideForScenario1)
                                        --Experimental exception - even if enemy threat in adjacent zones such we dont want to attack with everything, still consider attacking with experimental units
                                        --HaveSignificantEnemyThreatWithinRange(tLZData, tLZTeamData, iPlateau, iTeam, iSearchDistance,                                                                                             tStartPoint,                                iEnemyMassTotalThreshold,                                                                                  iOptionalSearchCategory, tOptionalAdditionalUnits, bOnlyIncludeDFUnits, bIncludeEnemyCombatRange, iOptionalSpeedThreshold, iOptionalMinEnemyMassRequiredUnlessInRange)
                                        or ((oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) >= 10000 and not(bAttackWithOutrangedDFUnits) and tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] < oUnit[M28UnitInfo.refiUnitMassCost] and not(M28Conditions.HaveSignificantEnemyThreatWithinRange(tLZData, tLZTeamData, iPlateau, iTeam, M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition()) + 15, oNearestEnemyToFriendlyBase:GetPosition(), math.min(oUnit[M28UnitInfo.refiUnitMassCost] * 0.75, M28UnitInfo.GetCombatThreatRating({ oUnit }) * 0.8), nil,                       nil,                    true,               true,                           oUnit:GetBlueprint().Physics.MaxSpeed, math.min(150, 0.05 * (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit))))))
                                then
                                    table.insert(tUnitsToSupport, oUnit)
                                    if ProceedWithUnitOrder(oUnit, true) then
                                        --Consider kiting logic unless want to use shot blocked override logic
                                        if bDebugMessages == true then LOG(sFunctionRef..': We outrange enemy, considering if we want ot kite enemy or not, bMoveTowardsEngineers='..tostring(bMoveTowardsEngineers)..'; oUnit[M28UnitInfo.refbLastShotBlocked]='..tostring(oUnit[M28UnitInfo.refbLastShotBlocked] or false)..'; Is unit underwater='..tostring(M28UnitInfo.IsUnitUnderwater(oUnit))..'; oUnit[M28UnitInfo.refbScoutCombatOverride]='..tostring(oUnit[M28UnitInfo.refbScoutCombatOverride] or false)..'; Is skirmisher category='..tostring(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId))..'; bMoveBlockedNotAttackMove='..tostring(bMoveBlockedNotAttackMove or false)) end
                                        if bMoveBlockedNotAttackMove and ((oUnit[M28UnitInfo.refbLastShotBlocked] and (not(oUnit[M28UnitInfo.refiDFMinRange]) or oUnit[M28UnitInfo.refiDFRange] <= 120)) or M28UnitInfo.IsUnitUnderwater(oUnit)) and not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId)) and not(oUnit[M28UnitInfo.refbScoutCombatOverride]) then
                                            if bDebugMessages == true then LOG(sFunctionRef..': Think we are blocked so will move to nearest enemy') end
                                            M28Orders.IssueTrackedMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], 6, false, 'BlckM'..iLandZone)
                                        else
                                            --Easy mode logic?
                                            if oUnit[M28UnitInfo.refbEasyBrain] then
                                                --Attack-move to nearest enemy
                                                if not(IgnoreOrderDueToStuckUnit(oUnit)) then
                                                    --Fatboy exception - consider basic kiting retreat logic if enemy is close
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Checking M28Easy fatboy kiting exception, oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; DFRange='..(oUnit[M28UnitInfo.refiDFRange] or 'nil')..'; is tSkirmisherDFEnemies empty='..tostring(M28Utilities.IsTableEmpty(tSkirmisherDFEnemies))..'; refbLastShotBlocked='..tostring(oUnit[M28UnitInfo.refbLastShotBlocked] or false)..'; Close to enemy based on -25 to range='..tostring(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tSkirmisherDFEnemies, oUnit[M28UnitInfo.refiDFRange] - 25, iTeam, false, nil, nil, nil, nil, nil, nil, nil))) end
                                                    if (oUnit[M28UnitInfo.refiDFRange] or 0) >= 80 and EntityCategoryContains(M28UnitInfo.refCategoryFatboy, oUnit.UnitId) and M28Utilities.IsTableEmpty(tSkirmisherDFEnemies) == false and ((not(oUnit[M28UnitInfo.refbLastShotBlocked]) and M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tSkirmisherDFEnemies, oUnit[M28UnitInfo.refiDFRange] - 25, iTeam, false, nil, nil, nil, nil, nil, nil, nil)) or (oUnit[M28UnitInfo.refbLastShotBlocked] and M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tSkirmisherDFEnemies, oUnit[M28UnitInfo.refiDFRange] - 35, iTeam, false, nil, nil, nil, nil, nil, nil, nil))) then
                                                        --Do a kiting retreat of fatboy
                                                        M28Orders.IssueTrackedMove(oUnit, tAmphibiousRallyPoint, 6, false, 'EsyFBKit'..iLandZone)
                                                    else
                                                        M28Orders.IssueTrackedAttackMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], 6, false, 'EsyLRAM'..iLandZone)
                                                    end
                                                end
                                            else
                                                --Experimental specific - attack ACU if in-range
                                                local bUseNormalLogic = true
                                                if bDebugMessages == true and oClosestFatboyOrACUInIslandToSuicideInto then LOG(sFunctionRef..': bConsiderAttackingACU='..tostring(bConsiderAttackingACU)..'; Dist to oClosestFatboyOrACUInIslandToSuicideInto='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestFatboyOrACUInIslandToSuicideInto:GetPosition())..'; Unit combat range='..oUnit[M28UnitInfo.refiCombatRange]) end
                                                if bConsiderAttackingACU and EntityCategoryContains(M28UnitInfo.refCategoryLandExperimental - M28UnitInfo.refCategorySkirmisher - M28UnitInfo.refCategoryFatboy - M28UnitInfo.refCategoryAbsolver, oUnit.UnitId) and not(oUnit[M28UnitInfo.refbScoutCombatOverride]) and M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), toEnemyACUsNearZone, 6 + oUnit[M28UnitInfo.refiDFRange], iTeam, false, nil, nil, nil, nil, nil) then
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Want to attack ACU with our experimental') end
                                                    GetUnitToAttackNearestACUOrOverrideUnit(oUnit)
                                                    bUseNormalLogic = false
                                                elseif bSuicideIntoFatboyOrACU and oClosestFatboyOrACUInIslandToSuicideInto and not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher, oUnit.UnitId)) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestFatboyOrACUInIslandToSuicideInto:GetPosition()) <= oUnit[M28UnitInfo.refiCombatRange] + 8 then
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Are in range or almost in range of fatboy or acu to suicide into') end
                                                    GetUnitToAttackNearestACUOrOverrideUnit(oUnit, oClosestFatboyOrACUInIslandToSuicideInto)
                                                    bUseNormalLogic = false
                                                elseif bMoveTowardsEngineers and oUnit[M28UnitInfo.refiDFRange] > 0 and not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + categories.EXPERIMENTAL + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId)) and not(oUnit[M28UnitInfo.refbScoutCombatOverride]) then
                                                    local oNearestEngineerToUnit = M28Utilities.GetNearestUnit(tEnemyEngineers, oUnit:GetPosition())
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Considering moving towards nearest enemy engineer, oNearestEngineerToUnit='..(oNearestEngineerToUnit.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oNearestEngineerToUnit) or 'nil')) end
                                                    if oNearestEngineerToUnit then
                                                        --Use normal logic if are almost in reclaim range of the engineer
                                                        local iDistToEngineer = M28Utilities.GetDistanceBetweenPositions(oNearestEngineerToUnit:GetPosition(), oUnit:GetPosition())
                                                        if bDebugMessages == true then LOG(sFunctionRef..': oNearestEngineerToUnit='..oNearestEngineerToUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEngineerToUnit)..'; iDistToEngineer='..iDistToEngineer..'; oUnit[M28UnitInfo.refiDFRange]='..oUnit[M28UnitInfo.refiDFRange] ..'; Eng build range='..(oNearestEngineerToUnit:GetBlueprint().Economy.MaxBuildDistance or 0)) end
                                                        if not(iDistToEngineer <= math.min(oUnit[M28UnitInfo.refiDFRange] - 3, (oNearestEngineerToUnit:GetBlueprint().Economy.MaxBuildDistance or 0) + 5)) then
                                                            --Move towards the engineer, or attack move if are close
                                                            bUseNormalLogic = false
                                                            if iDistToEngineer <= oUnit[M28UnitInfo.refiDFRange] - 2.5 then
                                                                M28Orders.IssueTrackedAggressiveMove(oUnit, oNearestEngineerToUnit:GetPosition(), math.min(4, oUnit[M28UnitInfo.refiDFRange] * 0.5), false, 'EnAMve'..iLandZone, false)
                                                            else
                                                                M28Orders.IssueTrackedMove(oUnit, oNearestEngineerToUnit:GetPosition(), math.min(4, oUnit[M28UnitInfo.refiDFRange]  * 0.5), false, 'EnMve'..iLandZone, false)
                                                            end
                                                        end
                                                    end
                                                end
                                                if bUseNormalLogic then
                                                    --Experimental specific - update the bFiringAtNegligibleThreatInLRExperimentalRange flag
                                                    bFiringAtNegligibleThreatInLRExperimentalRange = false
                                                    --Note - iVisibleLandCombatMassInFatboyRange uses getunitsaroundpoint so wont factor in memory; therefore want to use more accurate method to avoid fatboy charging towards a monkeylord that recently fired at us
                                                    if (oUnit[M28UnitInfo.refiDFRange] or 0) >= 60 and EntityCategoryContains(categories.EXPERIMENTAL, oUnit.UnitId) and (iVisibleLandCombatMassInFatboyRange <= 5000 or not(EntityCategoryContains(M28UnitInfo.refCategoryFatboy, oUnit.UnitId))) then
                                                        --Only consider if we have fired in the last 10s (otherwise it doesnt matter)
                                                        local iMassThresholdForNegligibleThreat = 1600
                                                        if oUnit[M28UnitInfo.refiLastWeaponEvent] and GetGameTimeSeconds() - oUnit[M28UnitInfo.refiLastWeaponEvent] <= 10 then
                                                            --Get accurate measure of enemy threat within our range
                                                            local iFriendlyExpFactor = 1 --If we have lots of fatboys nearby want to be much more aggressive
                                                            if not(tFriendlyNearbyExperimentals) then tFriendlyNearbyExperimentals = EntityCategoryFilterDown(M28UnitInfo.refCategoryLandExperimental, tAvailableCombatUnits) end
                                                            if M28Utilities.IsTableEmpty(tFriendlyNearbyExperimentals) == false then
                                                                for iExp, oExp in tFriendlyNearbyExperimentals do
                                                                    if not(oExp == oUnit) and M28UnitInfo.GetUnitHealthAndShieldPercent(oUnit) >= 0.75 then
                                                                        iCurDist = M28Utilities.GetDistanceBetweenPositions(oExp:GetPosition(), oUnit:GetPosition())
                                                                        if iCurDist <= 60 and (iCurDist <= 30 or oUnit[M28UnitInfo.refiDFRange] >= 90 or (iCurDist <= 45 and oUnit[M28UnitInfo.refiDFRange] >= 60)) then
                                                                            iFriendlyExpFactor = iFriendlyExpFactor + 1
                                                                        elseif iCurDist <= 70 then
                                                                            iFriendlyExpFactor = iFriendlyExpFactor + 0.4
                                                                        end
                                                                    end
                                                                end
                                                            end
                                                            --Also increase by threat of outranged units
                                                            if not(iShorterRangeThreat) then
                                                                iShorterRangeThreat = 0
                                                                if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefLZThreatAllyMobileDFByRange]) == false then
                                                                    for iRange, iThreat in tLZTeamData[M28Map.subrefLZThreatAllyMobileDFByRange] do
                                                                        if iRange < 60 then
                                                                            iShorterRangeThreat = iShorterRangeThreat+ iThreat
                                                                        else
                                                                            break
                                                                        end
                                                                    end
                                                                end
                                                            end
                                                            iMassThresholdForNegligibleThreat = iMassThresholdForNegligibleThreat * iFriendlyExpFactor + math.min(5000, iShorterRangeThreat * 0.4)
                                                            if bDebugMessages == true then LOG(sFunctionRef..': Assing if enemy has negligible threat, iFriendlyExpFactor='..iFriendlyExpFactor..'; iMassThresholdForNegligibleThreat='..iMassThresholdForNegligibleThreat..'; iShorterRangeThreat='..(iShorterRangeThreat or 'nil')) end
                                                            --_________________________________________________________________HaveSignificantEnemyThreatWithinRange(tLZData, tLZTeamData, iPlateau, iTeam, iSearchDistance,                     tStartPoint,        iEnemyMassTotalThreshold,           iOptionalSearchCategory,                                                                                                                                                                                                                             tOptionalAdditionalUnits,           bOnlyIncludeDFUnits, bIncludeEnemyCombatRange, iOptionalSpeedThreshold,                    iOptionalMinEnemyMassRequiredUnlessInRange)
                                                            bFiringAtNegligibleThreatInLRExperimentalRange = not(M28Conditions.HaveSignificantEnemyThreatWithinRange(tLZData, tLZTeamData, iPlateau, iTeam, oUnit[M28UnitInfo.refiDFRange] - 0.5, oUnit:GetPosition(), iMassThresholdForNegligibleThreat, M28UnitInfo.refCategoryLandCombat * categories.TECH3 + M28UnitInfo.refCategoryLandExperimental + M28UnitInfo.refCategoryT2PlusPD + M28UnitInfo.refCategoryFixedT2Arti + M28UnitInfo.refCategoryNavalSurface - categories.TECH1 + categories.COMMAND, tUnitsNearFatboyInFurtherAwayZones, nil,                   nil,                        oUnit:GetBlueprint().Physics.MaxSpeed, math.min(150, 0.05 * (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)))))
                                                        end
                                                        if bDebugMessages == true then LOG(sFunctionRef..': bFiringAtNegligibleThreatInLRExperimentalRange='..tostring(bFiringAtNegligibleThreatInLRExperimentalRange)..'; Time since we last fired weapon='..(GetGameTimeSeconds() - (oUnit[M28UnitInfo.refiLastWeaponEvent] or 0))..'; Have significant enemy threat within range='..tostring(M28Conditions.HaveSignificantEnemyThreatWithinRange(tLZData, tLZTeamData, iPlateau, iTeam, oUnit[M28UnitInfo.refiDFRange] - 0.5, oUnit:GetPosition(), iMassThresholdForNegligibleThreat, M28UnitInfo.refCategoryLandCombat * categories.TECH3 + M28UnitInfo.refCategoryLandExperimental + M28UnitInfo.refCategoryT2PlusPD + M28UnitInfo.refCategoryFixedT2Arti + M28UnitInfo.refCategoryNavalSurface - categories.TECH1 + categories.COMMAND, tUnitsNearFatboyInFurtherAwayZones, nil,                   nil,                        oUnit:GetBlueprint().Physics.MaxSpeed, math.min(150, 0.05 * (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)))))..'; tLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass]='..tLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass]) end
                                                    end

                                                    --Are we in range of any enemy or cant kite?
                                                    --CloseToEnemyUnit(tStartPosition,      tUnitsToCheck,         iDistThreshold,             iTeam, bIncludeEnemyDFRange, iAltThresholdToDFRange, oUnitIfConsideringAngleAndLastShot, oOptionalFriendlyUnitToRecordClosestEnemy, iOptionalDistThresholdForStructure)                                                                                                                                                                                     CloseToEnemyUnit(tStartPosition,      tUnitsToCheck,                                        iDistThreshold,             iTeam, bIncludeEnemyDFRange, iAltThresholdToDFRange, oUnitIfConsideringAngleAndLastShot, oOptionalFriendlyUnitToRecordClosestEnemy, iOptionalDistThresholdForStructure)
                                                    if bDebugMessages == true then LOG(sFunctionRef..': About to check if we are about to be in range of the enemy and so want to do a kiting retreat, our DF range='..oUnit[M28UnitInfo.refiDFRange]..'; iEnemyBestDFRange='..iEnemyBestDFRange..'; Expected threshold for close to enemy='..math.min(oUnit[M28UnitInfo.refiDFRange], math.max(oUnit[M28UnitInfo.refiDFRange] - 3,  iEnemyBestDFRange + oUnit:GetBlueprint().Physics.MaxSpeed + 2))..'; bUseNormalLogic before fatboy adj='..tostring(bUseNormalLogic)..'; iVisibleLandCombatMassInFatboyRange='..(iVisibleLandCombatMassInFatboyRange or 'nil')..'; Dist to nearest enemy to friendly base='..M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oUnit:GetPosition())..'; DF Enemies within 7 of our range='..tostring(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], oUnit[M28UnitInfo.refiCombatRange] - 7, iTeam, false, nil, nil, oUnit, nil, false))..'; bFiringAtNegligibleThreatInLRExperimentalRange='..tostring(bFiringAtNegligibleThreatInLRExperimentalRange)) end
                                                    --Fatboy special logic if fatboy not in water - although default logic works fori t, want to do a more detailed check that looks into further away zones for nearby enemies
                                                    if (oUnit[M28UnitInfo.refiDFRange] or 0) >= 100 and not(bFiringAtNegligibleThreatInLRExperimentalRange) and oUnit[M28UnitInfo.refbCanKite] and (GetEnemyCombatThreatInAdjacentZones() >= 8000 or iVisibleLandCombatMassInFatboyRange >= 3000) then
                                                        --First make sure the fatboy is closer to enemy base than the closest friendly base is (otherwise we risk 'retreating' to a base that takes us closer to the enemy)
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Checking if fatboy is closer to enemy base than our closest friendly base, and significant visible mass, iVisibleLandCombatMassInFatboyRange='..iVisibleLandCombatMassInFatboyRange..'; Is table of nearby enemy t2 arti empty='..tostring(M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]))..'; Mod dist%='..tLZTeamData[M28Map.refiModDistancePercent]..'; Dist to oNearestEnemyToFriendlyBase='..M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oUnit:GetPosition()))
                                                            if M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) then LOG(sFunctionRef..'; [M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]='..oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])..'; Dist to this='..M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition())..'; Can see this unit='..tostring(M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck], false))) end
                                                        end
                                                        local oClosestEnemy
                                                        local iDistToClosestEnemy
                                                        if (iVisibleLandCombatMassInFatboyRange >= 6000 or M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]) or (tLZTeamData[M28Map.refiModDistancePercent] >= 0.1 and not(bFiringAtNegligibleThreatInLRExperimentalRange and GetEnemyCombatThreatInAdjacentZones() >= 8000)))
                                                                and oNearestEnemyToFriendlyBase and (M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oUnit:GetPosition()) < oUnit[M28UnitInfo.refiDFRange] - 10 or (iVisibleLandCombatMassInFatboyRange >= 12000 and M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()) < oUnit[M28UnitInfo.refiDFRange] - 4))
                                                                and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tLZTeamData[M28Map.reftClosestEnemyBase]) < M28Utilities.GetDistanceBetweenPositions(tLZTeamData[M28Map.reftClosestFriendlyBase], tLZTeamData[M28Map.reftClosestEnemyBase]) then
                                                            bUseNormalLogic = false
                                                        elseif GetEnemyCombatThreatInAdjacentZones() >= 18000 and M28Utilities.IsTableEmpty(M28Team.tTeamData[iTeam][M28Team.reftEnemyLandExperimentals]) == false and oUnit[M28UnitInfo.refiDFRange] then
                                                            if bDebugMessages == true then LOG(sFunctionRef..': Adjacent enemy threat high enough we want to check if there are any experimentals moving towarsd us that we have temporarily lost visual on') end
                                                            local iAngleToFatboy, iFacingDirection
                                                            for iExp, oExp in M28Team.tTeamData[iTeam][M28Team.reftEnemyLandExperimentals] do
                                                                if bDebugMessages == true and not(oExp.Dead) then LOG(sFunctionRef..': Considering oExp='..oExp.UnitId..M28UnitInfo.GetUnitLifetimeCount(oExp)..' with DFRange='..(oExp[M28UnitInfo.refiDFRange] or 0)..'; assigned to plateau '..(oExp[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1] or 'nil')..'; with health='..oExp:GetHealth()..'; Dist to fatboy='..M28Utilities.GetDistanceBetweenPositions(oExp[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], oUnit:GetPosition())..'; Speed='..M28UnitInfo.GetUnitSpeed(oExp)..'; Angle to fatboy='.. M28Utilities.GetAngleFromAToB(oExp[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], oUnit:GetPosition())..'; Facing direction='..M28UnitInfo.GetUnitFacingAngle(oExp)) end
                                                                if not(oExp.Dead) and oExp[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1] == iPlateau and (oExp[M28UnitInfo.refiDFRange] or 0) > 0 and oExp[M28UnitInfo.refiDFRange] <= 95 and oExp:GetHealth() >= 10000 then
                                                                    iCurDist = M28Utilities.GetDistanceBetweenPositions(oExp[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], oUnit:GetPosition())
                                                                    if iCurDist <= oUnit[M28UnitInfo.refiDFRange] and iCurDist <= (iDistToClosestEnemy or 1000) then
                                                                        --Is the unit well inside range or moving towards us?
                                                                        if iCurDist <= 90 then
                                                                            iDistToClosestEnemy = iCurDist
                                                                            oClosestEnemy = oExp
                                                                        elseif M28UnitInfo.GetUnitSpeed(oExp) >= 0.4 then
                                                                            iAngleToFatboy = M28Utilities.GetAngleFromAToB(oExp[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], oUnit:GetPosition())
                                                                            iFacingDirection =  M28UnitInfo.GetUnitFacingAngle(oExp)
                                                                            if M28Utilities.GetAngleDifference(iAngleToFatboy, iFacingDirection) <= 50 then
                                                                                oClosestEnemy = oExp
                                                                                iDistToClosestEnemy = iCurDist
                                                                            end
                                                                        end
                                                                    end
                                                                end
                                                            end
                                                            if oClosestEnemy then bUseNormalLogic = false end
                                                            if bDebugMessages == true then LOG(sFunctionRef..': Finished checking enemy land experimentals to see if any are getting near our fatboy, oClosestEnemy='..(oClosestEnemy.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oClosestEnemy) or 'nil')) end
                                                        end
                                                        if not(bUseNormalLogic) then
                                                            if oClosestEnemy and iDistToClosestEnemy then
                                                                --Already determined enemy to run from
                                                            elseif (iVisibleLandCombatMassInFatboyRange >= 8000 and M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], oUnit[M28UnitInfo.refiDFRange] - 6, iTeam, false, nil, oUnit, oUnit, oUnit[M28UnitInfo.refiDFRange] - 10, false)) or M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) then
                                                                if not(M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])) then
                                                                    oClosestEnemy = oNearestEnemyToFriendlyBase
                                                                    iDistToClosestEnemy = M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oUnit:GetPosition())
                                                                else
                                                                    local iDistToClosestToBaseEnemy = M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oUnit:GetPosition())
                                                                    local iDistToLastEnemyCheckEnemy = M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition())
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Deciding whether to go with closest enemy from last check, or nearest enemy to friendly base, iDistToClosestToBaseEnemy='..iDistToClosestToBaseEnemy..'; iDistToLastEnemyCheckEnemy='..iDistToLastEnemyCheckEnemy) end
                                                                    if iDistToLastEnemyCheckEnemy < iDistToClosestToBaseEnemy then
                                                                        iDistToClosestEnemy = iDistToLastEnemyCheckEnemy
                                                                        oClosestEnemy = oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]
                                                                    else
                                                                        iDistToClosestEnemy = iDistToClosestToBaseEnemy
                                                                        oClosestEnemy = oNearestEnemyToFriendlyBase
                                                                    end
                                                                end
                                                            else
                                                                oClosestEnemy = oNearestEnemyToFriendlyBase
                                                                iDistToClosestEnemy = M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oUnit:GetPosition())
                                                            end
                                                            if bDebugMessages == true then LOG(sFunctionRef..': iDistToClosestEnemy='..iDistToClosestEnemy..'; oClosestEnemy='..oClosestEnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oClosestEnemy)) end

                                                            --QUIET/LOUD - special logic where attack-move towards enemy instead of kiting if it isnt too close (due to fatboy being inaccurate when firing)
                                                            if (M28Utilities.bQuietModActive or M28Utilities.bLoudModActive) and iDistToClosestEnemy >= oUnit[M28UnitInfo.refiCombatRange] - 25 and (M28Utilities.IsTableEmpty(tLZTeamData[M28Map.reftoNearestDFEnemies]) or M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], oUnit[M28UnitInfo.refiCombatRange] - 7, iTeam, false, nil, nil, oUnit, nil, false)) then
                                                                if bDebugMessages == true then LOG(sFunctionRef..': QUIET/LOUD exception - attackmove as enemy in range but not too close') end
                                                                M28Orders.IssueTrackedAttackMove(oUnit, oClosestEnemy:GetPosition(), 3, false, 'FatbKtQT',false)
                                                            else
                                                                --Want to do kiting retreat towards nearest friendly base, or (if in a significantly different direction to the nearest enemy unit and mod dist is low
                                                                local tBaseRally
                                                                local iBackupDist = (oUnit:GetBlueprint().Physics.BackUpDistance or 0)
                                                                local bCanPathToBase = false
                                                                if iPlateau == NavUtils.GetLabel(M28Map.refPathingTypeHover, tLZTeamData[M28Map.reftClosestFriendlyBase]) then
                                                                    --Are we amphibious, or on the same island as the closest base?
                                                                    if EntityCategoryContains(M28UnitInfo.refCategoryAmphibious + categories.HOVER, oUnit.UnitId) or NavUtils.GetLabel(M28Map.refPathingTypeLand, oUnit:GetPosition()) == tLZData[M28Map.subrefLZIslandRef] then
                                                                        bCanPathToBase = true
                                                                    end
                                                                end

                                                                if bCanPathToBase then
                                                                    tBaseRally = {tLZTeamData[M28Map.reftClosestFriendlyBase][1], tLZTeamData[M28Map.reftClosestFriendlyBase][2], tLZTeamData[M28Map.reftClosestFriendlyBase][3]}
                                                                else
                                                                    tBaseRally = {tRallyPoint[1], tRallyPoint[2], tRallyPoint[3]}
                                                                end

                                                                local tFatboyRetreatLocation
                                                                local iCurDistToBackup = math.max(0, iBackupDist - 1)
                                                                if iBackupDist >= 3 then
                                                                    local iAngleToRally = M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tBaseRally)

                                                                    --Further check - consider angle to enemy unit nearest midpoint, and also angle to nearest enemy base
                                                                    local iAngleToRetreat
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Considering fatboy kiting retreat location, LZData mod dist%='.. tLZTeamData[M28Map.refiModDistancePercent]..'; iAngleToRally='..iAngleToRally..'; Angle to nearest enemy to midpoint='..M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])..'; Angle to nearest enemy base='..M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tLZTeamData[M28Map.reftClosestEnemyBase])..'; Dist to closest friendly base='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase])) end
                                                                    --if bDebugMessages == true then LOG(sFunctionRef..': Considering fatboy kiting retreat location, LZData mod dist%='.. tLZTeamData[M28Map.refiModDistancePercent]..'; iAngleToRally='..iAngleToRally..'; Angle to nearest enemy to midpoint='..M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])..'; Angle to nearest enemy base='..M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tLZTeamData[M28Map.reftClosestEnemyBase])..'; Dist to closest friendly base='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase]))
                                                                    local iAngleToNearestEnemy
                                                                    if oNearestEnemyToFriendlyBase then
                                                                        iAngleToNearestEnemy = M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oClosestEnemy:GetPosition())
                                                                    else
                                                                        iAngleToNearestEnemy = iAngleToRally - 180 --redundancy
                                                                    end
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Considering if want to go in opposite direction to nearest enemy, or to the rally, Angle dif between algoe to enemy and angle to rally='.. M28Utilities.GetAngleDifference(iAngleToNearestEnemy, iAngleToRally)..'; iDistToClosestEnemy='..iDistToClosestEnemy..'; Closest enemy DF range='..(oClosestEnemy[M28UnitInfo.refiDFRange] or 0)..'; ClosestEnemy='..oClosestEnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oClosestEnemy)) end
                                                                    local bRunFromNearestEnemy = false
                                                                    local iAngleToRunFromNearestEnemy = iAngleToNearestEnemy - 180
                                                                    local iAngleDifFromRunningFromEnemyAndRally = M28Utilities.GetAngleDifference(iAngleToRunFromNearestEnemy, iAngleToRally)
                                                                    local iAngleToNearestEnemyBase = M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tLZTeamData[M28Map.reftClosestEnemyBase])

                                                                    if tLZTeamData[M28Map.refiModDistancePercent] <= 0.4 and (M28Utilities.GetAngleDifference(iAngleToRally, iAngleToNearestEnemyBase) <= 115 or M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase]) <= 60) then
                                                                        --Moving towards the rally point isn't htat much of a dif from moving to the closest enemy or from moving to the closest enemy base, and our mod dist is already fairly low, so we may well be moving towards danger with the nearest base being overrun
                                                                        bRunFromNearestEnemy = true
                                                                    elseif iAngleDifFromRunningFromEnemyAndRally <= 10 then
                                                                        --Might as well run to the rally
                                                                    elseif (iVisibleLandCombatMassInFatboyRange >= 10000 and iAngleDifFromRunningFromEnemyAndRally <= 80) or (tLZTeamData[M28Map.refiModDistancePercent] <= 0.4 and iDistToClosestEnemy - (oClosestEnemy[M28UnitInfo.refiDFRange] or 0) <= 60 and iDistToClosestEnemy >= 30) then
                                                                        --Might as well run from nearest enemy as not that much dif to running to the nearest rally, but enough fo a difference that we may well turn around for a while trying to go to the rally
                                                                        bRunFromNearestEnemy = true
                                                                    end
                                                                    if bRunFromNearestEnemy then
                                                                        --Double check if we move 30 back we can path there
                                                                        local tFurtherBackupDist = M28Utilities.MoveInDirection(oUnit:GetPosition(), iAngleToRunFromNearestEnemy, 30, true, true, false)
                                                                        if M28Utilities.IsTableEmpty(tFurtherBackupDist) or not(NavUtils.GetTerrainLabel(M28Map.refPathingTypeHover, tFurtherBackupDist) == iPlateau) then
                                                                            bRunFromNearestEnemy = false
                                                                        end
                                                                    end
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Deciding whether to go to rally or away from nearest enemy, bRunFromNearestEnemy='..tostring(bRunFromNearestEnemy)..'; iAngleDifFromRunningFromEnemyAndRally='..iAngleDifFromRunningFromEnemyAndRally..'; iDistToClosestEnemy='..iDistToClosestEnemy..'; Dist until in range of them='..iDistToClosestEnemy - (oClosestEnemy[M28UnitInfo.refiDFRange] or 0) <= 60) end
                                                                    if bRunFromNearestEnemy then
                                                                        iAngleToRetreat = iAngleToRunFromNearestEnemy
                                                                    else
                                                                        iAngleToRetreat = iAngleToRally
                                                                    end



                                                                    while iCurDistToBackup >= 2 do
                                                                        tFatboyRetreatLocation = M28Utilities.MoveInDirection(oUnit:GetPosition(), iAngleToRetreat, iCurDistToBackup, true, true, false)
                                                                        if tFatboyRetreatLocation and NavUtils.GetTerrainLabel(M28Map.refPathingTypeHover,tFatboyRetreatLocation) == iPlateau then
                                                                            break
                                                                        else
                                                                            iCurDistToBackup = iCurDistToBackup - 2
                                                                        end
                                                                    end
                                                                    if iCurDistToBackup < 2 then
                                                                        tFatboyRetreatLocation = tBaseRally
                                                                    end
                                                                else --redundancy
                                                                    tFatboyRetreatLocation = tBaseRally
                                                                end

                                                                if bDebugMessages == true then LOG(sFunctionRef..': Giving kiting retreat order to fatboy, iCurDistToBackup='..iCurDistToBackup) end
                                                                oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                                ForkThread(BackupUnitTowardsRallyIfAvailable, oUnit, tFatboyRetreatLocation, iPlateau, 'FatbKit', true, nil, 60)
                                                                --M28Orders.IssueTrackedMove(oUnit, tFatboyRetreatLocation, math.min(math.max(1, iCurDistToBackup - 3), 8), false, 'FatbKit', false)

                                                            end
                                                        end
                                                    end
                                                    --Finished considering fatboy specific logic (if relevant), iwll now proceed with normal logic for all units (and fatboy if we didnt give it specific orders)
                                                    if bUseNormalLogic then
                                                        oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck] = false --will be replaced by making it nil if we do the closest unit check
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Is unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' a skirmisher='..tostring(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId))..'; Are we close to skirmisher enemies='..tostring(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tSkirmisherDFEnemies, oUnit[M28UnitInfo.refiDFRange], iTeam, false,                  nil,                    oUnit,                              oUnit                                   ,   math.min(oUnit[M28UnitInfo.refiDFRange], math.max(oUnit[M28UnitInfo.refiDFRange] - 3,  iEnemyBestDFRange + oUnit:GetBlueprint().Physics.MaxSpeed + 2)),     nil,                    nil,                                    nil,                            oUnit[M28UnitInfo.refiDFRange],         5))..'; oUnit:GetPosition() used for closetoenemycheck='..repru(oUnit:GetPosition())..'; iDFRangeOverrideForScenario1='..(iDFRangeOverrideForScenario1 or 'nil')..'; Line1Cond='..tostring(bFiringAtNegligibleThreatInLRExperimentalRange)..'; Line2Cond='..tostring((bEnemyHasNoDFUnits and (iAvailableCombatUnitThreat >= 1500 or M28Utilities.IsTableEmpty(tEnemyEngineers))))..'; Line3Cond='..tostring(not(oUnit[M28UnitInfo.refbCanKite]))..'; Line4Cond='..tostring(((EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId) or oUnit[M28UnitInfo.refbScoutCombatOverride]) and not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tSkirmisherDFEnemies, oUnit[M28UnitInfo.refiDFRange], iTeam, false,                  nil,                    oUnit,                              oUnit                                   ,   math.min(oUnit[M28UnitInfo.refiDFRange], math.max(oUnit[M28UnitInfo.refiDFRange] - 3,  iEnemyBestDFRange + oUnit:GetBlueprint().Physics.MaxSpeed + 2))))))..'; Line5Cond='..tostring(((not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId)) and not(oUnit[M28UnitInfo.refbScoutCombatOverride]) and (iAvailableCombatUnitThreat >= 1500 or M28Utilities.IsTableEmpty(tEnemyEngineers) or not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tEnemyEngineers, math.min(15, oUnit[M28UnitInfo.refiDFRange] - 4.5), iTeam, false, nil, nil))))))..'; Line6Cond (old, not updated yet)='..tostring((oUnit[M28UnitInfo.refiDFRange] > iEnemyBestDFRange or not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], oUnit[M28UnitInfo.refiDFRange] * 0.94, iTeam, false,                   nil,                    nil,                                oUnit                                       , math.min(oUnit[M28UnitInfo.refiDFRange] * 0.94, math.max(oUnit[M28UnitInfo.refiDFRange] * 0.94 - 4,  iEnemyBestDFRange + 4))))))..'; Line6ACond='..tostring((oUnit[M28UnitInfo.refiDFRange] > iEnemyBestDFRange and (not(oUnit[M28UnitInfo.refiLastWeaponEvent]) or not(oUnit[M28UnitInfo.refiTimeBetweenDFShots]) or GetGameTimeSeconds() - oUnit[M28UnitInfo.refiLastWeaponEvent] > oUnit[M28UnitInfo.refiTimeBetweenDFShots] + 2 or not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], math.min(oUnit[M28UnitInfo.refiDFRange] - 4.5, math.max((oUnit:GetBlueprint().Intel.VisionRadius or 20), (tLZTeamData[M28Map.refiRadarCoverage] or 0) - 25)), iTeam, false, nil, nil, oUnit, nil, false, false, nil)) or (not(M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])) or not(M28UnitInfo.CanSeeUnit(aiBrain, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck], false))))))..'; line6bCond='..tostring((oUnit[M28UnitInfo.refiDFRange] <= iEnemyBestDFRange and not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], 9,               iTeam, true,                   nil,                    nil,                                oUnit                                       , 6))))..'; Line7Cond='..tostring((iDFRangeOverrideForScenario1 and oUnit[M28UnitInfo.refiDFRange] <= iEnemyBestDFRange and not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], math.max(oUnit[M28UnitInfo.refiDFRange] * 0.94,6, iDFRangeOverrideForScenario1 - (oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 0)), iTeam, true,                   nil,                    nil,                                oUnit                                       , nil))))..'; bSuicideIntoFatboyOrACU='..tostring(bSuicideIntoFatboyOrACU or false)) end

                                                        if      bFiringAtNegligibleThreatInLRExperimentalRange or
                                                                (bEnemyHasNoDFUnits and (iAvailableCombatUnitThreat >= 1500 or M28Utilities.IsTableEmpty(tEnemyEngineers))) or
                                                                not(oUnit[M28UnitInfo.refbCanKite]) or --line3Cond
                                                                --                                                                                                                                                                               CloseToEnemyUnit(tStartPosition,      tUnitsToCheck,       iDistThreshold,              iTeam, bIncludeEnemyDFRange, iAltThresholdToDFRange, oUnitIfConsideringAngleAndLastShot, oOptionalFriendlyUnitToRecordClosestEnemy, iOptionalDistThresholdForStructure,                                                                                                                               bIncludeEnemyAntiNavyRange, bIncludeEnemyIndirectRangeIfNoDFRange, iIndirectDistThresholdOverride, iCheckEnemyDFRangeIfAtLeastThis, iDistIfEnemyDFRangeAtLeastSpecifiedAmount)
                                                                ((EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId) or oUnit[M28UnitInfo.refbScoutCombatOverride]) and not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tSkirmisherDFEnemies, oUnit[M28UnitInfo.refiDFRange], iTeam, false,                  nil,                    oUnit,                              oUnit                                   ,   math.min(oUnit[M28UnitInfo.refiDFRange], math.max(oUnit[M28UnitInfo.refiDFRange] - 3,  iEnemyBestDFRange + oUnit:GetBlueprint().Physics.MaxSpeed + 2)),     nil,                    nil,                                    nil,                            oUnit[M28UnitInfo.refiDFRange],         5)) and (not(tHiddenIFEnemies) or not(M28Conditions.CloseToIFUnit(oUnit, tHiddenIFEnemies, iTeam, 6)))) or --Line4Cond
                                                                --                                                                                                                                                                                                                                                                              CloseToEnemyUnit(tStartPosition,      tUnitsToCheck,                            iDistThreshold,               iTeam, bIncludeEnemyDFRange, iAltThresholdToDFRange, oUnitIfConsideringAngleAndLastShot, oOptionalFriendlyUnitToRecordClosestEnemy, iOptionalDistThresholdForStructure, bIncludeEnemyAntiNavyRange, bIncludeEnemyIndirectRangeIfNoDFRange, iIndirectDistThresholdOverride, iCheckEnemyDFRangeIfAtLeastThis, iDistIfEnemyDFRangeAtLeastSpecifiedAmount)
                                                                ((not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId)) and not(oUnit[M28UnitInfo.refbScoutCombatOverride]) and (iAvailableCombatUnitThreat >= 1500 or M28Utilities.IsTableEmpty(tEnemyEngineers) or not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tEnemyEngineers, math.min(15, oUnit[M28UnitInfo.refiDFRange] - 4.5), iTeam, false,                    nil,                    nil,                            nil,                                            nil,                                nil,                    nil,                                        nil,                            oUnit[M28UnitInfo.refiDFRange], 5))) and --line5Cond
                                                                        --Closet to enemy check for the immediate row above - if this unit is outranged by best enemy unit, but is trying to attack the closest enemy unit (that it outranges) then adjust the close to enemy unit check to include enemy range
                                                                        ((oUnit[M28UnitInfo.refiDFRange] > iEnemyBestDFRange and (not(oUnit[M28UnitInfo.refiLastWeaponEvent]) or not(oUnit[M28UnitInfo.refiTimeBetweenDFShots]) or GetGameTimeSeconds() - oUnit[M28UnitInfo.refiLastWeaponEvent] > oUnit[M28UnitInfo.refiTimeBetweenDFShots] + 2 or not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], math.min(oUnit[M28UnitInfo.refiDFRange] - 4.5, math.max((oUnit:GetBlueprint().Intel.VisionRadius or 20), (tLZTeamData[M28Map.refiRadarCoverage] or 0) - 25)), iTeam, false, nil, nil, oUnit, nil, false, false, nil)) or (not(M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])) or not(M28UnitInfo.CanSeeUnit(aiBrain, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck], false))))) --line6Acond
                                                                                --                                                                            CloseToEnemyUnit(tStartPosition,      tUnitsToCheck,                            iDistThreshold, iTeam, bIncludeEnemyDFRange, iAltThresholdToDFRange, oUnitIfConsideringAngleAndLastShot, oOptionalFriendlyUnitToRecordClosestEnemy, iOptionalDistThresholdForStructure,                                                                                                             bIncludeEnemyAntiNavyRange, bIncludeEnemyIndirectRangeIfNoDFRange, iIndirectDistThresholdOverride, iCheckEnemyDFRangeIfAtLeastThis, iDistIfEnemyDFRangeAtLeastSpecifiedAmount)
                                                                                or (oUnit[M28UnitInfo.refiDFRange] <= iEnemyBestDFRange and not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], 9,               iTeam, true,                   nil,                    nil,                                oUnit                                       , 6)))))) --line 6BCond; tried with 4 dist for structure but wasnt enough to stop units going in range
                                                                --NOTE: line 6 condition above does a close to enemy check if we outrange enemy best range; so only consider below if we dont outrange enemy best DF range, for performance reasons
                                                                --                                                                                                              CloseToEnemyUnit(tStartPosition, tUnitsToCheck,                                 iDistThreshold,                                                                                                                                                              iTeam, bIncludeEnemyDFRange, iAltThresholdToDFRange, oUnitIfConsideringAngleAndLastShot, oOptionalFriendlyUnitToRecordClosestEnemy, iOptionalDistThresholdForStructure, bIncludeEnemyAntiNavyRange, bIncludeEnemyIndirectRangeIfNoDFRange, iIndirectDistThresholdOverride, iCheckEnemyDFRangeIfAtLeastThis, iDistIfEnemyDFRangeAtLeastSpecifiedAmount)
                                                                or (iDFRangeOverrideForScenario1 and oUnit[M28UnitInfo.refiDFRange] <= iEnemyBestDFRange and not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], math.max(oUnit[M28UnitInfo.refiDFRange] - oUnit[M28UnitInfo.refiDFRange],6, iDFRangeOverrideForScenario1 - (oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 0)), iTeam, true,                   nil,                    nil,                                oUnit                                       , nil))) then


                                                            if bDebugMessages == true then
                                                                LOG(sFunctionRef..': Not in range of enemy yet or we cant kite, and we outrange enemy; bFiringAtNegligibleThreatInLRExperimentalRange='..tostring(bFiringAtNegligibleThreatInLRExperimentalRange)..'; bEnemyHasNoDFUnits='..tostring(bEnemyHasNoDFUnits)..'; oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; DF range='..oUnit[M28UnitInfo.refiDFRange]..'; oNearestEnemyToFriendlyBase='..oNearestEnemyToFriendlyBase.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase)..'; oNearestEnemyToFriendlyBase DF range='..(oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 'nil')..'; Distance to the nearest enemy to midpoint='..M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], oUnit:GetPosition())..'; Enemy unit actual position='..repru(oNearestEnemyToFriendlyBase:GetPosition())..'; Enemy last recorded position='..repru(oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])..'; Our unit position='..repru(oUnit:GetPosition())..'; LZ midpoint position='..repru(tLZData[M28Map.subrefMidpoint])..'; Is closest enemy unit from last check valid='..tostring(M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]))..'; Closeest unit from last check='..(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) or 'nil')..'; Do we have a Sera sniperbot='..tostring(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher * categories.SERAPHIM, oUnit.UnitId))..'; bNearestEnemyNeedsManualAttack='..tostring(bNearestEnemyNeedsManualAttack))
                                                                if M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) then
                                                                    LOG(sFunctionRef..': Distance to the closest enemy from check='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition())..'; Is unit visible='..tostring(M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]))..'; Is unit T1 mobile land='..tostring(EntityCategoryContains(M28UnitInfo.refCategoryMobileLand * categories.TECH1 - categories.COMMAND, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId)))
                                                                end
                                                            end

                                                            --Sniperbot where enemy has mobile arti, and we lack shield coverage and our shot is blocked - retreat instead of attacking
                                                            if M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoMobileArtiRecentlyRanFrom]) then
                                                                local bRecordedAlready = false
                                                                if M28Utilities.IsTableEmpty(tSkirmisherEnemyT3MobileArti) == false then
                                                                    for iMobileArti, oMobileArti in tSkirmisherEnemyT3MobileArti do
                                                                        if oMobileArti == oUnit[M28UnitInfo.refoMobileArtiRecentlyRanFrom] then bRecordedAlready = true break end
                                                                    end
                                                                end
                                                                if not(bRecordedAlready) then table.insert(tSkirmisherEnemyT3MobileArti, oUnit[M28UnitInfo.refoMobileArtiRecentlyRanFrom]) end
                                                            end
                                                            if M28Utilities.IsTableEmpty(tSkirmisherEnemyT3MobileArti) == false and EntityCategoryContains(M28UnitInfo.refCategorySniperBot + M28UnitInfo.refCategoryAbsolver - categories.EXPERIMENTAL, oUnit.UnitId) and (not(M28UnitInfo.IsUnitValid(oUnit[refoAssignedMobileShield])) or M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oUnit[refoAssignedMobileShield]:GetPosition()) >= 12) then
                                                                --Check we are close manually (as dont want to override refoClosestEnemyFromLastCloseToEnemyUnitCheck, and want to check if either shot is blocked or the arti is the closest enemy unit)
                                                                local oClosestEnemyMobileArti
                                                                local iClosestEnemyMobileArtiDist = 1000
                                                                local iMobileArtiAlmostWithinRange = 0

                                                                for iMobileArti, oMobileArti in tSkirmisherEnemyT3MobileArti do
                                                                    if oMobileArti[M28UnitInfo.refiCombatRange] > oUnit[M28UnitInfo.refiCombatRange] then
                                                                        iCurDist = M28Utilities.GetDistanceBetweenPositions(oMobileArti:GetPosition(), oUnit:GetPosition()) - oMobileArti[M28UnitInfo.refiCombatRange]
                                                                        if iCurDist < iClosestEnemyMobileArtiDist then
                                                                            iClosestEnemyMobileArtiDist = iCurDist
                                                                            oClosestEnemyMobileArti = oMobileArti
                                                                        end
                                                                        if iCurDist <= 40 then iMobileArtiAlmostWithinRange = iMobileArtiAlmostWithinRange + 1 end
                                                                    end
                                                                end
                                                                --If our shot is blocked or enemy has 4+ nearby mobile arti then consider retreating
                                                                if bDebugMessages == true then LOG(sFunctionRef..': oClosestEnemyMobileArti='..(oClosestEnemyMobileArti.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oClosestEnemyMobileArti) or 'nil')..'; Combat range='..(oClosestEnemyMobileArti[M28UnitInfo.refiCombatRange] or 'nil')..'; iClosestEnemyMobileArtiDist after reducing for combat range='..iClosestEnemyMobileArtiDist..'; iMobileArtiAlmostWithinRange='..iMobileArtiAlmostWithinRange)
                                                                    if oClosestEnemyMobileArti then LOG(sFunctionRef..': Is shot blocked to nearest mobile arti='..tostring(M28Logic.IsShotBlocked(oUnit, oClosestEnemyMobileArti))) end
                                                                end
                                                                --Did 12 dist threshold but due to high firing randomness were still sometimes dying to mobile arti
                                                                if oClosestEnemyMobileArti and iClosestEnemyMobileArtiDist < 20 and (iMobileArtiAlmostWithinRange >= 4 or M28Logic.IsShotBlocked(oUnit, oClosestEnemyMobileArti)) then --within 12 of being in range of their mobile arti
                                                                    --Do we have friendly T2 arti firing at their arti/in range of it? if so then attack with sniperbots still if our sniperbots will be ready to fire soon
                                                                    local bHaveFriendlyT2Arti
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Will consider if enemy t3 arti in range of friendly t2 arti, Time since refiTimeOurT2ArtiLastFired='..GetGameTimeSeconds() - (tLZTeamData[M28Map.refiTimeOurT2ArtiLastFired] or 0)..'; Time since oUnit fired='..GetGameTimeSeconds() - (oUnit[M28UnitInfo.refiLastWeaponEvent] or 0)..'; refiTimeBetweenDFShots='..(oUnit[M28UnitInfo.refiTimeBetweenDFShots] or 0)) end
                                                                    if tLZTeamData[M28Map.refiTimeOurT2ArtiLastFired] and GetGameTimeSeconds() - tLZTeamData[M28Map.refiTimeOurT2ArtiLastFired] <= 30 and (not(oUnit[M28UnitInfo.refiLastWeaponEvent]) or GetGameTimeSeconds() - oUnit[M28UnitInfo.refiLastWeaponEvent] + 2 >= (oUnit[M28UnitInfo.refiTimeBetweenDFShots] or 3)) then
                                                                        if not(tFriendlyT2Arti) then tFriendlyT2Arti = EntityCategoryFilterDown(M28UnitInfo.refCategoryFixedT2Arti, tLZTeamData[M28Map.subreftoLZOrWZAlliedUnits]) end
                                                                        if bDebugMessages == true then LOG(sFunctionRef..': is tFriendlyT2Arti empty='..tostring(M28Utilities.IsTableEmpty(tFriendlyT2Arti))) end
                                                                        if M28Utilities.IsTableEmpty(tFriendlyT2Arti) == false then
                                                                            for iT2Arti, oT2Arti in  tFriendlyT2Arti do
                                                                                if bDebugMessages == true then LOG(sFunctionRef..': Dist between oT2Arti='..oT2Arti.UnitId..M28UnitInfo.GetUnitLifetimeCount(oT2Arti)..' and oClosestEnemyMobileArti='..oClosestEnemyMobileArti.UnitId..M28UnitInfo.GetUnitLifetimeCount(oClosestEnemyMobileArti)..'='..M28Utilities.GetDistanceBetweenPositions(oT2Arti:GetPosition(), oClosestEnemyMobileArti:GetPosition())) end
                                                                                if oT2Arti:GetFractionComplete() >= 1 and M28Utilities.GetDistanceBetweenPositions(oT2Arti:GetPosition(), oClosestEnemyMobileArti:GetPosition()) <= oT2Arti[M28UnitInfo.refiIndirectRange] then
                                                                                    bHaveFriendlyT2Arti = true
                                                                                    break
                                                                                end
                                                                            end
                                                                        end
                                                                    end
                                                                    if not(bHaveFriendlyT2Arti) then
                                                                        bUseNormalLogic = false
                                                                        local tRetreatLocationToUse
                                                                        local iAngleToNearestEnemy = M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oClosestEnemyMobileArti:GetPosition())
                                                                        local iAngleToRally = M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tAmphibiousRallyPoint)
                                                                        if M28Utilities.GetAngleDifference(iAngleToNearestEnemy, iAngleToRally) <= 65 then
                                                                            local tPotentialRetreatLocation = M28Utilities.MoveInDirection(oUnit:GetPosition(), iAngleToNearestEnemy - 180, 15, true, nil, M28Map.bIsCampaignMap)
                                                                            if M28Utilities.IsTableEmpty(tPotentialRetreatLocation) == false and NavUtils.GetLabel(M28Map.refPathingTypeHover, tPotentialRetreatLocation) == iPlateau then
                                                                                tRetreatLocationToUse = {tPotentialRetreatLocation[1], tPotentialRetreatLocation[2], tPotentialRetreatLocation[3]}
                                                                            end
                                                                        end
                                                                        if not(tRetreatLocationToUse) then
                                                                            --Enemy has DF units and they are already in our range so retreat
                                                                            if EntityCategoryContains(M28UnitInfo.refCategoryAllAmphibiousAndNavy, oUnit.UnitId) then
                                                                                tRetreatLocationToUse = {tAmphibiousRallyPoint[1], tAmphibiousRallyPoint[2], tAmphibiousRallyPoint[3]}
                                                                            else
                                                                                tRetreatLocationToUse = {tRallyPoint[1], tRallyPoint[2], tRallyPoint[3]}
                                                                            end
                                                                        end
                                                                        oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                                        oUnit[M28UnitInfo.refoMobileArtiRecentlyRanFrom] = oClosestEnemyMobileArti
                                                                        M28Orders.IssueTrackedMove(oUnit, tRetreatLocationToUse, 6, false, 'MobArRetr'..iLandZone)
                                                                    end
                                                                end
                                                            end


                                                            --Megalith - consider moving backwards if enemy in range and we outrange enemy
                                                            if not(bFiringAtNegligibleThreatInLRExperimentalRange) and not(oUnit[M28UnitInfo.refbCanKite]) and EntityCategoryContains(M28UnitInfo.refCategoryMegalith, oUnit.UnitId) and bUseNormalLogic then
                                                                if bDebugMessages == true then LOG(sFunctionRef..': Considering moving backwards for megalith, iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat..'; Enemy threat in adj zones='..GetEnemyCombatThreatInAdjacentZones()..'; Is closest enemy from last close to enemy check valid='..tostring(M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]))..'; Are we close to nearby enemy DF units='..tostring(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], (oUnit[M28UnitInfo.refiDFRange] or 0) - 1, iTeam, false, nil, nil, oUnit))..';  oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]='..( oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount( oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) or 'nil')) end
                                                                if iAvailableCombatUnitThreat < GetEnemyCombatThreatInAdjacentZones() * 8 and ((not(M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])) and M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], (oUnit[M28UnitInfo.refiDFRange] or 0) - 1, iTeam, false, nil, nil, oUnit)) or (M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]))) and EntityCategoryContains(categories.TECH3 + categories.EXPERIMENTAL - M28UnitInfo.refCategoryStructure, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId) then
                                                                    local iDistToNearestEnemy = M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition())
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Deciding if we want to do kiting retreat with megalith, iDistToNearestEnemy='..iDistToNearestEnemy) end
                                                                    --If 3 inside our range, or just inside our range but enemy is moving towards us, then consider kiting
                                                                    if iDistToNearestEnemy < oUnit[M28UnitInfo.refiDFRange] - 3 or (iDistToNearestEnemy < oUnit[M28UnitInfo.refiDFRange] and oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:IsUnitState('Moving') and M28Utilities.GetAngleDifference(M28Utilities.GetAngleFromAToB(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()), M28UnitInfo.GetUnitFacingAngle(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])) <= 45) then
                                                                        --Are we in range of the enemy? If so then stop microing back in case it risks hurting our DPS, and so we can focus down the lowest health enemy experimental; exception if no enemy exps, in which case retreating might help us get closer to friendly units
                                                                        --Have put a weapon event <=6s to try and cover the scenario where megalith is trying to retreat back but all the enemy units have gotten bheind it and it ends up unable to fire (havent actually seen in practice, so is a preemptive change)
                                                                        if iDistToNearestEnemy >= (oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] or 0) or (EntityCategoryContains(categories.TECH3, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId) and GetGameTimeSeconds() - (oUnit[M28UnitInfo.refiLastWeaponEvent] or 0) <= 6 and (M28Utilities.IsTableEmpty(tLZTeamData[M28Map.reftoNearestDFEnemies]) or M28Utilities.IsTableEmpty(EntityCategoryFilterDown(categories.EXPERIMENTAL, tLZTeamData[M28Map.reftoNearestDFEnemies])))) then
                                                                            if bDebugMessages == true then LOG(sFunctionRef..': Want to do megalith retreat micro for unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)) end
                                                                            if M28Micro.MegalithRetreatMicro(oUnit, tAmphibiousRallyPoint, tLZTeamData[M28Map.reftClosestFriendlyBase], oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) then
                                                                                bUseNormalLogic = false
                                                                            end
                                                                        end
                                                                    end
                                                                end
                                                                --Also kiting retreat even if nearest enemy unit is say a T2 PD (instead of mobile t3+ unit) if overall enemy threat is high, and enemy threat within our range is high, to avoid scenario where e.g. an enemy GC is approaching our megalith but it doesnt try and kite because the enemy T2 PD is slightly closer to being in range, and we have been firing recently
                                                                if bUseNormalLogic and iAvailableCombatUnitThreat < GetEnemyCombatThreatInAdjacentZones() * 2 and oUnit[M28UnitInfo.refiDFRange] and M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) then
                                                                    local iDistToClosestUnit = M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition())
                                                                    if iDistToClosestUnit < oUnit[M28UnitInfo.refiDFRange] - 5 and iDistToClosestUnit > (oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] or 0) + 1 and GetGameTimeSeconds() - (oUnit[M28UnitInfo.refiLastWeaponEvent] or 0) <= 5 then
                                                                        local tNearbyEnemiesInOurRange = oUnit:GetAIBrain():GetUnitsAroundPoint(categories.DIRECTFIRE + categories.INDIRECTFIRE, oUnit:GetPosition(), oUnit[M28UnitInfo.refiDFRange] - 2, 'Enemy')
                                                                        if bDebugMessages == true then LOG(sFunctionRef..': Threat of DF and IF units in megalith range='..M28UnitInfo.GetCombatThreatRating(tNearbyEnemiesInOurRange, true, false)) end
                                                                        if M28UnitInfo.GetCombatThreatRating(tNearbyEnemiesInOurRange, true, false) >= 5000 then
                                                                            if bDebugMessages == true then LOG(sFunctionRef..': Will try and retreat megalith with micro unless we are almost in range of a significant enemy force') end
                                                                            local toEnemiesAlmostInRange = {}
                                                                            local iClosestEnemyDist = 10000
                                                                            local oClosestEnemyToMegalith
                                                                            for iEnemy, oEnemy in tNearbyEnemiesInOurRange do
                                                                                if (oEnemy[M28UnitInfo.refiCombatRange] or 0) > 0 then
                                                                                    iCurDist = M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), oUnit:GetPosition())
                                                                                    if iCurDist < oEnemy[M28UnitInfo.refiCombatRange] + 3 then
                                                                                        table.insert(toEnemiesAlmostInRange, oEnemy)
                                                                                        if iCurDist < iClosestEnemyDist then
                                                                                            iClosestEnemyDist = iCurDist
                                                                                            oClosestEnemyToMegalith = oEnemy
                                                                                        end
                                                                                    end
                                                                                end
                                                                            end
                                                                            if bDebugMessages == true then LOG(sFunctionRef..': Mass cost of enemies almost in range='..M28UnitInfo.GetMassCostOfUnits(toEnemiesAlmostInRange, true)) end
                                                                            if M28Utilities.IsTableEmpty(toEnemiesAlmostInRange) or M28UnitInfo.GetMassCostOfUnits(toEnemiesAlmostInRange, true) < 10000 then
                                                                                if M28Micro.MegalithRetreatMicro(oUnit, tAmphibiousRallyPoint, tLZTeamData[M28Map.reftClosestFriendlyBase], oClosestEnemyToMegalith) then
                                                                                    bUseNormalLogic = false
                                                                                end
                                                                            else
                                                                                --To be safe will check for manual attack - in theory below code would already do this, but as we know there's 10k+ threat want to make sure by doing here
                                                                                local oTargetToManuallyAttack, bMoveNotManualAttack = GetManualAttackTargetIfWantManualAttack(oUnit)
                                                                                if bDebugMessages == true then LOG(sFunctionRef..': Mega kiting manual attack oTargetToManuallyAttack='..(oTargetToManuallyAttack.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oTargetToManuallyAttack) or 'nil')) end
                                                                                if oTargetToManuallyAttack then
                                                                                    if bMoveNotManualAttack then M28Orders.IssueTrackedMove(oUnit, oTargetToManuallyAttack:GetPosition(), 2, false, 'MegaManM', false)
                                                                                    else
                                                                                        DoManualAttack(oUnit, oTargetToManuallyAttack, 'MegaManA')
                                                                                    end
                                                                                    bUseNormalLogic = false
                                                                                end
                                                                            end
                                                                        end
                                                                    end
                                                                end
                                                                if bDebugMessages == true then LOG(sFunctionRef..': Finished checking if we should do kiting retreat with megalith, iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat..'; Enemy combat threat='..GetEnemyCombatThreatInAdjacentZones()..'; Is closest enemy from last close to enemy check valid='..tostring(M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]))..'; bUseNormalLogic='..tostring(bUseNormalLogic)) end
                                                            end
                                                            if bUseNormalLogic then

                                                                --Non-kiting units (e.g. megalith) - consider manual attack if multiple potential targets
                                                                local oTargetToManuallyAttack, bMoveNotManualAttack
                                                                if bNearestEnemyNeedsManualAttack then --i.e. amphibious unit that is in a water zone, so wont get targeted normally
                                                                    oTargetToManuallyAttack = oNearestEnemyToFriendlyBase
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Want manual attack on nearest enemy') end
                                                                elseif not(oUnit[M28UnitInfo.refbCanKite]) then
                                                                    oTargetToManuallyAttack, bMoveNotManualAttack = GetManualAttackTargetIfWantManualAttack(oUnit)
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': We cant kite so checking if we want a target to manually attack, oTargetToManuallyAttack='..(oTargetToManuallyAttack.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oTargetToManuallyAttack) or 'nil')..'; bMoveNotManualAttack='..tostring(bMoveNotManualAttack)) end
                                                                end
                                                                --Combat scout specific - use manual attack order if enemy is almost in our range
                                                                if not(oTargetToManuallyAttack) and oUnit[M28UnitInfo.refbScoutCombatOverride] and M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition()) <= oUnit[M28UnitInfo.refiDFRange] + 3 then
                                                                    oTargetToManuallyAttack = oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]
                                                                    bMoveNotManualAttack = false
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': We are still near the nearest enemy unit, and we have a land scout, so will do a manual attack order to reduce risk of going in its range') end
                                                                end

                                                                --Not in range yet, so attack move to the nearest enemy (unless bFiringAtNegligibleThreatInLRExperimentalRange is true)
                                                                if oTargetToManuallyAttack then
                                                                    if bMoveNotManualAttack then
                                                                        M28Orders.IssueTrackedMove(oUnit, oTargetToManuallyAttack:GetPosition(), 2, false, 'NKManM', false)
                                                                    else
                                                                        --ythotha - attack move infront of ythotha
                                                                        DoManualAttack(oUnit, oTargetToManuallyAttack, 'NKManA')
                                                                    end
                                                                else
                                                                    --Skirmishers - if enemy is almost in range of us then consider an attack-move order slightly away from them; if they are inside our range and we have far more threat then instead consider a manual attack order
                                                                    if not(bFiringAtNegligibleThreatInLRExperimentalRange) and (EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId) or oUnit[M28UnitInfo.refbScoutCombatOverride]) and M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) then
                                                                        --If we lack land scout in this zone and lack good intel coverage then flag the skirmisher for a priority land scout
                                                                        if not(oUnit[M28UnitInfo.refbScoutCombatOverride]) and tLZTeamData[M28Map.refiRadarCoverage] < iIntelThresholdForPriorityScout then
                                                                            if M28Team.tTeamData[iTeam][M28Team.subrefbTeamHasOmniVision] then --redundancy
                                                                                tLZTeamData[M28Map.refbWantLandScout] = false
                                                                                tLZTeamData[M28Map.refiRadarCoverage] = 5000
                                                                            else
                                                                                tLZTeamData[M28Map.refbWantLandScout] = true
                                                                                ConsiderPriorityLandScoutFlag(oUnit)
                                                                            end
                                                                        end

                                                                        iSkirmisherDistToNearestEnemy = M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition())
                                                                        if bDebugMessages == true then LOG(sFunctionRef..': have got a skirmisher unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..', will check if close to the closest enemy unit, Dist to it='..iSkirmisherDistToNearestEnemy..'; Enemy unit range='..(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] or 'nil')..'; Our DF range='..(oUnit[M28UnitInfo.refiDFRange] or 'nil')..'; Dif between their facing and angle to us='..M28Utilities.GetAngleDifference(M28Utilities.GetAngleFromAToB(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()), M28UnitInfo.GetUnitFacingAngle(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]))..'; Their unit state='..M28UnitInfo.GetUnitState(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])..'; iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat..'; Nearby enemy combat threat='..GetEnemyCombatThreatInAdjacentZones()) end
                                                                        if ((oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiCombatRange] or 0) <= 7 and iSkirmisherDistToNearestEnemy >= (oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiCombatRange] or 0) + 7)
                                                                                or (iSkirmisherDistToNearestEnemy < (oUnit[M28UnitInfo.refiDFRange] or 0) and iSkirmisherDistToNearestEnemy > math.min((oUnit[M28UnitInfo.refiDFRange] or 0) - 3, (oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] or 0) + 10) and not(EntityCategoryContains(M28UnitInfo.refCategoryMobileLand * categories.TECH1 - categories.COMMAND, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId)) and M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and iAvailableCombatUnitThreat > GetEnemyCombatThreatInAdjacentZones() * 8) then
                                                                            M28Orders.IssueTrackedAttack(oUnit, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck], false, 'InRngEn', false)
                                                                            bUseNormalLogic = false
                                                                            if bDebugMessages == true then LOG(sFunctionRef..': Will issue an attack order on the target, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]='..oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])..'; Can see unit='..tostring(M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck], false))..'; Is oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck] valid='..tostring(M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]))) end

                                                                            --Angle dif - even at 30.9 angle dif we ended up getting too close, so changed to 32.5
                                                                        elseif iSkirmisherDistToNearestEnemy <= (oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] or 0) + 11 and (oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] or 0) >= (oUnit[M28UnitInfo.refiDFRange] or 0) - 11 and (oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:IsUnitState('Moving') or oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:IsUnitState('Attacking')) and (iSkirmisherDistToNearestEnemy <= (oUnit[M28UnitInfo.refiDFRange] or 0) - 1 and M28Utilities.GetAngleDifference(M28Utilities.GetAngleFromAToB(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()), M28UnitInfo.GetUnitFacingAngle(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])) <= 60 or M28Utilities.GetAngleDifference(M28Utilities.GetAngleFromAToB(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()), M28UnitInfo.GetUnitFacingAngle(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])) <= 32.5) then
                                                                            --move slightly in the rally point direction
                                                                            if bDebugMessages == true then LOG(sFunctionRef..': Want to consider retreating slightly as nearest enemy is getting close to being in range and is facing towards us, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]='..(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) or 'nil')..' with range ='..(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] or 'nil')..' and dist '..(iSkirmisherDistToNearestEnemy or 'nil')..'; our skirmisher range='..(oUnit[M28UnitInfo.refiDFRange] or 'nil')..'; Dif between closest unit facing direction and angle to us='..(M28Utilities.GetAngleDifference(M28Utilities.GetAngleFromAToB(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()), M28UnitInfo.GetUnitFacingAngle(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])) or 'nil')) end
                                                                            bUseNormalLogic = false
                                                                            --tried 1.5 first, then 3; 3 ended up causing the units to stay too far away so would fire much less, 1.5 means they often do a mini-turn
                                                                            oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                                            M28Orders.IssueTrackedMove(oUnit, M28Utilities.MoveInDirection(oUnit:GetPosition(), M28Utilities.GetAngleFromAToB(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()), 2, true, false, false), 1, false, 'KStpM'..iLandZone)
                                                                            --queue up attack-move after this in case we switch zones and end up idling for a while
                                                                            M28Orders.IssueTrackedAggressiveMove(oUnit, M28Utilities.MoveInDirection(oUnit:GetPosition(), M28Utilities.GetAngleFromAToB(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()), 5, true, false, false), 1, true, 'KStpM'..iLandZone)
                                                                        end
                                                                    end
                                                                    --Attackmove (unless we have far more threat in this zone and arent a megalith); note that oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck] is false if we havent done a close to check yet
                                                                    if bUseNormalLogic then
                                                                        if bDebugMessages == true then LOG(sFunctionRef..': Will attack move unless we have significantly more threat, bFiringAtNegligibleThreatInLRExperimentalRange='..tostring(bFiringAtNegligibleThreatInLRExperimentalRange)..'; bMoveToStopPDConstruction='..tostring(bMoveToStopPDConstruction)..'; iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat..'; GetEnemyCombatThreatInAdjacentZones='..GetEnemyCombatThreatInAdjacentZones()..'; DF range='..(oUnit[M28UnitInfo.refiDFRange] or 'nil')..'; oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]='..(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) or 'nil')..'; iVisibleLandCombatMassInFatboyRange='..(iVisibleLandCombatMassInFatboyRange or 'nil')..'; (oUnit[M28UnitInfo.refiDFMinRange]='..(oUnit[M28UnitInfo.refiDFMinRange] or 0)..'; tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal]='..tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal]..'; oUnit[M28UnitInfo.refiDFRange]='..(oUnit[M28UnitInfo.refiDFRange] or 'nil')..'; Is unit a fatboy='..tostring(EntityCategoryContains(M28UnitInfo.refCategoryFatboy, oUnit.UnitId))..'; Ignore due to being stuck='..tostring(IgnoreOrderDueToStuckUnit(oUnit) or false)..'; Is unit a skirmisher='..tostring(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher, oUnit.UnitId))..'; Is available threat more tahn 4x enemy='..tostring(iAvailableCombatUnitThreat > GetEnemyCombatThreatInAdjacentZones() * 4)..'; Main condition requirements='..tostring((iAvailableCombatUnitThreat > 1000 and iAvailableCombatUnitThreat > GetEnemyCombatThreatInAdjacentZones() * 4 and (not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId)) or (iAvailableCombatUnitThreat > GetEnemyCombatThreatInAdjacentZones() * 20 and (not(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) or EntityCategoryContains(M28UnitInfo.refCategoryLandScout, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId) and not(oUnit[M28UnitInfo.refbScoutCombatOverride]))))))..'; Sub2 condition='..tostring((EntityCategoryContains(categories.EXPERIMENTAL, oUnit.UnitId) and EntityCategoryContains(categories.TECH1 + categories.TECH2, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId) and M28UnitInfo.GetCombatThreatRating(oUnit:GetAIBrain():GetUnitsAroundPoint(M28UnitInfo.refCategoryMobileLand + M28UnitInfo.refCategoryStructure, oUnit:GetPosition(), oUnit[M28UnitInfo.refiDFRange], 'Enemy'), true, true) <= 2000))..'; Sub3 condition='..tostring((M28Utilities.IsTableEmpty(tLZTeamData[M28Map.reftoNearestDFEnemies]) or not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], oUnit[M28UnitInfo.refiDFRange] + 4, iTeam, false,               nil,                    nil,                                  oUnit,                              math.min(oUnit[M28UnitInfo.refiDFRange], math.max(oUnit[M28UnitInfo.refiDFRange] - 3,  iEnemyBestDFRange + oUnit:GetBlueprint().Physics.MaxSpeed + 5))))))..'; Dist to nearest enemy='..M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oUnit:GetPosition())) end
                                                                        if bFiringAtNegligibleThreatInLRExperimentalRange or
                                                                                (oUnit[M28UnitInfo.refiDFRange] <= 120 and (oUnit[M28UnitInfo.refiDFMinRange] or 0) <= 30 and
                                                                                        (bMoveToStopPDConstruction or
                                                                                                --Fatboy - if negligible threat in its range then consider moving (however for QUIET+LOUD be less likely to move due to issue with weapon cycling)
                                                                                                ((oUnit[M28UnitInfo.refiDFRange] or 0) >= 90 and EntityCategoryContains(M28UnitInfo.refCategoryFatboy, oUnit.UnitId) and iVisibleLandCombatMassInFatboyRange <= 2000 and tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal] <= 4000 and (M28Utilities.bFAFActive or M28Utilities.bSteamActive or not(oNearestEnemyToFriendlyBase) or M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oUnit:GetPosition()) > oUnit[M28UnitInfo.refiCombatRange] - 20)) or
                                                                                                --Main condition: Consider various sub conditions where we have more than 4 times the enemy threat in adjacent zones, and aren't dealing with a skirmisher unit (with rare exceptions):
                                                                                                (iAvailableCombatUnitThreat > 1000 and iAvailableCombatUnitThreat > GetEnemyCombatThreatInAdjacentZones() * 4 and (not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId)) or (iAvailableCombatUnitThreat > GetEnemyCombatThreatInAdjacentZones() * 20 and (not(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) or EntityCategoryContains(M28UnitInfo.refCategoryLandScout, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId) and not(oUnit[M28UnitInfo.refbScoutCombatOverride])))) and
                                                                                                        --Sub1 - shorter ranged units (since we have significantly more threat)
                                                                                                        (oUnit[M28UnitInfo.refiDFRange] or 0) < 64 or
                                                                                                        --Sub2 - Further negligible threat option for land experimentals such as megalith to ignore T1-T2 units
                                                                                                        (EntityCategoryContains(categories.EXPERIMENTAL, oUnit.UnitId) and EntityCategoryContains(categories.TECH1 + categories.TECH2, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId) and M28UnitInfo.GetCombatThreatRating(oUnit:GetAIBrain():GetUnitsAroundPoint(M28UnitInfo.refCategoryMobileLand + M28UnitInfo.refCategoryStructure, oUnit:GetPosition(), oUnit[M28UnitInfo.refiDFRange], 'Enemy'), true, true) <= 2000) or
                                                                                                        --Sub3 - Not close to an enemy unit
                                                                                                        --CloseToEnemyUnit(tStartPosition,      tUnitsToCheck,                                  iDistThreshold,             iTeam, bIncludeEnemyDFRange, iAltThresholdToDFRange, oUnitIfConsideringAngleAndLastShot, oOptionalFriendlyUnitToRecordClosestEnemy, iOptionalDistThresholdForStructure, bIncludeEnemyAntiNavyRange)
                                                                                                        (M28Utilities.IsTableEmpty(tLZTeamData[M28Map.reftoNearestDFEnemies]) or not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], oUnit[M28UnitInfo.refiDFRange] + 4, iTeam, false,               nil,                    nil,                                  oUnit,                              math.min(oUnit[M28UnitInfo.refiDFRange], math.max(oUnit[M28UnitInfo.refiDFRange] - 3,  iEnemyBestDFRange + oUnit:GetBlueprint().Physics.MaxSpeed + 5)))))
                                                                                                )
                                                                                        )
                                                                                )
                                                                        then
                                                                            if bDebugMessages == true then LOG(sFunctionRef..': Special case where want to move instead of attack move, bar exception if have land exp that is already close to the move target') end

                                                                            local oNearestEnemyToConsider = oNearestEnemyToFriendlyBase
                                                                            local iDistToUs
                                                                            local iClosestDistToUs
                                                                            if oNearestEnemyToConsider then
                                                                                iClosestDistToUs = M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToConsider:GetPosition(), oUnit:GetPosition())
                                                                            else
                                                                                iClosestDistToUs = 10000
                                                                            end
                                                                            if M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and not(oUnit == oNearestEnemyToConsider) then
                                                                                iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition())
                                                                                if bDebugMessages == true then LOG(sFunctionRef..': Considering if we should switch nearestenemytoconsider to refoClosestEnemyFromLastCloseToEnemyUnitCheck, iCurDist='..iCurDist..'; iClosestDistToUs='..iClosestDistToUs) end
                                                                                if iCurDist < iClosestDistToUs then
                                                                                    iClosestDistToUs = iCurDist
                                                                                    oNearestEnemyToConsider = oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]
                                                                                end
                                                                            end
                                                                            if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefTEnemyUnits]) == false and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase]) > iDistFromNearestEnemyToFriendlyBase then
                                                                                --Get nearest enemy to this unit (to cover cases e.g. like on the ditch where we have to travel around water, meaning the closest enemy to the base won't be the closest unit to us, causing us to ignore mexes, engineers etc. that may be undefended to attack a much further away target

                                                                                for iEnemy, oEnemy in tLZTeamData[M28Map.subrefTEnemyUnits] do
                                                                                    iDistToUs = M28Utilities.GetDistanceBetweenPositions(oEnemy[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], oUnit:GetPosition())
                                                                                    if iDistToUs < iClosestDistToUs then
                                                                                        iClosestDistToUs = iDistToUs
                                                                                        oNearestEnemyToConsider = oEnemy
                                                                                        if bDebugMessages == true then LOG(sFunctionRef..': Updating oNearestEnemyToConsider to be '..oNearestEnemyToConsider.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToConsider)..' with iDistToUs='..iDistToUs) end
                                                                                    end
                                                                                end
                                                                            end
                                                                            if  toAdjacentEnemyMexes and M28Utilities.IsTableEmpty(toAdjacentEnemyMexes) == false then
                                                                                for iMex, oMex in toAdjacentEnemyMexes do
                                                                                    iDistToUs = M28Utilities.GetDistanceBetweenPositions(oMex[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], oUnit:GetPosition())
                                                                                    if bDebugMessages == true then LOG(sFunctionRef..': iClosestDistToUs='..iClosestDistToUs..'; Considering if oMex is closer, oMex='..oMex.UnitId..M28UnitInfo.GetUnitLifetimeCount(oMex)..'; iDistToUs='..iDistToUs) end
                                                                                    if iDistToUs < iClosestDistToUs then
                                                                                        iClosestDistToUs = iDistToUs
                                                                                        oNearestEnemyToConsider = oMex
                                                                                        if bDebugMessages == true then LOG(sFunctionRef..': Mex is closer than nearest enemy unit so will target mex instead') end
                                                                                    end
                                                                                end
                                                                            end
                                                                            --Normally want to move, but exception came across where ythotha told to move at an enemy factory wouldn't move, so if dealing with a structure, and it isn't too far away, then want to attack-move
                                                                            local iDistToNearestEnemy
                                                                            if (iClosestDistToUs or 0) >= 1000 then iDistToNearestEnemy = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToConsider[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])
                                                                            else iDistToNearestEnemy = iClosestDistToUs
                                                                            end
                                                                            if not(IgnoreOrderDueToStuckUnit(oUnit, oNearestEnemyToConsider[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])) then
                                                                                if ((oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) >= 2000 and iDistToNearestEnemy <= 7) or (EntityCategoryContains(M28UnitInfo.refCategoryStructure, oNearestEnemyToConsider.UnitId) and oUnit[M28UnitInfo.refiCombatRange] >= 10 and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToConsider:GetPosition()) <= 8 and M28UnitInfo.GetBuildingSize(oNearestEnemyToConsider.UnitId) >= 3) then
                                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Will give an attack move order due to how close we are') end
                                                                                    M28Orders.IssueTrackedAggressiveMove(oUnit, oNearestEnemyToConsider[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, false, 'KMvAe'..iLandZone, false)
                                                                                    --Further exception for QUIET/LOUD with a fatboy
                                                                                elseif oUnit[M28UnitInfo.refiDFRange] >= 90 and iVisibleLandCombatMassInFatboyRange >= 1500 and (M28Utilities.bLoudModActive or M28Utilities.bQuietModActive) and not(oUnit[M28UnitInfo.refbLastShotBlocked]) and EntityCategoryContains(M28UnitInfo.refCategoryFatboy, oUnit.UnitId) then
                                                                                    if bDebugMessages == true then LOG(sFunctionRef..': QUIET and LOUD fatboy attackmove eception due to firing issues') end
                                                                                    M28Orders.IssueTrackedAggressiveMove(oUnit, oNearestEnemyToConsider[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, false, 'FBKMvAe'..iLandZone, false)
                                                                                    --If enemy has no combat attack or is very close then attackmove to avoid friendly fire
                                                                                elseif(((oNearestEnemyToConsider[M28UnitInfo.refiCombatRange] or 0) == 0 and iDistToNearestEnemy <= oUnit[M28UnitInfo.refiCombatRange] - 4 and ((oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) <= 250 or (oNearestEnemyToConsider[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oNearestEnemyToConsider)) > 1000 or iDistToNearestEnemy <= math.min(30, oUnit[M28UnitInfo.refiCombatRange] * 0.5))) or (iDistToNearestEnemy <= 12 and (oUnit[M28UnitInfo.refiCombatRange] >= 15 or iDistToNearestEnemy <= oUnit[M28UnitInfo.refiCombatRange] - 5))) then
                                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Will actually attackmove to avoid friendly fire, oNearestEnemyToConsider[M28UnitInfo.refiCombatRange]='..oNearestEnemyToConsider[M28UnitInfo.refiCombatRange]..'; iDistToNearestEnemy='..iDistToNearestEnemy..'; oUnit refiCombatRange='..oUnit[M28UnitInfo.refiCombatRange]..'; oUnit refiUnitMassCost='..oUnit[M28UnitInfo.refiUnitMassCost]..'; oNearestEnemyToConsider refiUnitMassCost='..oNearestEnemyToConsider[M28UnitInfo.refiUnitMassCost]) end
                                                                                    M28Orders.IssueTrackedAggressiveMove(oUnit, oNearestEnemyToConsider[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, false, 'ClKAMve'..iLandZone, false)
                                                                                else
                                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Will give a move order to the nearest enemy for oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)) end
                                                                                    M28Orders.IssueTrackedMove(oUnit, oNearestEnemyToConsider[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, false, 'KMve'..iLandZone, false)
                                                                                end
                                                                            end


                                                                        else
                                                                            if not(oUnit.UnitId == 'xnl0403') or DontHaveJerichoAttackTarget(oUnit) then
                                                                                if not(IgnoreOrderDueToStuckUnit(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])) then
                                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Will give an aggressive move order (or in some cases a manua lattack order)') end
                                                                                    if oUnit[M28UnitInfo.refiWeaponScanRange] and oUnit[M28UnitInfo.refiWeaponScanRange] + 5 < oUnit[M28UnitInfo.refiCombatRange] then
                                                                                        ConsiderManualAttackInsteadOfAttackMove(oUnit, oNearestEnemyToFriendlyBase, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, 'KAMve')
                                                                                        --Skirmishers facing an enemy combat unit they cant 1-shot - do manual attack if close to being in range of that unit (so e.g. hoplites are more likely to attack instead of attack-move a nearby enemy ACU)
                                                                                    elseif (oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] or 0) > 10 and EntityCategoryContains(M28UnitInfo.refCategorySkirmisher, oUnit.UnitId) and oUnit[M28UnitInfo.refiStrikeDamage] and not(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].Dead) and oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetHealth() > math.max(200, oUnit[M28UnitInfo.refiStrikeDamage]) and M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()) <= 6 + oUnit[M28UnitInfo.refiDFRange] and M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck], false) then
                                                                                        if bDebugMessages == true then LOG(sFunctionRef..': Giving skirmisher manual attack order') end
                                                                                        M28Orders.IssueTrackedAttack(oUnit, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck], false, 'KManA'..iLandZone, false)
                                                                                    else
                                                                                        M28Orders.IssueTrackedAggressiveMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, false, 'KAMve'..iLandZone)
                                                                                    end
                                                                                end
                                                                                --Dont need else here as jerichoattacktarget gives order if it applies
                                                                            end
                                                                        end
                                                                    end
                                                                end
                                                                --If we cant kite and enemy is close to us, then flag we want SR support
                                                                if not(bAttackWithOutrangedDFUnits) and not(oUnit[M28UnitInfo.refbCanKite]) and M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], 4, iTeam, true) then
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Enemy is close to our unit which cant kite, our unit= '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' so want to attack with outranged DF units') end
                                                                    bAttackWithOutrangedDFUnits = true
                                                                end
                                                            end
                                                        else
                                                            --Enemy has DF units and they are already in our range, and we can kite;
                                                            --Check if we are in the scenario where closest enemy to us is just in our range and isnt moving, and we havent fired recently
                                                            local target = oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]
                                                            local validTarget = target and type(target) ~= 'boolean' and M28UnitInfo.IsUnitValid(target) and not IsDestroyed(target)
                                                            local attackTarget
                                                            if bDebugMessages == true then LOG(sFunctionRef..': unit wants to kite as eg enemy is in its range, oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' a skirmisher='..tostring(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId))..'; Are we close to skirmisher enemies='..tostring(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tSkirmisherDFEnemies, oUnit[M28UnitInfo.refiDFRange], iTeam, false,                  nil,                    oUnit,                              oUnit                                   ,   math.min(oUnit[M28UnitInfo.refiDFRange], math.max(oUnit[M28UnitInfo.refiDFRange] - 3,  iEnemyBestDFRange + oUnit:GetBlueprint().Physics.MaxSpeed + 2))))..'; oUnit:GetPosition() used for closetoenemycheck='..repru(oUnit:GetPosition())..'; iDFRangeOverrideForScenario1='..(iDFRangeOverrideForScenario1 or 'nil')..'; Line1Cond='..tostring(bFiringAtNegligibleThreatInLRExperimentalRange)..'; Line2Cond='..tostring((bEnemyHasNoDFUnits and (iAvailableCombatUnitThreat >= 1500 or M28Utilities.IsTableEmpty(tEnemyEngineers))))..'; Line3Cond='..tostring(not(oUnit[M28UnitInfo.refbCanKite]))..'; Line4Cond='..tostring(((EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId) or oUnit[M28UnitInfo.refbScoutCombatOverride]) and not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tSkirmisherDFEnemies, oUnit[M28UnitInfo.refiDFRange], iTeam, false,                  nil,                    oUnit,                              oUnit                                   ,   math.min(oUnit[M28UnitInfo.refiDFRange], math.max(oUnit[M28UnitInfo.refiDFRange] - 3,  iEnemyBestDFRange + oUnit:GetBlueprint().Physics.MaxSpeed + 2))))))..'; Line5Cond='..tostring(((not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId)) and not(oUnit[M28UnitInfo.refbScoutCombatOverride]) and (iAvailableCombatUnitThreat >= 1500 or M28Utilities.IsTableEmpty(tEnemyEngineers) or not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tEnemyEngineers, math.min(15, oUnit[M28UnitInfo.refiDFRange] - 4.5), iTeam, false, nil, nil))))))..'; Line6Cond (old, not updated yet)='..tostring((oUnit[M28UnitInfo.refiDFRange] > iEnemyBestDFRange or not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], oUnit[M28UnitInfo.refiDFRange] * 0.94, iTeam, false,                   nil,                    nil,                                oUnit                                       , math.min(oUnit[M28UnitInfo.refiDFRange] * 0.94, math.max(oUnit[M28UnitInfo.refiDFRange] * 0.94 - 4,  iEnemyBestDFRange + 4))))))..'; Line6ACond='..tostring((oUnit[M28UnitInfo.refiDFRange] > iEnemyBestDFRange and (not(oUnit[M28UnitInfo.refiLastWeaponEvent]) or not(oUnit[M28UnitInfo.refiTimeBetweenDFShots]) or GetGameTimeSeconds() - oUnit[M28UnitInfo.refiLastWeaponEvent] > oUnit[M28UnitInfo.refiTimeBetweenDFShots] + 2 or not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], math.min(oUnit[M28UnitInfo.refiDFRange] - 4.5, math.max((oUnit:GetBlueprint().Intel.VisionRadius or 20), (tLZTeamData[M28Map.refiRadarCoverage] or 0) - 25)), iTeam, false, nil, nil, oUnit, nil, false, false, nil)) or (not(M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])) or not(M28UnitInfo.CanSeeUnit(aiBrain, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck], false))))))..'; line6bCond='..tostring((oUnit[M28UnitInfo.refiDFRange] <= iEnemyBestDFRange and not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], 9,               iTeam, true,                   nil,                    nil,                                oUnit                                       , 6))))..'; Line7Cond='..tostring((iDFRangeOverrideForScenario1 and oUnit[M28UnitInfo.refiDFRange] <= iEnemyBestDFRange and not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], math.max(oUnit[M28UnitInfo.refiDFRange] * 0.94,6, iDFRangeOverrideForScenario1 - (oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 0)), iTeam, true,                   nil,                    nil,                                oUnit                                       , nil))))..'; bSuicideIntoFatboyOrACU='..tostring(bSuicideIntoFatboyOrACU or false)) end

                                                            if validTarget and oUnit[M28UnitInfo.refiDFRange] > (target[M28UnitInfo.refiCombatRange] or 0) and ((not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId)) and not(oUnit[M28UnitInfo.refbScoutCombatOverride])) or not(oUnit[M28UnitInfo.refiLastWeaponEvent]) or GetGameTimeSeconds() - oUnit[M28UnitInfo.refiLastWeaponEvent] >= (oUnit[M28UnitInfo.refiTimeBetweenDFShots]or 0) - 0.4) then
                                                                local iDistToClosestEnemy = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), target:GetPosition())
                                                                if iDistToClosestEnemy - oUnit[M28UnitInfo.refiDFRange] >= -1.5 and iDistToClosestEnemy - oUnit[M28UnitInfo.refiDFRange] <= 2 then
                                                                    --Get where enemy will move towards
                                                                    local iVelocityX, iVelocityY, iVelocityZ = oUnit:GetVelocity()
                                                                    local tCurEnemyPosition = target:GetPosition()
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': iDistToClosestEnemy='..iDistToClosestEnemy..'; Dist to position based on enemy movement='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), {tCurEnemyPosition[1]+iVelocityX, tCurEnemyPosition[2], tCurEnemyPosition[3] + iVelocityZ})) end
                                                                    if iDistToClosestEnemy <= M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), {tCurEnemyPosition[1]+iVelocityX, tCurEnemyPosition[2], tCurEnemyPosition[3] + iVelocityZ}) then
                                                                        attackTarget = target
                                                                    end
                                                                end
                                                            end
                                                            --If trying to suicide into ACU that we arent in range yet then still be aggressive rather than kiting
                                                            local priority = oClosestFatboyOrACUInIslandToSuicideInto
                                                            if not attackTarget and priority and type(priority) ~= 'boolean' and M28UnitInfo.IsUnitValid(priority) and not IsDestroyed(priority)
                                                                and (priority == target or M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(),priority:GetPosition()) - oUnit[M28UnitInfo.refiDFRange] <= 14) and not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher, oUnit.UnitId)) then
                                                                if bDebugMessages == true then LOG(sFunctionRef..': Dont want to kite as are almost in range of unit to suicide into') end
                                                                attackTarget = validTarget and target or priority
                                                            end
                                                            if attackTarget then
                                                                if bDebugMessages == true then LOG(sFunctionRef..': Normally would do kiting retreat, but in this case will do manual attack as enemy on cusp of our range and not moving closer to us') end
                                                                M28Orders.IssueTrackedAttack(oUnit, attackTarget, false, 'KMnA'..iLandZone, false)
                                                            elseif bNearestEnemyNeedsManualAttack then
                                                                if EntityCategoryContains(M28UnitInfo.refCategoryAllAmphibiousAndNavy, oUnit.UnitId) then
                                                                    if M28Utilities.GetDistanceBetweenPositions(tAmphibiousRallyPoint, oUnit:GetPosition()) <= 10 then
                                                                        local oTargetToManuallyAttack, bMoveNotManualAttack = GetManualAttackTargetIfWantManualAttack(oUnit)
                                                                        if not( oTargetToManuallyAttack) then oTargetToManuallyAttack = oNearestEnemyToFriendlyBase end
                                                                        if bMoveNotManualAttack then
                                                                            M28Orders.IssueTrackedMove(oUnit, oTargetToManuallyAttack:GetPosition(), 2, false, 'UnderWARM', false)
                                                                        else
                                                                            DoManualAttack(oUnit, oTargetToManuallyAttack, 'UnderWARA')
                                                                        end
                                                                        --M28Orders.IssueTrackedAttack(oUnit, oTargetToManuallyAttack, false, 'UnderWARA', false)
                                                                    else
                                                                        oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                                        ForkThread(BackupUnitTowardsRallyIfAvailable, oUnit, tAmphibiousRallyPoint, tLZData[M28Map.subrefLZIslandRef], 'AKRetrU'..iLandZone)
                                                                        --M28Orders.IssueTrackedMove(oUnit, tAmphibiousRallyPoint, 6, false, 'AKRetrU'..iLandZone)
                                                                    end
                                                                else
                                                                    if M28Utilities.GetDistanceBetweenPositions(tRallyPoint, oUnit:GetPosition()) <= 10 then
                                                                        local oTargetToManuallyAttack, bMoveNotManualAttack = GetManualAttackTargetIfWantManualAttack(oUnit)
                                                                        if not(oTargetToManuallyAttack) then oTargetToManuallyAttack = oNearestEnemyToFriendlyBase end
                                                                        if bMoveNotManualAttack then M28Orders.IssueTrackedMove(oUnit, oTargetToManuallyAttack:GetPosition(), 2, false, 'UnderWARC', false)
                                                                        else
                                                                            DoManualAttack(oUnit, oTargetToManuallyAttack, 'UnderWARB')
                                                                        end
                                                                        --M28Orders.IssueTrackedAttack(oUnit, oTargetToManuallyAttack, false, 'UnderWARB', false)
                                                                    else
                                                                        oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                                        ForkThread(BackupUnitTowardsRallyIfAvailable, oUnit, tRallyPoint, tLZData[M28Map.subrefLZIslandRef],'KRetrU'..iLandZone)
                                                                        --M28Orders.IssueTrackedMove(oUnit, tRallyPoint, 6, false, 'KRetrU'..iLandZone)
                                                                    end
                                                                end
                                                            elseif EntityCategoryContains(M28UnitInfo.refCategoryAllAmphibiousAndNavy, oUnit.UnitId) then
                                                                --If the angle towards the rally point is similar to the angle towards the enemy then instead run from the nearest enemy
                                                                if bDebugMessages == true then LOG(sFunctionRef..': Will either backup to rally point, or away from nearest enemy, is M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck] valid='..tostring(M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])))
                                                                    if M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) then
                                                                        LOG(sFunctionRef..': Angle from closest enemy to unit='..M28Utilities.GetAngleFromAToB(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition())..'; Angle to rally from unit='..M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tAmphibiousRallyPoint)..'; dif for closest enemy to unit; vs unit to rally='..M28Utilities.GetAngleDifference(M28Utilities.GetAngleFromAToB(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()), M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tAmphibiousRallyPoint)))
                                                                    end
                                                                end
                                                                --If retreating in opposite direction to nearest enemy would take us a significantly different angle to the rally point then retreat in opposite direction; however if there woudl't be much dif (i.e. within 45 degrees, so 90 degrees overall) then just go to the rally point instead of the opposite direction
                                                                if M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and M28Utilities.GetAngleDifference(M28Utilities.GetAngleFromAToB(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()), M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tAmphibiousRallyPoint)) > 45 then
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Will try and go to temporary retreat location by moving in opposite direction to nearest enemy unit, since going to the rally would take us a signif dif angle') end
                                                                    oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                                    local iBackupDist = (oUnit:GetBlueprint().Physics.BackUpDistance or 0)
                                                                    local tTemporaryRetreatLocation = M28Utilities.MoveInDirection(oUnit:GetPosition(), M28Utilities.GetAngleFromAToB(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()), (iBackupDist or 9) - 1, true, false, M28Map.bIsCampaignMap)
                                                                    if M28Utilities.IsTableEmpty(tTemporaryRetreatLocation) == false and NavUtils.GetTerrainLabel(M28Map.refPathingTypeHover, tTemporaryRetreatLocation) == iPlateau then
                                                                        oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                                        ForkThread(BackupUnitTowardsRallyIfAvailable, oUnit, tTemporaryRetreatLocation, iPlateau, 'AKRetNE'..iLandZone, true, math.min(iBackupDist, 9))
                                                                        --M28Orders.IssueTrackedMove(oUnit, tTemporaryRetreatLocation, 6, false, 'AKRetNE'..iLandZone)
                                                                    else
                                                                        if bDebugMessages == true then LOG(sFunctionRef..': If we moved ino pposite direction to enemy unit it wouldnt be that different to going to rally point so will go to rally point') end
                                                                        ForkThread(BackupUnitTowardsRallyIfAvailable, oUnit, tAmphibiousRallyPoint, iPlateau, 'AKRetFA', true, math.min(iBackupDist, 9))
                                                                        oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                                        --M28Orders.IssueTrackedMove(oUnit, tAmphibiousRallyPoint, 6, false, 'AKRetFA'..iLandZone)
                                                                    end
                                                                else
                                                                    --Not much dif in angle so will just go to the rally point
                                                                    oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Will try and backup to amphibious rally point, tAmphibiousRallyPoint='..repru(tAmphibiousRallyPoint)..'; Unit position='..repru(oUnit:GetPosition())) end
                                                                    ForkThread(BackupUnitTowardsRallyIfAvailable, oUnit, tAmphibiousRallyPoint, tLZData[M28Map.subrefLZIslandRef], 'AKRetr'..iLandZone)
                                                                    --M28Orders.IssueTrackedMove(oUnit, tAmphibiousRallyPoint, 6, false, 'AKRetr'..iLandZone)
                                                                end


                                                            else
                                                                if EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId) or oUnit[M28UnitInfo.refbScoutCombatOverride] then iAngleThresholdForRally = 100 else iAngleThresholdForRally = 70 end
                                                                if bDebugMessages == true then
                                                                    LOG(sFunctionRef..': is refoClosestEnemyFromLastCloseToEnemyUnitCheck valid='..tostring(M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])))
                                                                    if M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) then
                                                                        LOG(sFunctionRef..': Angle from unit to nearest enemy='..M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition())..'; Angle to rally point='..M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tRallyPoint)..'; Angle dif='..M28Utilities.GetAngleDifference(M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition()), M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tRallyPoint))..'; iAngleThresholdForRally='..iAngleThresholdForRally)
                                                                    end
                                                                end

                                                                --LOUD specific - some units (e.g. hoplites) can't kite as well as they can in FAF
                                                                local bAttackMove = false
                                                                if M28Utilities.bLoudModActive and GetGameTimeSeconds() - (oUnit[M28UnitInfo.refiLastWeaponEvent] or 0) > (oUnit[M28UnitInfo.refiTimeBetweenDFShots] or 100) + 2 and EntityCategoryContains(M28UnitInfo.refCategorySkirmisher - M28UnitInfo.refCategorySniperBot, oUnit.UnitId) then
                                                                    bAttackMove = true
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Will use attack move for skirmisher '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' at time='..GetGameTimeSeconds()) end
                                                                    --If closest enemy is visible, and either a building or not moving, and is only just in our range, then do attackmove
                                                                elseif M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and oUnit[M28UnitInfo.refiCombatRange] > oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiCombatRange] + 6 and (EntityCategoryContains(M28UnitInfo.refCategoryStructure, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId) or (oUnit[M28UnitInfo.refiCombatRange] > oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiCombatRange] + 10 and M28UnitInfo.GetUnitSpeed(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) <= 0.01)) and M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and oUnit[M28UnitInfo.refiCombatRange] - M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition()) <= 4 then
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': We are only just in range of a stationery enemy we outrange so will do attackmove instead of move to pull back for the skirmisher') end
                                                                    bAttackMove = true
                                                                end

                                                                if M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and M28Utilities.GetAngleDifference(M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition()), M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tRallyPoint)) <= iAngleThresholdForRally then
                                                                    local tTemporaryRetreatLocation = M28Utilities.MoveInDirection(oUnit:GetPosition(), M28Utilities.GetAngleFromAToB(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()), 8, true, false, M28Map.bIsCampaignMap)
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': tTemporaryRetreatLocation='..repru(tTemporaryRetreatLocation)..'; Land label='..(NavUtils.GetTerrainLabel(M28Map.refPathingTypeLand, tTemporaryRetreatLocation) or 'nil')..'; Island ref='..(tLZData[M28Map.subrefLZIslandRef] or 'nil')..'; Unit position='..repru(oUnit:GetPosition())..'; bAttackMove='..tostring(bAttackMove))
                                                                        --M28Utilities.DrawLocation(tTemporaryRetreatLocation)
                                                                    end
                                                                    if M28Utilities.IsTableEmpty(tTemporaryRetreatLocation) == false and NavUtils.GetTerrainLabel(M28Map.refPathingTypeLand, tTemporaryRetreatLocation) == tLZData[M28Map.subrefLZIslandRef] then
                                                                        oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                                        if bAttackMove then M28Orders.IssueTrackedAggressiveMove(oUnit, tTemporaryRetreatLocation, 4, false, 'KARetNE'..iLandZone)
                                                                        else
                                                                            M28Orders.IssueTrackedMove(oUnit, tTemporaryRetreatLocation, 4, false, 'KRetNE'..iLandZone)
                                                                        end
                                                                    else
                                                                        if bAttackMove then
                                                                            M28Orders.IssueTrackedAggressiveMove(oUnit, tRallyPoint, 4, false, 'KARetFA'..iLandZone)
                                                                        else
                                                                            ForkThread(BackupUnitTowardsRallyIfAvailable, oUnit, tRallyPoint, tLZData[M28Map.subrefLZIslandRef], 'KRetFA')
                                                                        end
                                                                        oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                                        --M28Orders.IssueTrackedMove(oUnit, tRallyPoint, 6, false, 'KRetFA'..iLandZone)
                                                                    end
                                                                else
                                                                    oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                                    if bAttackMove then
                                                                        M28Orders.IssueTrackedAggressiveMove(oUnit, tRallyPoint, 4, false, 'KARetr'..iLandZone)
                                                                    else
                                                                        ForkThread(BackupUnitTowardsRallyIfAvailable, oUnit, tRallyPoint, tLZData[M28Map.subrefLZIslandRef], 'KRetr'..iLandZone)
                                                                    end
                                                                    --M28Orders.IssueTrackedMove(oUnit, tRallyPoint, 6, false, 'KRetr'..iLandZone)
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Will move unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' to rally point (kiting retreat), rallypoint='..repru(tRallyPoint)..'; unit position='..repru(oUnit:GetPosition())) end
                                                                end
                                                            end
                                                            --If enemy is able to shoot us then get DF support (unless its an ACU shooting us, in which case want an overwhelming threat to attack)
                                                            if bDebugMessages == true then LOG(sFunctionRef..': Considering if enemy is able to shoot our unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; Closest enemy from prev check='..(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) or 'nil')..'; Are we close to nearest DF enemies using a basic distance threshold (actual dist threshold we used to get here may be dif)='..tostring(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], 4, iTeam, true))..'; bNearestEnemyNeedsManualAttack='..tostring(bNearestEnemyNeedsManualAttack)..'; Is this unit amphibious or navy='..tostring(EntityCategoryContains(M28UnitInfo.refCategoryAllAmphibiousAndNavy, oUnit.UnitId))..'; Is closest enemy from last unit check valid='..tostring(M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]))..'; Unit='..(M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]).UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])) or 'nil')) end
                                                            if not(bAttackWithOutrangedDFUnits) and (not(bNearestEnemyIsACU) or iAvailableCombatUnitThreat >= 2000) and M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], 4, iTeam, true, nil, nil, oUnit) and (iAvailableCombatUnitThreat >= 2000 or not(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) or not(EntityCategoryContains(categories.COMMAND, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId))) then
                                                                if bDebugMessages == true then LOG(sFunctionRef..': Enemy is close to unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' so want to attack with outranged DF units if this unit outranges the unit that is in our range, to buy time to kite, our DF range='..(oUnit[M28UnitInfo.refiDFRange] or 'nil')..'; closest enemy DF Range='..(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] or 'nil')..'; our MaxSpeed='..(oUnit:GetBlueprint().Physics.MaxSpeed or 'nil')..'; Closest enemy MaxSpeed='..(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] or 'nil')) end
                                                                --Want to e.g. avoid cases where we think we outrange enemy if we target one unit, but we dont if we target another, leading to say tanks suiciding into enemy PD that outranges them
                                                                --i.e. focus of below is if we have a kiting unit that outranges enemy but enemy has caught up to it, then we want SR support units to help out even if they might lose the fight, to buy time for kiting unit to retreat
                                                                if M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and
                                                                    (oUnit[M28UnitInfo.refiDFRange] or 0) > (oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] or 0)
                                                                        or (oUnit:GetBlueprint().Physics.MaxSpeed or 0) <= (oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetBlueprint().Physics.MaxSpeed or 0) then
                                                                    bAttackWithOutrangedDFUnits = true
                                                                elseif bDebugMessages == true then LOG(sFunctionRef..': Wont attack with outranged units afterall as we dont outrange it, and are faster than it')
                                                                end
                                                            end
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end
                                else
                                    if ProceedWithUnitOrder(oUnit) then
                                        if bDebugMessages == true then LOG(sFunctionRef..': We dont outrange enemy, will consider if we want to be a SR support unit') end
                                        if oUnit[M28UnitInfo.refiDFRange] > 0 and ((oUnit[M28UnitInfo.refiIndirectRange] or 0) <= (oUnit[M28UnitInfo.refiDFRange] or 0) or bAttackWithOutrangedDFUnits) then
                                            --We dont outrange the enemy, but we do have other units that do

                                            --Skirmishers - Still retreat if are in range of enemy, even if we dont outraneg them, as may e.g. be other units that we do outrange
                                            if (EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId) or oUnit[M28UnitInfo.refbScoutCombatOverride]) and not(oUnit[M28UnitInfo.refbEasyBrain]) then
                                                if bDebugMessages == true then LOG(sFunctionRef..': Considering if we are in range of an enemy unit for a skirmisher as it doesnt have enough DF to outrange enemy DF; bEnemyHasNoDFUnits='..tostring(bEnemyHasNoDFUnits)..'; Is close to enemy='..tostring(not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], oUnit[M28UnitInfo.refiDFRange] - math.max(2, math.min(8, oUnit[M28UnitInfo.refiDFRange] * 0.1)), iTeam, false)))..'; bAttackWithOutrangedDFUnits='..tostring(bAttackWithOutrangedDFUnits)..'; Close to nearest DF enemies based on enemy range='..tostring(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], 6, iTeam, true))..'; Close to skirmisher enemies based on their range='..tostring(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tSkirmisherDFEnemies, 6, iTeam, true))..'; Close to LR enemy IF units='..tostring(M28Conditions.IsUnitInRangeOfLRIndirectFireUnits(oUnit, tLZTeamData, 5) or false)) end
                                                if bAttackWithOutrangedDFUnits then
                                                    --Check we arent in range of enemy indirect fire units including t2 arti

                                                    --CloseToEnemyUnit(tStartPosition, tUnitsToCheck,                                       iDistThreshold, iTeam, bIncludeEnemyDFRange, iAltThresholdToDFRange, oUnitIfConsideringAngleAndLastShot, oOptionalFriendlyUnitToRecordClosestEnemy, iOptionalDistThresholdForStructure, bIncludeEnemyAntiNavyRange)
                                                    if (bEnemyHasNoDFUnits or not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tSkirmisherDFEnemies, 6, iTeam, true))) and not(M28Conditions.IsUnitInRangeOfLRIndirectFireUnits(oUnit, tLZTeamData, 5)) then
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Not in range of enemy yet, and we outrange enemy; oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; DF range='..oUnit[M28UnitInfo.refiDFRange]..'; oNearestEnemyToFriendlyBase='..oNearestEnemyToFriendlyBase.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase)..' owned by '..oNearestEnemyToFriendlyBase:GetAIBrain().Nickname..'; oNearestEnemyToFriendlyBase DF range='..(oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 'nil')..'; Distance to the nearest enemy to midpoint='..M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], oUnit:GetPosition())..'; Enemy unit actual position='..repru(oNearestEnemyToFriendlyBase:GetPosition())..'; Enemy last recorded position='..repru(oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])..'; Our unit position='..repru(oUnit:GetPosition())..'; LZ midpoint position='..repru(tLZData[M28Map.subrefMidpoint])) end
                                                        --Not in range yet, so attack move to the nearest enemy
                                                        M28Orders.IssueTrackedAggressiveMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, false, 'SK1AMve'..iLandZone)
                                                    else
                                                        local tRetreatLocationToUse
                                                        if M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) then
                                                            local iAngleToNearestEnemy = M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition())
                                                            local iAngleToRally = M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tAmphibiousRallyPoint)
                                                            if M28Utilities.GetAngleDifference(iAngleToNearestEnemy, iAngleToRally) <= 65 then
                                                                local tPotentialRetreatLocation = M28Utilities.MoveInDirection(oUnit:GetPosition(), iAngleToNearestEnemy - 180, 15, true, nil, M28Map.bIsCampaignMap)
                                                                if M28Utilities.IsTableEmpty(tPotentialRetreatLocation) == false and NavUtils.GetLabel(M28Map.refPathingTypeHover, tPotentialRetreatLocation) == iPlateau then
                                                                    tRetreatLocationToUse = {tPotentialRetreatLocation[1], tPotentialRetreatLocation[2], tPotentialRetreatLocation[3]}
                                                                end
                                                            end
                                                        end
                                                        if not(tRetreatLocationToUse) then
                                                            --Enemy has DF units and they are already in our range so retreat
                                                            if EntityCategoryContains(M28UnitInfo.refCategoryAllAmphibiousAndNavy, oUnit.UnitId) then
                                                                tRetreatLocationToUse = {tAmphibiousRallyPoint[1], tAmphibiousRallyPoint[2], tAmphibiousRallyPoint[3]}
                                                            else
                                                                tRetreatLocationToUse = {tRallyPoint[1], tRallyPoint[2], tRallyPoint[3]}
                                                            end
                                                        end
                                                        oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                        M28Orders.IssueTrackedMove(oUnit, tRetreatLocationToUse, 6, false, 'SKRetr'..iLandZone)
                                                    end
                                                else
                                                    --Only attack with skirmishers if wont get in range of enemy unit
                                                    --CloseToEnemyUnit(tStartPosition, tUnitsToCheck, iDistThreshold, iTeam, bIncludeEnemyDFRange, iAltThresholdToDFRange, oUnitIfConsideringAngleAndLastShot, oOptionalFriendlyUnitToRecordClosestEnemy, iOptionalDistThresholdForStructure, bIncludeEnemyAntiNavyRange)
                                                    if bEnemyHasNoDFUnits or not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tSkirmisherDFEnemies, 8, iTeam, true,                        nil,                    nil,                                oUnit)) and not(M28Conditions.IsUnitInRangeOfLRIndirectFireUnits(oUnit, tLZTeamData, 5)) then
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Not in range of enemy yet, and we outrange enemy; oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; DF range='..oUnit[M28UnitInfo.refiDFRange]..'; oNearestEnemyToFriendlyBase='..oNearestEnemyToFriendlyBase.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase)..'; oNearestEnemyToFriendlyBase DF range='..(oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 'nil')..'; Distance to the nearest enemy to midpoint='..M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], oUnit:GetPosition())..'; Enemy unit actual position='..repru(oNearestEnemyToFriendlyBase:GetPosition())..'; Enemy last recorded position='..repru(oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])..'; Our unit position='..repru(oUnit:GetPosition())..'; LZ midpoint position='..repru(tLZData[M28Map.subrefMidpoint])) end
                                                        --Not in range yet, so attack move to the nearest enemy
                                                        M28Orders.IssueTrackedAggressiveMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, false, 'SK2AMve'..iLandZone)
                                                    else
                                                        if bDebugMessages == true then
                                                            LOG(sFunctionRef..': Enemy has DF units in our range so will retreat to the rally point, unless closest enemy unit is close enough and at such an angle that we shoudl try running away from it, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]='..(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) or 'nil')..'; DF range='..(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] or 'nil'))
                                                        end
                                                        --Enemy has DF units and they are already in our range so retreat

                                                        local tRetreatLocationToUse
                                                        if M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] > 0 then
                                                            if bDebugMessages == true then LOG(sFunctionRef..': Dist to last known position='..M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.reftLastKnownPositionByTeam][iTeam], oUnit:GetPosition())..'; Our unit DF range='.. oUnit[M28UnitInfo.refiDFRange]..'; Actual dist to our unit='..M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition())) end
                                                            if M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.reftLastKnownPositionByTeam][iTeam], oUnit:GetPosition()) <= oUnit[M28UnitInfo.refiDFRange] + 8 then
                                                                local iAngleToNearestEnemy = M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition())
                                                                local iAngleToRally = M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tAmphibiousRallyPoint)
                                                                if M28Utilities.GetAngleDifference(iAngleToNearestEnemy, iAngleToRally) <= 65 then
                                                                    local tPotentialRetreatLocation = M28Utilities.MoveInDirection(oUnit:GetPosition(), iAngleToNearestEnemy - 180, 15, true, nil, M28Map.bIsCampaignMap)
                                                                    if M28Utilities.IsTableEmpty(tPotentialRetreatLocation) == false and NavUtils.GetLabel(M28Map.refPathingTypeHover, tPotentialRetreatLocation) == iPlateau then
                                                                        tRetreatLocationToUse = {tPotentialRetreatLocation[1], tPotentialRetreatLocation[2], tPotentialRetreatLocation[3]}
                                                                    end
                                                                end
                                                                if bDebugMessages == true then LOG(sFunctionRef..': tRetreatLocationToUse after considering whether to run in opposite direction to nearest enemy='..repru(tRetreatLocationToUse)..'; iAngleToNearestEnemy='..iAngleToNearestEnemy..'; iAngleToRally='..iAngleToRally) end
                                                            end
                                                        end
                                                        if not(tRetreatLocationToUse) then
                                                            if EntityCategoryContains(M28UnitInfo.refCategoryAllAmphibiousAndNavy, oUnit.UnitId) then
                                                                tRetreatLocationToUse = {tAmphibiousRallyPoint[1], tAmphibiousRallyPoint[2], tAmphibiousRallyPoint[3]}
                                                            else
                                                                tRetreatLocationToUse = {tRallyPoint[1], tRallyPoint[2], tRallyPoint[3]}
                                                            end
                                                        end

                                                        oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                        M28Orders.IssueTrackedMove(oUnit, tRetreatLocationToUse, 6, false, 'SK2Retr'..iLandZone)


                                                    end
                                                end
                                            else
                                                if bDebugMessages == true then LOG(sFunctionRef..': DF unit is outranged so adding to tOutrangedCombatUnits') end
                                                table.insert(tOutrangedCombatUnits, oUnit)
                                                --Consider whether to include experimentals in SR units to support as well as SR units
                                                if (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) >= 9000 and M28Utilities.IsTableEmpty(tSkirmisherDFEnemies) == false then
                                                    --Is the unit both almost in range of enemy, and it wouldnt take long before it is in range of enemy? (as dont want to suicide army just because fatboy starts firing)
                                                    local bInRangeOfDangerousEnemy = false
                                                    if (oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] or 0) > 10 and (oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])) >= 400 and M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition()) - oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] <= 6 and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition()) - oUnit[M28UnitInfo.refiCombatRange] <= 25 then
                                                        bInRangeOfDangerousEnemy = true
                                                    else
                                                        --Do detailed check of all DF enemy units
                                                        for iEnemyUnit, oEnemyUnit in tSkirmisherDFEnemies do
                                                            if (oEnemyUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oEnemyUnit)) >= 400 then --roughly equiv to t3 land
                                                                iCurDist = M28Utilities.GetDistanceBetweenPositions(oEnemyUnit:GetPosition(), oUnit:GetPosition())
                                                                if iCurDist - (oEnemyUnit[M28UnitInfo.refiDFRange] or 0) <= 6 and iCurDist - oUnit[M28UnitInfo.refiCombatRange] <= 25 then
                                                                    bInRangeOfDangerousEnemy = true
                                                                    break
                                                                end
                                                            end
                                                        end

                                                    end
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Considering whether to include SR exp in units to support, bInRangeOfDangerousEnemy='..tostring(bInRangeOfDangerousEnemy)..'; Time since last tried retreating='..GetGameTimeSeconds() - (oUnit[M28UnitInfo.refiTimeLastTriedRetreating] or 0)..'; CanKite='..tostring(oUnit[M28UnitInfo.refbCanKite])) end
                                                    if bInRangeOfDangerousEnemy then
                                                        if oUnit[M28UnitInfo.refiUnitMassCost] >= 16000 and (not(oUnit[M28UnitInfo.refbCanKite]) or GetGameTimeSeconds() - (oUnit[M28UnitInfo.refiTimeLastTriedRetreating] or 0) >= 1 + iTicksPerLandCycle * 0.1) then bHaveSRExperimentalsInCombat = true end
                                                        table.insert(tUnitsToSupport, oUnit)
                                                    end
                                                end
                                            end
                                        elseif oUnit[M28UnitInfo.refiIndirectRange] > 0 then
                                            if (iDFRangeOverrideForScenario1 and oUnit[M28UnitInfo.refiIndirectRange] >= iDFRangeOverrideForScenario1) or (not(iDFRangeOverrideForScenario1) and oUnit[M28UnitInfo.refiIndirectRange] > iEnemyBestDFRange) then
                                                table.insert(tUnitsToSupport, oUnit)
                                                if bDebugMessages == true then LOG(sFunctionRef..': We exceed DF range override for this IF so adding to tUnitsToSupport') end
                                                if oUnit[M28UnitInfo.refbEasyBrain] then
                                                    --Attackmove to nearest enemy
                                                    if not(IgnoreOrderDueToStuckUnit(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])) then
                                                        M28Orders.IssueTrackedAttackMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], 6, false, 'EsyIFAM'..iLandZone)
                                                    end
                                                else
                                                    if (bConsiderSpecialMMLLogic or bEnemyHasFixedShieldsInThisOrAdjacentZone) and EntityCategoryContains(M28UnitInfo.refCategoryMML, oUnit.UnitId) then
                                                        table.insert(tMMLForSynchronisation, oUnit)
                                                        --T1 arti drops - suicide into enemy buildings
                                                    elseif oUnit[M28Air.refiTimeLastDropped] and GetGameTimeSeconds() - oUnit[M28Air.refiTimeLastDropped] <= 60 and oNearestEnemyStructureToMidpoint then
                                                        SuicideUnitIntoEnemyStructure(oUnit)
                                                    else
                                                        iIndirectDistanceInsideRangeThreshold = iIndirectRunFigureNormal
                                                        if oUnit[M28UnitInfo.refbWeaponUnpacks] then iIndirectDistanceInsideRangeThreshold = iIndirectDistanceInsideRangeThreshold + iIndirectRunFigureDeployedAdjust end
                                                        if bOnlyRetreatIndirectIfEnemyDFAlmostInRange then iIndirectDistanceInsideRangeThreshold = math.max(iIndirectDistanceInsideRangeThreshold + 10, ((oUnit[M28UnitInfo.refiIndirectRange] or 0) - iEnemyBestDFRange)) end


                                                        if bDebugMessages == true then
                                                            LOG(sFunctionRef..': Have Indirect unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' that outranges the enemy (our IF range='..oUnit[M28UnitInfo.refiIndirectRange]..'; Enemy best DF range='..iEnemyBestDFRange..'), WIll list every unit in the nearest DF enemies and their distance to us; our position='..repru(oUnit:GetPosition())..'; Do we have a valid shield assigned='..tostring(oUnit[refoAssignedMobileShield] or false))
                                                            for iEnemy, oEnemy in tLZTeamData[M28Map.reftoNearestDFEnemies] do
                                                                LOG(sFunctionRef..': oEnemy '..oEnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oEnemy)..' is '..M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), oUnit:GetPosition())..'; distance based on last known position='..M28Utilities.GetDistanceBetweenPositions(oEnemy[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], oUnit:GetPosition())..'; oEnemy DF range='..(oEnemy[M28UnitInfo.refiDFRange] or 'nil')..'; Enemy Indirect range='..(oEnemy[M28UnitInfo.refiIndirectRange] or 'nil')..'; bOnlyRetreatIndirectIfEnemyDFAlmostInRange='..tostring(bOnlyRetreatIndirectIfEnemyDFAlmostInRange or false))
                                                            end
                                                        end
                                                        local iDistThreshold
                                                        if bOnlyRetreatIndirectIfEnemyDFAlmostInRange then
                                                            iDistThreshold = math.max(oUnit[M28UnitInfo.refiIndirectRange] - iIndirectDistanceInsideRangeThreshold, math.min(iEnemyBestDFRange + 5, oUnit[M28UnitInfo.refiIndirectRange] - 2))
                                                            if M28UnitInfo.IsUnitValid(oUnit[refoAssignedMobileShield]) then iDistThreshold = iDistThreshold - 5 end
                                                        else
                                                            iDistThreshold = math.max(oUnit[M28UnitInfo.refiIndirectRange] - iIndirectDistanceInsideRangeThreshold, math.min(iEnemyBestDFRange + 10, oUnit[M28UnitInfo.refiIndirectRange] - 2))
                                                            if M28UnitInfo.IsUnitValid(oUnit[refoAssignedMobileShield]) then iDistThreshold = iDistThreshold - 5 end
                                                        end
                                                        if bDebugMessages == true then LOG(sFunctionRef..': iDistThreshold='..iDistThreshold..'; oUnit[M28UnitInfo.refiIndirectRange]='..oUnit[M28UnitInfo.refiIndirectRange]..'; iIndirectDistanceInsideRangeThreshold='..iIndirectDistanceInsideRangeThreshold..'; iEnemyBestDFRange='..iEnemyBestDFRange) end
                                                        --CloseToEnemyUnit(tStartPosition,      tUnitsToCheck,                              iDistThreshold,                                                                                                                                                          iTeam, bIncludeEnemyDFRange, iAltThresholdToDFRange, oUnitIfConsideringAngleAndLastShot, oOptionalFriendlyUnitToRecordClosestEnemy, iOptionalDistThresholdForStructure)
                                                        if not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], 5, iTeam, true                  , iDistThreshold,                  nil,                                oUnit, math.min(iEnemyBestDFRange + 4.5, oUnit[M28UnitInfo.refiIndirectRange] - 2))) then
                                                            --Issue specific attack if there is a structure in range due to issue where MMLs dont fire at certain buildings (such as PD) that are in range until getting close
                                                            if bDebugMessages == true then
                                                                if M28UnitInfo.IsUnitValid((oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId or 'nil')) then LOG(sFunctionRef..': [M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]='..oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])..'; DF range='..(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] or 'nil')..'; Dist to this unit='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition())) end
                                                                if oNearestEnemyStructureToMidpoint then
                                                                    LOG(sFunctionRef..': Not too close, will attack structure if it is within our range, oNearestEnemyStructureToMidpoint='..(oNearestEnemyStructureToMidpoint.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyStructureToMidpoint) or 'nil')..'; Dist to this='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyStructureToMidpoint:GetPosition())..'; Dist between actual position and last known position='..M28Utilities.GetDistanceBetweenPositions(oNearestEnemyStructureToMidpoint[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], oNearestEnemyStructureToMidpoint:GetPosition()))
                                                                else
                                                                    LOG(sFunctionRef..': Not too close but dont have a nearest enemy structure to midpoint so will just to attack move (or gorund attack in some cases)')
                                                                end
                                                            end

                                                            if (oNearestEnemyStructureToMidpoint and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyStructureToMidpoint[M28UnitInfo.reftLastKnownPositionByTeam][iTeam]) < oUnit[M28UnitInfo.refiIndirectRange]) then
                                                                --If have nearby T2 arti almost in range then switch to attck this
                                                                local oAlternativeUnitToAttack, iClosestAlternativeUnitDist
                                                                if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]) == false and not(EntityCategoryContains(M28UnitInfo.refCategoryTMD + M28UnitInfo.refCategoryFixedShield + M28UnitInfo.refCategoryIndirectT2Plus + M28UnitInfo.refCategoryRadar + M28UnitInfo.refCategoryPD, oNearestEnemyStructureToMidpoint.UnitId)) and (not(M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])) or M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()) - oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiCombatRange] >= 16) then
                                                                    oAlternativeUnitToAttack, iClosestAlternativeUnitDist = M28Utilities.GetNearestUnit(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits], oUnit:GetPosition(), false, nil, true)
                                                                    if iClosestAlternativeUnitDist > (oUnit[M28UnitInfo.refiIndirectRange] or 0) + 10 then
                                                                        oAlternativeUnitToAttack = nil
                                                                    end
                                                                end
                                                                if oAlternativeUnitToAttack then
                                                                    M28Orders.IssueTrackedAttack(oUnit, oAlternativeUnitToAttack, false, 'IST2ArtA'..iLandZone, false)
                                                                else
                                                                    M28Orders.IssueTrackedAttack(oUnit, oNearestEnemyStructureToMidpoint, false, 'ISAtc'..iLandZone, false)
                                                                end
                                                            elseif bNearestEnemyIsACU and oNearestEnemyToFriendlyBase:IsUnitState('Upgrading') and (M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oNearestEnemyToFriendlyBase, false) or M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam]) <= 2) then
                                                                --Attack
                                                                M28Orders.IssueTrackedAttack(oUnit, oNearestEnemyToFriendlyBase, false, 'InEnACUU'..iLandZone, false)
                                                            elseif oUpgradingACU and oUpgradingACU[M28UnitInfo.refiDFRange] < oUnit[M28UnitInfo.refiCombatRange] and M28Utilities.GetDistanceBetweenPositions(oUpgradingACU:GetPosition(), oUnit:GetPosition()) <= oUnit[M28UnitInfo.refiCombatRange] + 5 and (M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oUpgradingACU, false) or M28Utilities.GetDistanceBetweenPositions(oUpgradingACU:GetPosition(), oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam]) <= 2) then
                                                                if bDebugMessages == true then LOG(sFunctionRef..': We are almost in range of upgrading enemy acu so will attack it with IF even though it isnt nearest enemy') end
                                                                M28Orders.IssueTrackedAttack(oUnit, oUpgradingACU, false, 'InNrACUU'..iLandZone, false)
                                                            elseif M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and EntityCategoryContains(M28UnitInfo.refCategoryStructure, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition()) < oUnit[M28UnitInfo.refiIndirectRange] then
                                                                M28Orders.IssueTrackedAttack(oUnit, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck], false, 'INSAtc'..iLandZone, false)
                                                            else
                                                                --Consider attacking an enemy further away if closest enemy is insignificant
                                                                local iDistToNearestEnemy = M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oUnit:GetPosition())
                                                                local oMexToConsiderTargetetingInstead
                                                                if iDistToNearestEnemy > (oUnit[M28UnitInfo.refiIndirectRange] + 10) and M28Utilities.IsTableEmpty(toAdjacentEnemyMexes) == false then
                                                                    for iMex, oMex in toAdjacentEnemyMexes do
                                                                        iCurDist = M28Utilities.GetDistanceBetweenPositions(oMex:GetPosition(), oUnit:GetPosition())
                                                                        if iCurDist < iDistToNearestEnemy then
                                                                            iDistToNearestEnemy = iCurDist
                                                                            oMexToConsiderTargetetingInstead = oMex
                                                                        end
                                                                    end
                                                                end

                                                                if bDebugMessages == true then LOG(sFunctionRef..': Will consider switching to a snigifcant enemy target if relevant, is closest enemy from last check valid='..tostring(M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]))..'; Mass cost of closest enemy='..(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiUnitMassCost] or 'nil')..'; oMexToConsiderTargetetingInstead='..(oMexToConsiderTargetetingInstead.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oMexToConsiderTargetetingInstead) or 'nil')) end
                                                                if bIFAttackNearestSignificantEnemy and (not(M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])) or oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiUnitMassCost] <= 45 or not(EntityCategoryContains(M28UnitInfo.refCategoryLandCombat + M28UnitInfo.refCategoryIndirect + M28UnitInfo.refCategoryStructure, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId)) or iDistToNearestEnemy > oUnit[M28UnitInfo.refiIndirectRange] + 3) then
                                                                    --If enemy has a building then focus on this
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Want to attack nearest significant enemy, oNearestEnemyStructureToMidpoint='..(oNearestEnemyStructureToMidpoint.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyStructureToMidpoint) or 'nil')) end
                                                                    if oNearestEnemyStructureToMidpoint and M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oNearestEnemyStructureToMidpoint) then
                                                                        if bDebugMessages == true then LOG(sFunctionRef..': will target closest enemy structure') end
                                                                        M28Orders.IssueTrackedAttack(oUnit, oNearestEnemyStructureToMidpoint, false, 'ISNglSA'..iLandZone, false)
                                                                    else
                                                                        local oEnemyToConsiderAttacking
                                                                        local iClosestEnemyToIndirect = 1000
                                                                        if M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiUnitMassCost] >= 45 and EntityCategoryContains(M28UnitInfo.refCategoryLandCombat + M28UnitInfo.refCategoryIndirect + M28UnitInfo.refCategoryStructure, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId) then
                                                                            if bDebugMessages == true then LOG(sFunctionRef..': Will target closest enemy from last close to enemy check') end
                                                                            oEnemyToConsiderAttacking = oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]
                                                                        else
                                                                            for iEnemy, oEnemy in tLZTeamData[M28Map.subrefTEnemyUnits] do
                                                                                if oEnemy[M28UnitInfo.refiUnitMassCost] >= 45 and not(EntityCategoryContains(M28UnitInfo.refCategoryEngineer, oEnemy.UnitId)) then
                                                                                    iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oEnemy[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])
                                                                                    if iCurDist < iClosestEnemyToIndirect then
                                                                                        oEnemyToConsiderAttacking = oEnemy
                                                                                        iClosestEnemyToIndirect = iCurDist
                                                                                    end
                                                                                end
                                                                            end
                                                                            if not(oEnemyToConsiderAttacking) and M28Utilities.IsTableEmpty(tLZTeamData[M28Map.reftoNearestDFEnemies]) == false then
                                                                                --Just get the closest enemy unit
                                                                                for iEnemy, oEnemy in tLZTeamData[M28Map.reftoNearestDFEnemies] do

                                                                                    iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oEnemy[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])
                                                                                    if iCurDist < iClosestEnemyToIndirect and not(oEnemy.Dead) then
                                                                                        oEnemyToConsiderAttacking = oEnemy
                                                                                        iClosestEnemyToIndirect = iCurDist
                                                                                    end
                                                                                end
                                                                            end
                                                                        end
                                                                        if not(iClosestEnemyToIndirect) then --redundancy
                                                                            if M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) then oEnemyToConsiderAttacking = oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck] else oEnemyToConsiderAttacking = oNearestEnemyToFriendlyBase end
                                                                            iClosestEnemyToIndirect = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oEnemyToConsiderAttacking[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])
                                                                        end
                                                                        if bDebugMessages == true then
                                                                            if not(M28UnitInfo.IsUnitValid(oEnemyToConsiderAttacking)) then LOG(sFunctionRef..': oEnemyToConsiderAttacking is dead so will attack closest enemy base as a redundancy')
                                                                            else
                                                                                LOG(sFunctionRef..': oEnemyToConsiderAttacking='..oEnemyToConsiderAttacking.UnitId..M28UnitInfo.GetUnitLifetimeCount(oEnemyToConsiderAttacking)..'; Can see this unit='..tostring(M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oEnemyToConsiderAttacking)))
                                                                            end
                                                                        end
                                                                        if not(M28UnitInfo.IsUnitValid(oEnemyToConsiderAttacking)) then --redundancy
                                                                            M28Orders.IssueTrackedAggressiveMove(oUnit, tLZTeamData[M28Map.reftClosestEnemyBase], 5, false, 'IKADead'..iLandZone)
                                                                            --AOE ground attack option similar to below logic for hidden attackers we know are there and which arent moving
                                                                        elseif iClosestEnemyToIndirect <= oUnit[M28UnitInfo.refiIndirectRange] and (oUnit[M28UnitInfo.refiIndirectAOE] or 0) > 0 and oUnit[M28UnitInfo.refiTimeBetweenIFShots] and not(oEnemyToConsiderAttacking:IsUnitState('Moving')) and not(M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oEnemyToConsiderAttacking)) and GetGameTimeSeconds() - (oUnit[M28UnitInfo.refiLastWeaponEvent] or -1) > 1 + oUnit[M28UnitInfo.refiTimeBetweenIFShots] * 1.2 and M28Utilities.GetDistanceBetweenPositions(oEnemyToConsiderAttacking:GetPosition(), oUnit:GetPosition()) <= (oUnit[M28UnitInfo.refiIndirectRange] or 0) then
                                                                            M28Orders.IssueTrackedGroundAttack(oUnit, oEnemyToConsiderAttacking:GetPosition(), math.min(1, oUnit[M28UnitInfo.refiIndirectAOE] * 0.5), false, 'INglHidA', false)
                                                                        elseif not(M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oEnemyToConsiderAttacking)) then
                                                                            --Just attack move as normal since we dont know enemy unit is there
                                                                            M28Orders.IssueTrackedAggressiveMove(oUnit, oEnemyToConsiderAttacking:GetPosition(), math.max(15, iIndirectDistanceInsideRangeThreshold), false, 'IKANgM'..iLandZone)
                                                                        else
                                                                            --We can see the enemy, so manual attack
                                                                            M28Orders.IssueTrackedAttack(oUnit, oEnemyToConsiderAttacking, false, 'IFNglAE'..iLandZone, false)
                                                                        end
                                                                    end

                                                                    --If have aoe attack and nearest enemy is in range and we havent fired recently and the nearest enemy isnt moving, but we have temporarily lost intel of it, then ground fire it
                                                                elseif (oUnit[M28UnitInfo.refiIndirectAOE] or 0) > 0 and oUnit[M28UnitInfo.refiTimeBetweenIFShots] and M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and not(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:IsUnitState('Moving')) and not(M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])) and GetGameTimeSeconds() - (oUnit[M28UnitInfo.refiLastWeaponEvent] or -1) > 1 + oUnit[M28UnitInfo.refiTimeBetweenIFShots] * 1.2 and M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()) <= (oUnit[M28UnitInfo.refiIndirectRange] or 0) then
                                                                    M28Orders.IssueTrackedGroundAttack(oUnit, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), math.min(1, oUnit[M28UnitInfo.refiIndirectAOE] * 0.5), false, 'IHidAtc', false)
                                                                elseif oMexToConsiderTargetetingInstead then
                                                                    if not(IgnoreOrderDueToStuckUnit(oUnit, oMexToConsiderTargetetingInstead:GetPosition())) then
                                                                        if iDistToNearestEnemy <= oUnit[M28UnitInfo.refiCombatRange] + 3 then
                                                                            M28Orders.IssueTrackedAttack(oUnit, oMexToConsiderTargetetingInstead, false, 'IAtMx'..iLandZone, false)
                                                                        else
                                                                            M28Orders.IssueTrackedAggressiveMove(oUnit, oMexToConsiderTargetetingInstead:GetPosition(), 5, false, 'IAmMx'..iLandZone)
                                                                        end
                                                                    end
                                                                else
                                                                    if not(IgnoreOrderDueToStuckUnit(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])) then
                                                                        M28Orders.IssueTrackedAggressiveMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], math.max(15, iIndirectDistanceInsideRangeThreshold), false, 'IKAMve'..iLandZone)
                                                                    end
                                                                end
                                                            end
                                                        else
                                                            --Retreat IF units (will only have IF units if are at this point) temporarily from enemy units, unless we are a T1-T2 indirect fire unit that hasnt fired for a while and enemy isn't in our range yet
                                                            local iCurDistToDFEnemy = 1000
                                                            if oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck] then
                                                                iCurDistToDFEnemy = M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition())
                                                                if bDebugMessages == true then LOG(sFunctionRef..': refoClosestEnemyFromLastCloseToEnemyUnitCheck='..oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])..'; DFRange='..(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] or 'nil')..'; iCurDistToDFEnemy='..iCurDistToDFEnemy..'; Unit speed='..M28UnitInfo.GetUnitSpeed(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])) end
                                                            end
                                                            local bTemporaryKiting = false

                                                            if (oUnit[M28UnitInfo.refiIndirectAOE] or 0) > 0 and oUnit[M28UnitInfo.refiTimeBetweenIFShots] and M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and GetGameTimeSeconds() - (oUnit[M28UnitInfo.refiLastWeaponEvent] or -1) > 1 + oUnit[M28UnitInfo.refiTimeBetweenIFShots] * 1.2 and iCurDistToDFEnemy > (oUnit[M28UnitInfo.refiIndirectRange] or 0)
                                                                    --exception - if up against a DF unit that outranges us, or almost outranges us and is moving
                                                                    and (not(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) or (oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] or 0) + 4 < oUnit[M28UnitInfo.refiCombatRange] or (oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] < oUnit[M28UnitInfo.refiCombatRange] and M28UnitInfo.GetUnitSpeed(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) < 0.2)) then

                                                                --Ground fire near the enemy unit
                                                                --MoveInDirection(tStart, iAngle, iDistance, bKeepInMapBounds, bTravelUnderwater, bKeepInCampaignPlayableArea)
                                                                local tGroundFireLocation = M28Utilities.MoveInDirection(oUnit:GetPosition(), M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition()), oUnit[M28UnitInfo.refiIndirectRange] - 2, true, false, M28Map.bIsCampaignMap)
                                                                M28Orders.IssueTrackedGroundAttack(oUnit, tGroundFireLocation, 2, false, 'IFKiAG'..iLandZone, false, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])
                                                            elseif EntityCategoryContains(M28UnitInfo.refCategoryAllAmphibiousAndNavy, oUnit.UnitId) then
                                                                oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                                if (oUnit[M28UnitInfo.refbWeaponUnpacks] or not(oUnit[M28UnitInfo.refbCanKite])) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tAmphibiousRallyPoint) <= 13 then
                                                                    M28Orders.IssueTrackedAggressiveMove(oUnit, tAmphibiousRallyPoint, 6, false, 'AIKRetr'..iLandZone)
                                                                else
                                                                    M28Orders.IssueTrackedMove(oUnit, tAmphibiousRallyPoint, 6, false, 'AIKRetr'..iLandZone)
                                                                end
                                                            else
                                                                if iCurDistToDFEnemy <= math.max((oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiCombatRange] or 0) + 8, (oUnit[M28UnitInfo.refiCombatRange] or 0) - 10) then
                                                                    local tTemporaryRetreatLocation = M28Utilities.MoveInDirection(oUnit:GetPosition(), M28Utilities.GetAngleFromAToB(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()), 8, true, false, M28Map.bIsCampaignMap)
                                                                    if tTemporaryRetreatLocation and NavUtils.GetLabel(M28Map.refPathingTypeLand, tTemporaryRetreatLocation) == tLZData[M28Map.subrefLZIslandRef] then
                                                                        bTemporaryKiting = true
                                                                        oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                                        M28Orders.IssueTrackedMove(oUnit, tTemporaryRetreatLocation, 6, false, 'IKEnRetr'..iLandZone)
                                                                    end
                                                                end
                                                                if not(bTemporaryKiting) then
                                                                    if (oUnit[M28UnitInfo.refbWeaponUnpacks] or not(oUnit[M28UnitInfo.refbCanKite])) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tRallyPoint) <= 13 then
                                                                        oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                                        M28Orders.IssueTrackedAggressiveMove(oUnit, tRallyPoint, 6, false, 'IKRetr'..iLandZone)
                                                                    else
                                                                        oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                                        M28Orders.IssueTrackedMove(oUnit, tRallyPoint, 6, false, 'IKRetr'..iLandZone)
                                                                    end
                                                                end
                                                            end
                                                        end
                                                    end
                                                end
                                            else
                                                --Consider if there are enemies in other adjacent zones that we do outrange
                                                if bDebugMessages == true and bConsiderAttackingAdjacentZoneEnemyWithOutrangedUnits == nil then LOG(sFunctionRef..': Considering if enemy has units in adj zone that we outrange even if we dont outrange cur zone, subrefLZThreatEnemyBestMobileDFRange='..tLZTeamData[M28Map.subrefLZThreatEnemyBestMobileDFRange]..'; refiIndirectRange='..oUnit[M28UnitInfo.refiIndirectRange]) end
                                                if bConsiderAttackingAdjacentZoneEnemyWithOutrangedUnits == nil then
                                                    if tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] > 0 then
                                                        bConsiderAttackingAdjacentZoneEnemyWithOutrangedUnits = false
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Enemy has nearby LR DF threat so wont consider') end
                                                    elseif tLZTeamData[M28Map.subrefLZThreatEnemyBestMobileDFRange] < oUnit[M28UnitInfo.refiIndirectRange] or tLZTeamData[M28Map.subrefLZThreatEnemyBestMobileDFRange] < 50 then
                                                        bConsiderAttackingAdjacentZoneEnemyWithOutrangedUnits = false

                                                        --Is there an adjacent zone we could target? only consider if enemy mobile DF threat is outranged by us
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Will check for vulnerable enemy units we outrange in adjacent zones, is subrefLZAdjacentLandZones empty='..tostring(M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZAdjacentLandZones]))) end
                                                        if M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZAdjacentLandZones]) == false then
                                                            local toEnemiesThatOutrangeUs = {}
                                                            for iRecordedEnemy, oRecordedEnemy in tLZTeamData[M28Map.reftoNearestDFEnemies] do
                                                                if oRecordedEnemy[M28UnitInfo.refiCombatRange] >= oUnit[M28UnitInfo.refiIndirectRange] then
                                                                    table.insert(toEnemiesThatOutrangeUs, oRecordedEnemy)
                                                                end
                                                            end
                                                            for _, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                                                                local tAdjLZData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ]
                                                                local tAdjLZTeamData = tAdjLZData[M28Map.subrefLZTeamData][iTeam]
                                                                if bDebugMessages == true then LOG(sFunctionRef..': Considering iAdjLZ='..iAdjLZ..'; subrefLZThreatEnemyBestMobileDFRange='..tLZTeamData[M28Map.subrefLZThreatEnemyBestMobileDFRange]..'; subrefLZThreatEnemyBestStructureDFRange (which factors in nearest adj zone)='..tLZTeamData[M28Map.subrefLZThreatEnemyBestStructureDFRange]..'; Is table of enemy units empty='..tostring(M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.subrefTEnemyUnits]))) end
                                                                if tLZTeamData[M28Map.subrefLZThreatEnemyBestMobileDFRange] < oUnit[M28UnitInfo.refiIndirectRange] and M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.subrefTEnemyUnits]) == false then
                                                                    --Get closest enemy unit in this zone
                                                                    local oClosestAdjacentPotentialEnemy
                                                                    local iClosestAdjacentPotentialEnemy = 200
                                                                    for iAdjacentEnemy, oAdjacentEnemy in tAdjLZTeamData[M28Map.subrefTEnemyUnits] do
                                                                        iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oAdjacentEnemy:GetPosition())
                                                                        if bDebugMessages == true then LOG(sFunctionRef..': Checking for vulnerable targets we outrange in adj zone, oAdjacentEnemy='..oAdjacentEnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oAdjacentEnemy)..'; iCurDist='..iCurDist) end
                                                                        if iCurDist < iClosestAdjacentPotentialEnemy then
                                                                            iClosestAdjacentPotentialEnemy = iCurDist
                                                                            oClosestAdjacentPotentialEnemy = oAdjacentEnemy
                                                                        end
                                                                    end
                                                                    if oClosestAdjacentPotentialEnemy then
                                                                        --Is this near any of the enemies that outrange us?
                                                                        local bNearToLongerRangedEnemies = false
                                                                        if M28Utilities.IsTableEmpty(toEnemiesThatOutrangeUs) == false then
                                                                            local iAngleToPotentialEnemy = M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oClosestAdjacentPotentialEnemy:GetPosition())
                                                                            if bDebugMessages == true then LOG(sFunctionRef..': oClosestAdjacentPotentialEnemy='..oClosestAdjacentPotentialEnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oClosestAdjacentPotentialEnemy)..'; iAngleToPotentialEnemy='..iAngleToPotentialEnemy) end
                                                                            for iEnemyToAvoid, oEnemyToAvoid in toEnemiesThatOutrangeUs do
                                                                                if bDebugMessages == true then LOG(sFunctionRef..': oEnemyToAvoid='..oEnemyToAvoid.UnitId..M28UnitInfo.GetUnitLifetimeCount(oEnemyToAvoid)..'; Dist to oClosestAdjacentPotentialEnemy='..M28Utilities.GetDistanceBetweenPositions(oEnemyToAvoid:GetPosition(), oClosestAdjacentPotentialEnemy:GetPosition())..' Combat range='..oEnemyToAvoid[M28UnitInfo.refiCombatRange]..'; Angle from oUnit to oEnemyToAvoid='..M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oEnemyToAvoid:GetPosition())..'; Angle Dif='..M28Utilities.GetAngleDifference(iAngleToPotentialEnemy, M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oEnemyToAvoid:GetPosition()))) end
                                                                                if M28Utilities.GetDistanceBetweenPositions(oEnemyToAvoid:GetPosition(), oClosestAdjacentPotentialEnemy:GetPosition()) <= 35 + oEnemyToAvoid[M28UnitInfo.refiCombatRange] then
                                                                                    bNearToLongerRangedEnemies = true
                                                                                    break
                                                                                elseif M28Utilities.GetAngleDifference(iAngleToPotentialEnemy, M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oEnemyToAvoid:GetPosition())) <= 20 then
                                                                                    bNearToLongerRangedEnemies = true
                                                                                    break
                                                                                end
                                                                            end
                                                                        end
                                                                        if bDebugMessages == true then LOG(sFunctionRef..': bNearToLongerRangedEnemies='..tostring(bNearToLongerRangedEnemies)) end
                                                                        if not(bNearToLongerRangedEnemies) then
                                                                            oAdjacentZoneEnemyToAttackWithOutrangedIF = oClosestAdjacentPotentialEnemy
                                                                            bConsiderAttackingAdjacentZoneEnemyWithOutrangedUnits = true
                                                                            break
                                                                        end
                                                                    end
                                                                end
                                                            end
                                                        end
                                                    end
                                                end
                                                if bConsiderAttackingAdjacentZoneEnemyWithOutrangedUnits and GivenIndirectAdjacentZoneKitingOrder(oUnit) then
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Will try attacking enemy unit in adjacent zone that this unit outranges') end
                                                else
                                                    --Treat the same as outranged DF units
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Adding IF unit to outranged combat units') end
                                                    table.insert(tOutrangedCombatUnits, oUnit)
                                                end
                                            end
                                        else
                                            M28Utilities.ErrorHandler('Have a unit without DF or indirect range, so will retreat with it')
                                            if EntityCategoryContains(M28UnitInfo.refCategoryAllAmphibiousAndNavy, oUnit.UnitId) then
                                                oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                M28Orders.IssueTrackedMove(oUnit, tAmphibiousRallyPoint, 6, false, 'AUnkRetr'..iLandZone)
                                            else
                                                oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                M28Orders.IssueTrackedMove(oUnit, tRallyPoint, 6, false, 'UnkRetr'..iLandZone)
                                            end
                                        end
                                    elseif (oUnit[M28UnitInfo.refiIndirectRange] or 0) > iEnemyBestDFRange then
                                        table.insert(tUnitsToSupport, oUnit)
                                    end
                                end
                                if not(bAreInScenario1) then
                                    if bDebugMessages == true then LOG(sFunctionRef..': Have decided part-way through loop we arent in scenario1 afterall so aborting loop') end
                                    break
                                end
                            end

                            if M28Utilities.IsTableEmpty(tOutrangedCombatUnits) == false then
                                if bDebugMessages == true then LOG(sFunctionRef..': Have outranged combat units, bAttackWithOutrangedDFUnits='..tostring(bAttackWithOutrangedDFUnits or false)..'; iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat..'; GetEnemyCombatThreatInAdjacentZones()='..GetEnemyCombatThreatInAdjacentZones()..'; bHaveSRExperimentalsInCombat='..tostring(bHaveSRExperimentalsInCombat)..'; bAreInScenario1='..tostring(bAreInScenario1)) end
                                if bHaveSRExperimentalsInCombat then bAttackWithOutrangedDFUnits = true end
                                ProtectFriendlyACUInTroubleIfRelevant(tOutrangedCombatUnits)
                                if bDebugMessages == true then LOG(sFunctionRef..': Is table of outranged units empty after checking for supporting ACU in trouble='..tostring(M28Utilities.IsTableEmpty(tOutrangedCombatUnits))) end
                                if not(bHaveACUInTroubleAndRecentlyInCombat) or M28Utilities.IsTableEmpty(tOutrangedCombatUnits) == false then
                                    --Consider still attacking if we have a large threat for our outranged combat units
                                    local iOutrangedThreat
                                    if not(bAttackWithOutrangedDFUnits) then
                                        if bSuicideIntoFatboyOrACU and oClosestFatboyOrACUInIslandToSuicideInto then
                                            if bDebugMessages == true then LOG(sFunctionRef..': Want to suicide into fatboy or ACU so will attack with outranged DF units after all') end
                                            bAttackWithOutrangedDFUnits = true
                                        else
                                            CalculateNearbyEnemyCombatThreatFriendlyDFAndIfFriendlyACUInCombat(tOutrangedCombatUnits)
                                            if bDebugMessages == true then LOG(sFunctionRef..': Deciding if want to attack with outranged units, iOurDFAndT1ArtiCombatThreat using only SR units='..(iOurDFAndT1ArtiCombatThreat or 'nil')..'; iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat..'; Enemy combat in adj zones='..GetEnemyCombatThreatInAdjacentZones()..'; iOutrangedThreat='..M28UnitInfo.GetCombatThreatRating(tOutrangedCombatUnits, false, false)..'; iEnemyCombatThreat='..(iEnemyCombatThreat or 'nil')) end
                                            if iOurDFAndT1ArtiCombatThreat > iEnemyCombatThreat then
                                                if iOurDFAndT1ArtiCombatThreat > iEnemyCombatThreat * 5 or (iOurDFAndT1ArtiCombatThreat >= 16000 and iOurDFAndT1ArtiCombatThreat > iEnemyCombatThreat * 1.5) then
                                                    bAttackWithOutrangedDFUnits = true
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Considering only enemy units nearby, we have enough to attack, iEnemyCombatThreat='..iEnemyCombatThreat..'; iOurDFAndT1ArtiCombatThreat='..iOurDFAndT1ArtiCombatThreat) end
                                                else
                                                    iOutrangedThreat = M28UnitInfo.GetCombatThreatRating(tOutrangedCombatUnits, false, false)
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Our iOutrangedThreat='..iOutrangedThreat..'; iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat..'; iEnemyBestDFRange='..iEnemyBestDFRange..'; iFriendlyBestMobileDFRange='..iFriendlyBestMobileDFRange..'; iEnemyBestStructureDFRange='..(iEnemyBestStructureDFRange or 'nil')..'; iFirebaseThreatAdjust='..iFirebaseThreatAdjust..'; oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange]='..(oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 'nil')) end
                                                    if iOutrangedThreat / iAvailableCombatUnitThreat >= 0.8 then
                                                        bAttackWithOutrangedDFUnits = true
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Our long ranged threat is only a small proportion of our total combat threat so we will attack with everything') end
                                                    elseif iEnemyBestDFRange <= 26 and iFriendlyBestMobileDFRange <= 33 and iOutrangedThreat / iAvailableCombatUnitThreat >= 0.25 and (iEnemyBestStructureDFRange or 0) == 0 and iFirebaseThreatAdjust == 0 and (oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 0) <= 26 then
                                                        bAttackWithOutrangedDFUnits = true
                                                        if bDebugMessages == true then LOG(sFunctionRef..': our and enemy ranges suggest may still be at the t1 stage so will attack as a significant part of our force is SR units, and overall we think we have enough threat to handle enemy') end
                                                    elseif iOutrangedThreat > iEnemyCombatThreat * 1.5 then
                                                        if iOutrangedThreat > iEnemyCombatThreat * 3 or (iOutrangedThreat > iEnemyCombatThreat * 2.5 and iOutrangedThreat / iAvailableCombatUnitThreat >= 0.5) then
                                                            bAttackWithOutrangedDFUnits = true
                                                        else
                                                            --Get threat of SR units near the nearest enemy unit - if we have enough of a force with SR units alone then press attack
                                                            local oClosestSRUnitToEnemy
                                                            local iClosestSRUnitToEnemy = 100000
                                                            for iSRUnit, oSRUnit in tOutrangedCombatUnits do
                                                                iCurDist = M28Utilities.GetDistanceBetweenPositions(oSRUnit:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition()) - oSRUnit[M28UnitInfo.refiCombatRange]
                                                                if iCurDist < iClosestSRUnitToEnemy then
                                                                    iClosestSRUnitToEnemy =  iCurDist
                                                                    oClosestSRUnitToEnemy = oSRUnit
                                                                end
                                                            end
                                                            local iSRThreatNearFront = 0
                                                            for iCurSRUnit = table.getn(tOutrangedCombatUnits), 1, -1 do
                                                                local oSRUnit = tOutrangedCombatUnits[iCurSRUnit]
                                                                iCurDist = M28Utilities.GetDistanceBetweenPositions(oSRUnit:GetPosition(), oClosestSRUnitToEnemy:GetPosition()) + oClosestSRUnitToEnemy[M28UnitInfo.refiCombatRange] - oSRUnit[M28UnitInfo.refiCombatRange]
                                                                if iCurDist <= 40 then
                                                                    iSRThreatNearFront = iSRThreatNearFront + (oSRUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oSRUnit))
                                                                else
                                                                    --Consolidate further away SR Units
                                                                    M28Orders.IssueTrackedMove(oSRUnit, oClosestSRUnitToEnemy:GetPosition(), 5, false, 'SRConsol', false)
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Will consoliate further away SRUnit='..oSRUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oSRUnit)) end
                                                                    table.remove(tOutrangedCombatUnits, iCurSRUnit)
                                                                end
                                                            end
                                                            if bDebugMessages == true then LOG(sFunctionRef..': iSRThreatNearFront='..iSRThreatNearFront..'; iEnemyCombatThreat='..iEnemyCombatThreat..'; iOutrangedThreat / iAvailableCombatUnitThreat='..iOutrangedThreat / iAvailableCombatUnitThreat) end
                                                            if iSRThreatNearFront > iEnemyCombatThreat and (iSRThreatNearFront > iEnemyCombatThreat * 1.5 or (iSRThreatNearFront > iEnemyCombatThreat * 1.2 and iOutrangedThreat / iAvailableCombatUnitThreat >= 0.55)) then
                                                                bAttackWithOutrangedDFUnits = true
                                                            end
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end
                                    --Override for if enemy ACU nearby
                                    if bDebugMessages == true then LOG(sFunctionRef..': Considering adjustment if want to attack with outranged DF units but enemy has ACU nearby, bAttackWithOutrangedDFUnits before adjust='..tostring(bAttackWithOutrangedDFUnits)..'; Is table of ACUs in zone empty='..tostring(M28Utilities.IsTableEmpty(toEnemyACUsNearZone))..'; bConsiderAttackingACU='..tostring(bConsiderAttackingACU)) end
                                    if bAttackWithOutrangedDFUnits and iAvailableCombatUnitThreat < 12000 and M28Utilities.IsTableEmpty(toEnemyACUsNearZone) == false and not(bConsiderAttackingACU) then
                                        --If enemy ACU is within 30 of the closest enemy unit then dont attack with outranged DF units
                                        local iDistThresholdForACU = M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase]) - 30
                                        local iDistToNearestEnemyThreshold = 30
                                        if EntityCategoryContains(M28UnitInfo.refCategoryStructure, oNearestEnemyToFriendlyBase.UnitId) and (oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 0) <= 10 then
                                            iDistThresholdForACU = iDistThresholdForACU + 7
                                            iDistToNearestEnemyThreshold = iDistToNearestEnemyThreshold - 7
                                        end
                                        for iACU, oACU in toEnemyACUsNearZone do
                                            if bDebugMessages == true then LOG(sFunctionRef..': Dist between ACU and nearest enemy to friendly base='..M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition())) end
                                            if M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition()) <= iDistToNearestEnemyThreshold or M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase]) <= iDistThresholdForACU then
                                                if bDebugMessages == true then LOG(sFunctionRef..': Enemy ACU is too close to nearest enemy unit so wont have our SR DF units attack') end
                                                bAttackWithOutrangedDFUnits = false
                                                break
                                            end
                                        end
                                    end
                                    if bAttackWithOutrangedDFUnits then
                                        local bDelaySRInfrontIfNotInRange = false
                                        local oNearestFriendlyUnitToNearestEnemyIfConsolidating
                                        local oEnemyToConsiderForLRUnit
                                        local bCurUnitWantsToConsolidate = false
                                        local iDistFromLRUnitToEnemy --Only used if bDelaySRInfrontIfNotInRange is true
                                        if not(bHaveACUInTroubleAndRecentlyInCombat) and  M28Utilities.IsTableEmpty(tUnitsToSupport) == false then
                                            if not(iOutrangedThreat) then iOutrangedThreat = M28UnitInfo.GetCombatThreatRating(tOutrangedCombatUnits, false, false) end
                                            if bDebugMessages == true then LOG(sFunctionRef..': Considering if we want to consolidate SR units rather than attack, iOutrangedThreat='..iOutrangedThreat..'; iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat) end
                                            if iOutrangedThreat < 0.5 * iAvailableCombatUnitThreat then
                                                if not(iEnemyCombatThreat) then CalculateNearbyEnemyCombatThreatFriendlyDFAndIfFriendlyACUInCombat(tOutrangedCombatUnits) end
                                                if bDebugMessages == true then LOG(sFunctionRef..': iEnemyCombatThreat='..iEnemyCombatThreat) end
                                                if iOutrangedThreat < iEnemyCombatThreat then
                                                    bDelaySRInfrontIfNotInRange = true
                                                    --are units to support in combat? if not get closest one
                                                    local iClosestUnitToSupportDist = 10000
                                                    for iUnit, oUnit in tUnitsToSupport do
                                                        if M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and not(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck] == oNearestEnemyToFriendlyBase) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition()) <= math.max((oUnit[M28UnitInfo.refiCombatRange] or 0), (oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiCombatRange] or 0), 20) then
                                                            bDelaySRInfrontIfNotInRange = false
                                                            break
                                                        else
                                                            iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition())
                                                            if iCurDist < iClosestUnitToSupportDist then
                                                                iClosestUnitToSupportDist = iCurDist
                                                                oNearestFriendlyUnitToNearestEnemyIfConsolidating = oUnit
                                                                if iCurDist < math.max((oUnit[M28UnitInfo.refiCombatRange] or 0), 20, (oNearestEnemyToFriendlyBase[M28UnitInfo.refiCombatRange] or 0)) then
                                                                    break
                                                                end
                                                            end
                                                        end
                                                    end
                                                    if not(oNearestFriendlyUnitToNearestEnemyIfConsolidating) then bDelaySRInfrontIfNotInRange = false end
                                                    if bDebugMessages == true then LOG(sFunctionRef..': iClosestUnitToSupportDist='..iClosestUnitToSupportDist..'; oNearestFriendlyUnitToNearestEnemyIfConsolidating='..(oNearestFriendlyUnitToNearestEnemyIfConsolidating.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oNearestFriendlyUnitToNearestEnemyIfConsolidating) or 'nil')..'; bDelaySRInfrontIfNotInRange='..tostring(bDelaySRInfrontIfNotInRange)) end
                                                    if bDelaySRInfrontIfNotInRange then
                                                        iDistFromLRUnitToEnemy = M28Utilities.GetDistanceBetweenPositions(oNearestFriendlyUnitToNearestEnemyIfConsolidating:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition())
                                                        if M28UnitInfo.IsUnitValid(oNearestFriendlyUnitToNearestEnemyIfConsolidating[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and not(oNearestFriendlyUnitToNearestEnemyIfConsolidating[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck] == oNearestEnemyToFriendlyBase) then
                                                            iCurDist = M28Utilities.GetDistanceBetweenPositions(oNearestFriendlyUnitToNearestEnemyIfConsolidating:GetPosition(), oNearestFriendlyUnitToNearestEnemyIfConsolidating[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition())

                                                            if iCurDist - (oNearestFriendlyUnitToNearestEnemyIfConsolidating[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiCombatRange] or 0) < iDistFromLRUnitToEnemy - (oNearestEnemyToFriendlyBase[M28UnitInfo.refiCombatRange] or 0) then
                                                                oEnemyToConsiderForLRUnit = oNearestFriendlyUnitToNearestEnemyIfConsolidating[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]
                                                                iDistFromLRUnitToEnemy = iCurDist
                                                            else
                                                                oEnemyToConsiderForLRUnit = oNearestEnemyToFriendlyBase
                                                            end
                                                        else
                                                            oEnemyToConsiderForLRUnit = oNearestEnemyToFriendlyBase
                                                        end
                                                        --Check we dont have any SR units in range of this enemy
                                                        for iUnit, oUnit in tOutrangedCombatUnits do
                                                            if M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oEnemyToConsiderForLRUnit:GetPosition()) <= 1 + math.max(oUnit[M28UnitInfo.refiCombatRange], (oEnemyToConsiderForLRUnit[M28UnitInfo.refiCombatRange] or 0)) then
                                                                if bDebugMessages == true then LOG(sFunctionRef..': We have SR unit oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' in range of oEnemyToConsiderForLRUnit='..oEnemyToConsiderForLRUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oEnemyToConsiderForLRUnit)..'; Dist between them='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oEnemyToConsiderForLRUnit:GetPosition())) end
                                                                bDelaySRInfrontIfNotInRange = false
                                                                break
                                                            end
                                                        end
                                                    end
                                                end
                                            end
                                            if bDebugMessages == true then LOG(sFunctionRef..': Finsihed considering bDelaySRInfrontIfNotInRange='..tostring(bDelaySRInfrontIfNotInRange)) end
                                        end
                                        if oNearestEnemyToFriendlyBase and oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedWaterZoneByTeam][iTeam] then M28Navy.RecordWaterZoneTarget(tLZTeamData, iLandZone, iTeam, false, oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedWaterZoneByTeam][iTeam], M28Map.subrefiLZOrWZTAttackingUnit, true) end
                                        for iUnit, oUnit in tOutrangedCombatUnits do
                                            if bCheckIfNearestUnitVisible and not(bUpdateNearestUnit) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam]) <= 18 then bUpdateNearestUnit = true end

                                            if bMoveBlockedNotAttackMove and (oUnit[M28UnitInfo.refbLastShotBlocked] or M28UnitInfo.IsUnitUnderwater(oUnit)) and not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId)) and not(oUnit[M28UnitInfo.refbScoutCombatOverride]) then
                                                M28Orders.IssueTrackedMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], 6, false, 'OBlckM'..iLandZone)
                                                --If we are close to the last known position such that we will be able to see there is no longer a unit there, then update this unit's position for next cycle
                                            else
                                                if oUnit[M28UnitInfo.refbEasyBrain] then
                                                    if not(IgnoreOrderDueToStuckUnit(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])) then
                                                        M28Orders.IssueTrackedAttackMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], 6, false, 'EsySRAM'..iLandZone)
                                                    end
                                                else
                                                    if bConsiderAttackingACU and EntityCategoryContains(M28UnitInfo.refCategoryLandExperimental - M28UnitInfo.refCategorySkirmisher - M28UnitInfo.refCategoryFatboy - M28UnitInfo.refCategoryAbsolver, oUnit.UnitId) and not(oUnit[M28UnitInfo.refbScoutCombatOverride]) and M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), toEnemyACUsNearZone, 6 + oUnit[M28UnitInfo.refiDFRange], iTeam, false, nil, nil, nil, nil, nil) then
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Want to attack ACU with experimental') end
                                                        GetUnitToAttackNearestACUOrOverrideUnit(oUnit)
                                                        --Attackmove (unless we have far more threat in this zone)

                                                    elseif oUnit[M28Air.refiTimeLastDropped] and oUnit[M28UnitInfo.refiIndirectRange] > 0 and GetGameTimeSeconds() - oUnit[M28Air.refiTimeLastDropped] <= 60 and oNearestEnemyStructureToMidpoint then
                                                        SuicideUnitIntoEnemyStructure(oUnit)
                                                    else

                                                        --First check if we want to support LR unit that isnt in combat yet
                                                        bCurUnitWantsToConsolidate = false
                                                        if bDelaySRInfrontIfNotInRange then
                                                            iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oEnemyToConsiderForLRUnit:GetPosition())
                                                            if iCurDist < iDistFromLRUnitToEnemy and iCurDist < iDistFromLRUnitToEnemy + 4 then
                                                                bCurUnitWantsToConsolidate = true
                                                            end
                                                            if bDebugMessages == true then LOG(sFunctionRef..': iCurDist from oEnemyToConsiderForLRUnit='..iCurDist..'; bCurUnitWantsToConsolidate='..tostring(bCurUnitWantsToConsolidate)) end
                                                        end
                                                        if bCurUnitWantsToConsolidate then
                                                            --Move towards the LR unit to support
                                                            --if not(IgnoreOrderDueToStuckUnit(oUnit)) then - decided not to add this in here as we are following LR unit
                                                            local tPositionToMoveTo = M28Utilities.MoveInDirection(oUnit:GetPosition(), M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oNearestFriendlyUnitToNearestEnemyIfConsolidating:GetPosition()), 6, false, false, false)
                                                            if bDebugMessages == true then LOG(sFunctionRef..': Will attack move towards LR unit to support as we are closer to the enemy than they are') end
                                                            M28Orders.IssueTrackedAggressiveMove(oUnit, (tPositionToMoveTo or oNearestFriendlyUnitToNearestEnemyIfConsolidating:GetPosition()), 3, false, 'SRCons'..iLandZone)

                                                        else
                                                            local oTargetToManuallyAttack, bMoveNotManualAttack = GetManualAttackTargetIfWantManualAttack(oUnit)
                                                            oUnit[refoSREnemyTarget] = oTargetToManuallyAttack
                                                            if not(oTargetToManuallyAttack) then oUnit[refoSREnemyTarget] = oNearestEnemyToFriendlyBase end
                                                            oUnit[refiTimeOfSREnemyTarget] = GetGameTimeSeconds()
                                                            if oTargetToManuallyAttack then
                                                                if bMoveNotManualAttack then M28Orders.IssueTrackedMove(oUnit, oTargetToManuallyAttack:GetPosition(), 2, false, 'SRManM', false)
                                                                else
                                                                    DoManualAttack(oUnit, oTargetToManuallyAttack, 'SRManA')
                                                                end
                                                                --M28Orders.IssueTrackedAttack(oUnit, oTargetToManuallyAttack, false, 'SRManA', false)
                                                            elseif iAvailableCombatUnitThreat > 5000 and iAvailableCombatUnitThreat > GetEnemyCombatThreatInAdjacentZones() * 8 and not((oUnit[M28UnitInfo.refiDFRange] or 0) >= 64 or EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryFatboy + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId) or oUnit[M28UnitInfo.refbScoutCombatOverride]) then
                                                                if bDebugMessages == true then LOG(sFunctionRef..': Want to move unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' to SREnemy target='..(oUnit[refoSREnemyTarget].UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oUnit[refoSREnemyTarget]) or 'nil')) end
                                                                if not(IgnoreOrderDueToStuckUnit(oUnit, oUnit[refoSREnemyTarget][M28UnitInfo.reftLastKnownPositionByTeam][iTeam])) then
                                                                    M28Orders.IssueTrackedMove(oUnit, oUnit[refoSREnemyTarget][M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, false, 'SRDFM'..iLandZone, false)
                                                                end
                                                            else
                                                                --Exception - experimentals that are in range of enemy PD
                                                                if EntityCategoryContains(categories.EXPERIMENTAL, oUnit.UnitId) and not(EntityCategoryContains(M28UnitInfo.refCategoryStructure * categories.TECH2 + categories.TECH3 + categories.COMMAND - M28UnitInfo.refCategoryEngineer, oNearestEnemyToFriendlyBase.UnitId)) and GetEnemyCombatThreatInAdjacentZones() >= 5000 then
                                                                    --Want to try and find nearby enemy high value units
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Dealing with experimental '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' so will look for high value enemuy threats nearby to target') end
                                                                    if EntityCategoryContains(categories.EXPERIMENTAL, oUnit.UnitId) and not(EntityCategoryContains(M28UnitInfo.refCategoryStructure * categories.TECH2 + categories.TECH3 + categories.COMMAND - M28UnitInfo.refCategoryEngineer, oNearestEnemyToFriendlyBase.UnitId)) and GetEnemyCombatThreatInAdjacentZones() >= 5000 then
                                                                        local tNearbyHighValueUnits = oUnit:GetAIBrain():GetUnitsAroundPoint(M28UnitInfo.refCategoryLandCombat * categories.TECH3 + M28UnitInfo.refCategoryExperimentalLevel + M28UnitInfo.refCategoryFixedT2Arti + M28UnitInfo.refCategoryStructure * categories.TECH3 - M28UnitInfo.refCategoryFatboy - M28UnitInfo.refCategoryEngineer + M28UnitInfo.refCategoryPD + categories.COMMAND, oUnit:GetPosition(), (oUnit[M28UnitInfo.refiDFRange] or 20) + 15, 'Enemy')
                                                                        local bMoveNotAttack = false
                                                                        if M28Utilities.IsTableEmpty(tNearbyHighValueUnits) == false then
                                                                            local tACUsInNearbyHighValueUnits = EntityCategoryFilterDown(categories.COMMAND, tNearbyHighValueUnits)
                                                                            oTargetToManuallyAttack = nil
                                                                            if M28Utilities.IsTableEmpty( tACUsInNearbyHighValueUnits) == false then
                                                                                oTargetToManuallyAttack, bMoveNotAttack = GetManualAttackTargetIfWantManualAttack(oUnit)
                                                                            end
                                                                            if not(oTargetToManuallyAttack) then
                                                                                oTargetToManuallyAttack = M28Utilities.GetNearestUnit(tNearbyHighValueUnits, oUnit:GetPosition())
                                                                            end
                                                                        end
                                                                        if oTargetToManuallyAttack and not(oTargetToManuallyAttack:IsUnitState('Attached')) and not(M28UnitInfo.IsUnitUnderwater(oTargetToManuallyAttack)) then
                                                                            if not(bMoveNotAttack) and M28Utilities.GetDistanceBetweenPositions(oTargetToManuallyAttack:GetPosition(), oUnit:GetPosition()) <= (oUnit[M28UnitInfo.refiDFRange] or 0) + 1 then
                                                                                DoManualAttack(oUnit, oTargetToManuallyAttack, 'SRManX')
                                                                                --M28Orders.IssueTrackedAttack(oUnit, oTargetToManuallyAttack, false, 'SRManA', false)
                                                                            else
                                                                                M28Orders.IssueTrackedMove(oUnit, oTargetToManuallyAttack:GetPosition(), 10, 'SRxpTO', false)
                                                                            end
                                                                            if bDebugMessages == true then LOG(sFunctionRef..': Targeting oTargetToManuallyAttack='..oTargetToManuallyAttack.UnitId..M28UnitInfo.GetUnitLifetimeCount(oTargetToManuallyAttack)) end
                                                                        else
                                                                            if not(IgnoreOrderDueToStuckUnit(oUnit, oUnit[refoSREnemyTarget][M28UnitInfo.reftLastKnownPositionByTeam][iTeam])) then
                                                                                if oUnit[M28UnitInfo.refiWeaponScanRange] and oUnit[M28UnitInfo.refiWeaponScanRange] + 5 < oUnit[M28UnitInfo.refiCombatRange] then
                                                                                    ConsiderManualAttackInsteadOfAttackMove(oUnit, oUnit[refoSREnemyTarget], oUnit[refoSREnemyTarget][M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, 'SRDFEA')
                                                                                else
                                                                                    M28Orders.IssueTrackedAggressiveMove(oUnit, oUnit[refoSREnemyTarget][M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, false, 'SRDFEA'..iLandZone)
                                                                                end
                                                                            end
                                                                        end
                                                                    else
                                                                        if bDebugMessages == true then LOG(sFunctionRef..': Targeting nearest SR enemy target via attack move, target='..oUnit[refoSREnemyTarget].UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit[refoSREnemyTarget])) end
                                                                        if not(IgnoreOrderDueToStuckUnit(oUnit, oUnit[refoSREnemyTarget][M28UnitInfo.reftLastKnownPositionByTeam][iTeam])) then
                                                                            if oUnit[M28UnitInfo.refiWeaponScanRange] and oUnit[M28UnitInfo.refiWeaponScanRange] + 5 < oUnit[M28UnitInfo.refiCombatRange] then
                                                                                ConsiderManualAttackInsteadOfAttackMove(oUnit, oUnit[refoSREnemyTarget], oUnit[refoSREnemyTarget][M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, 'SRDFExA')
                                                                            else
                                                                                M28Orders.IssueTrackedAggressiveMove(oUnit, oUnit[refoSREnemyTarget][M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, false, 'SRDFExA'..iLandZone)
                                                                            end
                                                                        end
                                                                    end
                                                                else
                                                                    if not(IgnoreOrderDueToStuckUnit(oUnit, oUnit[refoSREnemyTarget][M28UnitInfo.reftLastKnownPositionByTeam][iTeam])) then
                                                                        if oUnit[M28UnitInfo.refiWeaponScanRange] and oUnit[M28UnitInfo.refiWeaponScanRange] + 5 < oUnit[M28UnitInfo.refiCombatRange] then
                                                                            ConsiderManualAttackInsteadOfAttackMove(oUnit, oUnit[refoSREnemyTarget], oUnit[refoSREnemyTarget][M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, 'SRDFA')
                                                                        else
                                                                            M28Orders.IssueTrackedAggressiveMove(oUnit, oUnit[refoSREnemyTarget][M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, false, 'SRDFA'..iLandZone)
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
                                        --Arent attacking enemy with SR units so just want to be nearby to be ready to support
                                        if bDebugMessages == true then LOG(sFunctionRef..': Is table of units to support empty='..tostring(M28Utilities.IsTableEmpty(tUnitsToSupport))) end
                                        if bAreInScenario1 and M28Utilities.IsTableEmpty(tUnitsToSupport) == false then
                                            --Short range DF units can stay back and provide support - stay inbetween our long range DF units and the rally point

                                            local iCurDist
                                            local iClosestDist = 100000
                                            local oClosestUnit
                                            local iDistToRetreat = 10
                                            local bNearestEnemyIsExperimental = false
                                            if EntityCategoryContains(M28UnitInfo.refCategoryLandExperimental, oNearestEnemyToFriendlyBase.UnitId) then
                                                bNearestEnemyIsExperimental = true
                                            end

                                            local tNearbyEnemyDFExperimentals = {}
                                            local bEnemyHasNearbyExperimentals = false
                                            if oNearestEnemyToFriendlyBase and M28Utilities.IsTableEmpty(tLZTeamData[M28Map.reftoNearestDFEnemies]) == false then
                                                tNearbyEnemyDFExperimentals = EntityCategoryFilterDown(M28UnitInfo.refCategoryLandExperimental, tLZTeamData[M28Map.reftoNearestDFEnemies])
                                                if M28Utilities.IsTableEmpty(tNearbyEnemyDFExperimentals) == false then
                                                    bEnemyHasNearbyExperimentals = true
                                                end
                                            end

                                            local tSRRallyOverride --Used if nearest enemy is a similar angle as our closest friendly base
                                            if oNearestEnemyToFriendlyBase then
                                                local oClosestLRToRally
                                                local iClosestLRToRally = 100000
                                                for iLRUnit, oLRUnit in tUnitsToSupport do
                                                    iCurDist = M28Utilities.GetRoughDistanceBetweenPositions(oLRUnit:GetPosition(), tAmphibiousRallyPoint)
                                                    if iCurDist < iClosestLRToRally then
                                                        iClosestLRToRally = iCurDist
                                                        oClosestLRToRally = oLRUnit
                                                    end
                                                end
                                                local iAngleToRally = M28Utilities.GetAngleFromAToB(oClosestLRToRally:GetPosition(), tAmphibiousRallyPoint)
                                                local iAngleToNearestEnemy = M28Utilities.GetAngleFromAToB(oClosestLRToRally:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition())
                                                if bDebugMessages == true then LOG(sFunctionRef..': oClosestLRToRally='..oClosestLRToRally.UnitId..M28UnitInfo.GetUnitLifetimeCount(oClosestLRToRally)..'; iAngleToRally='..iAngleToRally..'; iAngleToNearestEnemy='..iAngleToNearestEnemy..'; Angle dif='..M28Utilities.GetAngleDifference(iAngleToRally, iAngleToNearestEnemy)) end
                                                if M28Utilities.GetAngleDifference(iAngleToRally, iAngleToNearestEnemy) <= 90 then
                                                    tSRRallyOverride = M28Utilities.MoveInDirection(oClosestLRToRally:GetPosition(), iAngleToNearestEnemy + 180, 20, true, nil, not(M28Map.bIsCampaignMap))
                                                    if bDebugMessages == true then
                                                        LOG(sFunctionRef..': Land label of tSRRallyOverride='..(NavUtils.GetTerrainLabel(M28Map.refPathingTypeLand, tSRRallyOverride) or 'nil')..'; Island ref of this LZ='..(tLZData[M28Map.subrefLZIslandRef] or 'nil'))
                                                        --M28Utilities.DrawLocation(tSRRallyOverride)
                                                    end
                                                    if tSRRallyOverride and NavUtils.GetTerrainLabel(M28Map.refPathingTypeLand, tSRRallyOverride) == tLZData[M28Map.subrefLZIslandRef] then
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Setting SR rally override so we go away from the nearest enemy to our base due to risk otherwise that we move closer to that enemy by moving towards the rally') end
                                                    else
                                                        tSRRallyOverride = nil
                                                    end
                                                end
                                            end

                                            --Expand units to support to include friendly units in an adjacent zone if that zone has mobile DF units that outrange our SR threshold (as long ranged units and skirmishers are assigned to the zone they are in)
                                            local iAdjacentRangeThreshold = iDFRangeOverrideForScenario1 or iEnemyBestDFRange
                                            if M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZAdjacentLandZones]) == false then
                                                local iDistToClosestEnemyFromMidpointThreshold = M28Utilities.GetDistanceBetweenPositions(tLZData[M28Map.subrefMidpoint], oNearestEnemyToFriendlyBase:GetPosition()) + 10
                                                for _, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                                                    --Is this zone closer to the nearest enemy than our current zone?
                                                    local tAdjLZData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ]
                                                    if M28Utilities.GetDistanceBetweenPositions(tAdjLZData[M28Map.subrefMidpoint], oNearestEnemyToFriendlyBase:GetPosition()) <= iDistToClosestEnemyFromMidpointThreshold then
                                                        local tAdjLZTeamData = tAdjLZData[M28Map.subrefLZTeamData][iTeam]
                                                        local bHaveLRUnit = false
                                                        if tAdjLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal] > 0 and M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.subrefLZTAlliedCombatUnits]) == false and M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.subrefLZThreatAllyMobileDFByRange]) == false then
                                                            for iRange, iThreat in tAdjLZTeamData[M28Map.subrefLZThreatAllyMobileDFByRange] do
                                                                if iRange >= iAdjacentRangeThreshold and iThreat > 0 then
                                                                    bHaveLRUnit = true
                                                                    break
                                                                end
                                                            end
                                                        end
                                                        if bHaveLRUnit then
                                                            for iAdjUnit, oAdjUnit in tAdjLZTeamData[M28Map.subrefLZTAlliedCombatUnits] do
                                                                if oAdjUnit[M28UnitInfo.refiDFRange] and oAdjUnit[M28UnitInfo.refiDFRange] > iAdjacentRangeThreshold and not(oAdjUnit[refiCurrentAssignmentPlateauAndLZ][2] == iLandZone) and not(oAdjUnit.Dead) then
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Adding unit in adjacent zone to units to support, oAdjUnit='..oAdjUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oAdjUnit)..' with range='..oAdjUnit[M28UnitInfo.refiDFRange]) end
                                                                    table.insert(tUnitsToSupport, oAdjUnit)
                                                                end
                                                            end
                                                        end
                                                        if M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.subrefAlliedACU]) == false then
                                                            if not(tAdjLZTeamData[M28Map.subrefLZbCoreBase]) or not(M28Team.tTeamData[iTeam][M28Team.refbDangerousForACUs]) then --no point supporting an ACU hiding in our base
                                                                for iAdjACU, oAdjACU in tAdjLZTeamData[M28Map.subrefAlliedACU] do
                                                                    --If ACU isnt the longest range it wont be included as a unit to support, but we still want to cover it
                                                                    if not(oAdjACU[M28ACU.refiTimeLastWantedToRun]) or GetGameTimeSeconds() - oAdjACU[M28ACU.refiTimeLastWantedToRun] >= 10 or (oAdjACU[M28UnitInfo.refiLastWeaponEvent] and GetGameTimeSeconds() - oAdjACU[M28UnitInfo.refiLastWeaponEvent] <= 10) or tAdjLZTeamData[M28Map.refbACUInTrouble] then
                                                                        table.insert(tUnitsToSupport, oAdjACU)
                                                                    end
                                                                end
                                                            end
                                                        end
                                                    end
                                                end
                                            end
                                            if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefAlliedACU]) == false then
                                                if not(tLZTeamData[M28Map.subrefLZbCoreBase]) or tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] > 0 or not(M28Team.tTeamData[iTeam][M28Team.refbDangerousForACUs]) then --no point supporting an ACU hiding in our base
                                                    for iACU, oACU in tLZTeamData[M28Map.subrefAlliedACU] do
                                                        --If ACU isnt the longest range it wont be included as a unit to support, but we still want to cover it
                                                        if not(oACU[M28ACU.refiTimeLastWantedToRun]) or GetGameTimeSeconds() - oACU[M28ACU.refiTimeLastWantedToRun] >= 10 or (oACU[M28UnitInfo.refiLastWeaponEvent] and GetGameTimeSeconds() - oACU[M28UnitInfo.refiLastWeaponEvent] <= 10) or tLZTeamData[M28Map.refbACUInTrouble] then
                                                            table.insert(tUnitsToSupport, oACU)
                                                        end
                                                    end
                                                end
                                            end

                                            for iSRUnit, oSRUnit in tOutrangedCombatUnits do
                                                --If we are close to the last known position such that we will be able to see there is no longer a unit there, then update this unit's position for next cycle
                                                if bCheckIfNearestUnitVisible and not(bUpdateNearestUnit) and M28Utilities.GetDistanceBetweenPositions(oSRUnit:GetPosition(), oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam]) <= 18 then bUpdateNearestUnit = true end
                                                iClosestDist = 100000
                                                for iLRUnit, oLRUnit in tUnitsToSupport do
                                                    iCurDist = M28Utilities.GetRoughDistanceBetweenPositions(oSRUnit:GetPosition(), oLRUnit:GetPosition())
                                                    if iCurDist < iClosestDist then
                                                        iClosestDist = iCurDist
                                                        oClosestUnit = oLRUnit
                                                    end
                                                end
                                                if bNearestEnemyIsACU then iDistToRetreat = 20
                                                elseif bNearestEnemyIsExperimental and not(EntityCategoryContains(M28UnitInfo.refCategoryLandExperimental, oSRUnit.UnitId)) then iDistToRetreat = 18
                                                elseif tSRRallyOverride then iDistToRetreat = 15
                                                else iDistToRetreat = 10
                                                end
                                                if bDebugMessages == true then LOG(sFunctionRef..': oSRUnit='..oSRUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oSRUnit)..'; oSRUnit[M28UnitInfo.refbCanKite]='..tostring(oSRUnit[M28UnitInfo.refbCanKite] or false)..'; iClosestDist='..iClosestDist..'; oClosestUnit='..(oClosestUnit.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oClosestUnit))..'; do we have an amphibious oSRUnit='..tostring(EntityCategoryContains(M28UnitInfo.refCategoryAllAmphibiousAndNavy, oSRUnit.UnitId))..'; iDistToRetreat='..iDistToRetreat..'; Is special micro active for SR unit='..tostring(oSRUnit[M28UnitInfo.refbSpecialMicroActive] or false)..'; Time since micro started='..GetGameTimeSeconds() - (oSRUnit[M28UnitInfo.refiGameTimeMicroStarted] or 0)) end
                                                if oSRUnit[M28UnitInfo.refbEasyBrain] then
                                                    oSRUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                    M28Orders.IssueTrackedAttackMove(oSRUnit, M28Utilities.MoveInDirection(oClosestUnit:GetPosition(), M28Utilities.GetAngleFromAToB(oClosestUnit:GetPosition(), (tSRRallyOverride or tRallyPoint)), iDistToRetreat, true, false, true), 4, false, 'SReASup'..iLandZone)
                                                    if bDebugMessages == true then LOG(sFunctionRef..': M28Easy so will just attackmove to support oClosestUnit') end
                                                elseif oSRUnit[M28Air.refiTimeLastDropped] and oSRUnit[M28UnitInfo.refiIndirectRange] > 0 and GetGameTimeSeconds() - oSRUnit[M28Air.refiTimeLastDropped] <= 60 and oNearestEnemyStructureToMidpoint then
                                                    SuicideUnitIntoEnemyStructure(oSRUnit)
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Will suicide into enemy structure') end
                                                else
                                                    if (bConsiderAttackingACU or oSRUnit[M28UnitInfo.refiUnitMassCost] >= 17000 and oSRUnit[M28UnitInfo.refiDFRange] <= 64 and M28Utilities.IsTableEmpty(toEnemyACUsNearZone) == false) and not(oSRUnit[M28UnitInfo.refbLastShotBlocked]) and EntityCategoryContains(M28UnitInfo.refCategoryLandExperimental - M28UnitInfo.refCategorySkirmisher - M28UnitInfo.refCategoryFatboy - M28UnitInfo.refCategoryAbsolver, oSRUnit.UnitId) and not(oSRUnit[M28UnitInfo.refbScoutCombatOverride]) and M28Conditions.CloseToEnemyUnit(oSRUnit:GetPosition(), toEnemyACUsNearZone, 6 + oSRUnit[M28UnitInfo.refiDFRange], iTeam, false, nil, nil, nil, nil, nil) then
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Have an experimental we want to attack enemy ACU with') end
                                                        GetUnitToAttackNearestACUOrOverrideUnit(oSRUnit)
                                                        --Non-fatboy experimental - if we are almost in range of enemy experimental unit then attack
                                                    elseif bEnemyHasNearbyExperimentals and EntityCategoryContains(M28UnitInfo.refCategoryLandExperimental + M28UnitInfo.refCategoryLandCombat * categories.TECH3 - M28UnitInfo.refCategorySkirmisher - M28UnitInfo.refCategoryFatboy - M28UnitInfo.refCategoryAbsolver, oSRUnit.UnitId) and not(oSRUnit[M28UnitInfo.refbScoutCombatOverride]) and M28Conditions.CloseToEnemyUnit(oSRUnit:GetPosition(), tNearbyEnemyDFExperimentals, 5, iTeam, true, math.min(oSRUnit[M28UnitInfo.refiDFRange] or 20) - 5, oSRUnit, oSRUnit) then

                                                        --Consider manual attack target
                                                        local oTargetToManuallyAttack, bMoveNotManualAttack = GetManualAttackTargetIfWantManualAttack(oSRUnit, oSRUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) or oNearestEnemyToFriendlyBase
                                                        if bMoveNotManualAttack == nil and oTargetToManuallyAttack == oNearestEnemyToFriendlyBase and oNearestEnemyToFriendlyBase then bMoveNotManualAttack = true end

                                                        --Consider moving instead of attacking if not well within range
                                                        if bDebugMessages == true then LOG(sFunctionRef..': SR unit Want to attack or move towards enemy manual attack target, dist to target='..M28Utilities.GetDistanceBetweenPositions(oTargetToManuallyAttack:GetPosition(), oSRUnit:GetPosition())..'; Our DF range='..oSRUnit[M28UnitInfo.refiDFRange]..'; oTargetToManuallyAttack='..(oTargetToManuallyAttack.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oTargetToManuallyAttack) or 'nil')..'; bMoveNotManualAttack='..tostring(bMoveNotManualAttack)) end
                                                        if not(oTargetToManuallyAttack) or bMoveNotManualAttack or M28Utilities.GetDistanceBetweenPositions(oTargetToManuallyAttack:GetPosition(), oSRUnit:GetPosition()) > oSRUnit[M28UnitInfo.refiDFRange] - 5 then
                                                            M28Orders.IssueTrackedMove(oSRUnit, (oTargetToManuallyAttack or oNearestEnemyToFriendlyBase)[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], 6, false, 'ExpSRM'..iLandZone)
                                                        else
                                                            DoManualAttack(oSRUnit, oTargetToManuallyAttack, 'ExpSRA')
                                                        end
                                                    elseif EntityCategoryContains(M28UnitInfo.refCategoryAllAmphibiousAndNavy, oSRUnit.UnitId) then
                                                        oSRUnit[M28UnitInfo.refiTimeLastTriedRetreating] = GetGameTimeSeconds()
                                                        if oSRUnit[M28UnitInfo.refbCanKite] then
                                                            if bDebugMessages == true then
                                                                LOG(sFunctionRef..': Want unit to move towards tAmphibiousRallyPoint, position to move to towards this='..repru(M28Utilities.MoveInDirection(oClosestUnit:GetPosition(), M28Utilities.GetAngleFromAToB(oClosestUnit:GetPosition(), (tSRRallyOverride or tAmphibiousRallyPoint)), 5, true, false, true))..'; cur position='..repru(oSRUnit:GetPosition())..'; Last orders='..reprs(oSRUnit[M28Orders.reftiLastOrders])..'; Angle from cur position to new position='..M28Utilities.GetAngleFromAToB(oSRUnit:GetPosition(), tAmphibiousRallyPoint)..'; IgnoreOrderDueToStuckUnit(oSRUnit)='..tostring(IgnoreOrderDueToStuckUnit(oSRUnit) or false))
                                                                if M28UnitInfo.GetUnitLifetimeCount(oSRUnit) == 15 then M28Utilities.DrawLocation((tSRRallyOverride or tAmphibiousRallyPoint)) end
                                                            end
                                                            --if not(IgnoreOrderDueToStuckUnit(oSRUnit)) then --(removed in v129 as was having cases of SR units suiciding into enemy due to this, and since we are here we want the SR unit to run from enemy and dont have enough threat to overwhelm enemy
                                                            M28Orders.IssueTrackedMove(oSRUnit, M28Utilities.MoveInDirection(oClosestUnit:GetPosition(), M28Utilities.GetAngleFromAToB(oClosestUnit:GetPosition(), (tSRRallyOverride or tAmphibiousRallyPoint)), iDistToRetreat, true, false, true), 5, false, 'ASRSup'..iLandZone)
                                                            --end
                                                        else
                                                            if bDebugMessages == true then LOG(sFunctionRef..': Will do attackmove to support our unit with longer range') end
                                                            --if not(IgnoreOrderDueToStuckUnit(oSRUnit)) then
                                                            M28Orders.IssueTrackedAttackMove(oSRUnit, M28Utilities.MoveInDirection(oClosestUnit:GetPosition(), M28Utilities.GetAngleFromAToB(oClosestUnit:GetPosition(), (tSRRallyOverride or tAmphibiousRallyPoint)), iDistToRetreat, true, false, true), 5, false, 'AASRSup'..iLandZone)
                                                            --end
                                                        end

                                                    else
                                                        oSRUnit[M28UnitInfo.refiTimeLastTriedRetreating] = GetGameTimeSeconds()
                                                        if oSRUnit[M28UnitInfo.refbCanKite] then
                                                            --if not(IgnoreOrderDueToStuckUnit(oSRUnit)) then --(removed in v129 as was having cases of SR units suiciding into enemy due to this, and since we are here we want the SR unit to run from enemy and dont have enough threat to overwhelm enemy
                                                            M28Orders.IssueTrackedMove(oSRUnit, M28Utilities.MoveInDirection(oClosestUnit:GetPosition(), M28Utilities.GetAngleFromAToB(oClosestUnit:GetPosition(), (tSRRallyOverride or tRallyPoint)), iDistToRetreat, true, false, true), 4, false, 'SRSup'..iLandZone)
                                                            --end
                                                        else
                                                            --if not(IgnoreOrderDueToStuckUnit(oSRUnit)) then
                                                            M28Orders.IssueTrackedAttackMove(oSRUnit, M28Utilities.MoveInDirection(oClosestUnit:GetPosition(), M28Utilities.GetAngleFromAToB(oClosestUnit:GetPosition(), (tSRRallyOverride or tRallyPoint)), iDistToRetreat, true, false, true), 4, false, 'SRASup'..iLandZone)
                                                            --end
                                                        end
                                                    end
                                                end
                                            end
                                            if not(bAreInScenario1) then --redundancy in case this could happen
                                                if bDebugMessages == true then LOG(sFunctionRef..': Will ignore the decision to cancel scenario 1 as already given our main units who outrange enemy their orders, and was just doing SR unit orders that we changed our mind') end
                                                bAreInScenario1 = true
                                            end
                                        else
                                            --Maybe the units have micro active so arent being included? or we have same range as enemy? havent traced back the code to confirm; however bAttackWithOutrangedDFUnits will be false if have got to here
                                            M28Utilities.ErrorHandler('We dont want to attack with outranged SR units, but somehow think we outrange the enemy with DF units, but have no DF units with a long range, so will cancel scenario1 status, P'..iPlateau..'Z'..iLandZone, true)
                                            bAreInScenario1 = false
                                            if bDebugMessages == true then LOG(sFunctionRef..': we dont want to attack with outranged SR units so cancellign scenario1') end
                                        end
                                    end
                                end
                            end

                            if math.max(tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal]* 0.7,tLZTeamData[M28Map.subrefThreatEnemyDFStructures] + tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal])  * 1.5 > iAvailableCombatUnitThreat then
                                bWantReinforcements = true
                                if bDebugMessages == true then LOG(sFunctionRef..': Want reinforcements as enemy combat DF exceeds our combat rating, tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal]='..tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal]..'; Our combat units rating='..iAvailableCombatUnitThreat) end
                            end

                            if bUpdateNearestUnit and aiBrain then
                                --[[if M28Utilities.IsTableEmpty(M28Team.tTeamData[iTeam][M28Team.subreftoFriendlyActiveM28Brains]) == false then
                                    local aiBrain = M28Team.GetFirstActiveM28Brain(iTeam)
                                    if aiBrain then--]]
                                M28Team.UpdateUnitLastKnownPosition(aiBrain, oNearestEnemyToFriendlyBase, true)
                                --[[end
                            else
                                M28Utilities.ErrorHandler('No active M28 brain')
                            end--]]
                            end
                        end
                    end
                end
                if not(bAreInScenario1) then
                    --SCENARIO 2 - we dont outrange enemy with DF, but have slightly more threat than them, or have nowhere left to run
                    local bAttackWithEverything = false
                    if bSuicideIntoFatboyOrACU and oClosestFatboyOrACUInIslandToSuicideInto then
                        if bDebugMessages == true then LOG(sFunctionRef..': We want to suicide into enemy fatboy or ACU') end
                        bAttackWithEverything = true
                    elseif tLZTeamData[M28Map.subrefLZbCoreBase] and (M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefTEnemyUnits]) == false or M28UnitInfo.GetCombatThreatRating(tAvailableCombatUnits) >= 2500) and ((tLZTeamData[M28Map.subrefLZThreatEnemyBestStructureDFRange] or 0) == 0 or (GetGameTimeSeconds() >= 600 or (GetGameTimeSeconds() >= 300 / M28Team.tTeamData[iTeam][M28Team.refiHighestBrainBuildMultiplier] and not(M28Map.bIsCampaignMap)))) then
                        --Attack with everything if enemy has any units in core zone, or close to core zone
                        if bDebugMessages == true then LOG(sFunctionRef..': Core base, so attack if enemies here, is table of enemy units empty='..tostring(M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefTEnemyUnits]))) end
                        if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefTEnemyUnits]) == false then
                            bAttackWithEverything = true
                        else
                            if bDebugMessages == true then LOG(sFunctionRef..': No enemies in this zone, distance of nearest enemy to midpoint='..M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), tLZData[M28Map.subrefMidpoint])..'; tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal]='..tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal]..'; Is nearest structure to midpoint valid='..tostring(M28UnitInfo.IsUnitValid(oNearestEnemyStructureToMidpoint))..'; tLZTeamData[M28Map.subrefLZThreatEnemyBestStructureDFRange]='..tLZTeamData[M28Map.subrefLZThreatEnemyBestStructureDFRange]) end

                            if oNearestEnemyToFriendlyBase then
                                local iDistToNearestEnemy
                                iDistToNearestEnemy = M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), tLZData[M28Map.subrefMidpoint])
                                if iDistToNearestEnemy <= 80 or (iDistToNearestEnemy <= 120 and tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal] <= 300) or (iDistToNearestEnemy <= 130 and EntityCategoryContains(M28UnitInfo.refCategoryFixedT2Arti, oNearestEnemyToFriendlyBase.UnitId)) then
                                    --Attack with everything unless nearest enemy unit is a structure and we have indirect threat in this zone or that zone that outranges it

                                    bAttackWithEverything = true
                                elseif oNearestEnemyStructureToMidpoint and M28Utilities.GetDistanceBetweenPositions(oNearestEnemyStructureToMidpoint:GetPosition(), tLZData[M28Map.subrefMidpoint]) <= 160 and iFriendlyBestMobileIndirectRange >= 50 then
                                    bAttackWithEverything = true
                                end
                                if bDebugMessages == true and oNearestEnemyStructureToMidpoint then LOG(sFunctionRef..': oNearestEnemyStructureToMidpoint='..oNearestEnemyStructureToMidpoint.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyStructureToMidpoint)..'; Distance to midpoint='..M28Utilities.GetDistanceBetweenPositions(oNearestEnemyStructureToMidpoint:GetPosition(), tLZData[M28Map.subrefMidpoint])..'; IF range='..iFriendlyBestMobileIndirectRange..'; bAttackWithEverything='..tostring(bAttackWithEverything)) end
                            end
                            if not(bAttackWithEverything) then
                                --Still attack if we have significant threat
                                if table.getn(tAvailableCombatUnits) >= 60 then bAttackWithEverything = true end
                            end
                        end
                    else
                        --Are we close to a core zone and enemy has a structure threat in this zone and we haev indirect fire?
                        if bDebugMessages == true and oNearestEnemyStructureToMidpoint then LOG(sFunctionRef..': Non core zone, oNearestEnemyStructureToMidpoint'..oNearestEnemyStructureToMidpoint.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyStructureToMidpoint)..'; Dist to closest friendly base from this zone midpoint='..M28Utilities.GetDistanceBetweenPositions(tLZData[M28Map.subrefMidpoint], tLZTeamData[M28Map.reftClosestFriendlyBase])..'; Enemy structure value='..tLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass] >= 100) end
                        if oNearestEnemyStructureToMidpoint and iFriendlyBestMobileIndirectRange >= 50 and tLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass] >= 100 and M28Utilities.GetDistanceBetweenPositions(tLZData[M28Map.subrefMidpoint], tLZTeamData[M28Map.reftClosestFriendlyBase]) <= 175 then
                            bAttackWithEverything = true
                        end
                    end
                    local bConsolidateAtMidpoint = false
                    local bOnlyAttackWithUnitsInThisZone = false
                    local bAttackWithLowerThreatRatio = true
                    CalculateNearbyEnemyCombatThreatFriendlyDFAndIfFriendlyACUInCombat()
                    if iOurDFAndT1ArtiCombatThreat > 0 and M28Utilities.IsTableEmpty(tOurDFAndT1ArtiUnits) == false then
                        local iOurDFAndT1ArtiUnits = table.getn(tOurDFAndT1ArtiUnits)
                        if not(bAttackWithEverything) and iOurDFAndT1ArtiUnits >= 125 and iOurDFAndT1ArtiUnits - table.getn(tLZTeamData[M28Map.subrefTEnemyUnits]) >= 50 and (M28Utilities.IsTableEmpty(tLZTeamData[M28Map.reftoNearestDFEnemies]) or table.getn(tLZTeamData[M28Map.reftoNearestDFEnemies]) < iOurDFAndT1ArtiUnits * 0.25) then bAttackWithEverything = true end
                        if bDebugMessages == true then LOG(sFunctionRef..': Deciding whether to attack with everything - pre firebase and beachhead adjust bAttackWithEverything='..tostring(bAttackWithEverything)..'; iOurDFAndT1ArtiCombatThreat='..iOurDFAndT1ArtiCombatThreat..'; iEnemyCombatThreat='..iEnemyCombatThreat..'; iFirebaseThreatAdjust='..iFirebaseThreatAdjust..'; bHaveSignificantCombatCloserToFirebase='..tostring(bHaveSignificantCombatCloserToFirebase)..'; tLZTeamData[M28Map.subrefLZTValue]='..tLZTeamData[M28Map.subrefLZTValue]..'; Have enough threat to attack (ignoring lower modifier for if nearby ACU or if this zone has PD)='..tostring(M28Conditions.HaveEnoughThreatToAttack(iPlateau, iLandZone, tLZData, tLZTeamData, iOurDFAndT1ArtiCombatThreat, iEnemyCombatThreat, math.max(iFirebaseThreatAdjust, (tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] or 0)), bHaveSignificantCombatCloserToFirebase, iTeam))..'; oNearestEnemyToFriendlyBase='..oNearestEnemyToFriendlyBase.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase)..'; Is brain civilian='..tostring(M28Conditions.IsCivilianBrain(oNearestEnemyToFriendlyBase:GetAIBrain()))..'; iClosestFriendlyUnitToAnEnemyFirebase='..(iClosestFriendlyUnitToAnEnemyFirebase or 'nil')..'; iFirebaseThreatAdjust='..(iFirebaseThreatAdjust or 'nil')) end
                        if not(bAttackWithEverything) and (not(EntityCategoryContains(M28UnitInfo.refCategoryPD, oNearestEnemyToFriendlyBase.UnitId)) or not(M28Conditions.IsCivilianBrain(oNearestEnemyToFriendlyBase:GetAIBrain()))) then
                            if M28Utilities.IsTableEmpty(toEnemyACUsNearZone) == false then bAttackWithLowerThreatRatio = false
                            elseif M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefThreatEnemyDFStructures]) == false then bAttackWithLowerThreatRatio = false
                            end
                            --HaveEnoughThreatToAttack(iPlateau, iLandZone, tLZData, tLZTeamData, iOurCombatThreat,             iEnemyCombatThreat, iFirebaseThreatAdjust,                                                                       bHaveSignificantCombatCloserToFirebase, iTeam, iOptionalOverrideDefaultThreatRatioWanted, bOptionalUseSlightlyLowerThreatRatio)
                            if M28Conditions.HaveEnoughThreatToAttack(iPlateau, iLandZone, tLZData, tLZTeamData, iOurDFAndT1ArtiCombatThreat, iEnemyCombatThreat, math.max(iFirebaseThreatAdjust, (tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] or 0)), bHaveSignificantCombatCloserToFirebase, iTeam, nil,                                        bAttackWithLowerThreatRatio) then
                                --Extra check if have a firebase - only want to include friendly units that are near our closest unit to enemy firebase
                                if iClosestFriendlyUnitToAnEnemyFirebase <= 170 and iFirebaseThreatAdjust > 0 then
                                    --Get new combat threat based on allied mobile DF and indirect fire units around this unit
                                    local iSearchRange = math.max(40, math.min(140, 15 + table.getn(tOurDFAndT1ArtiUnits)))

                                    local iNearbyCombatThreat = math.min(iOurDFAndT1ArtiCombatThreat, M28UnitInfo.GetCombatThreatRating(M28Team.tTeamData[iTeam][M28Team.subreftoFriendlyActiveM28Brains][1]:GetUnitsAroundPoint(M28UnitInfo.refCategoryLandCombat, oClosestFriendlyUnitToAnEnemyFirebase:GetPosition(), iSearchRange, 'Ally'), false))
                                    if bDebugMessages == true then LOG(sFunctionRef..': Nearby combat threat='..iNearbyCombatThreat..'; iEnemyCombatThreat='..iEnemyCombatThreat) end
                                    if iNearbyCombatThreat > iEnemyCombatThreat * 1.5 or (iNearbyCombatThreat > iEnemyCombatThreat * 1.15 and iNearbyCombatThreat >= 20000) or (iNearbyCombatThreat > iEnemyCombatThreat and bHaveSignificantCombatCloserToFirebase) then
                                        bAttackWithEverything = true
                                        if bDebugMessages == true then LOG(sFunctionRef..': Nearby combat threat is greater than enemy, so will attack with everything') end
                                    else
                                        bAttackWithEverything = false
                                        bConsolidateAtMidpoint = true
                                        if bDebugMessages == true then LOG(sFunctionRef..': Want to consolidate at midpoint instead of attacking with everything') end
                                    end
                                else
                                    bAttackWithEverything = true
                                    if bDebugMessages == true then LOG(sFunctionRef..': Have enough threat to attack, and non earby enemy firebase, so will attack with everything') end
                                end
                                --Extra check if enemy has ACU, to avoid feeding it mass if we only have a slight combat advantage
                                if bAttackWithEverything and not(bConsiderAttackingACU) and M28Utilities.IsTableEmpty(toEnemyACUsNearZone) == false and iOurDFAndT1ArtiCombatThreat < math.max(iEnemyCombatThreat * 2, iEnemyCombatThreat + 600) and iFirebaseThreatAdjust == 0 then
                                    if bDebugMessages == true then LOG(sFunctionRef..': enemy has ACU so want to be more cautious, is the closest enemy an ACU='..tostring(EntityCategoryContains(categories.COMMAND, oNearestEnemyToFriendlyBase.UnitId))) end
                                    if EntityCategoryContains(categories.COMMAND, oNearestEnemyToFriendlyBase.UnitId) then
                                        if M28UnitInfo.GetUnitHealthPercent(oNearestEnemyToFriendlyBase) >= 0.3 and ((oNearestEnemyToFriendlyBase[M28ACU.refiUpgradeCount] or 0) >= 2 or M28UnitInfo.GetUnitHealthPercent(oNearestEnemyToFriendlyBase) >= 0.5) then
                                            bAttackWithEverything = false
                                        end
                                    else
                                        --Exception - enemy ACU isnt the closest enemy unit, and is far enough away from the closest enemy unit that we can potentially attack to do some damage to it
                                        local iDistThresholdForACU = M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase]) - 30
                                        local iDistToNearestEnemyThreshold = 30
                                        if EntityCategoryContains(M28UnitInfo.refCategoryStructure, oNearestEnemyToFriendlyBase.UnitId) and (oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 0) <= 10 then
                                            iDistThresholdForACU = iDistThresholdForACU + 7
                                            iDistToNearestEnemyThreshold = iDistToNearestEnemyThreshold - 7
                                        end
                                        for iACU, oACU in toEnemyACUsNearZone do
                                            if bDebugMessages == true then LOG(sFunctionRef..': Checking if enemy ACU near closest enemy unit, oACU owned by '..oACU:GetAIBrain().Nickname..' is dist='..M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase])..' from friendly base, and dist='..M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition())..' from nearest enemy, iDistToNearestEnemyThreshold='..iDistToNearestEnemyThreshold..'; ACU health%='..M28UnitInfo.GetUnitHealthPercent(oACU)) end
                                            if M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase]) <= iDistThresholdForACU or M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition()) <= iDistToNearestEnemyThreshold and (M28UnitInfo.GetUnitHealthPercent(oACU) >= 0.3 and ((oACU[M28ACU.refiUpgradeCount] or 0) >= 1 or M28UnitInfo.GetUnitHealthPercent(oACU) >= 0.5 or M28Conditions.CanUnitUseOvercharge(oACU:GetAIBrain(), oACU, tLZTeamData))) then
                                                if bDebugMessages == true then LOG(sFunctionRef..': Enemy ACU is too close to nearest enemy unit so wont have our units attack') end
                                                bAttackWithEverything = false
                                                break
                                            end
                                        end
                                    end
                                end
                            end
                            --NOTE: We have "suicide into mex logic" later on; however htis also does a similar thing but is intended to mean units like microbots will be more aggressive early on to target engis and mexes
                            if bDebugMessages == true then LOG(sFunctionRef..': Deciding if we want to try attacking exposed enemy unit, iOurDFAndT1ArtiCombatThreat='..iOurDFAndT1ArtiCombatThreat..'; iEnemyCombatThreat='..iEnemyCombatThreat..'; iFirebaseThreatAdjust='..iFirebaseThreatAdjust..'; oNearestEnemyToFriendlyBase='..oNearestEnemyToFriendlyBase.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase)..'; is table of shields covering empty='..tostring(M28Utilities.IsTableEmpty(oNearestEnemyToFriendlyBase[M28Building.reftoShieldsProvidingCoverage]))) end
                            if not(bAttackWithEverything) and iOurDFAndT1ArtiCombatThreat > 0 and iOurDFAndT1ArtiCombatThreat <= 3500 and iEnemyCombatThreat + (tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] or 0) <= 5000 and (iFirebaseThreatAdjust == 0 or (EntityCategoryContains(M28UnitInfo.refCategoryStructure, oNearestEnemyToFriendlyBase.UnitId) and M28Utilities.IsTableEmpty(oNearestEnemyToFriendlyBase[M28Building.reftoShieldsProvidingCoverage])) and (tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] or 0) == 0 and oNearestEnemyToFriendlyBase and EntityCategoryContains(M28UnitInfo.refCategoryEngineer + M28UnitInfo.refCategoryStructure - categories.DIRECTFIRE, oNearestEnemyToFriendlyBase.UnitId)) then
                                local iDistToNearestEnemyDFUnitLessRange = 10000
                                local oClosestDFEnemy
                                if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.reftoNearestDFEnemies]) == false then
                                    local iCurDistLessRange
                                    for iEnemy, oEnemy in tLZTeamData[M28Map.reftoNearestDFEnemies] do
                                        iCurDistLessRange = M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), tLZData[M28Map.subrefMidpoint]) - (oEnemy[M28UnitInfo.refiDFRange] or 0)
                                        if iCurDistLessRange < iDistToNearestEnemyDFUnitLessRange then
                                            iDistToNearestEnemyDFUnitLessRange = iCurDistLessRange
                                            oClosestDFEnemy = oEnemy
                                        end
                                    end
                                end
                                local iDistToNearestEnemy = M28Utilities.GetDistanceBetweenPositions(tLZData[M28Map.subrefMidpoint], oNearestEnemyToFriendlyBase:GetPosition())
                                if bDebugMessages == true then LOG(sFunctionRef..': iDistToNearestEnemy='..iDistToNearestEnemy..'; iDistToNearestEnemyDFUnitLessRange='..iDistToNearestEnemyDFUnitLessRange..'; oClosestDFEnemy='..(oClosestDFEnemy.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oClosestDFEnemy) or 'nil')) end
                                if iDistToNearestEnemyDFUnitLessRange > iDistToNearestEnemy + 25 then
                                    --Good chance we can attack the enemy engi/mex before we die
                                    bAttackWithEverything = true
                                    if bDebugMessages == true then LOG(sFunctionRef..': Will try and attack nearest enemy unit') end
                                    --LABs - if closest enemy is at a significantly different angle, then we can potentially still raid (will only c onsider if we have low combat threat for cpu performance reasons and also to avoid a big mass donation)
                                elseif iDistToNearestEnemyDFUnitLessRange >= 50 and iOurDFAndT1ArtiCombatThreat <= 200 and oClosestDFEnemy then
                                    --Get the closet friendly unit to the midpoint
                                    local iClosestFriendlyDist = 1000
                                    local oClosestFriendlyCombat
                                    for iUnit, oUnit in tAvailableCombatUnits do
                                        if (oUnit[M28UnitInfo.refiDFRange] or 0) > 0 or ((oUnit[M28UnitInfo.refiIndirectRange] or 0) > 0 and EntityCategoryContains(categories.TECH1, oUnit.UnitId)) then
                                            iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tLZData[M28Map.subrefMidpoint])
                                            if iCurDist < iClosestFriendlyDist then
                                                iClosestFriendlyDist = iCurDist
                                                oClosestFriendlyCombat = oUnit
                                            end
                                        end
                                    end
                                    local iAngleFromFriendlyToDFEnemy = M28Utilities.GetAngleFromAToB(oClosestFriendlyCombat:GetPosition(), oClosestDFEnemy:GetPosition())
                                    local iAngleFromFriendlyToNearestEnemy = M28Utilities.GetAngleFromAToB(oClosestFriendlyCombat:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition())
                                    local iAngleDif = M28Utilities.GetAngleDifference(iAngleFromFriendlyToDFEnemy, iAngleFromFriendlyToNearestEnemy)
                                    if bDebugMessages == true then LOG(sFunctionRef..':iAngleFromFriendlyToDFEnemy='..iAngleFromFriendlyToDFEnemy..'; iAngleFromFriendlyToNearestEnemy='..iAngleFromFriendlyToNearestEnemy..'; Dist from friendly unit to closest df enemy='..M28Utilities.GetDistanceBetweenPositions(oClosestFriendlyCombat:GetPosition(), oClosestDFEnemy:GetPosition())..'; Dist from closest DF enemy to nearest enemy='..M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oClosestDFEnemy:GetPosition())..'; oClosestDFEnemy DF range='..oClosestDFEnemy[M28UnitInfo.refiDFRange]..'; oClosestFriendlyCombat='..oClosestFriendlyCombat.UnitId..M28UnitInfo.GetUnitLifetimeCount(oClosestFriendlyCombat)..'; Dist from DF enemy to nearest enemy, less DF range='..M28Utilities.GetDistanceBetweenPositions(oClosestDFEnemy:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition())) end
                                    if M28Utilities.GetDistanceBetweenPositions(oClosestDFEnemy:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition()) - oClosestDFEnemy[M28UnitInfo.refiDFRange] + oClosestDFEnemy[M28UnitInfo.refiDFRange] >= 20 and M28Utilities.GetDistanceBetweenPositions(oClosestFriendlyCombat:GetPosition(), oClosestDFEnemy:GetPosition()) - oClosestDFEnemy[M28UnitInfo.refiDFRange] >= 10 then
                                        if iAngleDif >= 70 or iAngleDif <= 30 then --if angle dif <=20 then enemy DF unit is likely behind the nearest enemy unit (so we are ok to attack); if angle is >=45 then hopefully it is at too far of an angle to be able to easily assist if we advance?
                                            if bDebugMessages == true then LOG(sFunctionRef..': Closest DF seems too far out of position to help so will attack') end
                                            bAttackWithEverything = true
                                        end
                                    end
                                end
                            end
                        end

                        --Enemy in a nearby zone - include that zone threat when deciding whether to attack
                        if bAttackWithEverything and not(bSuicideIntoFatboyOrACU) then
                            if oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] and not(oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone) and oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1] == iPlateau then
                                if bDebugMessages == true then LOG(sFunctionRef..': Nearest enemy is in a different zone but the same plateau, so will check threat of that zone and revert the attack with everything flag if it is too much, iEnemyCombatThreat before update='..iEnemyCombatThreat) end
                                local tNearestEnemyLZData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2]]
                                local tNearestEnemyLZTeamData = tNearestEnemyLZData[M28Map.subrefLZTeamData][iTeam]
                                iEnemyCombatThreat = math.max(iEnemyCombatThreat, tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] + tNearestEnemyLZTeamData[M28Map.subrefTThreatEnemyCombatTotal])
                                if bDebugMessages == true then LOG(sFunctionRef..': iEnemyCombatThreat after update='..iEnemyCombatThreat..'; iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat..'; iFirebaseThreatAdjust='..iFirebaseThreatAdjust..'; threat of tSkirmisherDFEnemies='..M28UnitInfo.GetCombatThreatRating(tSkirmisherDFEnemies, true, false)..'; Mass value of skirmisher enemies='..M28UnitInfo.GetMassCostOfUnits(tSkirmisherDFEnemies, true)) end
                                if iEnemyCombatThreat * 1.4 >= iAvailableCombatUnitThreat and (iFirebaseThreatAdjust == 0 or iEnemyCombatThreat >= iAvailableCombatUnitThreat) and not(bConsiderAttackingACU and oNearestEnemyToFriendlyBase.UnitId and EntityCategoryContains(categories.COMMAND, oNearestEnemyToFriendlyBase.UnitId) and M28UnitInfo.GetUnitHealthPercent(oNearestEnemyToFriendlyBase) <= 0.75) then
                                    bAttackWithEverything = false
                                    if bDebugMessages == true then LOG(sFunctionRef..': Changing flag back to false due to enemy unit in a dif zone that has a significant threat in it') end
                                end
                            end
                            --Extra check - if take threat of skirmisher enemies, is it higher than our available combat threat? (but ignore if we are attacking ACU)
                            if bAttackWithEverything and not(bConsiderAttackingACU and oNearestEnemyToFriendlyBase.UnitId and EntityCategoryContains(categories.COMMAND, oNearestEnemyToFriendlyBase.UnitId) and M28UnitInfo.GetUnitHealthPercent(oNearestEnemyToFriendlyBase) <= 0.75) then
                                local iEnemyThreatBasedOnSkirmisherEnemies = M28UnitInfo.GetCombatThreatRating(tSkirmisherDFEnemies, true, false)
                                if iEnemyThreatBasedOnSkirmisherEnemies * 1.5 > iAvailableCombatUnitThreat then
                                    --Do a detailed check based on skirmisher enemies that are close to being in range of the closest enemy unit
                                    local iMassOfNearbySkirmisherEnemies = 0
                                    for iEnemy, oEnemy in tSkirmisherDFEnemies do
                                        if not(oEnemy.Dead) and M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition()) - (oEnemy[M28UnitInfo.refiCombatRange] or 0) <= 30 then
                                            iMassOfNearbySkirmisherEnemies = iMassOfNearbySkirmisherEnemies + (oEnemy[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oEnemy))
                                        end
                                    end
                                    if bDebugMessages == true then LOG(sFunctionRef..': Inconsistent enemy threat values so will play it safe and not attack if mass of enemy DF units near the nearest enemy is high enough, iMassOfNearbySkirmisherEnemies='..iMassOfNearbySkirmisherEnemies..'; iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat..'; iEnemyThreatBasedOnSkirmisherEnemies='..iEnemyThreatBasedOnSkirmisherEnemies) end
                                    if iMassOfNearbySkirmisherEnemies * 1.3 >= iAvailableCombatUnitThreat then
                                        bAttackWithEverything = false
                                        if bDebugMessages == true then LOG(sFunctionRef..': Wont attack with everything afterall') end
                                    elseif iMassOfNearbySkirmisherEnemies * 2 >= iAvailableCombatUnitThreat then
                                        --Calculate our threat more precisely, based on the short ranged directfire units we have
                                        local toTempSRDFUnits = {}
                                        for iUnit, oUnit in tAvailableCombatUnits do
                                            if (oUnit[M28UnitInfo.refiDFRange] or 0) < iEnemyBestDFRange or (oUnit[M28UnitInfo.refiDFRange] == iEnemyBestDFRange and not(bAttackWithSameRange)) then
                                                table.insert(toTempSRDFUnits, oUnit)
                                            end
                                        end
                                        local iOurDFThreatWithWorseRange = 0
                                        if M28Utilities.IsTableEmpty(toTempSRDFUnits) == false then
                                            iOurDFThreatWithWorseRange = M28UnitInfo.GetCombatThreatRating(toTempSRDFUnits, false)
                                        end
                                        if bDebugMessages == true then LOG(sFunctionRef..': iOurDFThreatWithWorseRange='..iOurDFThreatWithWorseRange..'; iMassOfNearbySkirmisherEnemies='..iMassOfNearbySkirmisherEnemies) end
                                        if iMassOfNearbySkirmisherEnemies * 1.2 > iOurDFThreatWithWorseRange then
                                            bAttackWithEverything = false
                                            if bDebugMessages == true then LOG(sFunctionRef..': Wont attack with everything as our units that outrange enemy arent strong enough yet') end
                                        elseif iEnemyThreatBasedOnSkirmisherEnemies > iOurDFThreatWithWorseRange and iOurDFThreatWithWorseRange > 50 then
                                            --Check how much nearby DF threat we have - get oru closest SR unit to the nearest enemy unit, and then get units within 30 of that
                                            local oClosestSRFriendlyToEnemy
                                            local iClosestSRFriendlyDistLessRange = 10000
                                            local iCurDist
                                            for iUnit, oUnit in toTempSRDFUnits do
                                                iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition()) - (oUnit[M28UnitInfo.refiDFRange] or 0)
                                                if iCurDist < iClosestSRFriendlyDistLessRange then
                                                    iClosestSRFriendlyDistLessRange = iCurDist
                                                    oClosestSRFriendlyToEnemy = oUnit
                                                end
                                            end
                                            local toNearbySRDFUnits = {}
                                            for iUnit, oUnit in toTempSRDFUnits do
                                                iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestSRFriendlyToEnemy:GetPosition())
                                                if iCurDist < 30 then
                                                    table.insert(toNearbySRDFUnits, oUnit)
                                                end
                                            end
                                            local iThreatOfNearbyFriendlySR = M28UnitInfo.GetCombatThreatRating(toNearbySRDFUnits, false)
                                            if bDebugMessages == true then LOG(sFunctionRef..': iThreatOfNearbyFriendlySR='..iThreatOfNearbyFriendlySR..'; oClosestSRFriendlyToEnemy='..(oClosestSRFriendlyToEnemy.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oClosestSRFriendlyToEnemy) or 'nil')..'; iClosestSRFriendlyDistLessRange='..iClosestSRFriendlyDistLessRange) end
                                            if iMassOfNearbySkirmisherEnemies * 1.2 > iThreatOfNearbyFriendlySR and (iClosestSRFriendlyDistLessRange >= 5 or iMassOfNearbySkirmisherEnemies > iThreatOfNearbyFriendlySR) then
                                                bAttackWithEverything = false
                                                if bDebugMessages == true then LOG(sFunctionRef..': Wont attack with everything as our shorter ranged units are spread out too much') end
                                            end
                                        end
                                    end
                                end
                            end
                        end


                        --Enemy close to our base, with a firebase, and we have experimental level threat that has a lifetime count of 1 - do a more detailed assessment
                        if bDebugMessages == true then LOG(sFunctionRef..': Considering whether to be aggressive with 1st experimental if relevant, iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat..'; iEnemyCombatThreat='..iEnemyCombatThreat..'; oNearestEnemyToFriendlyBase='..(oNearestEnemyToFriendlyBase.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase) or 'nil')..'; This zone mod dist='..tLZTeamData[M28Map.refiModDistancePercent] <= 0.25..'; Constructed exp count='..M28Team.tTeamData[iTeam][M28Team.refiConstructedExperimentalCount]) end
                        if not(bAttackWithEverything) and iAvailableCombatUnitThreat >= 5000 and iEnemyCombatThreat <= 40000 and oNearestEnemyToFriendlyBase and tLZTeamData[M28Map.refiModDistancePercent] <= 0.25 and iAvailableCombatUnitThreat > iEnemyCombatThreat * 0.5 and M28Team.tTeamData[iTeam][M28Team.refiConstructedExperimentalCount] <= 3 and M28Team.tTeamData[iTeam][M28Team.refiConstructedExperimentalCount] >= 1 then
                            local toFriendlySRExperimentals = EntityCategoryFilterDown(M28UnitInfo.refCategoryLandExperimental - M28UnitInfo.refCategoryFatboy - M28UnitInfo.refCategoryMegalith, tAvailableCombatUnits)
                            if bDebugMessages == true then LOG(sFunctionRef..': is table of SR exp empty='..tostring(M28Utilities.IsTableEmpty(toFriendlySRExperimentals))) end
                            if M28Utilities.IsTableEmpty(toFriendlySRExperimentals) == false then
                                --Do we have an EXP with LC = 1 (want to be more aggressive with the first exp)?
                                local oClosestSRExpToEnemy
                                local iClosestSRExpToEnemy = 1000
                                for iExp, oExp in toFriendlySRExperimentals do
                                    if M28UnitInfo.GetUnitLifetimeCount(oExp) == 1 and (oExp[M28UnitInfo.refiDFRange] or 0) <= 60 and ((oExp[M28UnitInfo.refiDFRange] or 0) > 0 or oExp[M28UnitInfo.refiCombatRange] <= 60) then
                                        iCurDist = M28Utilities.GetDistanceBetweenPositions(oExp:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition())
                                        if iCurDist <= iClosestSRExpToEnemy then
                                            oClosestSRExpToEnemy = oExp
                                            iClosestSRExpToEnemy = iCurDist
                                        end
                                    end
                                end
                                if bDebugMessages == true then LOG(sFunctionRef..': oClosestSRExpToEnemy='..oClosestSRExpToEnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oClosestSRExpToEnemy)..'; iClosestSRExpToEnemy='..iClosestSRExpToEnemy..'; oClosestSRExpToEnemy[M28UnitInfo.refiDFRange]='..oClosestSRExpToEnemy[M28UnitInfo.refiDFRange]) end
                                if oClosestSRExpToEnemy and iClosestSRExpToEnemy - (oClosestSRExpToEnemy[M28UnitInfo.refiDFRange] or oClosestSRExpToEnemy[M28UnitInfo.refiCombatRange]) <= 40 then --we are within 40 of being in range of an enemy
                                    --Get precise threat calc - assume we get into range of the closest enemy, and then consider all DF enemies around the closest enemy who are within 10 of being in range of that position - do we expect to win the fight with this unit alone?
                                    local tInRangeOfEnemyPosition
                                    if iClosestSRExpToEnemy - oClosestSRExpToEnemy[M28UnitInfo.refiDFRange] <= 1 then
                                        tInRangeOfEnemyPosition = oClosestSRExpToEnemy:GetPosition()
                                    else
                                        local iAngleToEnemy = M28Utilities.GetAngleFromAToB(oClosestSRExpToEnemy:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition())
                                        tInRangeOfEnemyPosition = M28Utilities.MoveInDirection(oClosestSRExpToEnemy:GetPosition(), iAngleToEnemy, iClosestSRExpToEnemy - oClosestSRExpToEnemy[M28UnitInfo.refiDFRange], true, true, M28Map.bIsCampaignMap)
                                        if tInRangeOfEnemyPosition and not(NavUtils.GetLabel(M28Map.refPathingTypeLand, tInRangeOfEnemyPosition) == tLZData[M28Map.subrefLZIslandRef]) then tInRangeOfEnemyPosition= nil end
                                    end
                                    if tInRangeOfEnemyPosition then
                                        local tTargetPositionLZData, tTargetPositionLZTeamData = M28Map.GetLandOrWaterZoneData(tInRangeOfEnemyPosition, true, iTeam)
                                        if tTargetPositionLZTeamData then
                                            local tEnemyDFUnitsNearTarget = {}
                                            local tbEntityIDIncluded = {}
                                            if M28Utilities.IsTableEmpty(tTargetPositionLZTeamData[M28Map.reftoNearestDFEnemies]) == false then
                                                for iUnit, oUnit in tTargetPositionLZTeamData[M28Map.reftoNearestDFEnemies] do
                                                    if not(oUnit.Dead) and (oUnit[M28UnitInfo.refiDFRange] or 0) >= 10 and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tInRangeOfEnemyPosition) - oUnit[M28UnitInfo.refiDFRange] <= 15 then --Within 15 of being in range
                                                        table.insert(tEnemyDFUnitsNearTarget, oUnit)
                                                        tbEntityIDIncluded[oUnit.EntityId] = true
                                                    end
                                                end
                                            end
                                            if M28Utilities.IsTableEmpty(tTargetPositionLZData[M28Map.subrefLZAdjacentLandZones]) == false then
                                                for _, iAdjLZ in tTargetPositionLZData[M28Map.subrefLZAdjacentLandZones] do
                                                    local tAdjLZTeamData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam]
                                                    if M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.reftoNearestDFEnemies]) == false then
                                                        for iUnit, oUnit in tAdjLZTeamData[M28Map.reftoNearestDFEnemies] do
                                                            if not(oUnit.Dead) and (oUnit[M28UnitInfo.refiDFRange] or 0) >= 10 and not(tbEntityIDIncluded[oUnit.EntityId]) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tInRangeOfEnemyPosition) - oUnit[M28UnitInfo.refiDFRange] <= 10 then --Within 10 of being in range
                                                                table.insert(tEnemyDFUnitsNearTarget, oUnit)
                                                            end
                                                        end
                                                    end
                                                end
                                            end
                                            local iEnemyThreatWithinRange = M28UnitInfo.GetCombatThreatRating(tEnemyDFUnitsNearTarget, true, false)
                                            local iOurExpThreat = M28UnitInfo.GetCombatThreatRating({oClosestSRExpToEnemy}, false, false)
                                            if bDebugMessages == true then LOG(sFunctionRef..': oClosestSRExpToEnemy='..oClosestSRExpToEnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oClosestSRExpToEnemy)..'; iEnemyThreatWithinRange='..iEnemyThreatWithinRange..'; iOurExpThreat='..iOurExpThreat..'; iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat..'; Mod dist of this zone='..tLZTeamData[M28Map.refiModDistancePercent]..'; Mod dist of target zone='..tTargetPositionLZTeamData[M28Map.refiModDistancePercent]..'; iClosestSRExpToEnemy='..iClosestSRExpToEnemy..'; oClosestSRExpToEnemy[M28UnitInfo.refiDFRange]='..oClosestSRExpToEnemy[M28UnitInfo.refiDFRange]) end
                                            if (iOurExpThreat > iEnemyThreatWithinRange or iOurExpThreat + (iAvailableCombatUnitThreat - iOurExpThreat) * 0.4 > iEnemyThreatWithinRange * 1.1
                                                    --Monkeylord further exception as we might be able to close in distance on enemy without being seen; and similarly ythotha who deathball might damage enemy; but only consider if mod dist low enough that we are desparate
                                                    or (tTargetPositionLZTeamData[M28Map.refiModDistancePercent] <= 0.2 and EntityCategoryContains(M28UnitInfo.refCategoryMonkeylord + M28UnitInfo.refCategoryYthotha, oClosestSRExpToEnemy.UnitId) and iOurExpThreat > iEnemyThreatWithinRange * 0.8 and (iOurExpThreat > iEnemyThreatWithinRange * (0.8 + (0.95 - 0.8) * math.max(0, (iClosestSRExpToEnemy - oClosestSRExpToEnemy[M28UnitInfo.refiDFRange])) / 40))))
                                                    and (iEnemyThreatWithinRange <= 2000 or M28Utilities.IsTableEmpty(M28UnitInfo.refCategoryLandExperimental - M28UnitInfo.refCategoryFatboy, tEnemyDFUnitsNearTarget))

                                            then
                                                if bDebugMessages == true then LOG(sFunctionRef..': will try attacking with everything afterall') end
                                                bAttackWithEverything = true
                                            end
                                        end
                                    end
                                end
                            end
                        end

                        --Include threat of friendly zones attacking the same target - if this is enough to change our decision on whether to attack, then
                        if bDebugMessages == true then LOG(sFunctionRef..': Decision before including other zones with same target='..tostring(bAttackWithEverything)..'; iLandZone='..iLandZone..'; oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam]=P'..(oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1] or 'nil')..'Z'..(oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] or 'nil')) end
                        if not(bAttackWithEverything) and oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1] == iPlateau then
                            local iLikelyTargetZone = oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2]
                            local iAdjMobileDFThreat = GetAdjacentNearbyMobileDFThreatWithSameZoneTarget(iLikelyTargetZone)


                            if bDebugMessages == true then LOG(sFunctionRef..': iAdjMobileDFThreat='..(iAdjMobileDFThreat or 'nil')) end
                            if iAdjMobileDFThreat > 40 then
                                --M28Conditions.HaveEnoughThreatToAttack(iPlateau, iLandZone, tLZData, tLZTeamData, iOurCombatThreat,                                     iEnemyCombatThreat, iFirebaseThreatAdjust,                                                                              bHaveSignificantCombatCloserToFirebase, iTeam, iOptionalOverrideDefaultThreatRatioWanted, bOptionalUseSlightlyLowerThreatRatio)
                                bAttackWithEverything = M28Conditions.HaveEnoughThreatToAttack(iPlateau, iLandZone, tLZData, tLZTeamData, iOurDFAndT1ArtiCombatThreat + iAdjMobileDFThreat, iEnemyCombatThreat, math.max(iFirebaseThreatAdjust, (tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] or 0)), bHaveSignificantCombatCloserToFirebase, iTeam,    nil,                                        bAttackWithLowerThreatRatio)
                                if bDebugMessages == true then LOG(sFunctionRef..': bAttackWithEverything after including adjacent zones iwth same target='..tostring(bAttackWithEverything or false)) end
                            end
                        end

                        if bDebugMessages == true then LOG(sFunctionRef..': bAttackWithEverything after initial assessment='..tostring(bAttackWithEverything)..'; tLZTeamData[M28Map.refbIslandBeachhead]='..tostring(tLZTeamData[M28Map.refbIslandBeachhead] or false)) end
                        if not(bAttackWithEverything) and tLZTeamData[M28Map.refbIslandBeachhead] then
                            --May have units nearby underwater that want to include
                            local iSearchRange = math.max(40, math.min(140, 15 + table.getn(tOurDFAndT1ArtiUnits)))

                            local oClosestFriendlyToEnemy
                            local iCurDist
                            local iClosestDist = 100000
                            for iUnit, oUnit in tAvailableCombatUnits do
                                iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tLZData[M28Map.subrefMidpoint])
                                if iCurDist < iClosestDist then
                                    iClosestDist = iCurDist
                                    oClosestFriendlyToEnemy = oUnit
                                end
                            end
                            local iNearbyCombatThreat = math.max(iOurDFAndT1ArtiCombatThreat, M28UnitInfo.GetCombatThreatRating(M28Team.tTeamData[iTeam][M28Team.subreftoFriendlyActiveM28Brains][1]:GetUnitsAroundPoint(M28UnitInfo.refCategoryLandCombat, oClosestFriendlyToEnemy:GetPosition(), iSearchRange, 'Ally'), false))
                            --Are there significant units left out of the normal threat calculation e.g. due to an amphibious assault with friendly units nearby in the water? If so then consider attacking
                            if iOurDFAndT1ArtiCombatThreat < iNearbyCombatThreat * 1.25 then
                                if iNearbyCombatThreat > iEnemyCombatThreat then
                                    bAttackWithEverything = true
                                elseif iNearbyCombatThreat > 1.2 * math.max(tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] * 0.5, tLZTeamData[M28Map.subrefThreatEnemyDFStructures] + tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal]) and tLZTeamData[M28Map.subrefbDangerousEnemiesInThisLZ] then
                                    bAttackWithEverything = true
                                end
                            end
                            if bDebugMessages == true then LOG(sFunctionRef..': Island beachhead Nearby combat threat='..iNearbyCombatThreat..'; iEnemyCombatThreat='..iEnemyCombatThreat..'; tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal]='..tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal]..'; tLZTeamData[M28Map.subrefThreatEnemyDFStructures]='..tLZTeamData[M28Map.subrefThreatEnemyDFStructures]..'; tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal]='..tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal]..'; bAttackWithEverythign='..tostring(bAttackWithEverything)..'; tLZTeamData[M28Map.subrefbDangerousEnemiesInThisLZ]='..tostring(tLZTeamData[M28Map.subrefbDangerousEnemiesInThisLZ])) end
                        end
                        --Dont have a massive army - consider staying if enemy has mexes in this zone and we have more threat than enemy threat that is just in this zone
                        if not(bAttackWithEverything) and iOurDFAndT1ArtiCombatThreat < 10000 and iOurDFAndT1ArtiCombatThreat > (tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 0) and tLZData[M28Map.subrefLZOrWZMexCount] > 0 and tLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass] > 10 then
                            local bCouldDoSomeDamage = false
                            local tEnemyBuildings = EntityCategoryFilterDown(M28UnitInfo.refCategoryStructure - M28UnitInfo.refCategoryPD - M28UnitInfo.refCategoryStructureAA - M28UnitInfo.refCategoryFactory, tLZTeamData[M28Map.subrefTEnemyUnits])
                            if M28Utilities.IsTableEmpty(tEnemyBuildings) == false then
                                for iUnit, oUnit in tEnemyBuildings do
                                    if oUnit:GetFractionComplete() == 1 then
                                        bCouldDoSomeDamage = true
                                        if bDebugMessages == true then LOG(sFunctionRef..': Will consider being more aggressive as enemy has buildings we could try and kill even if overall we might be outnumbered soon') end
                                        break
                                    end
                                end
                            end
                            if bCouldDoSomeDamage then
                                --Would our retreat path take us somewhere dangerous? in which case stay and attack
                                local tAdjacentZoneRally = GetNearestLandRallyPoint(tLZData, iTeam, iPlateau, iLandZone, 1, false)
                                if M28Utilities.IsTableEmpty(tAdjacentZoneRally) then
                                    bAttackWithEverything = true
                                    if bDebugMessages == true then LOG(sFunctionRef..': Nowhere to retreat so will attack to try and do some damage') end
                                else
                                    local tAdjacentRallyData, tAdjacentRallyTeamData = M28Map.GetLandOrWaterZoneData(tAdjacentZoneRally, true, iTeam)
                                    if bDebugMessages == true then LOG(sFunctionRef..': Enemy combat in adj rally point zone='..tAdjacentRallyTeamData[M28Map.subrefTThreatEnemyCombatTotal]..'; iOurDFAndT1ArtiCombatThreat='..iOurDFAndT1ArtiCombatThreat) end
                                    if tAdjacentRallyTeamData[M28Map.subrefTThreatEnemyCombatTotal] >= 0.4 * iOurDFAndT1ArtiCombatThreat then
                                        if bDebugMessages == true then LOG(sFunctionRef..': Is dangerous to retreat so might as well attack and try and do some damage') end
                                        bAttackWithEverything = true
                                    end
                                end
                                if bAttackWithEverything then bOnlyAttackWithUnitsInThisZone = true end --This is needed to e.g. stop fatboy from suiciding into enemy mexes despite facing a major enemy threat in an adjacent zone (happened in v118)
                            end
                        end

                        if iOurDFAndT1ArtiCombatThreat < iEnemyCombatThreat * 1.4 or not(bAttackWithEverything) or (iEnemyCombatThreat >= 5000 and iOurDFAndT1ArtiCombatThreat < 7000 + math.max(0, (iEnemyCombatThreat - 15000)) * 3.5 + math.min(10000, iEnemyCombatThreat - 5000) * 2.5) then
                            bWantReinforcements = true
                            if bDebugMessages == true then LOG(sFunctionRef..': Want reinforcements as iOurDFAndT1ArtiCombatThreat='..iOurDFAndT1ArtiCombatThreat..'; iEnemyCombatThreat='..iEnemyCombatThreat) end
                        end

                        --Attack with everythign if ACU is in trouble and in combat
                        if bHaveACUInTroubleAndRecentlyInCombat then
                            bAttackWithEverything = true
                            if bDebugMessages == true then LOG(sFunctionRef..': Will attack with everything as ACU is in trouble') end
                        end
                        if bDebugMessages == true then LOG(sFunctionRef..': We dont outrange enemy, considering if we have much more threat than them, iEnemyCombatThreat='..iEnemyCombatThreat..'; iOurDFAndT1ArtiCombatThreat='..iOurDFAndT1ArtiCombatThreat..'; bWantReinforcements='..tostring(bWantReinforcements)..'; bAttackWithEverything='..tostring(bAttackWithEverything)..'; iClosestFriendlyUnitToAnEnemyFirebase='..iClosestFriendlyUnitToAnEnemyFirebase..'; iFirebaseThreatAdjust='..iFirebaseThreatAdjust..'; bHaveACUInTroubleAndRecentlyInCombat='..tostring(bHaveACUInTroubleAndRecentlyInCombat or false)..'; tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat]='..tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat]..'; bAttackWithEverything='..tostring(bAttackWithEverything)) end
                        --Early game where enemy might outrange us slightly e.g. unupgraded ACU vs t1 tanks
                        if not(bAttackWithEverything) and iEnemyBestDFRange <= 22 and (tLZTeamData[M28Map.subrefLZThreatEnemyBestStructureDFRange] or 0) == 0 and iOurDFAndT1ArtiCombatThreat > math.max(900, iEnemyCombatThreat * 1.2) then
                            if bDebugMessages == true then LOG(sFunctionRef..': Enemy still is relatively short range so press attack') end
                            bAttackWithEverything = true
                        end

                        --More precise check in earlier-mid stages of game to avoid retreating from most of map due e.g. to enemy ACU that is nearby, but not near enough to stop us attacking the nearest enemy
                        if not(bAttackWithEverything) and (M28Map.iMapSize <= 512 or (GetGameTimeSeconds() <= 1200 and not(M28Utilities.bCPUPerformanceMode))) and (tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] or 0) == 0 and iOurDFAndT1ArtiCombatThreat <= 5000 and M28Team.tTeamData[iTeam][M28Team.refiConstructedExperimentalCount] == 0 and M28Utilities.IsTableEmpty(tSkirmisherDFEnemies) == false and oNearestEnemyToFriendlyBase and (oNearestEnemyToFriendlyBase[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oNearestEnemyToFriendlyBase)) < 0.5 * iOurDFAndT1ArtiCombatThreat then
                            --Get threat within 20 of being in range of the closest enemy unit
                            local toEnemiesNearNearestEnemy = {}
                            local iDistThreshold = 16 + math.max(0, math.min(14, iEnemyBestDFRange - 20))
                            local iCurCombatUnits = table.getn(tAvailableCombatUnits)
                            if iCurCombatUnits >= 10 then iDistThreshold = iDistThreshold + iCurCombatUnits / 10 end

                            for iUnit, oUnit in tSkirmisherDFEnemies do
                                if M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition()) - oUnit[M28UnitInfo.refiCombatRange] <= iDistThreshold then
                                    table.insert(toEnemiesNearNearestEnemy, oUnit)
                                end
                            end
                            local iThreatOfEnemiesNearestClosestEnemy = M28UnitInfo.GetCombatThreatRating(toEnemiesNearNearestEnemy, true)
                            if bDebugMessages == true then LOG(sFunctionRef..': iThreatOfEnemiesNearestClosestEnemy='..iThreatOfEnemiesNearestClosestEnemy..'; iOurDFAndT1ArtiCombatThreat='..iOurDFAndT1ArtiCombatThreat..'; iDistThreshold='..iDistThreshold) end
                            if iThreatOfEnemiesNearestClosestEnemy < 0.5 * iOurDFAndT1ArtiCombatThreat then
                                --Get our closest unit to the enemy, and get all friendly units within a similar distance to the nearest enemy
                                local oClosestFriendlyDFToEnemy
                                local iClosestToEnemyDist = 10000
                                local iCurDist
                                for iUnit, oUnit in tAvailableCombatUnits do
                                    if (oUnit[M28UnitInfo.refiDFRange] or 0) > 0 then
                                        iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition()) - oUnit[M28UnitInfo.refiCombatRange]
                                        if iCurDist < iClosestToEnemyDist then
                                            iClosestToEnemyDist = iCurDist
                                            oClosestFriendlyDFToEnemy = oUnit
                                        end
                                    end
                                end
                                if oClosestFriendlyDFToEnemy then
                                    if iDistThreshold < 40 then iDistThreshold = math.min(40, iDistThreshold + 10) end --We arent including range for friendly units so icnrease the distance
                                    local toFriendlyUnitsNearOurClosestUnit = {}
                                    for iUnit, oUnit in tAvailableCombatUnits do
                                        if (oUnit[M28UnitInfo.refiDFRange] or 0) > 0 then
                                            iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestFriendlyDFToEnemy:GetPosition())
                                            if iCurDist < iDistThreshold then
                                                table.insert(toFriendlyUnitsNearOurClosestUnit, oUnit)
                                            end
                                        end
                                    end
                                    local iFriendlyDFThreatNearFriendlyUnit = M28UnitInfo.GetCombatThreatRating(toFriendlyUnitsNearOurClosestUnit, false)
                                    if bDebugMessages == true then LOG(sFunctionRef..': iFriendlyDFThreatNearFriendlyUnit='..iFriendlyDFThreatNearFriendlyUnit..'; iThreatOfEnemiesNearestClosestEnemy='..iThreatOfEnemiesNearestClosestEnemy) end
                                    if iFriendlyDFThreatNearFriendlyUnit * 0.5 > iThreatOfEnemiesNearestClosestEnemy then
                                        bAttackWithEverything = true
                                        if bDebugMessages == true then LOG(sFunctionRef..': If we attack the nearest enemy units we should be able to overwhelm them despite enemy having stronger overall force nearby') end
                                    end
                                end
                            end
                        end
                    else
                        if tLZTeamData[M28Map.subrefbEnemiesInThisOrAdjacentLZ] then
                            bWantReinforcements = true
                            if bDebugMessages == true then LOG(sFunctionRef..': We have no friendly units in this LZ but enemy has units here or adjacent LZ so want reinforcements. iFriendlyBestMobileIndirectRange='..iFriendlyBestMobileIndirectRange..'; Is there a valid enemy structure to midpoint='..tostring(M28UnitInfo.IsUnitValid(oNearestEnemyStructureToMidpoint))) end
                        end
                        if iFriendlyBestMobileIndirectRange == 0 or not(oNearestEnemyStructureToMidpoint) then
                            bAttackWithEverything = false
                        end
                    end
                    local bSuicideUnitsNearAMex = false
                    local tNearbyMexes
                    if not(bAttackWithEverything) and oNearestEnemyToFriendlyBase then
                        if tLZTeamData[M28Map.subrefLZSValue] > 10 and (tLZTeamData[M28Map.subrefLZbCoreBase] or (tLZTeamData[M28Map.subrefLZCoreExpansion] and (tLZTeamData[M28Map.subrefMexCountByTech][3] > 0 or iOurDFAndT1ArtiCombatThreat > iEnemyCombatThreat * 0.9 or (tLZTeamData[M28Map.subrefMexCountByTech][2] + tLZTeamData[M28Map.subrefMexCountByTech][1] > math.max(1, tLZData[M28Map.subrefLZOrWZMexCount] or 0))))) then
                            --Is enemy almost in range of the midpoint for this zone such that we want to attack even though we will probably lose?
                            if M28Utilities.GetDistanceBetweenPositions(       tLZData[M28Map.subrefMidpoint], oNearestEnemyToFriendlyBase:GetPosition()) <= 15 + math.max((oNearestEnemyToFriendlyBase[M28UnitInfo.refiIndirectRange] or 0), (oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 0)) then
                                if bDebugMessages == true then LOG(sFunctionRef..': Nearest enemy unit is almost in range of our midpoint and this is a high value location to defend') end
                                bAttackWithEverything = true
                                --CloseToEnemyUnit(tStartPosition,                  tUnitsToCheck,                              iDistThreshold, iTeam, bIncludeEnemyDFRange, iAltThresholdToDFRange, oUnitIfConsideringAngleAndLastShot, oOptionalFriendlyUnitToRecordClosestEnemy, iOptionalDistThresholdForStructure)
                            elseif M28Conditions.CloseToEnemyUnit(tLZData[M28Map.subrefMidpoint], tLZTeamData[M28Map.reftoNearestDFEnemies],    10,             iTeam, true                  , nil,                  nil,                                nil,                                       nil) then
                                bAttackWithEverything = true
                                if bDebugMessages == true then LOG(sFunctionRef..': Enemy DF units are almost in range of our midpoint and this is a high value location to defend') end
                            end
                        end
                        --Suicide into mex logic
                        if bDebugMessages == true then LOG(sFunctionRef..': Considering if want to suicide mex, iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat..'; EnemyMobileDFTotal='..(tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal] or 0)..'; Ally mobile DF total='..tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal]..'; Ally mobile IF total='..tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal]..'; Enemy best structure DF range='..(tLZTeamData[M28Map.subrefLZThreatEnemyBestStructureDFRange] or 0)..'; Mex count='..tLZData[M28Map.subrefLZOrWZMexCount]..'; Enemy structure mass='..(tLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass] or 0)..'; Is table of enemy mexes empty='..tostring(M28Utilities.IsTableEmpty(EntityCategoryFilterDown(M28UnitInfo.refCategoryMex, tLZTeamData[M28Map.subrefTEnemyUnits])))) end
                        if not(bAttackWithEverything) then
                            if tLZData[M28Map.subrefLZOrWZMexCount] > 0 and iAvailableCombatUnitThreat >= math.min(100, (tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal] or 0)) and (tLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass] or 0) > 0 and M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefTEnemyUnits]) == false then
                                tNearbyMexes = EntityCategoryFilterDown(M28UnitInfo.refCategoryMex, tLZTeamData[M28Map.subrefTEnemyUnits])
                                if M28Utilities.IsTableEmpty(tNearbyMexes) == false then
                                    if (iAvailableCombatUnitThreat >= iEnemyCombatThreat or EntityCategoryContains(M28UnitInfo.refCategoryMex, oNearestEnemyToFriendlyBase.UnitId)) and (tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal] or 0) and tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal] + tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal] > (tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal] or 0) and (tLZTeamData[M28Map.subrefLZThreatEnemyBestStructureDFRange] or 0) == 0 then
                                        if bDebugMessages == true then LOG(sFunctionRef..': Will try attacking with everything as we may be able to kill some mexes as weh ave more threat than enemy in this zone specifically') end
                                        bAttackWithEverything = true
                                    elseif (tLZTeamData[M28Map.subrefLZTThreatAllyCombatTotal] or 0) <= 10000 then --dont want to consider suiciding where we have large armies or experimentals
                                        --Do we have units close enough to mexes that they could probably try and kill it even if enemy has a stronger force overall?
                                        bSuicideUnitsNearAMex = true
                                        if bDebugMessages == true then LOG(sFunctionRef..': when retreating we will consider still attacking with units that are near a mex') end
                                    end
                                end
                            end
                        end
                        --Support attacking experimental
                        if not(bAttackWithEverything) then
                            if HaveAttackingExperimentalToSupport(tLZTeamData) then
                                bAttackWithEverything = true
                                if bDebugMessages == true then LOG(sFunctionRef..': Want to support a friendly attacking experimental') end
                            end
                        end
                    end

                    --Adjustment of nearest enemy unit is in water - dont attack with everything
                    if bAttackWithEverything and M28Utilities.IsTableEmpty(tLZData[M28Map.subrefAdjacentWaterZones]) == false and EntityCategoryContains(M28UnitInfo.refCategoryAllAmphibiousAndNavy, oNearestEnemyToFriendlyBase.UnitId) then
                        local iUnitSegmentX, iUnitSegmentZ = M28Map.GetPathingSegmentFromPosition(oNearestEnemyToFriendlyBase:GetPosition())
                        if M28Map.tWaterZoneBySegment[iUnitSegmentX][iUnitSegmentZ] then
                            --Nearest enemy is in a water zone, will reassess if we want to attack with everything - include enemy threat in that zone and adjacent water zones, but also factor in our threat

                            local tOurAvailableHoverAndAntiNavyUnits = EntityCategoryFilterDown(categories.HOVER + M28UnitInfo.refCategoryAntiNavy, tAvailableCombatUnits)
                            local iOurAvailableHoverAndAntiNavyCombatThreat = 0
                            if M28Utilities.IsTableEmpty(tOurAvailableHoverAndAntiNavyUnits) == false then
                                iOurAvailableHoverAndAntiNavyCombatThreat = M28UnitInfo.GetCombatThreatRating(tOurAvailableHoverAndAntiNavyUnits, false, false, false, false, true, false, false)
                            end
                            if bDebugMessages == true then LOG(sFunctionRef..': Nearest enemy is in water zone, iOurAvailableHoverAndAntiNavyCombatThreat='..iOurAvailableHoverAndAntiNavyCombatThreat) end
                            if iOurAvailableHoverAndAntiNavyCombatThreat <= 10 then
                                bAttackWithEverything = false
                            else
                                local iWaterZone = M28Map.tWaterZoneBySegment[iUnitSegmentX][iUnitSegmentZ]
                                local tWZData = M28Map.tPondDetails[M28Map.tiPondByWaterZone[iWaterZone]][M28Map.subrefPondWaterZones][iWaterZone]
                                local tWZTeamData = tWZData[M28Map.subrefWZTeamData][iTeam]
                                local iAdjacentAlliedSubmersibleThreat = 0
                                local iAdjacentEnemyAntiNavyThreat = 0
                                local iAdjacentAlliedCombatThreat = iOurAvailableHoverAndAntiNavyCombatThreat
                                local iAdjacentEnemyCombatThreat = 0

                                if M28Utilities.IsTableEmpty(tWZData[M28Map.subrefWZAdjacentWaterZones]) == false then
                                    for _, iAdjWZ in tWZData[M28Map.subrefWZAdjacentWaterZones] do --Include enemy threats in adjacent water zones, including 100% of the threat (vs WZ which normally includes only 20%)
                                        local tAdjWZTeamData = M28Map.tPondDetails[M28Map.tiPondByWaterZone[iAdjWZ]][M28Map.subrefPondWaterZones][iAdjWZ][M28Map.subrefWZTeamData][iTeam]
                                        iAdjacentAlliedSubmersibleThreat, iAdjacentEnemyAntiNavyThreat, iAdjacentAlliedCombatThreat, iAdjacentEnemyCombatThreat = M28Navy.IncludeThreatOfAdjacentZone(iAdjacentAlliedSubmersibleThreat, iAdjacentEnemyAntiNavyThreat, iAdjacentAlliedCombatThreat, iAdjacentEnemyCombatThreat, tWZData, tAdjWZTeamData, iAdjWZ, true, true, true, true, 1)
                                    end
                                end
                                if bDebugMessages == true then LOG(sFunctionRef..': iAdjacentAlliedSubmersibleThreat='..iAdjacentAlliedSubmersibleThreat..'; iAdjacentEnemyAntiNavyThreat='..iAdjacentEnemyAntiNavyThreat..'; iAdjacentAlliedCombatThreat='..iAdjacentAlliedCombatThreat..'; iAdjacentEnemyCombatThreat='..iAdjacentEnemyCombatThreat..'; Do we want to attack using WZ logic='..tostring(M28Conditions.WantToAttackWithNavyEvenIfOutranged(tWZData, tWZTeamData, iTeam, iWaterZone, tWZTeamData[M28Map.subrefWZThreatAlliedSubmersible], iAdjacentAlliedSubmersibleThreat, iAdjacentEnemyAntiNavyThreat, iAdjacentAlliedCombatThreat, iAdjacentEnemyCombatThreat, true ))) end
                                if not(M28Conditions.WantToAttackWithNavyEvenIfOutranged(tWZData, tWZTeamData, iTeam, iWaterZone, tWZTeamData[M28Map.subrefWZThreatAlliedSubmersible], iAdjacentAlliedSubmersibleThreat, iAdjacentEnemyAntiNavyThreat, iAdjacentAlliedCombatThreat, iAdjacentEnemyCombatThreat, true )) then
                                    bAttackWithEverything = false
                                end
                            end
                        end
                    end

                    if bDebugMessages == true then LOG(sFunctionRef..': Dont outrange enemy, bAttackWithEverything='..tostring(bAttackWithEverything)..'; Is table of ACUs in the LZ empty='..tostring(M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefAlliedACU]))..'; subrefbLandInScenario2PrevCycle='..tostring(tLZTeamData[M28Map.subrefbLandInScenario2PrevCycle])) end
                    local bUpdateNearestUnit = false
                    local bCheckIfNearestUnitVisible = bUpdateNearestUnit
                    if not(bUpdateNearestUnit) and M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam]) >= 10 then
                        bCheckIfNearestUnitVisible = true
                    end

                    if bAttackWithEverything then
                        tLZTeamData[M28Map.subrefbLandInScenario2PrevCycle] = true
                    elseif tLZTeamData[M28Map.subrefbLandInScenario2PrevCycle] then
                        tLZTeamData[M28Map.subrefbLandInScenario2PrevCycle] = false
                        bAttackWithEverything = true
                    end

                    if bAttackWithEverything then
                        if not(oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone) and oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1] == iPlateau then
                            RecordDFLandZoneTarget(tLZTeamData, iPlateau, iLandZone, iTeam, oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2], M28Map.subrefiLZOrWZTAttackingUnit)
                        elseif oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedWaterZoneByTeam][iTeam] then M28Navy.RecordWaterZoneTarget(tLZTeamData, iLandZone, iTeam, false, oNearestEnemyToFriendlyBase[M28UnitInfo.reftAssignedWaterZoneByTeam][iTeam], M28Map.subrefiLZOrWZTAttackingUnit, true)
                        end
                        local bMoveToStopPDConstruction = false
                        if bDebugMessages == true then LOG(sFunctionRef..': Seeing if we have enough threat to try and stop PD being built, tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal]='..(tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 'nil')..'; iAvailableCombatUnitThreat='..(iAvailableCombatUnitThreat or 'nil')) end
                        if M28Utilities.IsTableEmpty(tEnemyEngineers) == false and tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] <= 100 and (iAvailableCombatUnitThreat or 0) >= math.min(40, tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] * 3) and GetEnemyCombatThreatInAdjacentZones() <= 500  then
                            local tEnemyPD = EntityCategoryFilterDown(M28UnitInfo.refCategoryPD, tLZTeamData[M28Map.subrefTEnemyUnits])
                            if bDebugMessages == true then LOG(sFunctionRef..': Is table of enemy PD empty='..tostring(M28Utilities.IsTableEmpty(tEnemyPD))) end
                            if M28Utilities.IsTableEmpty(tEnemyPD) == false then
                                bMoveToStopPDConstruction = true
                                for iPD, oPD in tEnemyPD do
                                    if oPD:GetFractionComplete() == 1 then
                                        bMoveToStopPDConstruction = false
                                        break
                                    end
                                end
                                if bDebugMessages == true then LOG(sFunctionRef..': bMoveToStopPDConstruction before doublechecking threats='..tostring(bMoveToStopPDConstruction)) end
                                if bMoveToStopPDConstruction then
                                    --Check we have significantly more threat if excluding under-construction PD
                                    bMoveToStopPDConstruction = false
                                    local iPDThreat = M28UnitInfo.GetCombatThreatRating(tEnemyPD, true)
                                    if bDebugMessages == true then LOG(sFunctionRef..': iPDThreat='..iPDThreat) end
                                    if (iAvailableCombatUnitThreat or 0) > 2 * tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] - iPDThreat and (iAvailableCombatUnitThreat or 0) >= GetEnemyCombatThreatInAdjacentZones() then
                                        bMoveToStopPDConstruction = true
                                    end
                                end
                            end
                        end
                        if bDebugMessages == true then LOG(sFunctionRef..': Will attack with everything, oNearestEnemyToFriendlyBase='..oNearestEnemyToFriendlyBase.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase)..'; Is unit valid='..tostring(M28UnitInfo.IsUnitValid(oNearestEnemyToFriendlyBase))..'; oNearestEnemyToFriendlyBase position='..repru(oNearestEnemyToFriendlyBase:GetPosition())..'; Last known position='..repru(oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])..'; bMoveToStopPDConstruction='..tostring(bMoveToStopPDConstruction or false)) end
                        local bMoveTowardsEngineers = false
                        if M28Utilities.IsTableEmpty(tEnemyEngineers) == false and iAvailableCombatUnitThreat <= 400 and tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] <= 100 and (iAvailableCombatUnitThreat or 0) >= math.min(40, tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] * 3) and GetEnemyCombatThreatInAdjacentZones() <= 500 then
                            bMoveTowardsEngineers = true
                        end
                        local bFiringAtNegligibleThreatInLRExperimentalRange = false
                        --local bCheckIfNearLocationToAvoid = not(M28Utilities.IsTableEmpty(tLZTeamData[M28Map.reftiLocationsToAvoid]))

                        bGivenCombatUnitsOrders = true
                        local bMoveWithDFUnitsForM28Easy = nil
                        for iUnit, oUnit in tAvailableCombatUnits do
                            --If we are close to the last known position such that we will be able to see there is no longer a unit there, then update this unit's position for next cycle
                            if bCheckIfNearestUnitVisible and not(bUpdateNearestUnit) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam]) <= 18 then bUpdateNearestUnit = true end
                            if bDebugMessages == true then LOG(sFunctionRef..': Attacking with everything, oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; Special micro active='..tostring(oUnit[M28UnitInfo.refbSpecialMicroActive] or false)..'; bOnlyAttackWithUnitsInThisZone='..tostring(bOnlyAttackWithUnitsInThisZone)) end
                            if bOnlyAttackWithUnitsInThisZone and oUnit[refiCurrentAssignmentPlateauAndLZ][2] == iLandZone and oUnit[refiCurrentAssignmentPlateauAndLZ][1] == iPlateau then
                                if bDebugMessages == true then LOG(sFunctionRef..': Wont attack with this unit as were doing a suicide attack with units from the cur zone only') end
                                oUnit[refiCurrentAssignmentValue] = 0
                            elseif ProceedWithUnitOrder(oUnit) then
                                if oUnit[M28UnitInfo.refbEasyBrain] then
                                    if bMoveWithDFUnitsForM28Easy == nil then
                                        --Consider if we want to move to attack
                                        bMoveWithDFUnitsForM28Easy = false
                                        --Does enemy have signific indirect threat?
                                        local iEnemyIndirectInThisAndAdjacentZones = tLZTeamData[M28Map.subrefLZThreatEnemyMobileIndirectTotal]
                                        local iEnemyDFInThisAndAdjacentZones = tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal] + tLZTeamData[M28Map.subrefThreatEnemyDFStructures]
                                        if M28Utilities.IsTableEmpty(tNearbyAdjacentEnemies) == false then
                                            local tEnemyIndirect = EntityCategoryFilterDown(M28UnitInfo.refCategoryIndirect, tNearbyAdjacentEnemies)
                                            if M28Utilities.IsTableEmpty(tEnemyIndirect) == false then
                                                iEnemyIndirectInThisAndAdjacentZones = iEnemyIndirectInThisAndAdjacentZones + M28UnitInfo.GetCombatThreatRating(tEnemyIndirect, true, false, true, false, false, false, false)
                                            end
                                            local tEnemyNonSkirmisherDirect = EntityCategoryFilterDown(categories.DIRECTFIRE - M28UnitInfo.refCategorySkirmisher, tNearbyAdjacentEnemies)
                                            iEnemyDFInThisAndAdjacentZones = iEnemyDFInThisAndAdjacentZones + M28UnitInfo.GetCombatThreatRating(tEnemyNonSkirmisherDirect, true, false, false)
                                        end
                                        if iOurDFAndT1ArtiCombatThreat > iEnemyDFInThisAndAdjacentZones and iEnemyIndirectInThisAndAdjacentZones > 0 and (iOurDFAndT1ArtiCombatThreat > 2.5 * iEnemyDFInThisAndAdjacentZones or (iEnemyIndirectInThisAndAdjacentZones > math.min(iEnemyDFInThisAndAdjacentZones * 0.2, iOurDFAndT1ArtiCombatThreat * 0.15))) then
                                            bMoveWithDFUnitsForM28Easy = true
                                        end
                                        if bDebugMessages == true then LOG(sFunctionRef..': Finished considering whether to move instead of attackmove for normal M28Easy units in LZ='..iLandZone..', bMoveWithDFUnitsForM28Easy='..tostring(bMoveWithDFUnitsForM28Easy)..'; iOurDFAndT1ArtiCombatThreat='..iOurDFAndT1ArtiCombatThreat..'; iEnemyDFInThisAndAdjacentZones='..iEnemyDFInThisAndAdjacentZones) end
                                    end
                                    if (bMoveWithDFUnitsForM28Easy or (bMoveBlockedNotAttackMove and (oUnit[M28UnitInfo.refbLastShotBlocked] or M28UnitInfo.IsUnitUnderwater(oUnit)))) and not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId)) and not(oUnit[M28UnitInfo.refbScoutCombatOverride]) then
                                        M28Orders.IssueTrackedMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], 6, false, 'BAesWE'..iLandZone)
                                    else
                                        M28Orders.IssueTrackedAggressiveMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], 6, false, 'AWes'..iLandZone)
                                    end
                                else
                                    --if bCheckIfNearLocationToAvoid and EntityCategoryContains(categories.TECH1 + categories.TECH2 - categories.COMMAND, oUnit.UnitId) and not(oUnit[M28UnitInfo.refbSpecialMicroActive]) and M28Conditions.HaveSentOrderToRunAwayFromLocationToAvoid(oUnit, tLZTeamData[M28Map.reftiLocationsToAvoid], 4) then
                                    --if bDebugMessages == true then LOG(sFunctionRef..': Unit will run away from location to avoid') end
                                    if oUnit[M28UnitInfo.refiIndirectRange] > 0 then
                                        if oUnit[M28Air.refiTimeLastDropped] and oUnit[M28UnitInfo.refiIndirectRange] > 0 and GetGameTimeSeconds() - oUnit[M28Air.refiTimeLastDropped] <= 60 and oNearestEnemyStructureToMidpoint then
                                            SuicideUnitIntoEnemyStructure(oUnit)
                                        elseif oUnit[M28UnitInfo.refiIndirectRange] >= iEnemyBestDFRange then
                                            if bConsiderSpecialMMLLogic and EntityCategoryContains(M28UnitInfo.refCategoryMML, oUnit.UnitId) then table.insert(tMMLForSynchronisation, oUnit)
                                            else
                                                iIndirectDistanceInsideRangeThreshold = iIndirectRunFigureNormal
                                                if oUnit[M28UnitInfo.refbWeaponUnpacks] then iIndirectDistanceInsideRangeThreshold = iIndirectDistanceInsideRangeThreshold + iIndirectRunFigureDeployedAdjust end
                                                if bOnlyRetreatIndirectIfEnemyDFAlmostInRange then iIndirectDistanceInsideRangeThreshold = math.max(iIndirectDistanceInsideRangeThreshold + 10, ((oUnit[M28UnitInfo.refiIndirectRange] or 0) - iEnemyBestDFRange)) end

                                                local iDistThreshold
                                                if bOnlyRetreatIndirectIfEnemyDFAlmostInRange then
                                                    iDistThreshold = math.max(oUnit[M28UnitInfo.refiIndirectRange] - iIndirectDistanceInsideRangeThreshold, math.min(iEnemyBestDFRange + 5, oUnit[M28UnitInfo.refiIndirectRange] - 2))
                                                    if M28UnitInfo.IsUnitValid(oUnit[refoAssignedMobileShield]) then iDistThreshold = iDistThreshold - 5 end
                                                else
                                                    iDistThreshold = math.max(oUnit[M28UnitInfo.refiIndirectRange] - iIndirectDistanceInsideRangeThreshold, math.min(iEnemyBestDFRange + 10, oUnit[M28UnitInfo.refiIndirectRange] - 2))
                                                    if M28UnitInfo.IsUnitValid(oUnit[refoAssignedMobileShield]) then iDistThreshold = iDistThreshold - 5 end
                                                end
                                                --                  CloseToEnemyUnit(tStartPosition,        tUnitsToCheck,                            iDistThreshold, iTeam, bIncludeEnemyDFRange, iAltThresholdToDFRange, oUnitIfConsideringAngleAndLastShot, oOptionalFriendlyUnitToRecordClosestEnemy, iOptionalDistThresholdForStructure, bIncludeEnemyAntiNavyRange, bIncludeEnemyIndirectRangeIfNoDFRange, iIndirectDistThresholdOverride, iCheckEnemyDFRangeIfAtLeastThis, iDistIfEnemyDFRangeAtLeastSpecifiedAmount)
                                                if not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], iDistThreshold, iTeam, false,                 nil,                            nil,                                    nil,                                nil,                            nil,                        nil,                                    nil,                            oUnit[M28UnitInfo.refiCombatRange],     5)) then
                                                    if not(IgnoreOrderDueToStuckUnit(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])) then
                                                        M28Orders.IssueTrackedAggressiveMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], math.max(15, iIndirectDistanceInsideRangeThreshold), false, 'I2KAMve'..iLandZone)
                                                    end
                                                else
                                                    --Retreat temporarily from enemy units
                                                    if EntityCategoryContains(M28UnitInfo.refCategoryAllAmphibiousAndNavy, oUnit.UnitId) then
                                                        oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                        M28Orders.IssueTrackedMove(oUnit, tAmphibiousRallyPoint, 6, false, 'AI2KRetr'..iLandZone)
                                                    else
                                                        oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                        M28Orders.IssueTrackedMove(oUnit, tRallyPoint, 6, false, 'I2KRetr'..iLandZone)
                                                    end
                                                end
                                            end
                                        else
                                            --Treat the same as outranged DF units
                                            if not(IgnoreOrderDueToStuckUnit(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])) then
                                                M28Orders.IssueTrackedAggressiveMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], 6, false, 'I2AWE'..iLandZone)
                                            end
                                        end
                                    elseif EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId) or oUnit[M28UnitInfo.refbScoutCombatOverride] then
                                        --Still retreat if are in range of enemy, even if we dont outraneg them, as may e.g. be other units that we do outrange
                                        --                                          CloseToEnemyUnit(tStartPosition,        tUnitsToCheck,                            iDistThreshold,                                                                       iTeam, bIncludeEnemyDFRange, iAltThresholdToDFRange, oUnitIfConsideringAngleAndLastShot, oOptionalFriendlyUnitToRecordClosestEnemy, iOptionalDistThresholdForStructure, bIncludeEnemyAntiNavyRange, bIncludeEnemyIndirectRangeIfNoDFRange, iIndirectDistThresholdOverride, iCheckEnemyDFRangeIfAtLeastThis, iDistIfEnemyDFRangeAtLeastSpecifiedAmount)
                                        if bEnemyHasNoDFUnits or not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], oUnit[M28UnitInfo.refiDFRange] - math.max(2, oUnit[M28UnitInfo.refiDFRange] * 0.06), iTeam, false,                                  nil,        nil,                            nil,                                        nil,                                nil,                        nil,                                        nil,                        oUnit[M28UnitInfo.refiDFRange],     5)) then
                                            if bDebugMessages == true then LOG(sFunctionRef..': Not in range of enemy yet, and we outrange enemy; oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; DF range='..oUnit[M28UnitInfo.refiDFRange]..'; oNearestEnemyToFriendlyBase='..oNearestEnemyToFriendlyBase.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase)..'; oNearestEnemyToFriendlyBase DF range='..(oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 'nil')..'; Distance to the nearest enemy to midpoint='..M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], oUnit:GetPosition())..'; Enemy unit actual position='..repru(oNearestEnemyToFriendlyBase:GetPosition())..'; Enemy last recorded position='..repru(oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])..'; Our unit position='..repru(oUnit:GetPosition())..'; LZ midpoint position='..repru(tLZData[M28Map.subrefMidpoint])) end
                                            --Not in range yet, so attack move to the nearest enemy
                                            M28Orders.IssueTrackedAggressiveMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, false, 'SKAMve'..iLandZone)
                                        else
                                            --Enemy has DF units and they are already in our range (or they outrange us despite earlier checks and are almost in range of us) so retreat
                                            if EntityCategoryContains(M28UnitInfo.refCategoryAllAmphibiousAndNavy, oUnit.UnitId) then
                                                oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                M28Orders.IssueTrackedMove(oUnit, tAmphibiousRallyPoint, 6, false, 'ASKRetr'..iLandZone)
                                            else
                                                oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                                M28Orders.IssueTrackedMove(oUnit, tRallyPoint, 6, false, 'SKRetr'..iLandZone)
                                            end

                                        end
                                    else
                                        if bSuicideIntoFatboyOrACU and oClosestFatboyOrACUInIslandToSuicideInto then
                                            iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestFatboyOrACUInIslandToSuicideInto:GetPosition())
                                            if bDebugMessages == true then LOG(sFunctionRef..': Will move to nearest fatboy='..oClosestFatboyOrACUInIslandToSuicideInto.UnitId..M28UnitInfo.GetUnitLifetimeCount(oClosestFatboyOrACUInIslandToSuicideInto)..' with unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; Dist between them='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestFatboyOrACUInIslandToSuicideInto:GetPosition())..'; SpecialMicroActive='..tostring(oUnit[M28UnitInfo.refbSpecialMicroActive] or false)..'; refiGameTimeToResetMicroActive='..(oUnit[M28UnitInfo.refiGameTimeToResetMicroActive] or 'nil')..'; Cur time='..GetGameTimeSeconds()) end
                                            if (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) >= 2000 and iCurDist <= 5 then
                                                M28Orders.IssueTrackedAttack(oUnit, oClosestFatboyOrACUInIslandToSuicideInto, false, 'SuicFBA'..iLandZone, false)
                                                --M28Orders.IssueTrackedAggressiveMove(oUnit, oClosestFatboyOrACUInIslandToSuicideInto:GetPosition(), 6, false, 'SuicFBA'..iLandZone)
                                            elseif not(oUnit[M28UnitInfo.refbLastShotBlocked]) and (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) >= 200 and iCurDist <= 15 and (oUnit[M28UnitInfo.refiDFRange] or 0) >= 20 and (iCurDist <= 8 or oUnit[M28Orders.reftiLastOrders][1][M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueAttack) then
                                                if bDebugMessages == true then LOG(sFunctionRef..': Are close to enemy fatboy so will do manual attack') end
                                                M28Orders.IssueTrackedAttack(oUnit, oClosestFatboyOrACUInIslandToSuicideInto, false, 'SuicFBAt'..iLandZone, false)
                                            else
                                                --Special micro to close in the gap
                                                if oUnit[M28UnitInfo.refiUnitMassCost] >= 10000 and EntityCategoryContains(M28UnitInfo.refCategoryFatboy, oClosestFatboyOrACUInIslandToSuicideInto.UnitId) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestFatboyOrACUInIslandToSuicideInto:GetPosition()) > math.max(50, oUnit[M28UnitInfo.refiDFRange] or 5) and NavUtils.GetLabel(M28Map.refPathingTypeLand, oClosestFatboyOrACUInIslandToSuicideInto:GetPosition()) == tLZData[M28Map.subrefLZIslandRef] then
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Will run special micro to suicide experimental into fatboy unless micro is already active') end
                                                    if not(oUnit[M28UnitInfo.refbSpecialMicroActive]) then
                                                        ForkThread(M28Micro.SuicideExperimentalIntoFatboy, oUnit, oClosestFatboyOrACUInIslandToSuicideInto, iTeam, iPlateau)
                                                    end
                                                else
                                                    M28Orders.IssueTrackedMove(oUnit, oClosestFatboyOrACUInIslandToSuicideInto:GetPosition(), 6, false, 'SuicFBM'..iLandZone)
                                                end
                                            end
                                        elseif bMoveBlockedNotAttackMove and (oUnit[M28UnitInfo.refbLastShotBlocked] or M28UnitInfo.IsUnitUnderwater(oUnit)) and not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId) and not(oUnit[M28UnitInfo.refbScoutCombatOverride])) then
                                            M28Orders.IssueTrackedMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], 6, false, 'BAWE'..iLandZone)
                                        else
                                            if bConsiderAttackingACU and EntityCategoryContains(M28UnitInfo.refCategoryLandExperimental - M28UnitInfo.refCategorySkirmisher - M28UnitInfo.refCategoryFatboy - M28UnitInfo.refCategoryAbsolver, oUnit.UnitId) and not(oUnit[M28UnitInfo.refbScoutCombatOverride]) and M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), toEnemyACUsNearZone, 6 + oUnit[M28UnitInfo.refiDFRange], iTeam, false, nil, nil, nil, nil, nil) then
                                                if bDebugMessages == true then LOG(sFunctionRef..': Will attack ACU with experimental') end
                                                GetUnitToAttackNearestACUOrOverrideUnit(oUnit)

                                                --Fatboy and megalith - want to be more cautious than normal units but less so than skirmishers
                                            elseif (oUnit[M28UnitInfo.refiDFRange] or 0) >= 64 and EntityCategoryContains(M28UnitInfo.refCategoryFatboy + M28UnitInfo.refCategoryMegalith, oUnit.UnitId) then
                                                --Attackmove unless enemy threat is minimal in this zone and dont have notable neemies in range using getunitsaroundpoint
                                                bFiringAtNegligibleThreatInLRExperimentalRange = false
                                                --Note - iVisibleLandCombatMassInFatboyRange uses getunitsaroundpoint so wont factor in memory; therefore want to use more accurate method to avoid fatboy charging towards a monkeylord that recently fired at us
                                                if (oUnit[M28UnitInfo.refiDFRange] or 0) >= 60 and EntityCategoryContains(categories.EXPERIMENTAL, oUnit.UnitId) and (iVisibleLandCombatMassInFatboyRange <= 3000 or not(EntityCategoryContains(M28UnitInfo.refCategoryFatboy, oUnit.UnitId))) then
                                                    --Only consider if we have fired in the last 10s (otherwise it doesnt matter)
                                                    local iMassThresholdForNegligibleThreat = 1600
                                                    if oUnit[M28UnitInfo.refiLastWeaponEvent] and GetGameTimeSeconds() - oUnit[M28UnitInfo.refiLastWeaponEvent] <= 10 then
                                                        --Get accurate measure of enemy threat within our range
                                                        local iFriendlyExpFactor = 1 --If we have lots of fatboys nearby want to be much more aggressive
                                                        if not(tFriendlyNearbyExperimentals) then tFriendlyNearbyExperimentals = EntityCategoryFilterDown(M28UnitInfo.refCategoryLandExperimental, tAvailableCombatUnits) end
                                                        if M28Utilities.IsTableEmpty(tFriendlyNearbyExperimentals) == false then
                                                            for iExp, oExp in tFriendlyNearbyExperimentals do
                                                                if not(oExp == oUnit) and M28UnitInfo.GetUnitHealthAndShieldPercent(oUnit) >= 0.75 then
                                                                    iCurDist = M28Utilities.GetDistanceBetweenPositions(oExp:GetPosition(), oUnit:GetPosition())
                                                                    if iCurDist <= 60 and (iCurDist <= 30 or oUnit[M28UnitInfo.refiDFRange] >= 90 or (iCurDist <= 45 and oUnit[M28UnitInfo.refiDFRange] >= 60)) then
                                                                        iFriendlyExpFactor = iFriendlyExpFactor + 1
                                                                    elseif iCurDist <= 70 then
                                                                        iFriendlyExpFactor = iFriendlyExpFactor + 0.4
                                                                    end
                                                                end
                                                            end
                                                        end
                                                        if not(iShorterRangeThreat) then
                                                            iShorterRangeThreat = 0
                                                            if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefLZThreatAllyMobileDFByRange]) == false then
                                                                for iRange, iThreat in tLZTeamData[M28Map.subrefLZThreatAllyMobileDFByRange] do
                                                                    if iRange < 60 then
                                                                        iShorterRangeThreat = iShorterRangeThreat+ iThreat
                                                                    else
                                                                        break
                                                                    end
                                                                end
                                                            end
                                                        end

                                                        iMassThresholdForNegligibleThreat = iMassThresholdForNegligibleThreat * iFriendlyExpFactor + math.min(5000, iShorterRangeThreat * 0.4)
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Scen 2 Assing if enemy has negligible threat, iFriendlyExpFactor='..iFriendlyExpFactor..'; iMassThresholdForNegligibleThreat='..iMassThresholdForNegligibleThreat..'; iShorterRangeThreat='..(iShorterRangeThreat or 'nil')) end
                                                        --_________________________________________________________________HaveSignificantEnemyThreatWithinRange(tLZData, tLZTeamData, iPlateau, iTeam, iSearchDistance,                     tStartPoint,            iEnemyMassTotalThreshold,       iOptionalSearchCategory,                                                                                                                                                                                                                                tOptionalAdditionalUnits, bOnlyIncludeDFUnits, bIncludeEnemyCombatRange, iOptionalSpeedThreshold,                           iOptionalMinEnemyMassRequiredUnlessInRange)
                                                        bFiringAtNegligibleThreatInLRExperimentalRange = not(M28Conditions.HaveSignificantEnemyThreatWithinRange(tLZData, tLZTeamData, iPlateau, iTeam, oUnit[M28UnitInfo.refiDFRange] -0.5, oUnit:GetPosition(), iMassThresholdForNegligibleThreat, M28UnitInfo.refCategoryLandCombat * categories.TECH3 + M28UnitInfo.refCategoryLandExperimental + M28UnitInfo.refCategoryT2PlusPD + M28UnitInfo.refCategoryFixedT2Arti + M28UnitInfo.refCategoryNavalSurface - categories.TECH1 + categories.COMMAND, tUnitsNearFatboyInFurtherAwayZones, nil,               nil,                    oUnit:GetBlueprint().Physics.MaxSpeed, math.min(150, 0.05 * (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)))))
                                                    end
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Scen2 bFiringAtNegligibleThreatInLRExperimentalRange='..tostring(bFiringAtNegligibleThreatInLRExperimentalRange or false)..'; Time since we last fired weapon='..(GetGameTimeSeconds() - (oUnit[M28UnitInfo.refiLastWeaponEvent] or 0))..'; Have significant enemy threat within range='..tostring(M28Conditions.HaveSignificantEnemyThreatWithinRange(tLZData, tLZTeamData, iPlateau, iTeam, oUnit[M28UnitInfo.refiDFRange] - 0.5, oUnit:GetPosition(), iMassThresholdForNegligibleThreat, M28UnitInfo.refCategoryLandCombat * categories.TECH3 + M28UnitInfo.refCategoryLandExperimental + M28UnitInfo.refCategoryT2PlusPD + M28UnitInfo.refCategoryFixedT2Arti + M28UnitInfo.refCategoryNavalSurface - categories.TECH1 + categories.COMMAND, tUnitsNearFatboyInFurtherAwayZones, nil,               nil,                    oUnit:GetBlueprint().Physics.MaxSpeed, math.min(150, 0.05 * (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)))))) end
                                                end

                                                if bFiringAtNegligibleThreatInLRExperimentalRange or (tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] <= 1500 and GetEnemyCombatThreatInAdjacentZones() <= 6000 and M28Utilities.IsTableEmpty(oUnit:GetAIBrain():GetUnitsAroundPoint(M28UnitInfo.refCategoryLandCombat + M28UnitInfo.refCategoryStructure + M28UnitInfo.refCategoryNavalSurface - categories.TECH1 - categories.TECH2 * categories.MOBILE * categories.LAND + categories.COMMAND, oUnit:GetPosition(), (oUnit[M28UnitInfo.refiDFRange] or 0), 'Enemy'))) then
                                                    if not(IgnoreOrderDueToStuckUnit(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])) then
                                                        if (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) >= 2000 and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam]) <= 7 then
                                                            M28Orders.IssueTrackedAggressiveMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, false, 'FBMAWE'..iLandZone, false)
                                                        else
                                                            M28Orders.IssueTrackedMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, false, 'FBMWE'..iLandZone, false)
                                                        end
                                                    end
                                                else
                                                    local oTargetToManuallyAttack, bMoveNotManualAttack = GetManualAttackTargetIfWantManualAttack(oUnit)
                                                    if oTargetToManuallyAttack and not(oTargetToManuallyAttack == oNearestEnemyToFriendlyBase) then
                                                        if bMoveNotManualAttack then M28Orders.IssueTrackedMove(oUnit, oTargetToManuallyAttack:GetPosition(), 2, false, 'Sc2LRManM', false)
                                                        else
                                                            DoManualAttack(oUnit, oTargetToManuallyAttack, 'Sc2LRManA')
                                                        end
                                                        --M28Orders.IssueTrackedAttack(oUnit, oTargetToManuallyAttack, false, 'Sc2LRManA', false)
                                                    else
                                                        if not(IgnoreOrderDueToStuckUnit(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])) then
                                                            M28Orders.IssueTrackedAggressiveMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], 6, false, 'FBAWE'..iLandZone)
                                                        end
                                                    end
                                                end

                                                --Attackmove (unless we have far more threat in this zone)
                                            else
                                                local bUseNormalLogic = true
                                                if bMoveTowardsEngineers and oUnit[M28UnitInfo.refiDFRange] > 0 and not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId)) and not(oUnit[M28UnitInfo.refbScoutCombatOverride]) then
                                                    local oNearestEngineerToUnit = M28Utilities.GetNearestUnit(tEnemyEngineers, oUnit:GetPosition())
                                                    if oNearestEngineerToUnit then
                                                        --Use normal logic if are almost in reclaim range of the engineer
                                                        local iDistToEngineer = M28Utilities.GetDistanceBetweenPositions(oNearestEngineerToUnit:GetPosition(), oUnit:GetPosition())
                                                        if bDebugMessages == true then LOG(sFunctionRef..': oNearestEngineerToUnit='..oNearestEngineerToUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEngineerToUnit)..'; iDistToEngineer='..iDistToEngineer..'; oUnit[M28UnitInfo.refiDFRange]='..oUnit[M28UnitInfo.refiDFRange] ..'; Eng build range='..(oNearestEngineerToUnit:GetBlueprint().Economy.MaxBuildDistance or 0)) end
                                                        if not(iDistToEngineer <= math.min(oUnit[M28UnitInfo.refiDFRange] - 3, (oNearestEngineerToUnit:GetBlueprint().Economy.MaxBuildDistance or 0) + 5)) then
                                                            --Move towards the engineer, or attack move if are close
                                                            bUseNormalLogic = false
                                                            if iDistToEngineer <= oUnit[M28UnitInfo.refiDFRange] - 2.5 then
                                                                M28Orders.IssueTrackedAggressiveMove(oUnit, oNearestEngineerToUnit:GetPosition(), math.min(4, oUnit[M28UnitInfo.refiDFRange] * 0.5), false, 'EnS2AMve'..iLandZone, false)
                                                            else
                                                                M28Orders.IssueTrackedMove(oUnit, oNearestEngineerToUnit:GetPosition(), math.min(4, oUnit[M28UnitInfo.refiDFRange]  * 0.5), false, 'EnS2Mve'..iLandZone, false)
                                                            end
                                                        end
                                                    end
                                                end
                                                if bUseNormalLogic then
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Deciding whether to move or attack move to target (or in some cases do manuyal attack), iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat..'; GetEnemyCombatThreatInAdjacentZones='..GetEnemyCombatThreatInAdjacentZones()..'; Enemy indirect threat='..(tLZTeamData[M28Map.subrefLZThreatEnemyMobileIndirectTotal] or 'nil')..'; oNearestEnemyToFriendlyBase='..(oNearestEnemyToFriendlyBase.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase))..'; tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat]='..(tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] or 'nil')..'; Unit DF threat='..(oUnit[M28UnitInfo.refiDFRange] or 0)..'; Can unit kite='..tostring(oUnit[M28UnitInfo.refbCanKite])..'; oNearestEnemyToFriendlyBase='..(oNearestEnemyToFriendlyBase.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase) or 'nil')..'; Dist from this unit to last known position for the enemy='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), (oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam] or {0,0,0}))..'; Can we see this unit='..tostring(M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), (oNearestEnemyToFriendlyBase or oUnit), false))) end
                                                    if  ((bMoveToStopPDConstruction and not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tEnemyEngineers, math.min(15, oUnit[M28UnitInfo.refiDFRange] - 4.5), iTeam, false, nil, nil))) or ((iAvailableCombatUnitThreat > 5000 or EntityCategoryContains(M28UnitInfo.refCategoryLandExperimental - M28UnitInfo.refCategoryFatboy, oUnit.UnitId)) and not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId)) and not(oUnit[M28UnitInfo.refbScoutCombatOverride]))) and
                                                            ((iAvailableCombatUnitThreat > GetEnemyCombatThreatInAdjacentZones() * 5) or
                                                                    --If lots of T1 arti want to keep moving with experimentals/other units or theyll get slaughtered; similarly if lots of low order spam and nothing significant in range then keep moving; also keep moving if we have more threat than all enemy nearby units
                                                                    (iAvailableCombatUnitThreat > math.max(800, GetEnemyCombatThreatInAdjacentZones() * 0.8) and tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] > 500 and (oUnit[M28UnitInfo.refiDFRange] or 0) > 0) or
                                                                    (iAvailableCombatUnitThreat > GetEnemyCombatThreatInAdjacentZones() and EntityCategoryContains(categories.EXPERIMENTAL, oUnit.UnitId) and (iAvailableCombatUnitThreat > GetEnemyCombatThreatInAdjacentZones() * 1.4 or tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] > 0 or EntityCategoryContains(M28UnitInfo.refCategoryIndirect + M28UnitInfo.refCategorySkirmisher, oNearestEnemyToFriendlyBase.UnitId) or M28Utilities.IsTableEmpty(oUnit:GetAIBrain():GetUnitsAroundPoint(M28UnitInfo.refCategoryLandCombat * categories.TECH3 + M28UnitInfo.refCategoryExperimentalLevel + M28UnitInfo.refCategoryFixedT2Arti + M28UnitInfo.refCategoryStructure * categories.TECH3 - M28UnitInfo.refCategoryFatboy - M28UnitInfo.refCategoryEngineer + M28UnitInfo.refCategoryPD, oUnit:GetPosition(), (oUnit[M28UnitInfo.refiDFRange] or 20), 'Enemy')))) or
                                                                    --Below to try and e.g. stop megalith attack-moving when enemy has nearby ravagers
                                                                    (not(oUnit[M28UnitInfo.refbCanKite]) and EntityCategoryContains(M28UnitInfo.refCategoryLandExperimental - M28UnitInfo.refCategoryFatboy, oUnit.UnitId)) and tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] > 500) then

                                                        --If have experimental unit and closest enemy unit to midpoint isn't a priority then consider alternative targets
                                                        local oTargetToManuallyAttack, bMoveNotManualAttack = GetManualAttackTargetIfWantManualAttack(oUnit, oNearestEnemyToFriendlyBase)
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Will move instead of attack move subject to manual attack overrides, Do we have a target to manually attack? oTargetToManuallyAttack='..(oTargetToManuallyAttack.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oTargetToManuallyAttack) or 'nil')..'; oNearestEnemyToFriendlyBase='..(oNearestEnemyToFriendlyBase.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase) or 'nil')) end
                                                        if oTargetToManuallyAttack and not(oTargetToManuallyAttack == oNearestEnemyToFriendlyBase) then
                                                            if bMoveNotManualAttack then M28Orders.IssueTrackedMove(oUnit, oTargetToManuallyAttack:GetPosition(), 2, false, 'Sc3ManM', false)
                                                            else
                                                                DoManualAttack(oUnit, oTargetToManuallyAttack, 'Sc3ManA')
                                                            end
                                                            --M28Orders.IssueTrackedAttack(oUnit, oTargetToManuallyAttack, false, 'Sc3ManA', false)
                                                        else
                                                            if bDebugMessages == true then LOG(sFunctionRef..': If dealing with an experimental then want to find nearby high value enemy targets, Is this an experimental='..tostring(EntityCategoryContains(categories.EXPERIMENTAL, oUnit.UnitId))..'; oNearestEnemyToFriendlyBase='..oNearestEnemyToFriendlyBase.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase)..'; GetEnemyCombatThreatInAdjacentZones='..GetEnemyCombatThreatInAdjacentZones()) end
                                                            if EntityCategoryContains(categories.EXPERIMENTAL, oUnit.UnitId) and not(EntityCategoryContains(M28UnitInfo.refCategoryStructure * categories.TECH2 + categories.TECH3 + categories.COMMAND - M28UnitInfo.refCategoryEngineer, oNearestEnemyToFriendlyBase.UnitId)) and GetEnemyCombatThreatInAdjacentZones() >= 5000 then
                                                                --Want to try and find nearby enemy high value units
                                                                local iSearchHigherThreshold = 50
                                                                if (tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] or 0) > 1000 then iSearchHigherThreshold = 73 end
                                                                local tNearbyHighValueUnits = oUnit:GetAIBrain():GetUnitsAroundPoint(M28UnitInfo.refCategoryLandCombat * categories.TECH3 + M28UnitInfo.refCategoryExperimentalLevel + M28UnitInfo.refCategoryFixedT2Arti + M28UnitInfo.refCategoryStructure * categories.TECH3 - M28UnitInfo.refCategoryFatboy - M28UnitInfo.refCategoryEngineer + M28UnitInfo.refCategoryPD, oUnit:GetPosition(), math.max((oUnit[M28UnitInfo.refiDFRange] or 20) + 15, iSearchHigherThreshold), 'Enemy')
                                                                if M28Utilities.IsTableEmpty(tNearbyHighValueUnits) == false then
                                                                    oTargetToManuallyAttack = M28Utilities.GetNearestUnit(tNearbyHighValueUnits, oUnit:GetPosition())
                                                                end
                                                                if oTargetToManuallyAttack and not(oTargetToManuallyAttack:IsUnitState('Attached')) and not(M28UnitInfo.IsUnitUnderwater(oTargetToManuallyAttack)) then
                                                                    if M28Utilities.GetDistanceBetweenPositions(oTargetToManuallyAttack:GetPosition(), oUnit:GetPosition()) <= (oUnit[M28UnitInfo.refiDFRange] or 0) + 1 then
                                                                        DoManualAttack(oUnit, oTargetToManuallyAttack, 'Sc4ManX')
                                                                        --M28Orders.IssueTrackedAttack(oUnit, oTargetToManuallyAttack, false, 'Sc4ManA', false)
                                                                    else
                                                                        M28Orders.IssueTrackedMove(oUnit, oTargetToManuallyAttack:GetPosition(), 10, 'MExpTO', false)
                                                                    end
                                                                else
                                                                    --Do same as below
                                                                    if not(IgnoreOrderDueToStuckUnit(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])) then
                                                                        if (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) >= 2000 and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam]) <= 7 then
                                                                            M28Orders.IssueTrackedAggressiveMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, false, 'MExpAWE'..iLandZone, false)
                                                                        else
                                                                            M28Orders.IssueTrackedMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, false, 'MExpWE'..iLandZone, false)
                                                                        end
                                                                    end
                                                                end
                                                            else
                                                                if bDebugMessages == true then LOG(sFunctionRef..': Will just move to the nearest enemy, Dist from us to the last known position of nearest enemy='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), (oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam] or oNearestEnemyToFriendlyBase:GetPosition()))) end
                                                                if not(IgnoreOrderDueToStuckUnit(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])) then
                                                                    --Attack-move if almost at target and dealing with a high value unit (mainly to stop issue with e.g. ythotha just standing looking at target)
                                                                    if (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) >= 2000 and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam]) <= 7 then
                                                                        M28Orders.IssueTrackedAggressiveMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, false, 'MWAE'..iLandZone, false)
                                                                    else
                                                                        M28Orders.IssueTrackedMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], (oUnit[M28UnitInfo.refiDFRange] or oUnit[M28UnitInfo.refiIndirectRange]) * 0.5, false, 'MWE'..iLandZone, false)
                                                                    end
                                                                end
                                                            end
                                                        end
                                                        --Consider moving to attack ACU or the nearest enemy if it outranges us, instead of attack-moving, if we aren't very close to it
                                                    elseif bConsiderAttackingACU and oUnit[M28UnitInfo.refiDFRange] and oUnit[M28UnitInfo.refiDFRange] <= (oNearestEnemyToFriendlyBase[M28UnitInfo.refiDFRange] or 0) and oNearestEnemyToFriendlyBase.UnitId and oUnit[M28UnitInfo.refiDFRange] - M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition()) < 6 then

                                                        if EntityCategoryContains(categories.COMMAND, oNearestEnemyToFriendlyBase.UnitId) then
                                                            if not(IgnoreOrderDueToStuckUnit(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])) then
                                                                M28Orders.IssueTrackedMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], 6, false, 'MvACU'..iLandZone)
                                                            end
                                                        else
                                                            local oTargetToManuallyAttack, bMoveNotManualAttack = GetManualAttackTargetIfWantManualAttack(oUnit)
                                                            if oTargetToManuallyAttack and not(oTargetToManuallyAttack == oNearestEnemyToFriendlyBase) then
                                                                if not(IgnoreOrderDueToStuckUnit(oUnit, oTargetToManuallyAttack:GetPosition())) then
                                                                    if bMoveNotManualAttack then M28Orders.IssueTrackedMove(oUnit, oTargetToManuallyAttack:GetPosition(), 2, false, 'Sc2bManM', false)
                                                                    else
                                                                        DoManualAttack(oUnit, oTargetToManuallyAttack, 'Sc2bManA')
                                                                    end
                                                                end
                                                            else
                                                                if bDebugMessages == true then LOG(sFunctionRef..': Will move to the nearest enemy, oNearestEnemyToFriendlyBase='..oNearestEnemyToFriendlyBase.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase)..'; Dist to us='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])) end
                                                                if not(IgnoreOrderDueToStuckUnit(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])) then
                                                                    M28Orders.IssueTrackedAggressiveMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], 6, false, 'AWE'..iLandZone)
                                                                end
                                                            end
                                                        end
                                                    else
                                                        local oTargetToManuallyAttack, bMoveNotManualAttack = GetManualAttackTargetIfWantManualAttack(oUnit)
                                                        if oTargetToManuallyAttack and not(oTargetToManuallyAttack == oNearestEnemyToFriendlyBase) then
                                                            if bMoveNotManualAttack then M28Orders.IssueTrackedMove(oUnit, oTargetToManuallyAttack:GetPosition(), 2, false, 'Sc2ManM', false)
                                                            else
                                                                DoManualAttack(oUnit, oTargetToManuallyAttack, 'Sc2ManA')
                                                            end
                                                            --M28Orders.IssueTrackedAttack(oUnit, oTargetToManuallyAttack, false, 'Sc2ManA', false)
                                                        else
                                                            if bDebugMessages == true then LOG(sFunctionRef..': Will attackmove to the nearest enemy, oNearestEnemyToFriendlyBase='..oNearestEnemyToFriendlyBase.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase)..'; Dist to us='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])) end
                                                            if not(IgnoreOrderDueToStuckUnit(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam])) then
                                                                M28Orders.IssueTrackedAggressiveMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], 6, false, 'AWE'..iLandZone)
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
                        --SCENARIO 3 - Enemy outranges us and we dont ahve enough threat / high enough priority location to defend so want to retreat; exception to this if enemy has an experimental unit and it is in the same LZ as us, in which case want to attack with any units that are within 10 of being in range of it
                        --Also exceptio nif we have an experimental unit that cant kite, in which case it will attack-move to the rally point
                        local tNearbyEnemyExperimentals
                        local bConsiderAttackingExperimental = false
                        local iThresholdDistUntilInRangeToAttackExp = 10 --If dist to enemy exp less our range is less than this value, then will attack instead of retreating
                        local oClosestEnemyExpToBase
                        local oClosestEnemyExpToMidpoint
                        if oNearestEnemyToFriendlyBase then
                            tNearbyEnemyExperimentals = EntityCategoryFilterDown(categories.EXPERIMENTAL, tLZTeamData[M28Map.reftoNearestDFEnemies])
                            if M28Utilities.IsTableEmpty(tNearbyEnemyExperimentals) == false then
                                bConsiderAttackingExperimental = true
                                local iCurDist
                                local iClosestExpToBaseDist = 100000
                                local iClosestExpToMidpointDist = 100000
                                local iBestEnemyExpRange = 0
                                for iExp, oExp in tNearbyEnemyExperimentals do
                                    iBestEnemyExpRange = math.max(iBestEnemyExpRange, (oExp[M28UnitInfo.refiCombatRange] or 0))
                                    iCurDist = M28Utilities.GetDistanceBetweenPositions(oExp:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase])
                                    if iCurDist < iClosestExpToBaseDist then
                                        iClosestExpToBaseDist = iCurDist
                                        oClosestEnemyExpToBase = oExp
                                    end
                                    iCurDist = M28Utilities.GetDistanceBetweenPositions(oExp:GetPosition(), tLZData[M28Map.subrefMidpoint]) - (oExp[M28UnitInfo.refiDFRange] or 0)
                                    if iCurDist < iClosestExpToMidpointDist then
                                        oClosestEnemyExpToMidpoint = oExp
                                        iClosestExpToMidpointDist = iCurDist
                                    end
                                end
                                --Are we against an enemy fatboy and we have nearby T2 arti? If so then only attack experimental if our unit is already in range of it/near to it depending on if enemy in range of firebase
                                local bNearbyFriendlyFirebaseVsFatboy = false
                                if iBestEnemyExpRange >= 80 and oClosestEnemyExpToBase then
                                    local iDistUntilInRangeOfArti = 100000
                                    local oClosestT2ArtiToEnemyExp
                                    local iClosestT2ArtiToEnemyDist = 100000
                                    function ConsiderClosestT2ArtiForZone(tCurLZTeamData)
                                        if tCurLZTeamData[M28Map.subrefLZThreatAllyStructureIndirect] >= 3000 then
                                            local tT2Arti = EntityCategoryFilterDown(M28UnitInfo.refCategoryFixedT2Arti, tCurLZTeamData[M28Map.subreftoLZOrWZAlliedUnits])
                                            if M28Utilities.IsTableEmpty(tT2Arti) == false then
                                                for iArti, oArti in tT2Arti do
                                                    if M28UnitInfo.IsUnitValid(oArti) and (oArti[M28UnitInfo.refiCombatRange] or 0) >= iBestEnemyExpRange then
                                                        iCurDist = M28Utilities.GetDistanceBetweenPositions(oArti:GetPosition(), oClosestEnemyExpToBase:GetPosition())
                                                        if not(oClosestEnemyExpToBase == oClosestEnemyExpToMidpoint) and oClosestEnemyExpToMidpoint and oClosestEnemyExpToMidpoint[M28UnitInfo.refiCombatRange] > 62 then iCurDist = math.min(iCurDist, M28Utilities.GetDistanceBetweenPositions(oArti:GetPosition(), oClosestEnemyExpToMidpoint:GetPosition())) end
                                                        if iCurDist < iClosestT2ArtiToEnemyDist then
                                                            iClosestT2ArtiToEnemyDist = iCurDist
                                                            oClosestT2ArtiToEnemyExp = oArti
                                                            iDistUntilInRangeOfArti = math.min(iDistUntilInRangeOfArti, iCurDist - oArti[M28UnitInfo.refiCombatRange])
                                                            if iDistUntilInRangeOfArti <= 3 then
                                                                break
                                                            end
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end
                                    ConsiderClosestT2ArtiForZone(tLZTeamData)
                                    if M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZAdjacentLandZones]) == false and iDistUntilInRangeOfArti > 3 then
                                        for _, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                                            ConsiderClosestT2ArtiForZone(M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam])
                                            if iDistUntilInRangeOfArti <= 3 then break end
                                        end
                                    end
                                    if oClosestT2ArtiToEnemyExp and iDistUntilInRangeOfArti > 3 then
                                        bNearbyFriendlyFirebaseVsFatboy = true
                                    end
                                end
                                if bNearbyFriendlyFirebaseVsFatboy then
                                    --Wnat to retreat as we have nearby t2 arti that could support us, so only engage if are almost in range
                                    iThresholdDistUntilInRangeToAttackExp = 10 --i.e. attack if withi n10 of being in range
                                    if bDebugMessages == true then LOG(sFunctionRef..': Have firebase so will rely on firebase to help us and retreat unless almost in range') end
                                else
                                    --Pre-v235 this was  iThresholdDistUntilInRangeToAttackExp =  iBestEnemyExpRange + 15, presumably to stop experimentals idling while taking fatboy fire; however it'd also result in them suiciding into enemy fatboy, so have changed in v235 to below, may need to adjust further though
                                    if tLZTeamData[M28Map.refiTimeOurT2ArtiLastFired] and GetGameTimeSeconds() - tLZTeamData[M28Map.refiTimeOurT2ArtiLastFired] <= 20 then
                                        iThresholdDistUntilInRangeToAttackExp = math.min(iBestEnemyExpRange + 20, 50)
                                    else
                                        iThresholdDistUntilInRangeToAttackExp = math.min(iBestEnemyExpRange + 15, 40)
                                    end
                                    if bDebugMessages == true then LOG(sFunctionRef..': Time since t2 arti last fired='..GetGameTimeSeconds() - (tLZTeamData[M28Map.refiTimeOurT2ArtiLastFired] or 0)..'; iThresholdDistUntilInRangeToAttackExp='..iThresholdDistUntilInRangeToAttackExp..'; iBestEnemyExpRange='..iBestEnemyExpRange) end
                                end
                            end
                        end

                        local sRetreatMessage = 'GenRetr'

                        --Rescue ACU - move slightly infront of ACU relative to our closest base instead of retreating
                        ProtectFriendlyACUInTroubleIfRelevant(tAvailableCombatUnits)
                        if M28Utilities.IsTableEmpty(tAvailableCombatUnits) == false then
                            if bConsolidateAtMidpoint then
                                if oClosestFriendlyUnitToAnEnemyFirebase then
                                    tRallyPoint = M28Utilities.MoveInDirection(oClosestFriendlyUnitToAnEnemyFirebase:GetPosition(), M28Utilities.GetAngleFromAToB(oClosestFriendlyUnitToAnEnemyFirebase:GetPosition(), tLZData[M28Map.subrefMidpoint]), math.min(M28Utilities.GetDistanceBetweenPositions(oClosestFriendlyUnitToAnEnemyFirebase:GetPosition(), tRallyPoint), 15), true, false, true)
                                    local iAltPlateau, iAltLandZone = M28Map.GetPlateauAndLandZoneReferenceFromPosition(tRallyPoint)
                                    if not(iAltPlateau == iPlateau) then
                                        tRallyPoint = M28Map.GetPositionAtOrNearTargetInPathingGroup(oClosestFriendlyUnitToAnEnemyFirebase:GetPosition(), tRallyPoint, 0, 0, oClosestFriendlyUnitToAnEnemyFirebase, false, false, nil)
                                    end
                                    if bDebugMessages == true then LOG(sFunctionRef..': Will try and consolidate based on the closest unit to enemy firebase, tRallyPoint adjusted for this='..repru(tRallyPoint)) end
                                else
                                    tRallyPoint = {tLZData[M28Map.subrefMidpoint][1], tLZData[M28Map.subrefMidpoint][2], tLZData[M28Map.subrefMidpoint][3]}
                                end
                                sRetreatMessage = 'ConsRP'
                            end
                            if M28Map.bIsCampaignMap and not(M28Conditions.IsLocationInPlayableArea(tRallyPoint)) then
                                --If closest friendly base is in playable area go here
                                if M28Conditions.IsLocationInPlayableArea(tLZTeamData[M28Map.reftClosestFriendlyBase]) then
                                    tRallyPoint = {tLZTeamData[M28Map.reftClosestFriendlyBase][1], tLZTeamData[M28Map.reftClosestFriendlyBase][2], tLZTeamData[M28Map.reftClosestFriendlyBase][3]}
                                else
                                    local tMoveTowardsBase = M28Utilities.MoveInDirection(tLZData[M28Map.subrefMidpoint], M28Utilities.GetAngleFromAToB(tLZData[M28Map.subrefMidpoint], tLZTeamData[M28Map.reftClosestFriendlyBase]), 60, true, false, true)
                                    if tMoveTowardsBase then
                                        tRallyPoint = tMoveTowardsBase
                                    elseif M28Conditions.IsLocationInPlayableArea(tLZData[M28Map.subrefMidpoint]) then
                                        tRallyPoint = {tLZData[M28Map.subrefMidpoint][1], tLZData[M28Map.subrefMidpoint][2], tLZData[M28Map.subrefMidpoint][3]}
                                    elseif oNearestEnemyToFriendlyBase then
                                        --Just go to the closest enemy unit
                                        tRallyPoint = oNearestEnemyToFriendlyBase:GetPosition()
                                    end
                                end
                            end
                            local bUnitIsSuicidingIntoMex = false
                            local bConsiderAttackMoveIfClose = false
                            local bMonkeylordSpecialMicro
                            local iCurDistToRally
                            if M28Utilities.GetDistanceBetweenPositions(tRallyPoint, tLZData[M28Map.subrefMidpoint]) <= 20 then bConsiderAttackMoveIfClose = true end

                            if bDebugMessages == true then LOG(sFunctionRef..': We are outranged by enemy and dont have enough threat to press the attack, will either retreat to prev LZ, or this LZ midpoint; bConsolidateAtMidpoint='..tostring(bConsolidateAtMidpoint)..'; bConsiderAttackingExperimental='..tostring(bConsiderAttackingExperimental)..'; tRallyPoint='..repru(tRallyPoint)..'; bSuicideUnitsNearAMex='..tostring(bSuicideUnitsNearAMex)..'; Is table of nearby mexes empty='..tostring(M28Utilities.IsTableEmpty(tNearbyMexes))) end

                            --local bCheckIfNearLocationToAvoid = not(M28Utilities.IsTableEmpty(tLZTeamData[M28Map.reftiLocationsToAvoid]))
                            bGivenCombatUnitsOrders = true
                            for iUnit, oUnit in tAvailableCombatUnits do
                                --If we are close to the last known position such that we will be able to see there is no longer a unit there, then update this unit's position for next cycle
                                if bCheckIfNearestUnitVisible and not(bUpdateNearestUnit) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam]) <= 18 then bUpdateNearestUnit = true end

                                --Only retreat units from this LZ
                                if bDebugMessages == true then
                                    LOG(sFunctionRef..': Considering unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; will only retreat with unit if it is from this LZ, iLandZone='..iLandZone..'; Unit assigned zone='..(oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] or 'nil')..'; Is special micro active='..tostring(oUnit[M28UnitInfo.refbSpecialMicroActive])..'; oClosestEnemyExpToBase='..(oClosestEnemyExpToBase.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oClosestEnemyExpToBase) or 'nil')..'; iThresholdDistUntilInRangeToAttackExp='..(iThresholdDistUntilInRangeToAttackExp or 'nil')..'; oClosestEnemyExpToMidpoint='..(oClosestEnemyExpToMidpoint.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oClosestEnemyExpToMidpoint) or 'nil'))
                                    if oClosestEnemyExpToBase.UnitId and EntityCategoryContains(M28UnitInfo.refCategoryFatboy, oClosestEnemyExpToBase.UnitId) then
                                        LOG(sFunctionRef..': Dist until reach enemy fatboy='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestEnemyExpToBase:GetPosition())..'; our DF range='..(oUnit[M28UnitInfo.refiDFRange] or 'nil')..'; CloseToEnemy check re fatboy='..tostring(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tNearbyEnemyExperimentals, 5, iTeam, true,                    nil,                    oUnit,                              oUnit))..'; Unit is assigned to this LZ and should proceed='..tostring(oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone and ProceedWithUnitOrder(oUnit)))
                                    end
                                end

                                if oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone and ProceedWithUnitOrder(oUnit) then

                                    --if bCheckIfNearLocationToAvoid and EntityCategoryContains(categories.TECH1 + categories.TECH2 - categories.COMMAND, oUnit.UnitId) and not(oUnit[M28UnitInfo.refbSpecialMicroActive]) and M28Conditions.HaveSentOrderToRunAwayFromLocationToAvoid(oUnit, tLZTeamData[M28Map.reftiLocationsToAvoid], 4) then
                                    --if bDebugMessages == true then LOG(sFunctionRef..': Unit will run away from location to avoid') end

                                    --Shot not blocked - consider attackign ACU with experimentals
                                    if bConsiderAttackingACU and EntityCategoryContains(M28UnitInfo.refCategoryLandExperimental - M28UnitInfo.refCategorySkirmisher - M28UnitInfo.refCategoryFatboy - M28UnitInfo.refCategoryAbsolver, oUnit.UnitId) and not(oUnit[M28UnitInfo.refbScoutCombatOverride]) and M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), toEnemyACUsNearZone, 6 + (oUnit[M28UnitInfo.refiCombatRange] or 0), iTeam, false, nil, nil, nil, nil, nil) then
                                        if bDebugMessages == true then LOG(sFunctionRef..': Experimental - attack nearest ACU') end
                                        GetUnitToAttackNearestACUOrOverrideUnit(oUnit)
                                        --CloseToEnemyUnit(tStartPosition,       tUnitsToCheck, iDistThreshold, iTeam, bIncludeEnemyDFRange, iAltThresholdToDFRange, oUnitIfConsideringAngleAndLastShot, oOptionalFriendlyUnitToRecordClosestEnemy, iOptionalDistThresholdForStructure, bIncludeEnemyAntiNavyRange)
                                    elseif bConsiderAttackingExperimental and
                                            (((oUnit[M28UnitInfo.refiDFRange] or 0) > 0 or ((oUnit[M28UnitInfo.refiIndirectRange] or 0) > 0 and EntityCategoryContains(M28UnitInfo.refCategoryFatboy, oClosestEnemyExpToBase.UnitId))) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestEnemyExpToBase:GetPosition()) - oUnit[M28UnitInfo.refiCombatRange] <= iThresholdDistUntilInRangeToAttackExp and M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tNearbyEnemyExperimentals, 5, iTeam, true,                    nil,                    oUnit,                              oUnit) and (not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryIndirect, oUnit.UnitId)) or ((oUnit[M28UnitInfo.refiIndirectRange] or 0) > 0 and (oUnit[M28UnitInfo.refiIndirectRange] < oClosestEnemyExpToBase[M28UnitInfo.refiCombatRange] or M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestEnemyExpToBase:GetPosition()) - oUnit[M28UnitInfo.refiCombatRange] >= 10)) or (tLZTeamData[M28Map.refiTimeOurT2ArtiLastFired] and GetGameTimeSeconds() - tLZTeamData[M28Map.refiTimeOurT2ArtiLastFired] <= 10 and oClosestEnemyExpToBase[M28UnitInfo.refiCombatRange] >= math.max(60, oUnit[M28UnitInfo.refiCombatRange])))
                                                    or (not(oClosestEnemyExpToMidpoint == oClosestEnemyExpToBase) and oClosestEnemyExpToMidpoint and ((oUnit[M28UnitInfo.refiDFRange] or 0) > 0 or ((oUnit[M28UnitInfo.refiIndirectRange] or 0) > 0 and EntityCategoryContains(M28UnitInfo.refCategoryFatboy, oClosestEnemyExpToMidpoint.UnitId))) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestEnemyExpToMidpoint:GetPosition()) - oUnit[M28UnitInfo.refiCombatRange] <= iThresholdDistUntilInRangeToAttackExp and M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tNearbyEnemyExperimentals, 5, iTeam, true,                    nil,                    oUnit,                              oUnit) and (not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryIndirect, oUnit.UnitId)) or ((oUnit[M28UnitInfo.refiIndirectRange] or 0) > 0 and (oUnit[M28UnitInfo.refiIndirectRange] < oClosestEnemyExpToMidpoint[M28UnitInfo.refiCombatRange] or M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oClosestEnemyExpToMidpoint:GetPosition()) - oUnit[M28UnitInfo.refiCombatRange] >= 10)) or (tLZTeamData[M28Map.refiTimeOurT2ArtiLastFired] and GetGameTimeSeconds() - tLZTeamData[M28Map.refiTimeOurT2ArtiLastFired] <= 10 and oClosestEnemyExpToMidpoint[M28UnitInfo.refiCombatRange] >= math.max(60, oUnit[M28UnitInfo.refiCombatRange]))))) then
                                        --move to nearest enemy experimental if we arent in range of it yet but a friendly unit is, and we are an experimental level unit or it is a fatboy
                                        local bMoveTowardsExperimental = false
                                        --Want to move instead of attackmove if we are an experimental (or up against a fatboy) and aren't already in range (by a reasonable margin if against a fatboy)
                                        local oTargetToManuallyAttack, bMoveNotManualAttack = GetManualAttackTargetIfWantManualAttack(oUnit)
                                        if oTargetToManuallyAttack then
                                            --Consider moving instead of attacking if not well within range
                                            if bDebugMessages == true then LOG(sFunctionRef..': Want to attack or move towards enemy manual attack target, dist to target='..M28Utilities.GetDistanceBetweenPositions(oTargetToManuallyAttack:GetPosition(), oUnit:GetPosition())..'; Our DF range='..oUnit[M28UnitInfo.refiDFRange]..'; bMoveNotManualAttack='..tostring(bMoveNotManualAttack)) end
                                            if bMoveNotManualAttack then
                                                M28Orders.IssueTrackedMove(oUnit, oTargetToManuallyAttack:GetPosition(), 6, false, 'ExpMM'..iLandZone)
                                            else
                                                local iDistToTarget = M28Utilities.GetDistanceBetweenPositions(oTargetToManuallyAttack:GetPosition(), oUnit:GetPosition())
                                                if iDistToTarget > oUnit[M28UnitInfo.refiDFRange] - 3 or (iDistToTarget > oUnit[M28UnitInfo.refiDFRange] - 8 and EntityCategoryContains(M28UnitInfo.refCategoryFatboy, oUnit.UnitId)) then
                                                    M28Orders.IssueTrackedMove(oUnit, oTargetToManuallyAttack:GetPosition(), 6, false, 'ExpoM'..iLandZone)
                                                else
                                                    DoManualAttack(oUnit, oTargetToManuallyAttack, 'ExpMA')
                                                    --M28Orders.IssueTrackedAttack(oUnit, oTargetToManuallyAttack, false, 'ExpMA', false)
                                                end
                                            end
                                        else
                                            local tTargetToMoveTowards

                                            if EntityCategoryContains(M28UnitInfo.refCategoryLandExperimental, oUnit.UnitId) or M28Utilities.IsTableEmpty(EntityCategoryFilterDown(M28UnitInfo.refCategoryFatboy, tNearbyEnemyExperimentals)) == false then
                                                local oNearestEnemyExp
                                                local iClosestEnemyExpDist = 100000
                                                local iCurExpDist
                                                for iExperimental, oExperimental in tNearbyEnemyExperimentals do
                                                    iCurExpDist = M28Utilities.GetDistanceBetweenPositions(oExperimental:GetPosition(), oUnit:GetPosition())
                                                    if iCurExpDist < iClosestEnemyExpDist then
                                                        iClosestEnemyExpDist = iCurExpDist
                                                        oNearestEnemyExp = oExperimental
                                                    end
                                                end
                                                if iClosestEnemyExpDist > (oUnit[M28UnitInfo.refiCombatRange] or 0) - 3 then
                                                    bMoveTowardsExperimental = true
                                                end
                                                tTargetToMoveTowards = oNearestEnemyExp:GetPosition()
                                                if bDebugMessages == true then LOG(sFunctionRef..': Will advance towards closest experimental='..(oNearestEnemyExp.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyExp) or 'nil')..'; iClosestEnemyExpDist='..iClosestEnemyExpDist..'; tTargetToMoveTowards='..repru(tTargetToMoveTowards)) end
                                            end
                                            if not(tTargetToMoveTowards) then tTargetToMoveTowards = {oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam][1], oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam][2], oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam][3]} end
                                            --If shot is blocked then move instad of attack move
                                            if oUnit[M28UnitInfo.refbLastShotBlocked] and not(bMoveTowardsExperimental) then
                                                if not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryFatboy, oUnit.UnitId)) or (iFriendlyBestMobileIndirectRange == 0 or tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal] < tLZTeamData[M28Map.subrefLZTThreatAllyCombatTotal] * 0.2 or iAvailableCombatUnitThreat > GetEnemyCombatThreatInAdjacentZones() * 3) and (iAvailableCombatUnitThreat > GetEnemyCombatThreatInAdjacentZones() * 1.75 or tLZTeamData[M28Map.refbIslandBeachhead] or (M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]) and iAvailableCombatUnitThreat > GetEnemyCombatThreatInAdjacentZones() * 0.9)) then
                                                    bMoveTowardsExperimental = true
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Shot is blocked so will mov towards the experimental') end
                                                else
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Shot is blocked but not sure we want to move closer') end
                                                end
                                            end
                                            if bDebugMessages == true then LOG(sFunctionRef..': Want to advance to enemy experimental, bMoveTowardsExperimental='..tostring(bMoveTowardsExperimental)..'; oUnit[M28UnitInfo.refbLastShotBlocked]='..tostring(oUnit[M28UnitInfo.refbLastShotBlocked])) end
                                            if bMoveTowardsExperimental then
                                                M28Orders.IssueTrackedMove(oUnit, tTargetToMoveTowards, 6, false, 'ExpM'..iLandZone)
                                            else
                                                --Attackmove towards the experimental
                                                M28Orders.IssueTrackedAggressiveMove(oUnit, tTargetToMoveTowards, 6, false, 'ExpA'..iLandZone)
                                            end
                                        end
                                    elseif oUnit[M28Air.refiTimeLastDropped] and oUnit[M28UnitInfo.refiIndirectRange] > 0 and GetGameTimeSeconds() - oUnit[M28Air.refiTimeLastDropped] <= 60 and oNearestEnemyStructureToMidpoint then
                                        SuicideUnitIntoEnemyStructure(oUnit)
                                    else
                                        if bSuicideUnitsNearAMex and M28Utilities.IsTableEmpty(tNearbyMexes) == false then
                                            bUnitIsSuicidingIntoMex = false
                                            if not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryT3MobileArtillery + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId)) and not(oUnit[M28UnitInfo.refbScoutCombatOverride]) then
                                                local iClosestMex = math.max(25, (oUnit[M28UnitInfo.refiCombatRange] or 0) + 15)
                                                local oClosestMex
                                                local iCurMexDist
                                                for iMex, oMex in tNearbyMexes do
                                                    iCurMexDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oMex:GetPosition())
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Dist of oMex='..oMex.UnitId..M28UnitInfo.GetUnitLifetimeCount(oMex)..' to unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'='..iCurMexDist) end
                                                    if iCurMexDist < iClosestMex then
                                                        oClosestMex = oMex
                                                        iClosestMex = iCurMexDist
                                                    end
                                                end
                                                if oClosestMex then
                                                    --Have a mex that is close; if the closest distance is almost in our range then attack it; but dont attack if we arent in range of enemy units yet and narest enemy unit is further from our rally than we are
                                                    if iClosestMex <= (oUnit[M28UnitInfo.refiCombatRange] + 3) then
                                                        bUnitIsSuicidingIntoMex = true
                                                    else
                                                        local bInRangeOfEnemy = M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], 4, iTeam, true, nil, nil, oUnit)
                                                        if not(bInRangeOfEnemy) then
                                                            if not(M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])) then
                                                                bUnitIsSuicidingIntoMex = true
                                                            else
                                                                --We arent in range of the enemy; but if we move to be in range of the mex will we be in range of them?
                                                                local iDistToClosestEnemyLessRange = M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()) - (oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] or 0)
                                                                if iDistToClosestEnemyLessRange > (iClosestMex - (oUnit[M28UnitInfo.refiCombatRange] or 0)) then
                                                                    bUnitIsSuicidingIntoMex = true
                                                                    --Is the enemy closer to our rally point? if so then also want to suicide
                                                                elseif M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), tRallyPoint) < M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tRallyPoint) then
                                                                    bUnitIsSuicidingIntoMex = true
                                                                end
                                                            end
                                                        else
                                                            --We are in range of the enemy already; if enemy is closer to our rally point than us then still suicide
                                                            if M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), tRallyPoint) < M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tRallyPoint) then
                                                                bUnitIsSuicidingIntoMex = true
                                                            end
                                                        end
                                                    end
                                                    if bUnitIsSuicidingIntoMex then
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Will suicide unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' into oClosestMex='..oClosestMex.UnitId..M28UnitInfo.GetUnitLifetimeCount(oClosestMex)) end
                                                        if iClosestMex <= oUnit[M28UnitInfo.refiCombatRange] + 2 then
                                                            M28Orders.IssueTrackedAttack(oUnit, oClosestMex, false, 'SuicMxAt')
                                                        else
                                                            if not(IgnoreOrderDueToStuckUnit(oUnit, oClosestMex:GetPosition())) then
                                                                M28Orders.IssueTrackedMove(oUnit, oClosestMex:GetPosition(), 2, false, 'SuicMxM')
                                                            end
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                        if not(bUnitIsSuicidingIntoMex) then

                                            oUnit[M28UnitInfo.refiTimeLastTriedRetreating] = iCurTime
                                            --Monkkeylord - special micro retreat logic
                                            if oUnit.UnitId == 'url0402' then
                                                --Do we want to advance on enemy? I.e. if we outrange the enemy or the nearest enemy unit if we use our longer range of 64? Dont consider this if enemy has air to ground threat here though
                                                local bEnemyAlmostInRangeOfUs = M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tSkirmisherDFEnemies, 11, iTeam, true, nil, nil, oUnit, 6, false)
                                                local bWantToKiteTowardsEnemy = false
                                                if bDebugMessages == true then LOG(sFunctionRef..': Considering if we want to advance towards enemy, bEnemyAlmostInRangeOfUs='..tostring(bEnemyAlmostInRangeOfUs)..'; tLZTeamData[M28Map.refiEnemyAirToGroundThreat]='..tLZTeamData[M28Map.refiEnemyAirToGroundThreat]..'; Monkey oUnit health%='..M28UnitInfo.GetUnitHealthPercent(oUnit)) end
                                                if not(bEnemyAlmostInRangeOfUs) and (tLZTeamData[M28Map.refiEnemyAirToGroundThreat] or 0) <= 250 and M28UnitInfo.GetUnitHealthPercent(oUnit) >= 0.2 then
                                                    local oEnemyToConsiderAdvancingTowards
                                                    --Do we want to advance towards the nearest enmey?
                                                    if not(M28UnitInfo.IsUnitValid(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])) then
                                                        if M28UnitInfo.IsUnitValid(oNearestEnemyToFriendlyBase) then
                                                            oEnemyToConsiderAdvancingTowards = oNearestEnemyToFriendlyBase
                                                        end
                                                    else
                                                        if M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()) < M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oUnit:GetPosition()) then
                                                            oEnemyToConsiderAdvancingTowards = oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]
                                                        else
                                                            oEnemyToConsiderAdvancingTowards = oNearestEnemyToFriendlyBase
                                                        end
                                                    end
                                                    if oEnemyToConsiderAdvancingTowards and (oEnemyToConsiderAdvancingTowards[M28UnitInfo.refiDFRange] or 0) < 60 then
                                                        local iDistToNearestEnemy = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oEnemyToConsiderAdvancingTowards:GetPosition())
                                                        --Are we far enough from the enemy that if we start microing back we will still fire?
                                                        if iDistToNearestEnemy > 58 then
                                                            if not(M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oEnemyToConsiderAdvancingTowards, false)) then
                                                                if tLZTeamData[M28Map.refiRadarCoverage] < iIntelThresholdForPriorityScout then
                                                                    tLZTeamData[M28Map.refiTimeLastFailedToKiteDueToScoutIntel] = GetGameTimeSeconds()
                                                                end
                                                            else
                                                                --If we move to be in range of the enemy will the closest enemy combat unit be able to reach us?
                                                                bWantToKiteTowardsEnemy = true
                                                                if iDistToNearestEnemy > 70 and (oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] or 0) >= 60 and not(oEnemyToConsiderAdvancingTowards == oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) and M28UnitInfo.IsUnitValid( oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]) then
                                                                    local iDistFromDangerousEnemyToTarget = M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oEnemyToConsiderAdvancingTowards:GetPosition())
                                                                    if iDistFromDangerousEnemyToTarget < iDistToNearestEnemy + 10 then
                                                                        if bDebugMessages == true then LOG(sFunctionRef..': The enemy unit closest to being able to attack us has a similar or better range than us, and is similar or closer to the enemy we want to attack, so wont attack and will just do gneeral retreat') end
                                                                        bWantToKiteTowardsEnemy = false
                                                                    end
                                                                end
                                                                if bWantToKiteTowardsEnemy then
                                                                    bMonkeylordSpecialMicro = true
                                                                    --Advance towards the enemy
                                                                    M28Orders.IssueTrackedMove(oUnit, oEnemyToConsiderAdvancingTowards:GetPosition(), 6, false, 'MonkAdv', false)
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Instead of retreating we will try kiting with this unit') end
                                                                end
                                                            end
                                                        end
                                                    end
                                                end

                                                if bEnemyAlmostInRangeOfUs or not(bWantToKiteTowardsEnemy) then
                                                    bMonkeylordSpecialMicro = M28Micro.MonkeylordRetreatMicro(oUnit, tAmphibiousRallyPoint, tLZTeamData[M28Map.reftClosestFriendlyBase], oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Will do monkeylord retreat micro, bMonkeylordSpecialMicro='..tostring(bMonkeylordSpecialMicro or false)) end
                                                end
                                                if bDebugMessages == true then LOG(sFunctionRef..': Finished considering whether to do monkeylord retreat micro, bEnemyAlmostInRangeOfUs='..tostring(bEnemyAlmostInRangeOfUs or false)..'; bWantToKiteTowardsEnemy='..tostring(bWantToKiteTowardsEnemy or false)..'; bMonkeylordSpecialMicro='..tostring(bMonkeylordSpecialMicro or false)) end
                                            end
                                            if bMonkeylordSpecialMicro then
                                                --Reset for next unit
                                                bMonkeylordSpecialMicro = nil
                                            else
                                                if not(bConsolidateAtMidpoint) and EntityCategoryContains(M28UnitInfo.refCategoryAllAmphibiousAndNavy, oUnit.UnitId) then
                                                    --If moving to the rally point would take us closer to the enemy than moving towards our base then move towards base instead
                                                    if bDebugMessages == true then LOG(sFunctionRef..': Amphibious unit and we dont want to consolidate at midpoint, CanKite='..tostring(oUnit[M28UnitInfo.refbCanKite] or false)) end
                                                    if not(oUnit[M28UnitInfo.refbCanKite]) and EntityCategoryContains(categories.EXPERIMENTAL, oUnit.UnitId) then
                                                        M28Orders.IssueTrackedAggressiveMove(oUnit, tAmphibiousRallyPoint, 6, false, 'ExKA'..sRetreatMessage..iLandZone)
                                                    else
                                                        local bMoveTowardsBaseInstead = false
                                                        local iAngleToBase
                                                        if tMoveTowardsBaseRetreatPoint then --If this is not nil then it means the rally point will take us a different angle to the nearest friendly base, which might cause us to move closer/within range of enemy units
                                                            local iAngleToNearestEnemy = M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition())
                                                            iAngleToBase = M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase])

                                                            if 180 - M28Utilities.GetAngleDifference(iAngleToNearestEnemy, iAngleToBase) <= 45 then
                                                                bMoveTowardsBaseInstead = true
                                                                if M28Map.bIsCampaignMap and not(M28Conditions.IsLocationInPlayableArea(tLZTeamData[M28Map.reftClosestFriendlyBase])) then bMoveTowardsBaseInstead = false end
                                                            end
                                                        end
                                                        if bMoveTowardsBaseInstead then --see below for similar code if making changes here
                                                            if M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tMoveTowardsBaseRetreatPoint) <= 12 or M28Utilities.GetAngleDifference(M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tMoveTowardsBaseRetreatPoint), iAngleToBase) >= 45 then
                                                                if (oUnit[M28UnitInfo.refbWeaponUnpacks] or not(oUnit[M28UnitInfo.refbCanKite])) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase]) <= 13 then
                                                                    M28Orders.IssueTrackedAggressiveMove(oUnit, tLZTeamData[M28Map.reftClosestFriendlyBase], 6, false, 'MTBBA'..sRetreatMessage..iLandZone)
                                                                else
                                                                    if bConsiderAttackMoveIfClose and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase]) <= 20 then
                                                                        M28Orders.IssueTrackedAggressiveMove(oUnit, tLZTeamData[M28Map.reftClosestFriendlyBase], 6, false, 'MTBABA'..iLandZone)
                                                                    else
                                                                        M28Orders.IssueTrackedMove(oUnit, tLZTeamData[M28Map.reftClosestFriendlyBase], 6, false, 'MTBBA'..sRetreatMessage..iLandZone)
                                                                    end
                                                                end

                                                            else
                                                                if (oUnit[M28UnitInfo.refbWeaponUnpacks] or not(oUnit[M28UnitInfo.refbCanKite])) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tMoveTowardsBaseRetreatPoint) <= 13 then
                                                                    M28Orders.IssueTrackedAggressiveMove(oUnit, tMoveTowardsBaseRetreatPoint, 6, false, 'MTBNA'..sRetreatMessage..iLandZone)
                                                                else
                                                                    if bConsiderAttackMoveIfClose and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tMoveTowardsBaseRetreatPoint) <= 20 then
                                                                        M28Orders.IssueTrackedAggressiveMove(oUnit, tMoveTowardsBaseRetreatPoint, 6, false, 'MTBABA'..iLandZone)
                                                                    else
                                                                        M28Orders.IssueTrackedMove(oUnit, tMoveTowardsBaseRetreatPoint, 6, false, 'MTBNA'..sRetreatMessage..iLandZone)
                                                                    end
                                                                end
                                                            end
                                                        else
                                                            local bAttackMove = false
                                                            if (oUnit[M28UnitInfo.refbWeaponUnpacks] or not(oUnit[M28UnitInfo.refbCanKite])) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tAmphibiousRallyPoint) <= 13 then
                                                                bAttackMove = true
                                                            else
                                                                if bConsiderAttackMoveIfClose and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tAmphibiousRallyPoint) <= 20 then
                                                                    bAttackMove = true
                                                                end
                                                            end
                                                            iCurDistToRally = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tAmphibiousRallyPoint)
                                                            if bDebugMessages == true then LOG(sFunctionRef..': Will go to amphibious rally point, bAttackMove='..tostring(bAttackMove)..'; bConsiderAttackMoveIfClose='..tostring(bConsiderAttackMoveIfClose)..'; iCurDistToRally='..iCurDistToRally..'; Angle to rally='..M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tAmphibiousRallyPoint)) end
                                                            if iCurDistToRally >= 200 then
                                                                --Had issue where monkeylord got stuck when 251 dist from rally point
                                                                local iAngleToRallyPoint = M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tAmphibiousRallyPoint)
                                                                local tMoveTowardsBaseRetreatPoint = M28Utilities.MoveInDirection(oUnit:GetPosition(), iAngleToRallyPoint, 200, true, true, M28Map.bIsCampaignMap)
                                                                if M28Utilities.IsTableEmpty(tMoveTowardsBaseRetreatPoint) == false then
                                                                    if not(NavUtils.GetTerrainLabel(M28Map.refPathingTypeLand, tMoveTowardsBaseRetreatPoint) == tLZData[M28Map.subrefLZIslandRef]) then
                                                                        tMoveTowardsBaseRetreatPoint = nil

                                                                    end
                                                                end
                                                                if bDebugMessages == true then LOG(sFunctionRef..': tMoveTowardsBaseRetreatPoint='..repru(tMoveTowardsBaseRetreatPoint)..'; bAttackMove='..tostring(bAttackMove or false)) end
                                                                if tMoveTowardsBaseRetreatPoint then
                                                                    if bAttackMove then
                                                                        M28Orders.IssueTrackedAggressiveMove(oUnit, tMoveTowardsBaseRetreatPoint, 6, false, 'RAInt'..sRetreatMessage..iLandZone)
                                                                    else
                                                                        M28Orders.IssueTrackedMove(oUnit, tMoveTowardsBaseRetreatPoint, 6, false, 'MInt'..sRetreatMessage..iLandZone)
                                                                    end
                                                                else
                                                                    if bAttackMove then
                                                                        M28Orders.IssueTrackedAggressiveMove(oUnit, tAmphibiousRallyPoint, 6, false, 'RAXInt'..sRetreatMessage..iLandZone)
                                                                    else
                                                                        M28Orders.IssueTrackedMove(oUnit, tAmphibiousRallyPoint, 6, false, 'MXInt'..sRetreatMessage..iLandZone)
                                                                    end
                                                                end
                                                            else
                                                                if bAttackMove then
                                                                    M28Orders.IssueTrackedAggressiveMove(oUnit, tAmphibiousRallyPoint, 6, false, 'RA'..sRetreatMessage..iLandZone)
                                                                else
                                                                    M28Orders.IssueTrackedMove(oUnit, tAmphibiousRallyPoint, 6, false, 'M'..sRetreatMessage..iLandZone)
                                                                end
                                                            end
                                                        end

                                                    end
                                                else
                                                    if not(oUnit[M28UnitInfo.refbCanKite]) and EntityCategoryContains(categories.EXPERIMENTAL, oUnit.UnitId) then
                                                        M28Orders.IssueTrackedAggressiveMove(oUnit, tRallyPoint, 6, false, 'ExKG'..sRetreatMessage..iLandZone)
                                                    else
                                                        local bMoveTowardsBaseInstead = false
                                                        local iAngleToBase
                                                        local iAngleToNearestEnemy
                                                        if tMoveTowardsBaseRetreatPoint then --If this is not nil then it means the rally point will take us a different angle to the nearest friendly base, which might cause us to move closer/within range of enemy units
                                                            iAngleToNearestEnemy = M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition())
                                                            iAngleToBase = M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase])
                                                            if 180 - M28Utilities.GetAngleDifference(iAngleToNearestEnemy, iAngleToBase) <= 45 then
                                                                bMoveTowardsBaseInstead = true
                                                                if M28Map.bIsCampaignMap and not(M28Conditions.IsLocationInPlayableArea(tLZTeamData[M28Map.reftClosestFriendlyBase])) then bMoveTowardsBaseInstead = false end
                                                            end
                                                            if bDebugMessages == true then LOG(sFunctionRef..': iAngleToNearestEnemy='..iAngleToNearestEnemy..'; iAngleToBase='..iAngleToBase..'; Angle dif between angle to nearest enemy and angle to base='..M28Utilities.GetAngleDifference(iAngleToNearestEnemy, iAngleToBase)..'; bMoveTowardsBaseInstead='..tostring(bMoveTowardsBaseInstead)) end
                                                        end
                                                        if bDebugMessages == true then LOG(sFunctionRef..': bMoveTowardsBaseInstead='..tostring(bMoveTowardsBaseInstead)) end
                                                        if bMoveTowardsBaseInstead then --see above for similar code if making changes here
                                                            if M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tMoveTowardsBaseRetreatPoint) <= 12 or M28Utilities.GetAngleDifference(M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tMoveTowardsBaseRetreatPoint), iAngleToBase) >= 45 then
                                                                if (oUnit[M28UnitInfo.refbWeaponUnpacks] or not(oUnit[M28UnitInfo.refbCanKite])) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase]) <= 13 then
                                                                    M28Orders.IssueTrackedAggressiveMove(oUnit, tLZTeamData[M28Map.reftClosestFriendlyBase], 6, false, 'MTBB'..sRetreatMessage..iLandZone)
                                                                else
                                                                    M28Orders.IssueTrackedMove(oUnit, tLZTeamData[M28Map.reftClosestFriendlyBase], 6, false, 'MTBB'..sRetreatMessage..iLandZone)
                                                                end
                                                            else
                                                                if (oUnit[M28UnitInfo.refbWeaponUnpacks] or not(oUnit[M28UnitInfo.refbCanKite])) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tMoveTowardsBaseRetreatPoint) <= 13 then
                                                                    M28Orders.IssueTrackedAggressiveMove(oUnit, tMoveTowardsBaseRetreatPoint, 6, false, 'MTBN'..sRetreatMessage..iLandZone)
                                                                else
                                                                    M28Orders.IssueTrackedMove(oUnit, tMoveTowardsBaseRetreatPoint, 6, false, 'MTBN'..sRetreatMessage..iLandZone)
                                                                end
                                                            end
                                                        else
                                                            if not(iAngleToNearestEnemy) and oNearestEnemyToFriendlyBase then iAngleToNearestEnemy = M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), oNearestEnemyToFriendlyBase:GetPosition()) end
                                                            local bRunFromNearestEnemy = false
                                                            if iAngleToNearestEnemy then
                                                                local iAngleToRally = M28Utilities.GetAngleFromAToB(oUnit:GetPosition(), tRallyPoint)
                                                                if bDebugMessages == true then LOG(sFunctionRef..': Will retreat towards rally point unless takes us towards nearest enemy, iAngleToNearestEnemy='..(iAngleToNearestEnemy or 'nil')..'; iAngleToRally='..iAngleToRally) end
                                                                if M28Utilities.GetAngleDifference(iAngleToRally, iAngleToNearestEnemy) <= 90 then
                                                                    bRunFromNearestEnemy = true
                                                                    RunFromEnemy(oUnit, oNearestEnemyToFriendlyBase, iTeam, iPlateau, 10)
                                                                    if bDebugMessages == true then LOG(sFunctionRef..': Will run from the enemy closest to our base') end
                                                                end
                                                            end
                                                            if not(bRunFromNearestEnemy) then
                                                                if bDebugMessages == true then
                                                                    LOG(sFunctionRef..': Will retreat towards rally point, tRallyPoint='..repru(tRallyPoint)..'; Unit position='..repru(oUnit:GetPosition())..'; Unit special micro='..tostring(oUnit[M28UnitInfo.refbSpecialMicroActive] or false)..'; last order position='..repru(oUnit[M28Orders.reftiLastOrders][1][M28Orders.subreftOrderPosition]))
                                                                    --M28Utilities.DrawLocation(tRallyPoint)
                                                                end
                                                                if (oUnit[M28UnitInfo.refbWeaponUnpacks] or not(oUnit[M28UnitInfo.refbCanKite])) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tRallyPoint) <= 13 then
                                                                    M28Orders.IssueTrackedAggressiveMove(oUnit, tRallyPoint, 6, false, sRetreatMessage..iLandZone)
                                                                else
                                                                    M28Orders.IssueTrackedMove(oUnit, tRallyPoint, 6, false, sRetreatMessage..iLandZone)
                                                                end
                                                            end
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end
                                else
                                    --Unit is from a different zone - need to change the value of its assignment so it is considered for orders by the zone that it is part of
                                    oUnit[refiCurrentAssignmentValue] = 0
                                end
                            end
                        end
                    end

                    if bUpdateNearestUnit then
                        if M28Utilities.IsTableEmpty(M28Team.tTeamData[iTeam][M28Team.subreftoFriendlyActiveM28Brains]) == false then
                            local aiBrain = M28Team.GetFirstActiveM28Brain(iTeam)
                            if aiBrain then
                                M28Team.UpdateUnitLastKnownPosition(aiBrain, oNearestEnemyToFriendlyBase, true)
                            end
                        else
                            M28Utilities.ErrorHandler('No active M28 brain')
                        end
                    end
                end
                --MML synchronisation logic
                if (bConsiderSpecialMMLLogic or bEnemyHasFixedShieldsInThisOrAdjacentZone) and M28Utilities.IsTableEmpty(tMMLForSynchronisation) == false then
                    --Get table of enemy shields and TMD to consider targeting
                    local tPriorityMMLTargets = {}
                    local bConsiderMultipleTargets = false
                    function IncludeTMDAndShieldsInZone(iAdjLZ, iOverridePlateau, iSearchCategory)
                        local tAdjLZTeamData
                        if iAdjLZ == iLandZone and not(iOverridePlateau) then tAdjLZTeamData = tLZTeamData else tAdjLZTeamData = M28Map.tAllPlateaus[(iOverridePlateau or iPlateau)][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam] end
                        if M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.subrefTEnemyUnits]) == false then
                            local tZoneTMDAndShields = EntityCategoryFilterDown(iSearchCategory, tAdjLZTeamData[M28Map.subrefTEnemyUnits])
                            if M28Utilities.IsTableEmpty(tZoneTMDAndShields) == false then
                                for iTMDOrShield, oTMDOrShield in tZoneTMDAndShields do
                                    if oTMDOrShield:GetFractionComplete() >= 0.3 and M28UnitInfo.IsUnitValid(oTMDOrShield) and not(oTMDOrShield:IsUnitState('Attached')) and (oTMDOrShield:GetFractionComplete() >= 0.5 or ((oTMDOrShield[M28UnitInfo.refiUnitMassCost] or 0) >= 300 and EntityCategoryContains(M28UnitInfo.refCategoryFixedShield + M28UnitInfo.refCategoryTMD, oTMDOrShield.UnitId))) and (not(EntityCategoryContains(categories.MOBILE, oTMDOrShield.UnitId)) or (not(oTMDOrShield:IsUnitState('Moving')) and M28UnitInfo.GetUnitSpeed(oTMDOrShield) <= 0.1)) then
                                        if bDebugMessages == true then LOG(sFunctionRef..': Including unit '..oTMDOrShield.UnitId..M28UnitInfo.GetUnitLifetimeCount(oTMDOrShield)..' in tPriorityMMLTargets') end
                                        table.insert(tPriorityMMLTargets, oTMDOrShield)
                                    end
                                end
                            end
                        end
                    end

                    local iPrioritySearchCategory = M28UnitInfo.refCategoryTMD + M28UnitInfo.refCategoryFixedShield
                    local iMMLMassValue = M28UnitInfo.GetMassCostOfUnits(tMMLForSynchronisation)
                    local bIncludedT2ArtiInSearchCategory = false
                    --if iMMLMassValue >= 1000 then --removed as want our mml to target stationery enemy mmls even when we only have 1-2 of them
                    iPrioritySearchCategory = iPrioritySearchCategory + (M28UnitInfo.refCategoryIndirect * categories.MOBILE - categories.TECH1)
                    if iMMLMassValue >= 2000 then --have 10+ T2 MML equivalent so include t2 arti when searching
                        bConsiderMultipleTargets = true
                        iPrioritySearchCategory = iPrioritySearchCategory + M28UnitInfo.refCategoryFixedT2Arti
                        if bDebugMessages == true then LOG(sFunctionRef..': Including fixed t2 arti in priority search category') end
                        bIncludedT2ArtiInSearchCategory = true
                        if iMMLMassValue >= 4000 then --Include T2 and T3 PD as well
                            iPrioritySearchCategory = iPrioritySearchCategory + M28UnitInfo.refCategoryT2PlusPD
                            if bDebugMessages == true then LOG(sFunctionRef..': Including T2Plus PD in priority search category') end
                        end
                    end
                    --end
                    IncludeTMDAndShieldsInZone(iLandZone, nil, iPrioritySearchCategory)
                    if M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZAdjacentLandZones]) == false then
                        for iEntry, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                            IncludeTMDAndShieldsInZone(iAdjLZ, nil, iPrioritySearchCategory)
                        end
                    end
                    if tLZData[M28Map.subrefDangerousNearbyPlateauAndZones] then
                        for iEntry, tPlateauAndZone in tLZData[M28Map.subrefDangerousNearbyPlateauAndZones] do
                            IncludeTMDAndShieldsInZone(tPlateauAndZone[2], tPlateauAndZone[1], iPrioritySearchCategory)
                        end
                    end
                    --Add upgrading enemy ACUs that are near this zone midpoint (except in LOUD where ACUs have TMD) - (will also have a check later on based on ACUs in this specific zone; benefit of below though is it covers adjacent zones)
                    if not(M28Utilities.bLoudModActive or M28Utilities.bQuietModActive) and (M28Utilities.IsTableEmpty(tPriorityMMLTargets) or table.getn(tPriorityMMLTargets) <= iMMLMassValue / 1200) then
                        if M28Utilities.IsTableEmpty(M28Team.tTeamData[iTeam][M28Team.reftEnemyACUs]) == false then
                            for iACU, oACU in M28Team.tTeamData[iTeam][M28Team.reftEnemyACUs] do
                                if M28UnitInfo.IsUnitValid(oACU) and oACU:IsUnitState('Upgrading') and M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), tLZData[M28Map.subrefMidpoint]) <= 120 then
                                    table.insert(tPriorityMMLTargets, oACU)
                                end
                            end
                        end
                    end

                    --Add T2 arti as priority targets if we have no shields or TMD
                    local bCheckForT2ArtiInRange = false
                    if not(bIncludedT2ArtiInSearchCategory) and M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]) == false then
                        bCheckForT2ArtiInRange = true --will check either generally (if no TMD/Shields in the priority units), or just on an inndividaul unit basis where the neares TMD/Shield is significantly out of our range
                    end
                    if bDebugMessages == true then LOG(sFunctionRef..': Potential extra check for t2 arti if no normal priority targets, iMMLMassValue='..iMMLMassValue..'; bIncludedT2ArtiInSearchCategory='..tostring(bIncludedT2ArtiInSearchCategory)..'; is tPriorityMMLTargets empty='..tostring(M28Utilities.IsTableEmpty(tPriorityMMLTargets))..'; is subreftoAllNearbyEnemyT2ArtiUnits empty='..tostring(M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]))) end
                    if bCheckForT2ArtiInRange and (M28Utilities.IsTableEmpty(tPriorityMMLTargets) or M28Utilities.IsTableEmpty(EntityCategoryFilterDown(M28UnitInfo.refCategoryTMD + M28UnitInfo.refCategoryFixedShield, tPriorityMMLTargets))) then
                        bCheckForT2ArtiInRange = false --we are checking by adding t2 arti below so dont need this enabled
                        IncludeTMDAndShieldsInZone(iLandZone, nil, M28UnitInfo.refCategoryFixedT2Arti)
                        if M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZAdjacentLandZones]) == false then
                            for iEntry, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                                IncludeTMDAndShieldsInZone(iAdjLZ, nil, M28UnitInfo.refCategoryFixedT2Arti)
                            end
                        end
                        if bDebugMessages == true then LOG(sFunctionRef..': Finished searching just for t2 arti, is tPriorityMMLTargets empty='..tostring(M28Utilities.IsTableEmpty(tPriorityMMLTargets))) end
                    end



                    --Consider orders for each MML
                    local oClosestPotentialTarget
                    local iClosestPotentialTarget
                    local iCurTargetDist
                    local tMMLWithNearbyTargets = {}
                    local toAlreadyCoveredTargets = {}
                    local tiAssignedInRangeThreatByEntity = {}
                    local iDistThresholdForInRange = 5


                    if bDebugMessages == true then LOG(sFunctionRef..': About to cycle through each MML for synchronisation and get a target for it, is tPriorityMMLTargets empty='..tostring(M28Utilities.IsTableEmpty(tPriorityMMLTargets))) end
                    local iDistThresholdFurtherAdjust
                    local tPriorityEnemyScoutTargets = {}
                    local bOnlyConsiderFailedShieldsInRange
                    if M28Utilities.IsTableEmpty(tEnemyEngineers) then tEnemyEngineers = nil end
                    for iUnit, oUnit in tMMLForSynchronisation do
                        iDistThresholdFurtherAdjust = 0
                        if oUnit[M28UnitInfo.refiIndirectRange] - iEnemyBestDFRange >= 40 and oUnit[M28UnitInfo.refiIndirectRange] >= 55 then iDistThresholdFurtherAdjust = math.max(8, 20 - iIndirectRunFigureSynchronisation)
                        elseif iEnemyBestDFRange > 30 and oUnit[M28UnitInfo.refiIndirectRange] >= 55 then iDistThresholdFurtherAdjust = math.min(4, 20 - iIndirectRunFigureSynchronisation)
                        end
                        if bDebugMessages == true then LOG(sFunctionRef..': Is MML '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' at position '..repru(oUnit:GetPosition())..' close to enemy DF units='..tostring(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tLZTeamData[M28Map.reftoNearestDFEnemies], iIndirectRunFigureSynchronisation + iDistThresholdFurtherAdjust, iTeam, true, math.min(30, oUnit[M28UnitInfo.refiIndirectRange] - iIndirectRunFigureSynchronisation * 2, math.max(25, iEnemyBestDFRange + 5)), nil,                        oUnit))..'; iDistThresholdFurtherAdjust='..iDistThresholdFurtherAdjust..'; CloseToEnemy based on tSkirmisherDFENemies='..tostring(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tSkirmisherDFEnemies, iIndirectRunFigureSynchronisation + iDistThresholdFurtherAdjust, iTeam, true, math.min(30, oUnit[M28UnitInfo.refiIndirectRange] - iIndirectRunFigureSynchronisation * 2, math.max(25, iEnemyBestDFRange + 5)), nil,                        oUnit))) end
                        --Are we about to be in reclaim range of enemy engineer? then retreat; T3 engis have a ubild range of 7, so will use 8 (since want to retreat before are actually in r ange anyway, so just means retreating with 3 threshold for t1)
                        if tEnemyEngineers and M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tEnemyEngineers,                  8,                                                         iTeam, false,                       nil,                                                                                                        nil,                            oUnit) then
                            if bDebugMessages == true then LOG(sFunctionRef..': Enemy engineer about to get into reclaim range, want to temporairly run to rally point') end
                            if EntityCategoryContains(M28UnitInfo.refCategoryAllAmphibiousAndNavy, oUnit.UnitId) then
                                M28Orders.IssueTrackedMove(oUnit, tAmphibiousRallyPoint, 6, false, 'MMLEngRetr'..iLandZone)
                            else
                                M28Orders.IssueTrackedMove(oUnit, tRallyPoint, 6, false, 'MMLEngetr'..iLandZone)
                            end
                            --CloseToEnemyUnit(tStartPosition,      tUnitsToCheck,                                                   iDistThreshold,                                                iTeam, bIncludeEnemyDFRange, iAltThresholdToDFRange,                                                                                        oUnitIfConsideringAngleAndLastShot, oOptionalFriendlyUnitToRecordClosestEnemy, iOptionalDistThresholdForStructure, bIncludeEnemyAntiNavyRange)
                        elseif not(M28Conditions.CloseToEnemyUnit(oUnit:GetPosition(), tSkirmisherDFEnemies, iIndirectRunFigureSynchronisation + iDistThresholdFurtherAdjust, iTeam, true, math.min(30, oUnit[M28UnitInfo.refiIndirectRange] - iIndirectRunFigureSynchronisation * 2, math.max(25, iEnemyBestDFRange + 5)), nil,                        oUnit)) then
                            if M28Utilities.IsTableEmpty(tPriorityMMLTargets) then --redundancy - hopefully only scenario we get here is if there is 1 part-complete TMD/shield that is <30% complete
                                M28Orders.IssueTrackedAggressiveMove(oUnit, (oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam] or oNearestEnemyToFriendlyBase:GetPosition()), math.max(15, (iIndirectDistanceInsideRangeThreshold or 15)), false, 'I2KAMve'..iLandZone)
                                if bDebugMessages == true then LOG(sFunctionRef..': Redundancy will just attackmove as no priority MML targets') end
                            else
                                --Get the closest TMD/shield to this MML, and then decide whether to attack it or not (for performance reasons stop as soon as we have a target within TML range
                                iClosestPotentialTarget = 100000
                                bOnlyConsiderFailedShieldsInRange = false
                                for iTarget, oTarget in tPriorityMMLTargets do
                                    iCurTargetDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oTarget:GetPosition())
                                    if bDebugMessages == true then LOG(sFunctionRef..': Considering priority target oTarget='..oTarget.UnitId..M28UnitInfo.GetUnitLifetimeCount(oTarget)..'; Fraction complete='..oTarget:GetFractionComplete()..'; iCurTargetDist='..iCurTargetDist..'; iClosestPotentialTarget='..iClosestPotentialTarget) end
                                    if (iCurTargetDist < iClosestPotentialTarget and not(bOnlyConsiderFailedShieldsInRange)) or (bOnlyConsiderFailedShieldsInRange and iCurTargetDist < oUnit[M28UnitInfo.refiIndirectRange] and EntityCategoryContains(M28UnitInfo.refCategoryFixedShield, oTarget.UnitId) and oTarget.MyShield.GetHealth and oTarget.MyShield:GetHealth() < 400) then
                                        iClosestPotentialTarget = iCurTargetDist
                                        oClosestPotentialTarget = oTarget
                                        if iClosestPotentialTarget < oUnit[M28UnitInfo.refiIndirectRange] then
                                            if bDebugMessages == true then LOG(sFunctionRef..': Target is in range so wont look for more targets unless dealing with a shield that still has health') end
                                            if (EntityCategoryContains(M28UnitInfo.refCategoryFixedShield, oClosestPotentialTarget.UnitId) and oClosestPotentialTarget.MyShield.GetHealth and oClosestPotentialTarget:GetFractionComplete() == 1 and oClosestPotentialTarget.MyShield:GetHealth() >= 400) or (not(EntityCategoryContains(M28UnitInfo.refCategoryFixedShield, oTarget.UnitId) and M28Utilities.IsTableEmpty(oTarget[M28Building.reftoShieldsProvidingCoverage]) == false and M28Logic.IsTargetUnderShield(aiBrain, oTarget, 400, false, true, true, false, false))) then
                                                bOnlyConsiderFailedShieldsInRange = true
                                                if bDebugMessages == true then LOG(sFunctionRef..': Will continue searching to see if any shields whose shield has failed') end
                                            else
                                                break
                                            end
                                        end
                                    end
                                end
                                if bCheckForT2ArtiInRange and not(bOnlyConsiderFailedShieldsInRange) and iClosestPotentialTarget > oUnit[M28UnitInfo.refiIndirectRange] + 5 and (iClosestPotentialTarget > oUnit[M28UnitInfo.refiIndirectRange] + 15 or not(EntityCategoryContains(M28UnitInfo.refCategoryFixedShield + M28UnitInfo.refCategoryTMD, oClosestPotentialTarget.UnitId))) then
                                    for iTarget, oTarget in tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits] do
                                        if not(oTarget.Dead) and oTarget:GetFractionComplete() >= 0.3 then
                                            iCurTargetDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oTarget:GetPosition())
                                            if bDebugMessages == true then LOG(sFunctionRef..': Considering switching to enemy t2 arti, iCurTargetDist='..iCurTargetDist..'; oTarget='..oTarget.UnitId..M28UnitInfo.GetUnitLifetimeCount(oTarget)) end
                                            if iCurTargetDist < oUnit[M28UnitInfo.refiIndirectRange] + 5 then
                                                iClosestPotentialTarget = iCurTargetDist
                                                oClosestPotentialTarget = oTarget
                                            end
                                        end
                                    end
                                end
                                if bDebugMessages == true then LOG(sFunctionRef..': oClosestPotentialTarget after checking PriorityMMLTargets='..(oClosestPotentialTarget.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oClosestPotentialTarget) or 'nil')) end
                                if not(oClosestPotentialTarget) and M28Utilities.IsTableEmpty(toAlreadyCoveredTargets) == false then
                                    for iTarget, oTarget in toAlreadyCoveredTargets do
                                        iCurTargetDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oTarget:GetPosition())
                                        if iCurTargetDist < iClosestPotentialTarget then
                                            iClosestPotentialTarget = iCurTargetDist
                                            oClosestPotentialTarget = oTarget
                                            if iClosestPotentialTarget < oUnit[M28UnitInfo.refiIndirectRange] then break end
                                        end
                                    end
                                end
                                if not(oClosestPotentialTarget) then
                                    M28Utilities.ErrorHandler('Somehow dont have a target for MML')
                                    M28Orders.IssueTrackedAggressiveMove(oUnit, oNearestEnemyToFriendlyBase[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], math.max(15, iIndirectDistanceInsideRangeThreshold), false, 'I2KAMve'..iLandZone)
                                else
                                    if iClosestPotentialTarget - iDistThresholdForInRange > oUnit[M28UnitInfo.refiIndirectRange] then
                                        --Still a bit of distance until we are in range; attack move if we are far away, but do a normal move if we are almost in range
                                        --First check if another target (e.g. upgrading ACU) we should focus fire on first though, if it's significnatly closer than the nearest shield or TMD
                                        local oInRangeUpgradingACU
                                        if M28Utilities.IsTableEmpty(toEnemyACUsNearZone) == false and iClosestPotentialTarget - 10 > oUnit[M28UnitInfo.refiIndirectRange] then
                                            for iACU, oACU in toEnemyACUsNearZone do
                                                if oACU:IsUnitState('Upgrading') and M28Utilities.GetDistanceBetweenPositions(oACU:GetPosition(), oUnit:GetPosition()) <= oUnit[M28UnitInfo.refiIndirectRange] then
                                                    oInRangeUpgradingACU = oACU
                                                    break
                                                end
                                            end
                                        end
                                        if bDebugMessages == true then LOG(sFunctionRef..': oInRangeUpgradingACU='..(oInRangeUpgradingACU.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oInRangeUpgradingACU) or 'nil')..'; iClosestPotentialTarget='..iClosestPotentialTarget..'; oUnit[M28UnitInfo.refiIndirectRange]='..oUnit[M28UnitInfo.refiIndirectRange]..'; oClosestPotentialTarget='..(oClosestPotentialTarget.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oClosestPotentialTarget) or 'nil')) end
                                        if oInRangeUpgradingACU then
                                            M28Orders.IssueTrackedGroundAttack(oUnit, oInRangeUpgradingACU:GetPosition(), (oUnit[M28UnitInfo.refiIndirectAOE] or 0), false, 'MMLSchACU', false)
                                            table.insert(tMMLWithNearbyTargets, oUnit)
                                        elseif iClosestPotentialTarget - 35 > oUnit[M28UnitInfo.refiIndirectRange] then
                                            M28Orders.IssueTrackedAggressiveMove(oUnit, oClosestPotentialTarget:GetPosition(), (oUnit[M28UnitInfo.refiIndirectAOE] or 0), false, 'MMLSchAM'..iLandZone)
                                        else
                                            M28Orders.IssueTrackedMove(oUnit, oClosestPotentialTarget:GetPosition(), (oUnit[M28UnitInfo.refiIndirectAOE] or 0), false, 'MMLSchM'..iLandZone)
                                        end
                                    else
                                        if oClosestPotentialTarget[M28UnitInfo.refbHaveSeenUnitByTeam][iTeam] or not(EntityCategoryContains(M28UnitInfo.refCategoryTMD + M28UnitInfo.refCategoryStealthGenerator, oClosestPotentialTarget.UnitId)) then
                                            --Can attack the unit itself as either in range or almost in range
                                            M28Orders.IssueTrackedGroundAttack(oUnit, oClosestPotentialTarget:GetPosition(), (oUnit[M28UnitInfo.refiIndirectAOE] or 0), false, 'MMLSchGA', false)
                                        else
                                            --Enemy TMD that we dont have intel of
                                            tPriorityEnemyScoutTargets[oClosestPotentialTarget.EntityId] = oClosestPotentialTarget
                                            M28Orders.IssueTrackedAggressiveMove(oUnit, oClosestPotentialTarget:GetPosition(), (oUnit[M28UnitInfo.refiIndirectAOE] or 10) - 5, 'MMLNoVis')
                                        end
                                        table.insert(tMMLWithNearbyTargets, oUnit)
                                        if bConsiderMultipleTargets then
                                            tiAssignedInRangeThreatByEntity[oClosestPotentialTarget.EntityId] = (tiAssignedInRangeThreatByEntity[oClosestPotentialTarget.EntityId] or 0) + (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit))
                                            if bDebugMessages == true then LOG(sFunctionRef..': Considering if we have enough threat assigned to this unit, oClosestPotentialTarget='..oClosestPotentialTarget.UnitId..M28UnitInfo.GetUnitLifetimeCount(oClosestPotentialTarget)..'; tiAssignedInRangeThreatByEntity[oClosestPotentialTarget.EntityId]='..(tiAssignedInRangeThreatByEntity[oClosestPotentialTarget.EntityId] or 'nil')..'; after increasing for Unit mass cost='..(oUnit[M28UnitInfo.refiUnitMassCost] or 'nil')..'; target max health='..M28UnitInfo.GetUnitMaxHealthIncludingShield(tiAssignedInRangeThreatByEntity[oClosestPotentialTarget.EntityId])) end
                                            if tiAssignedInRangeThreatByEntity[oClosestPotentialTarget.EntityId] >= math.max(1000, M28UnitInfo.GetUnitMaxHealthIncludingShield(oUnit) * oUnit:GetFractionComplete() * 0.4) then
                                                --Remove unit from the priority target table and add to the 'other' table
                                                for iEntry, oEntry in  tPriorityMMLTargets do
                                                    if oEntry == oClosestPotentialTarget then
                                                        table.insert(toAlreadyCoveredTargets, oEntry)
                                                        table.remove(tPriorityMMLTargets, iEntry)
                                                        if bDebugMessages == true then LOG(sFunctionRef..': Recording unit in toAlreadyCoveredTargets and removing from priorityMMLTargets, oEntry='..(oEntry.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oEntry) or 'nil')) end
                                                        break
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                            end
                            --If we would be running from an enemy PD (which cant chase us) and we aren't yet in range of it, then switch to attacking that PD instead; do +3 as if we get too close we might trigger dodge shot micro, and/or might move into range of the pd due to dodge shot micro
                        elseif oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck] and EntityCategoryContains(M28UnitInfo.refCategoryStructure, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId) and M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()) > (oUnit[M28UnitInfo.refiDFRange] or 0) + 3 then
                            if bDebugMessages == true then LOG(sFunctionRef..': Normally would retreat but there is an enemy PD that is the closest to being in our range and we can attack it without getting in range') end
                            M28Orders.IssueTrackedAttack(oUnit, oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck], false, 'MMLAtckNtR', false)
                        else
                            local bTemporaryKiting = false
                            if oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck] and M28Utilities.GetDistanceBetweenPositions(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()) <= math.max(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiCombatRange] + 8, oUnit[M28UnitInfo.refiCombatRange] - 10) then
                                local tTemporaryRetreatLocation = M28Utilities.MoveInDirection(oUnit:GetPosition(), M28Utilities.GetAngleFromAToB(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition(), oUnit:GetPosition()), 8, true, false, M28Map.bIsCampaignMap)
                                if tTemporaryRetreatLocation and NavUtils.GetLabel(M28Map.refPathingTypeLand, tTemporaryRetreatLocation) == tLZData[M28Map.subrefLZIslandRef] then
                                    bTemporaryKiting = true
                                    M28Orders.IssueTrackedMove(oUnit, tTemporaryRetreatLocation, 6, false, 'MMLOpERetr'..iLandZone)
                                end
                            end

                            if bDebugMessages == true then
                                if oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck] then
                                    LOG(sFunctionRef..': Retreating MML, dist to closest enemy='..M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]:GetPosition())..'; oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck]='..oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck].UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck])..' with DF range='..(oUnit[M28UnitInfo.refoClosestEnemyFromLastCloseToEnemyUnitCheck][M28UnitInfo.refiDFRange] or 'nil'))
                                else
                                    LOG(sFunctionRef..': Will retreat MML') end
                            end
                            --Retreat temporarily from enemy units
                            if not(bTemporaryKiting) then
                                if EntityCategoryContains(M28UnitInfo.refCategoryAllAmphibiousAndNavy, oUnit.UnitId) then
                                    M28Orders.IssueTrackedMove(oUnit, tAmphibiousRallyPoint, 6, false, 'MMLASKRetr'..iLandZone)
                                else
                                    M28Orders.IssueTrackedMove(oUnit, tRallyPoint, 6, false, 'MMLSKRetr'..iLandZone)
                                end
                            end
                        end
                    end

                    if M28Utilities.IsTableEmpty(tPriorityEnemyScoutTargets) == false then
                        local iAirSubteam = ArmyBrains[tLZTeamData[M28Map.reftiClosestFriendlyM28BrainIndex]].M28AirSubteam
                        for iEnemy, oEnemy in tPriorityEnemyScoutTargets do
                            M28Air.AddUnitWantingPriorityScout(oEnemy, false, iAirSubteam)
                        end
                    end

                    --Do we have any MML that have targets in-range or almost in range? If so then consider synchronising their weapons (dont do this though if we only want to prioritise TMD and shields and dont want to synchronise)
                    if bDebugMessages == true then LOG(sFunctionRef..': Is tMMLWithNearbyTargets empty='..tostring(M28Utilities.IsTableEmpty(tMMLWithNearbyTargets))) end
                    if bConsiderSpecialMMLLogic and M28Utilities.IsTableEmpty(tMMLWithNearbyTargets) == false then
                        local iMMLWithTargets = table.getn(tMMLWithNearbyTargets)
                        if bDebugMessages == true then LOG(sFunctionRef..': iMMLWithTargets='..iMMLWithTargets) end
                        if iMMLWithTargets >= 4 then
                            local iMMLJustFiredOrReadyToFire = 0
                            local iMMLNotFiredForAges = 0
                            local iMMLReloading = 0

                            local iTimeUntilReadyToFire
                            local iTotalTimeUntilReadyToFire = 0
                            local iMinTimeUntilReady = 100000
                            local iMaxTimeUntilReady = -100000
                            local tiTimeUntilReadyToFire = {}
                            for iUnit, oUnit in tMMLWithNearbyTargets do
                                iTimeUntilReadyToFire = oUnit[M28UnitInfo.refiTimeBetweenIFShots] - (GetGameTimeSeconds() - (oUnit[M28UnitInfo.refiLastWeaponEvent] or -100))
                                if iTimeUntilReadyToFire <= math.min(-7, -oUnit[M28UnitInfo.refiTimeBetweenIFShots] - 1.5) then
                                    iMMLNotFiredForAges = iMMLNotFiredForAges + 1
                                elseif iTimeUntilReadyToFire >= 1.01 then
                                    iMMLReloading = iMMLReloading + 1
                                else
                                    iMMLJustFiredOrReadyToFire = iMMLJustFiredOrReadyToFire + 1
                                end
                                if iTimeUntilReadyToFire < iMinTimeUntilReady then iMinTimeUntilReady = iTimeUntilReadyToFire end
                                if iTimeUntilReadyToFire > iMaxTimeUntilReady then iMaxTimeUntilReady = iTimeUntilReadyToFire end
                                iTotalTimeUntilReadyToFire = iTotalTimeUntilReadyToFire + iTimeUntilReadyToFire
                                table.insert(tiTimeUntilReadyToFire, iTimeUntilReadyToFire)
                                if bDebugMessages == true then LOG(sFunctionRef..': oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; iTimeUntilReadyToFire='..iTimeUntilReadyToFire..'; oUnit[M28UnitInfo.refiTimeBetweenIFShots]='..oUnit[M28UnitInfo.refiTimeBetweenIFShots]..'; oUnit[M28UnitInfo.refiLastWeaponEvent]='..(oUnit[M28UnitInfo.refiLastWeaponEvent] or 'nil')..'; Cur time='..GetGameTimeSeconds()) end
                            end
                            local iAverageTimeUntilReadyToFire = iTotalTimeUntilReadyToFire / iMMLWithTargets
                            local iMMLWithin1OfAverage = 0
                            for iEntry, iTime in tiTimeUntilReadyToFire do
                                if math.abs(iTime - iAverageTimeUntilReadyToFire) < 1 then
                                    iMMLWithin1OfAverage = iMMLWithin1OfAverage + 1
                                end
                            end
                            if bDebugMessages == true then LOG(sFunctionRef..': iMMLJustFiredOrReadyToFire='..iMMLJustFiredOrReadyToFire..'; iMMLNotFiredForAges='..iMMLNotFiredForAges..'; iMMLWithTargets='..iMMLWithTargets..'; iMMLReloading='..iMMLReloading..'; iMMLWithin1OfAverage='..iMMLWithin1OfAverage..'; iAverageTimeUntilReadyToFire='..iAverageTimeUntilReadyToFire..'; iMaxTimeUntilReady='..iMaxTimeUntilReady..'; iMinTimeUntilReady='..iMinTimeUntilReady) end
                            if iMMLJustFiredOrReadyToFire + iMMLNotFiredForAges >= iMMLWithTargets * 0.75 or iMMLNotFiredForAges >= iMMLWithTargets * 0.25 or iMMLWithin1OfAverage >= iMMLWithTargets * 0.8 or (iMaxTimeUntilReady - iMinTimeUntilReady) <= 1.4 then
                                --Dont want to synchronise as either already synchronised or have lots of MML that havent fired in a while
                                if bDebugMessages == true then LOG(sFunctionRef..': Will enable all MML weapons') end
                                for iUnit, oUnit in tMMLWithNearbyTargets do
                                    M28UnitInfo.EnableUnitWeapon(oUnit) --In addition to separate logic that will enable, as want to enable asap once we decide we want to fire)
                                end
                            else
                                --Want to synchronise shots, disable the weapons (they shoudl be reenabled each cycle)
                                if bDebugMessages == true then LOG(sFunctionRef..': Will disable all MML weapons until they are better synchronised, time='..GetGameTimeSeconds()) end
                                for iUnit, oUnit in tMMLWithNearbyTargets do
                                    M28UnitInfo.DisableUnitWeapon(oUnit)
                                end
                            end
                        end
                    end
                end
            else
                --We dont have a nearest enemy to midpoint - if this is because we are ignoring low threat enemies, then send a small number of our available combat units to deal with them
                if not(bGivenCombatUnitsOrders) and bIgnoreEnemiesInThisZone and not(bConsiderEnemiesInAtLeastOneAdjacentZone) then
                    local oEnemyToFocusOn
                    local iClosestEnemyToFocusOn = 100000
                    local iCurEnemyToFocusOnDist
                    local bDontCheckPlayableArea = not(M28Map.bIsCampaignMap) or (M28Map.rMapPotentialPlayableArea[3] <= M28Map.rMapPlayableArea[3] and M28Map.rMapPotentialPlayableArea[4] <= M28Map.rMapPlayableArea[4] and M28Map.rMapPotentialPlayableArea[1] >= M28Map.rMapPlayableArea[1] and M28Map.rMapPotentialPlayableArea[2] >= M28Map.rMapPlayableArea[2])

                    local iMaxThreatToAssign =(tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 0) * 6 + (tLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 0) * 3
                    if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefTEnemyUnits]) == false then
                        for iEnemy, oEnemy in tLZTeamData[M28Map.subrefTEnemyUnits] do
                            iCurEnemyToFocusOnDist = M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), tLZData[M28Map.subrefMidpoint])
                            if iCurEnemyToFocusOnDist < iClosestEnemyToFocusOn and (bDontCheckPlayableArea or M28Conditions.IsLocationInPlayableArea(oEnemy:GetPosition())) then
                                iClosestEnemyToFocusOn = iCurEnemyToFocusOnDist
                                oEnemyToFocusOn = oEnemy
                            end
                        end
                    end
                    if M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZAdjacentLandZones]) == false then
                        for iEntry, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                            local tAdjLZTeamData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam]
                            iMaxThreatToAssign = iMaxThreatToAssign + (tAdjLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 0) * 6 + (tAdjLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 0) * 3
                            if M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.subrefTEnemyUnits]) == false then
                                for iEnemy, oEnemy in tAdjLZTeamData[M28Map.subrefTEnemyUnits] do
                                    if M28UnitInfo.IsUnitValid(oEnemy) then
                                        iCurEnemyToFocusOnDist = M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), tLZData[M28Map.subrefMidpoint])
                                        if iCurEnemyToFocusOnDist < iClosestEnemyToFocusOn and (bDontCheckPlayableArea or M28Conditions.IsLocationInPlayableArea(oEnemy:GetPosition())) then
                                            iClosestEnemyToFocusOn = iCurEnemyToFocusOnDist
                                            oEnemyToFocusOn = oEnemy
                                        end
                                    end
                                end
                            end
                        end
                    end
                    if iMaxThreatToAssign > 0 then iMaxThreatToAssign = math.max(iMaxThreatToAssign, 60) end
                    --T2+ indirect fire units - focus on nearby enemy T2 arti if there is any
                    if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]) == false then
                        for iCurUnit = table.getn(tAvailableCombatUnits), 1, -1 do
                            local oCurUnit = tAvailableCombatUnits[iCurUnit]
                            if (oCurUnit[M28UnitInfo.refiIndirectRange] or 0) >= 45 then
                                local oNearestT2Arti, iCurArtiDist
                                local iNearestT2Arti = 160 --Ignore T2 arti further away than this
                                for iT2Arti, oT2Arti in tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits] do
                                    iCurArtiDist = M28Utilities.GetDistanceBetweenPositions(oT2Arti:GetPosition(), oCurUnit:GetPosition())
                                    if iCurArtiDist <= iNearestT2Arti then
                                        iNearestT2Arti = iCurArtiDist
                                        oNearestT2Arti = oT2Arti
                                    end
                                end
                                if bDebugMessages == true then LOG(sFunctionRef..': Negligible enemy threat in this and adjacent zones but enemy has nearby t2 arti, oNearestT2Arti='..(oNearestT2Arti.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oNearestT2Arti) or 'nil')..'; iNearestT2Arti='..iNearestT2Arti..'; IF unit='..oCurUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(iNearestT2Arti)..'; IF range='..(oCurUnit[M28UnitInfo.refiIndirectRange] or 0)) end
                                if oNearestT2Arti then
                                    if iNearestT2Arti <= (oCurUnit[M28UnitInfo.refiIndirectRange] or 0) + 5 then
                                        M28Orders.IssueTrackedGroundAttack(oCurUnit, oNearestT2Arti:GetPosition(), 0.5, false, 'NegT2ArtAG', false, oNearestT2Arti)
                                    else
                                        M28Orders.IssueTrackedAggressiveMove(oCurUnit, oNearestT2Arti:GetPosition(), 0.5, false, 'NegT2ArtAM', false)
                                    end
                                    table.remove(tAvailableCombatUnits, iCurUnit)
                                end
                            end
                        end
                    end

                    if oEnemyToFocusOn then
                        local iCurAssignedThreat = 0
                        for iCurUnit = table.getn(tAvailableCombatUnits), 1, -1 do
                            if tAvailableCombatUnits[iCurUnit][M28UnitInfo.refiUnitMassCost] <= iMaxThreatToAssign or ((tAvailableCombatUnits[iCurUnit][M28UnitInfo.refiDFRange] or 0) > 0 and (EntityCategoryContains(M28UnitInfo.refCategoryLandCombat - categories.EXPERIMENTAL, tAvailableCombatUnits[iCurUnit].UnitId) and M28UnitInfo.GetUnitLifetimeCount(tAvailableCombatUnits[iCurUnit]) > 3)) then
                                iCurAssignedThreat = iCurAssignedThreat + tAvailableCombatUnits[iCurUnit][M28UnitInfo.refiUnitMassCost]
                                --Issue where ythotha stuck not firing at mex, dist away was 4, so do a dist of 8 to be safe
                                if bDebugMessages == true then LOG(sFunctionRef..': dist to oEnemyToFocusOn='..M28Utilities.GetDistanceBetweenPositions(tAvailableCombatUnits[iCurUnit]:GetPosition(),oEnemyToFocusOn:GetPosition())) end
                                if M28Utilities.GetDistanceBetweenPositions(tAvailableCombatUnits[iCurUnit]:GetPosition(),oEnemyToFocusOn:GetPosition()) <= 8 and (not(tAvailableCombatUnits[iCurUnit][M28UnitInfo.refbLastShotBlocked]) or GetGameTimeSeconds() - (tAvailableCombatUnits[iCurUnit][M28UnitInfo.refiLastWeaponEvent] or 0) > math.max(2, (tAvailableCombatUnits[iCurUnit][M28UnitInfo.refiTimeBetweenDFShots] or 2))) then
                                    M28Orders.IssueTrackedAggressiveMove(tAvailableCombatUnits[iCurUnit], oEnemyToFocusOn:GetPosition(), 5, false, 'NegMZAM'..iLandZone, false)
                                else
                                    M28Orders.IssueTrackedMove(tAvailableCombatUnits[iCurUnit], oEnemyToFocusOn:GetPosition(), 5, false, 'NegMZAC'..iLandZone, false)
                                end
                                if bDebugMessages == true then LOG(sFunctionRef..': Assigned available combat unit '..tAvailableCombatUnits[iCurUnit].UnitId..M28UnitInfo.GetUnitLifetimeCount(tAvailableCombatUnits[iCurUnit])..' to deal with threats in this and adjacent zones, iCurAssignedThreat='..iCurAssignedThreat..'; iMaxThreatToAssign='..iMaxThreatToAssign..'; oEnemyToFocusOn='..oEnemyToFocusOn.UnitId..M28UnitInfo.GetUnitLifetimeCount(oEnemyToFocusOn)) end
                                table.remove(tAvailableCombatUnits, iCurUnit)
                                if iCurAssignedThreat >= iMaxThreatToAssign then break end
                            end
                        end
                    end
                end
            end
        end
    end
    if bDebugMessages == true then LOG(sFunctionRef..': Considering if want to run from firebase or long range enemy threat, bRunFromFirebase='..tostring(bRunFromFirebase)..'; Nearby enemy long range threat='..(tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] or 0)..'; Zone combat total='..(tLZTeamData[M28Map.subrefLZTThreatAllyCombatTotal] or 0)..'; iAvailableCombatUnitThreat='..iAvailableCombatUnitThreat..'; bGivenCombatUnitsOrders='..tostring(bGivenCombatUnitsOrders)) end
    if not(bGivenCombatUnitsOrders) and M28Utilities.IsTableEmpty(tAvailableCombatUnits) == false then
        if (not(bSuicideIntoFatboyOrACU) or not(oClosestFatboyOrACUInIslandToSuicideInto)) and (bRunFromFirebase or bRunFromEnemyAir or ((tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] > math.max(100, tLZTeamData[M28Map.subrefLZTThreatAllyCombatTotal]) and tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat] > iAvailableCombatUnitThreat * 2 and not(bIgnoreEnemiesInThisZone and not(bConsiderEnemiesInAtLeastOneAdjacentZone))))) then
            local bConsiderAttackMoveIfClose = false
            local bContinue
            local iLongRangeAlliedThreshold = 50 --units with a combat range of at least this should still consider being aggressive
            local toEnemiesWithSimilarCombatRange = {}
            local toShorterRangeEnemies = {}
            local iDistUntilInRangeOfEnemyToConsiderAttacking
            local iCurDistUntilEnemyInRange, iCurDist
            local iMobileAdjust = 15 --Mobile units are assumed to be this much closer
            local toAdjacentEnemyMexes
            if tLZTeamData[M28Map.subrefLZAllyBestCombatRange] >= 50 then
                local iNearbyEnemyRangeThreshold = 44
                function UpdateForLongerRangeEnemiesInZone(tCurLZTeamData, bUpdateShorterRangeEnemies)
                    if bUpdateShorterRangeEnemies or tCurLZTeamData[M28Map.subrefLZThreatEnemyBestMobileDFRange] > iNearbyEnemyRangeThreshold or tCurLZTeamData[M28Map.subrefLZThreatEnemyBestStructureDFRange] > iNearbyEnemyRangeThreshold or tCurLZTeamData[M28Map.subrefLZThreatEnemyBestMobileIndirectRange] > iNearbyEnemyRangeThreshold then
                        for iUnit, oUnit in tCurLZTeamData[M28Map.subrefTEnemyUnits] do
                            if not(oUnit.Dead) then
                                if oUnit[M28UnitInfo.refiCombatRange] >= iNearbyEnemyRangeThreshold then
                                    table.insert(toEnemiesWithSimilarCombatRange, oUnit)
                                elseif bUpdateShorterRangeEnemies and (oUnit[M28UnitInfo.refiCombatRange] or 0) >= 6 then
                                    table.insert(toShorterRangeEnemies, oUnit)
                                end
                            end
                        end
                    end
                end
                UpdateForLongerRangeEnemiesInZone(tLZTeamData, true)
                if M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZAdjacentLandZones]) == false then
                    for _, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                        UpdateForLongerRangeEnemiesInZone(M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam])
                    end
                end
                --Also include long rnage threats
                if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefoNearbyEnemyLongRangeDFThreats]) == false then
                    for iUnit, oUnit in tLZTeamData[M28Map.subrefoNearbyEnemyLongRangeDFThreats] do
                        table.insert(toEnemiesWithSimilarCombatRange, oUnit)
                    end
                end
                if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefoNearbyEnemyLongRangeIFThreats]) == false then
                    for iUnit, oUnit in tLZTeamData[M28Map.subrefoNearbyEnemyLongRangeIFThreats] do
                        table.insert(toEnemiesWithSimilarCombatRange, oUnit)
                    end
                end
                toAdjacentEnemyMexes = GetMexesInThisOrAdjacentLandZone(tLZData, tLZTeamData, iTeam, iPlateau) --only includes mexes in this zone and adjcaent if we have intel of them (so that we know we can hit them from far away)
            end

            if M28Utilities.GetDistanceBetweenPositions(tRallyPoint, tLZData[M28Map.subrefMidpoint]) <= 30 then bConsiderAttackMoveIfClose = true end
            for iUnit, oUnit in tAvailableCombatUnits do --Only retreat units from this LZ
                if oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone then
                    --Experimental units who are in range of an enemy experimental unit - dont retreat
                    bContinue = true
                    if (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)) >= 10000 then
                        if bDebugMessages == true then LOG(sFunctionRef..': About to check for manual attack target, oNearestEnemyToFriendlyBase='..(oNearestEnemyToFriendlyBase.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase) or 'nil')) end
                        if not(oNearestEnemyToFriendlyBase) and M28Utilities.IsTableEmpty(tLZTeamData[M28Map.reftoNearestDFEnemies]) == false then
                            oNearestEnemyToFriendlyBase = M28Utilities.GetNearestUnit(tLZTeamData[M28Map.reftoNearestDFEnemies], oUnit:GetPosition(), false, nil)
                        end
                        if oNearestEnemyToFriendlyBase then
                            local oTargetToManuallyAttack, bMoveNotManualAttack = GetManualAttackTargetIfWantManualAttack(oUnit)
                            if bDebugMessages == true then LOG(sFunctionRef..': Dealing with an experimental unit, will see if we want to do manual attack isntead of retreating, oTargetToManuallyAttack='..(oTargetToManuallyAttack.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oTargetToManuallyAttack) or 'nil')..'; Target combaty range='..(oTargetToManuallyAttack[M28UnitInfo.refiCombatRange] or 'nil')..'; Our combat range='..(oUnit[M28UnitInfo.refiCombatRange] or 'nil')) end
                            if oTargetToManuallyAttack and (not(oUnit[M28UnitInfo.refbCanKite]) or (oTargetToManuallyAttack[M28UnitInfo.refiCombatRange] or 0) >= (oUnit[M28UnitInfo.refiCombatRange] or 0)) then
                                bContinue = false
                                if bMoveNotManualAttack then
                                    M28Orders.IssueTrackedMove(oUnit, oTargetToManuallyAttack:GetPosition(), 3, false, 'ExpRetrSuicM')
                                else
                                    M28Orders.IssueTrackedAttack(oUnit, oTargetToManuallyAttack, false, 'ExpRetrSuicA')
                                end
                            end
                        end
                    end
                    if bDebugMessages == true then LOG(sFunctionRef..': Considering relevance of longer ranged logic to attack nearest enemy instead of treating, oUnit='..(oUnit.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oUnit) or 'nil')..'; .Dead='..tostring(oUnit.Dead or false)..'; unit combat range='..oUnit[M28UnitInfo.refiCombatRange]..'; Is oNearestEnemyToFriendlyBase nil='..tostring(oNearestEnemyToFriendlyBase == nil)..'; Time since last weapon event='..GetGameTimeSeconds() - (oUnit[M28UnitInfo.refiLastWeaponEvent] or 0)..'; Time between DF shots='..( oUnit[M28UnitInfo.refiTimeBetweenDFShots] or 'nil')..'; Time between IF shots='..(oUnit[M28UnitInfo.refiTimeBetweenIFShots] or 'nil')) end
                    if oUnit[M28UnitInfo.refiCombatRange] > iLongRangeAlliedThreshold and bContinue and (not(oUnit[M28UnitInfo.refiLastWeaponEvent]) or ((oUnit[M28UnitInfo.refiDFRange] or 0) > iLongRangeAlliedThreshold and GetGameTimeSeconds() - (oUnit[M28UnitInfo.refiLastWeaponEvent] or 0) >= (oUnit[M28UnitInfo.refiTimeBetweenDFShots] or 1) * 0.7) or ((oUnit[M28UnitInfo.refiIndirectRange] or 0) > iLongRangeAlliedThreshold and GetGameTimeSeconds() - (oUnit[M28UnitInfo.refiLastWeaponEvent] or 0) >= (oUnit[M28UnitInfo.refiTimeBetweenIFShots] or 1) * 0.7)) then
                        --Determine nearest enemy to friendly base if havent already
                        if not(oNearestEnemyToFriendlyBase) then
                            local iClosestDistToFriendlyBase = 1000
                            if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefTEnemyUnits]) == false then
                                for iEnemy, oEnemy in tLZTeamData[M28Map.subrefTEnemyUnits] do
                                    iCurDist = M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase])
                                    if iCurDist < iClosestDistToFriendlyBase then
                                        oNearestEnemyToFriendlyBase = oEnemy
                                        iClosestDistToFriendlyBase = iCurDist
                                    end
                                end
                            elseif M28Utilities.IsTableEmpty(tLZTeamData[M28Map.reftoNearestDFEnemies]) == false then
                                for iEnemy, oEnemy in tLZTeamData[M28Map.reftoNearestDFEnemies] do
                                    iCurDist = M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), tLZTeamData[M28Map.reftClosestFriendlyBase])
                                    if iCurDist < iClosestDistToFriendlyBase then
                                        oNearestEnemyToFriendlyBase = oEnemy
                                        iClosestDistToFriendlyBase = iCurDist
                                    end
                                end
                            else
                                if bDebugMessages == true then LOG(sFunctionRef..': Cant find nearby enemy, so strange we want to run') end
                            end
                        end
                        if oNearestEnemyToFriendlyBase then
                            --Long ranged units - if we think we can attack the nearest enemy to us without getting close to being in range of the enemy firebase or fatboy then also attack
                            --Check we have intel of nearest enemy, or if not that we are closer to an enemy mex than the nearest enemy
                            if bDebugMessages == true then LOG(sFunctionRef..': Checking to see if we outrange nearest enemy to ignore retreat order, oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; oNearestEnemyToFriendlyBase='..oNearestEnemyToFriendlyBase.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase)) end
                            local bHaveVisibilityOfEnemy = M28UnitInfo.CanSeeUnit(oUnit:GetAIBrain(), oNearestEnemyToFriendlyBase)
                            local oEnemyToConsiderOverride
                            --Dont use closetoenemy check as are doing combatrange not df range
                            iDistUntilInRangeOfEnemyToConsiderAttacking = M28Utilities.GetDistanceBetweenPositions(oNearestEnemyToFriendlyBase:GetPosition(), oUnit:GetPosition())

                            if not(bHaveVisibilityOfEnemy) and M28Utilities.IsTableEmpty(toAdjacentEnemyMexes) == false then
                                local iAdjustForMexDist = oUnit[M28UnitInfo.refiCombatRange] - oNearestEnemyToFriendlyBase[M28UnitInfo.refiCombatRange] - 5
                                for iMex, oMex in toAdjacentEnemyMexes do
                                    if M28Utilities.GetDistanceBetweenPositions(oMex:GetPosition(), oUnit:GetPosition()) + iAdjustForMexDist <= iDistUntilInRangeOfEnemyToConsiderAttacking then
                                        iAdjustForMexDist = 0
                                        oEnemyToConsiderOverride = oMex
                                        iDistUntilInRangeOfEnemyToConsiderAttacking = M28Utilities.GetDistanceBetweenPositions(oMex:GetPosition(), oUnit:GetPosition())
                                        bHaveVisibilityOfEnemy = true
                                    end
                                end
                            end
                            if bDebugMessages == true then LOG(sFunctionRef..': bHaveVisibilityOfEnemy='..tostring(bHaveVisibilityOfEnemy or false)..'; oEnemyToConsiderOverride='..(oEnemyToConsiderOverride.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oEnemyToConsiderOverride) or 'nil')) end
                            if bHaveVisibilityOfEnemy then
                                iDistUntilInRangeOfEnemyToConsiderAttacking = iDistUntilInRangeOfEnemyToConsiderAttacking - oUnit[M28UnitInfo.refiCombatRange]
                                if bDebugMessages == true then LOG(sFunctionRef..': iDistUntilInRangeOfEnemyToConsiderAttacking='..iDistUntilInRangeOfEnemyToConsiderAttacking) end
                                if iDistUntilInRangeOfEnemyToConsiderAttacking > -3 then
                                    --We arent in range of an enemy that we outrange yet, so check who the closest enemy is, and if htey will get in range of us before we get in range of the enemy to consider attacking
                                    local iDistUntilInRangeOfGoodRangedEnemyWithMobileAdjustment = 1000
                                    if M28Utilities.IsTableEmpty(toEnemiesWithSimilarCombatRange) == false then
                                        for iEnemy, oEnemy in toEnemiesWithSimilarCombatRange do
                                            iCurDistUntilEnemyInRange = M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), oUnit:GetPosition()) - oEnemy[M28UnitInfo.refiCombatRange]
                                            if EntityCategoryContains(categories.MOBILE, oUnit.UnitId) then iCurDistUntilEnemyInRange = iCurDistUntilEnemyInRange - iMobileAdjust end
                                            if iCurDistUntilEnemyInRange < iDistUntilInRangeOfGoodRangedEnemyWithMobileAdjustment then
                                                iDistUntilInRangeOfGoodRangedEnemyWithMobileAdjustment = iCurDistUntilEnemyInRange
                                                if iDistUntilInRangeOfGoodRangedEnemyWithMobileAdjustment < iDistUntilInRangeOfEnemyToConsiderAttacking then break end
                                            end
                                        end
                                    end
                                    if bDebugMessages == true then LOG(sFunctionRef..': iDistUntilInRangeOfGoodRangedEnemyWithMobileAdjustment='..iDistUntilInRangeOfGoodRangedEnemyWithMobileAdjustment) end
                                    if iDistUntilInRangeOfGoodRangedEnemyWithMobileAdjustment > 4 and iDistUntilInRangeOfGoodRangedEnemyWithMobileAdjustment > iDistUntilInRangeOfEnemyToConsiderAttacking + 4 then
                                        --We arent in range of enemy combat units; Check if there are any enemy combat units that are close to being in our range
                                        local bInRangeOfShorterRangedEnemy = false
                                        if M28Utilities.IsTableEmpty(toShorterRangeEnemies) == false then
                                            for iEnemy, oEnemy in toShorterRangeEnemies do
                                                iCurDist = M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), oUnit:GetPosition())
                                                iCurDistUntilEnemyInRange = iCurDist - oEnemy[M28UnitInfo.refiCombatRange]
                                                if iCurDistUntilEnemyInRange <= 12 then
                                                    bInRangeOfShorterRangedEnemy = true
                                                    break
                                                elseif iCurDist - oUnit[M28UnitInfo.refiCombatRange] < iDistUntilInRangeOfEnemyToConsiderAttacking then
                                                    if EntityCategoryContains(M28UnitInfo.refCategoryStructure, oEnemy.UnitId) or iCurDist - oUnit[M28UnitInfo.refiCombatRange] < iDistUntilInRangeOfEnemyToConsiderAttacking - 5 then
                                                        oEnemyToConsiderOverride = oEnemy
                                                        iDistUntilInRangeOfEnemyToConsiderAttacking = iCurDist - oUnit[M28UnitInfo.refiCombatRange]
                                                    end
                                                end
                                            end
                                        end
                                        if bDebugMessages == true then LOG(sFunctionRef..': bInRangeOfShorterRangedEnemy='..tostring(bInRangeOfShorterRangedEnemy or false)) end
                                        if not(bInRangeOfShorterRangedEnemy) then
                                            --We want to attack the nearest enemy
                                            bContinue = false
                                            if iDistUntilInRangeOfEnemyToConsiderAttacking <= 3 then
                                                M28Orders.IssueTrackedAttack(oUnit, (oEnemyToConsiderOverride or oNearestEnemyToFriendlyBase), false, 'RetrAtck', false)
                                            else
                                                M28Orders.IssueTrackedAggressiveMove(oUnit, (oEnemyToConsiderOverride or oNearestEnemyToFriendlyBase)[M28UnitInfo.reftLastKnownPositionByTeam][iTeam], 5, false, 'RetrAtM', false)
                                            end
                                            if bDebugMessages == true then LOG(sFunctionRef..': Normally woudl retreat but we want to try and attack the nearest enemy instead, iDistUntilInRangeOfEnemyToConsiderAttacking='..iDistUntilInRangeOfEnemyToConsiderAttacking..'; oEnemyToConsiderOverride='..(oEnemyToConsiderOverride.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oEnemyToConsiderOverride) or 'nil')) end
                                        end
                                    end
                                end
                            end
                        end
                    end

                    --If we have recently been given a short range target, or are almost in range of the target, then we may have moved into this zone temporarily, in which case continue with attacking the target
                    if bDebugMessages == true then LOG(sFunctionRef..': is oUnit[refoSREnemyTarget] valid='..tostring(M28UnitInfo.IsUnitValid(oUnit[refoSREnemyTarget]))..'; refiTimeOfSREnemyTarget='..(oUnit[refiTimeOfSREnemyTarget] or 'nil')..'; unit df range='..(oUnit[M28UnitInfo.refiDFRange] or 'nil')..'; time='..GetGameTimeSeconds()..'; bContinue='..tostring(bContinue)..'; oNearestEnemyToFriendlyBase='..(oNearestEnemyToFriendlyBase.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyToFriendlyBase) or 'nil')) end
                    if bContinue then
                        if M28UnitInfo.IsUnitValid(oUnit[refoSREnemyTarget]) and oUnit[refiTimeOfSREnemyTarget] and not(EntityCategoryContains(M28UnitInfo.refCategorySkirmisher + M28UnitInfo.refCategoryAbsolver, oUnit.UnitId)) and not(oUnit[M28UnitInfo.refbScoutCombatOverride]) and (GetGameTimeSeconds() - oUnit[refiTimeOfSREnemyTarget] <= 20 or M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oUnit[refoSREnemyTarget]:GetPosition()) <= (oUnit[M28UnitInfo.refiDFRange] or 0) + 10) then
                            if EntityCategoryContains(M28UnitInfo.refCategoryExperimentalLevel, oUnit.UnitId) and not(oUnit[M28UnitInfo.refbLastShotBlocked]) and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), oUnit[refoSREnemyTarget]:GetPosition()) <= (oUnit[M28UnitInfo.refiDFRange] or 0) - 10 then
                                M28Orders.IssueTrackedAggressiveMove(oUnit, oUnit[refoSREnemyTarget]:GetPosition(), 6, false, 'SRHistAT'..iLandZone)
                            else
                                M28Orders.IssueTrackedMove(oUnit, oUnit[refoSREnemyTarget]:GetPosition(), 6, false, 'SRHistMT'..iLandZone)
                            end
                        elseif EntityCategoryContains(M28UnitInfo.refCategoryAllAmphibiousAndNavy, oUnit.UnitId) then
                            if bConsiderAttackMoveIfClose and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tAmphibiousRallyPoint) <= 30 then
                                M28Orders.IssueTrackedAggressiveMove(oUnit, tAmphibiousRallyPoint, 6, false, 'AFBARetr'..iLandZone)
                            else
                                M28Orders.IssueTrackedMove(oUnit, tAmphibiousRallyPoint, 6, false, 'AFBMRetr'..iLandZone)
                            end
                        else
                            if bConsiderAttackMoveIfClose and M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tRallyPoint) <= 30 then
                                M28Orders.IssueTrackedAggressiveMove(oUnit, tRallyPoint, 6, false, 'FBARetr'..iLandZone)
                            else
                                M28Orders.IssueTrackedMove(oUnit, tRallyPoint, 6, false, 'FBRetr'..iLandZone)
                            end
                        end
                    end
                else
                    --Clear unit assignment value so it is used by other zones
                    oUnit[refiCurrentAssignmentValue] = 0
                end
            end
        else --if not(tLZTeamData[M28Map.subrefbEnemiesInThisOrAdjacentLZ] or tLZTeamData[M28Map.subrefbEnemiesInThisOrAdjacentWZ]) then --Done via separate if condition instead of else as we might set this to false if we couldnt find a nearest enemy in the above logic
            --Split units available to reinforce into DF and indirect fire units
            local tDFUnits = {}
            local tIndirectUnits = {}
            local bCanAdvance = CanAdvanceFromZone(tLZTeamData)
            for iUnit, oUnit in tAvailableCombatUnits do
                local tOrders = oUnit[M28Orders.reftiLastOrders]
                local tOrder = tOrders and tOrders[1]
                if bCanAdvance and tOrder and (tOrder.iM28AdvanceUntil or 0) > iCurTime
                    and not oUnit[M28UnitInfo.refbUnitStuckAlternating] and oUnit:IsUnitState('Moving') then
                    -- Preserve this order through quiet zones only. Combat and retreats above take precedence.
                elseif oUnit[M28UnitInfo.refiDFRange] > 0 then
                    table.insert(tDFUnits, oUnit)
                elseif oUnit[M28UnitInfo.refiIndirectRange] > 0 then
                    table.insert(tIndirectUnits, oUnit)
                else
                    M28Utilities.ErrorHandler('Combat unit with no DF or indirect range')
                end
            end

            --DF units - suicide into fatboy if was one
            if M28Utilities.IsTableEmpty(tDFUnits) == false and bSuicideIntoFatboyOrACU and oClosestFatboyOrACUInIslandToSuicideInto then
                RecordDFLandZoneTarget(tLZTeamData, iPlateau, iLandZone, iTeam, oClosestFatboyOrACUInIslandToSuicideInto[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2], M28Map.subrefiLZOrWZTAttackingUnit)
                for iUnit, oUnit in tDFUnits do
                    M28Orders.IssueTrackedMove(oUnit, oClosestFatboyOrACUInIslandToSuicideInto:GetPosition(), 6, false, 'LRFBSuic'..iLandZone)
                end
                tDFUnits = {}
            end

            --Indirect special 'bombardment' type logic against nearby different plateaus
            if M28Utilities.IsTableEmpty(tIndirectUnits) == false then
                if M28UnitInfo.IsUnitValid(tLZTeamData[M28Map.refoNearestStructureInOtherPlateauIfNoEnemiesHere]) then
                    local tOrderPosition = tLZTeamData[M28Map.refoNearestStructureInOtherPlateauIfNoEnemiesHere]:GetPosition()
                    for iUnit, oUnit in tIndirectUnits do
                        --Note - issue on maps like air wars - the range factors in height so if the target plateau is very far away it can lead to strange results
                        if M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tOrderPosition) > oUnit[M28UnitInfo.refiIndirectRange] - 1 then
                            M28Orders.IssueTrackedAggressiveMove(oUnit, tOrderPosition, 3, false, 'InPlBom', false)
                        else
                            M28Orders.IssueTrackedGroundAttack(oUnit, tOrderPosition, 3, false, 'InPlAGBm', false, tLZTeamData[M28Map.refoNearestStructureInOtherPlateauIfNoEnemiesHere])
                        end
                    end
                    tIndirectUnits = {}
                elseif tLZTeamData[M28Map.refbEnemiesInNearbyPlateau] and iFriendlyBestMobileIndirectRange > 0 then
                    --Check for mobile units within range
                    local oNearestEnemyMobileUnit = GetNearestEnemyInOtherPlateau(iPlateau, tLZData, iTeam)
                    if oNearestEnemyMobileUnit then
                        --Is this unit likely to be reachable by our best indirect fire range unit?
                        local tOrderPosition = oNearestEnemyMobileUnit:GetPosition()
                        local tPotentialFireFromPosition = M28Utilities.MoveInDirection(tOrderPosition, M28Utilities.GetAngleFromAToB(tOrderPosition, tLZData[M28Map.subrefMidpoint]), math.min(iFriendlyBestMobileIndirectRange, M28Utilities.GetDistanceBetweenPositions(tOrderPosition, tLZData[M28Map.subrefMidpoint])), true, false, true)
                        if bDebugMessages == true then LOG(sFunctionRef..': Have enemy unit in nearby plateau, oNearestEnemyMobileUnit='..oNearestEnemyMobileUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oNearestEnemyMobileUnit)..'; iOurBestIndirectRange='..iFriendlyBestMobileIndirectRange..'; tPotentialFireFromPosition='..repru(tPotentialFireFromPosition)..'; Island ref='..(NavUtils.GetLabel(M28Map.refPathingTypeLand, tPotentialFireFromPosition) or 'nil')..'; This LZ island ref='..(tLZData[M28Map.subrefLZIslandRef] or 'nil')) end
                        if M28Utilities.IsTableEmpty(tPotentialFireFromPosition) == false and NavUtils.GetLabel(M28Map.refPathingTypeLand, tPotentialFireFromPosition) == (tLZData[M28Map.subrefLZIslandRef] or NavUtils.GetLabel(M28Map.refPathingTypeLand, tLZData[M28Map.subrefMidpoint])) then

                            for iUnit, oUnit in tIndirectUnits do
                                --Note - issue on maps like air wars - the range factors in height so if the target plateau is very far away it can lead to strange results
                                M28Orders.IssueTrackedAggressiveMove(oUnit, tOrderPosition, 3, false, 'InPlMBom', false)
                            end
                            tIndirectUnits = {}
                        end
                    end
                end
            end


            --Do we have adjacent zones wanting reinforcements?
            local iIndirectLZToSupport
            local iDFLZToSupport
            local tbUnpathableLZ
            local bDontCheckPlayableArea = not(M28Map.bIsCampaignMap)
            if not(bDontCheckPlayableArea) then tbUnpathableLZ = {} end
            --if M28Utilities.IsTableEmpty(tDFUnits) then iDFLZToSupport = -1 end --set to -1 so not nil so we can ignore checking the threat for indirect/direct respectively
            --(dont set the DFLZ to -1 yet, as we want to support a zone wanting DF units iwth indirect if we have spare indirect
            if M28Utilities.IsTableEmpty(tIndirectUnits) then iIndirectLZToSupport = -1 end

            if bDebugMessages == true then LOG(sFunctionRef..': Dont have any enemy units in this LZ or adjacent LZ, so will consider supporting other land zones, is tDFUnits empty='..tostring(M28Utilities.IsTableEmpty(tDFUnits))..'; Is adjacent LZ empty='..tostring(M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZAdjacentLandZones]))..'; subrefiNearbyEnemyLongRangeDFThreat='..tLZTeamData[M28Map.subrefiNearbyEnemyLongRangeDFThreat]) end
            if M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZAdjacentLandZones]) == false then
                --If have T2 arti nearby then adjust iIndirectLZToSupport for the closest zone which has units flagging they had shots intercepted, if closer to the firebase than this zone
                if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]) == false or oNearestFirebaseUnit then
                    if not(oNearestFirebaseUnit) then
                        local iClosestUnit = 10000
                        local iCurDist
                        for iUnit, oUnit in tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits] do
                            if M28UnitInfo.IsUnitValid(oUnit) then
                                iCurDist = M28Utilities.GetDistanceBetweenPositions(oUnit:GetPosition(), tLZData[M28Map.subrefMidpoint])
                                if iCurDist < iClosestUnit then
                                    iClosestUnit = iCurDist
                                    oNearestFirebaseUnit = oUnit
                                end
                            end
                        end
                        if oNearestFirebaseUnit then
                            if iClosestUnit >= 10000 then iClosestUnit = M28Utilities.GetDistanceBetweenPositions(oNearestFirebaseUnit:GetPosition(), tLZData[M28Map.subrefMidpoint]) end
                            local iClosestZoneWithNoMMLIntercepts
                            local iClosestZoneWithMMLIntercepts
                            local iDistOfClosestNoMMLIntercept = iClosestUnit - 10 --no point moving to an adjacent zone unless it is noticeably closer to the firebase than this zone
                            local iDistOfClosestWithMMLIntercept = iClosestUnit - 10 --no point moving to an adjacent zone unless it is noticeably closer to the firebase than this zone
                            for iEntry, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                                if not(M28Overseer.bPacifistModeActive) or not(M28Conditions.IsZoneAPacifistZone(iPlateau, iAdjLZ)) then
                                    local tAdjLZData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ]
                                    iCurDist = M28Utilities.GetDistanceBetweenPositions(oNearestFirebaseUnit:GetPosition(), tAdjLZData[M28Map.subrefMidpoint])
                                    if iCurDist <= iDistOfClosestNoMMLIntercept or iCurDist <= iDistOfClosestWithMMLIntercept then
                                        local tAdjLZTeamData = tAdjLZData[M28Map.subrefLZTeamData][iTeam]
                                        if GetGameTimeSeconds() - (tAdjLZTeamData[M28Map.subrefiTimeOfMMLFiringNearTMDOrShield] or -100) <= 30 then
                                            iDistOfClosestWithMMLIntercept = iCurDist
                                            iClosestZoneWithMMLIntercepts = iAdjLZ
                                        elseif iCurDist <= iDistOfClosestNoMMLIntercept and tLZTeamData[M28Map.subrefbLZWantsIndirectSupport] then
                                            iDistOfClosestNoMMLIntercept = iCurDist
                                            iClosestZoneWithNoMMLIntercepts = iAdjLZ
                                        end
                                    end
                                end
                            end
                            if bDebugMessages == true then LOG(sFunctionRef..': IF support will prioritise zones nearer to the enemy firebase or t2 arti, iClosestUnit='..iClosestUnit..'; iClosestZoneWithMMLIntercepts='..(iClosestZoneWithMMLIntercepts or 'nil')..'; iClosestZoneWithNoMMLIntercepts='..(iClosestZoneWithNoMMLIntercepts or 'nil')..'; iDistOfClosestWithMMLIntercept='..iDistOfClosestWithMMLIntercept..'; iDistOfClosestNoMMLIntercept='..iDistOfClosestNoMMLIntercept) end
                            if iClosestZoneWithMMLIntercepts then iIndirectLZToSupport = iClosestZoneWithMMLIntercepts
                            elseif iClosestZoneWithNoMMLIntercepts then iIndirectLZToSupport = iClosestZoneWithNoMMLIntercepts  end
                        end
                    end
                end

                local iEnemyStructureThresholdForNegligibleEnemies
                if bIgnoreEnemiesInThisZone and not(bConsiderEnemiesInAtLeastOneAdjacentZone) then
                    iEnemyStructureThresholdForNegligibleEnemies = math.min(1500, M28UnitInfo.GetMassCostOfUnits(tIndirectUnits) * 0.1)
                end
                for iEntry, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                    if bDebugMessages == true then LOG(sFunctionRef..': Considering whether iLandZone '..iLandZone..' wants to support adjacent LZ iAdjLZ='..iAdjLZ..'; Does it want DF support='..tostring(M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam][M28Map.subrefbLZWantsDFSupport])..'; Does it want indirect support='..tostring(M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam][M28Map.subrefbLZWantsIndirectSupport])..'; tbAdjacentZoneEnemiesToIgnoreByZone[iAdjLZ]='..tostring(tbAdjacentZoneEnemiesToIgnoreByZone[iAdjLZ] or false)) end
                    if (bDontCheckPlayableArea or M28Conditions.IsLocationInPlayableArea(M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefMidpoint])) then
                        if not(M28Overseer.bPacifistModeActive) or not(M28Conditions.IsZoneAPacifistZone(iPlateau, iAdjLZ)) then
                            if not(iIndirectLZToSupport) and M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam][M28Map.subrefbLZWantsIndirectSupport] then
                                if tbAdjacentZoneEnemiesToIgnoreByZone[iAdjLZ] and M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam][M28Map.subrefThreatEnemyStructureTotalMass] < iEnemyStructureThresholdForNegligibleEnemies then
                                    --Do nothing - dont want to support as we shouldve already sent units to deal with any enemies as part of above logic
                                else
                                    iIndirectLZToSupport = iAdjLZ
                                    if iDFLZToSupport or M28Utilities.IsTableEmpty(tDFUnits) then break end
                                end
                            end
                            if not(iDFLZToSupport) and (M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam][M28Map.subrefbLZWantsDFSupport]) then
                                if tbAdjacentZoneEnemiesToIgnoreByZone[iAdjLZ] then
                                    --Do nothing - dont want to support as we shouldve already sent units to deal with any enemies as part of above logic
                                    if bDebugMessages == true then LOG(sFunctionRef..': Want to ignore this zone as shouldve already sent enough units to deal with the threat') end
                                else
                                    if bDebugMessages == true then LOG(sFunctionRef..': iAdjLZ '..iAdjLZ..' wants DF support so will support here') end
                                    iDFLZToSupport = iAdjLZ
                                    if  iIndirectLZToSupport then break end
                                end
                            end
                        else
                            tbUnpathableLZ[iAdjLZ] = true
                        end
                    else
                        tbUnpathableLZ[iAdjLZ] = true
                    end
                end
            end

            if bCanAdvance and not iDFLZToSupport then
                AdvanceBaseSurplus(tLZTeamData, iTeam, iPlateau, iLandZone, tDFUnits, not iIndirectLZToSupport and tIndirectUnits, iCurTime)
            end
            if iIndirectLZToSupport and not(iDFLZToSupport) and M28Utilities.IsTableEmpty(tDFUnits) then iDFLZToSupport = -1 end
            if bDebugMessages == true then LOG(sFunctionRef..': iDFLZToSupport after initial check='..(iDFLZToSupport or 'nil')..'; iIndirectLZToSupport after initial check='..(iIndirectLZToSupport or 'nil')) end
            local tAmphibiousDFUnits --used later when looking for islands to support, and hten much later for redundancy
            local bHaveAmphibious --nil if we havent checked yet
            if not(iIndirectLZToSupport) or not(iDFLZToSupport) then
                --Are there any further away LZs on this plateau that want support?
                local iClosestLZDFDist = 100000
                local iCurDist
                local iClosestLZIndirectDist = 100000
                local iClosestDFLZRef
                local iClosestIndirectLZRef
                local iMinEnemyValueToAttack = iAvailableCombatUnitThreat * 0.1
                local tiIndirectLZWithNegligibleEnemies = {}
                local tiDFLZWithNegligibleEnemies = {}

                if M28Team.tTeamData[iTeam][M28Team.subrefiLandZonesWantingSupportByPlateau][iPlateau] then
                    local iIslandWanted = tLZData[M28Map.subrefLZIslandRef]
                    for iOtherLZ, bWantsSupport in M28Team.tTeamData[iTeam][M28Team.subrefiLandZonesWantingSupportByPlateau][iPlateau] do
                        if bWantsSupport and not(iOtherLZ == iLandZone) and not(tbAdjacentZoneEnemiesToIgnoreByZone[iOtherLZ]) then
                            local tOtherLZData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iOtherLZ]
                            if (bDontCheckPlayableArea or (not(tbUnpathableLZ[iOtherLZ]) and M28Conditions.IsLocationInPlayableArea(tOtherLZData[M28Map.subrefMidpoint]))) then
                                if iIslandWanted == tOtherLZData[M28Map.subrefLZIslandRef] then --If in dif island then want to leave for the amphibious logic later
                                    --Check we can actually path here taking into account travel path (we have already checked midpoint just above)
                                    if bDontCheckPlayableArea or (M28Conditions.CanTravelToDestinationWithinMapBounds(tLZData[M28Map.subrefMidpoint], tOtherLZData[M28Map.subrefMidpoint], M28Map.refPathingTypeLand)) then
                                        --Check not negligible value
                                        if (tOtherLZData[M28Map.subrefLZTeamData][iTeam][M28Map.subrefThreatEnemyStructureTotalMass] or 0) + (tOtherLZData[M28Map.subrefLZTeamData][iTeam][M28Map.subrefTThreatEnemyCombatTotal] or 0) >= iMinEnemyValueToAttack then
                                            if not(iDFLZToSupport) and tOtherLZData[M28Map.subrefLZTeamData][iTeam][M28Map.subrefbLZWantsDFSupport] then
                                                --Redundancy - if we cant path using land units then treat distance as 10k + straight line distance, so we prioritise locations that are land pathable (although ideally wouldnt have any such zones anyway?)
                                                iCurDist = (M28Map.GetTravelDistanceBetweenLandZones(iPlateau, iLandZone, iOtherLZ) or 10000) --M28Utilities.GetDistanceBetweenPositions(tLZData[M28Map.subrefMidpoint], M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iOtherLZ][M28Map.subrefMidpoint])
                                                if bDebugMessages == true then LOG(sFunctionRef..': Considering if we want to support iOtherLZ '..iOtherLZ..'; iCurDist='..iCurDist..'; iClosestLZDFDist='..iClosestLZDFDist..'; straight line dist from our start='..M28Utilities.GetDistanceBetweenPositions(M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iOtherLZ][M28Map.subrefLZTeamData][iTeam][M28Map.reftClosestFriendlyBase], M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iOtherLZ][M28Map.subrefMidpoint])) end
                                                if iCurDist >= 10000 and iCurDist < iClosestLZDFDist then iCurDist = iCurDist + M28Utilities.GetDistanceBetweenPositions(tOtherLZData[M28Map.subrefMidpoint], tLZData[M28Map.subrefMidpoint]) end
                                                if iCurDist and iCurDist < iClosestLZDFDist then
                                                    iClosestLZDFDist = iCurDist
                                                    iClosestDFLZRef = iOtherLZ
                                                end
                                                if not(iIndirectLZToSupport) and M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iOtherLZ][M28Map.subrefLZTeamData][iTeam][M28Map.subrefbLZWantsIndirectSupport] then
                                                    if iCurDist and iCurDist < iClosestLZIndirectDist then
                                                        iClosestLZIndirectDist = iCurDist
                                                        iClosestIndirectLZRef = iOtherLZ
                                                    end
                                                end
                                            elseif not(iIndirectLZToSupport) and M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iOtherLZ][M28Map.subrefLZTeamData][iTeam][M28Map.subrefbLZWantsIndirectSupport] then
                                                iCurDist = M28Map.GetTravelDistanceBetweenLandZones(iPlateau, iLandZone, iOtherLZ) --M28Utilities.GetDistanceBetweenPositions(tLZData[M28Map.subrefMidpoint], M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iOtherLZ][M28Map.subrefMidpoint])
                                                if bDebugMessages == true then LOG(sFunctionRef..': Considering if we want to support witih indirect iOtherLZ '..iOtherLZ..'; iLandZone='..iLandZone..'; iCurDist='..repru(iCurDist)..'; iClosestLZIndirectDist='..repru(iClosestLZIndirectDist)..'; straight line dist from our start='..M28Utilities.GetDistanceBetweenPositions(M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iOtherLZ][M28Map.subrefLZTeamData][iTeam][M28Map.reftClosestFriendlyBase], M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iOtherLZ][M28Map.subrefMidpoint])) end
                                                if iCurDist and iCurDist < iClosestLZIndirectDist then
                                                    iClosestLZIndirectDist = iCurDist
                                                    iClosestIndirectLZRef = iOtherLZ
                                                end
                                            end
                                        else
                                            if not(iDFLZToSupport) and tOtherLZData[M28Map.subrefLZTeamData][iTeam][M28Map.subrefbLZWantsDFSupport] then
                                                table.insert(tiDFLZWithNegligibleEnemies, iOtherLZ)
                                            end
                                            if not(iIndirectLZToSupport) and M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iOtherLZ][M28Map.subrefLZTeamData][iTeam][M28Map.subrefbLZWantsIndirectSupport] then
                                                table.insert(tiIndirectLZWithNegligibleEnemies, iOtherLZ)
                                            end

                                        end
                                    else
                                        if bDebugMessages == true then LOG(sFunctionRef..': Cant actually path to the zone taking into account travel path') end
                                        tbUnpathableLZ[iOtherLZ] = true
                                    end
                                end
                            else
                                tbUnpathableLZ[iOtherLZ] = true
                            end
                        end
                    end
                end

                if not(iDFLZToSupport) then
                    if bDebugMessages == true then LOG(sFunctionRef..': Have no DFLZToSupport, so will set it to iClosestDFLZRef in case that isnt nil, iClosestDFLZRef='..(iClosestDFLZRef or 'nil')) end
                    iDFLZToSupport = iClosestDFLZRef
                end

                --If we have any negligible zones, then send some units to these first and remove them from the table of DF or IF units
                if M28Utilities.IsTableEmpty(tiDFLZWithNegligibleEnemies) == false and M28Utilities.IsTableEmpty(tDFUnits) == false then
                    --Cycle through each zone and assign DF units
                    local iMaxThreatToAssign, iCurAssignedThreat, iMaxExistingAssignedDFThreatToConsider
                    for iEntry, iOtherLZ in tiDFLZWithNegligibleEnemies do
                        --Calc threat to assign
                        local tOtherLZData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iOtherLZ]
                        local tOtherLZTeamData = tOtherLZData[M28Map.subrefLZTeamData][iTeam]
                        iCurAssignedThreat = 0
                        iMaxThreatToAssign = ((tOtherLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 0) * 6 + (tOtherLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass] or 0)) * 3
                        iMaxExistingAssignedDFThreatToConsider = math.max(iMaxThreatToAssign * 2, 1300)
                        --First assign any units last assigned to this zone
                        for iCurDFUnit = table.getn(tDFUnits), 1, -1 do
                            if tDFUnits[iCurDFUnit][refiLastNegLZAssignment] == iOtherLZ and tDFUnits[iCurDFUnit][M28UnitInfo.refiUnitMassCost] < iMaxExistingAssignedDFThreatToConsider then
                                iCurAssignedThreat = iCurAssignedThreat + tDFUnits[iCurDFUnit][M28UnitInfo.refiUnitMassCost]
                                M28Orders.IssueTrackedMove(tDFUnits[iCurDFUnit], tOtherLZData[M28Map.subrefMidpoint], 5, false, 'NegZDFX'..iLandZone..'To'..iOtherLZ, false)
                                if bDebugMessages == true then LOG(sFunctionRef..': Already Assigned DF unit '..tDFUnits[iCurDFUnit].UnitId..M28UnitInfo.GetUnitLifetimeCount(tDFUnits[iCurDFUnit])..' to the negligible threat zone '..iOtherLZ..'; iCurAssignedThreat='..iCurAssignedThreat..'; iMaxThreatToAssign='..iMaxThreatToAssign) end
                                table.remove(tDFUnits, iCurDFUnit)
                            end
                        end
                        if bDebugMessages == true then LOG(sFunctionRef..': iCurAssignedThreat='..iCurAssignedThreat..'; iMaxThreatToAssign='..iMaxThreatToAssign..'; iMaxExistingAssignedDFThreatToConsider='..iMaxExistingAssignedDFThreatToConsider) end
                        if iCurAssignedThreat < iMaxThreatToAssign then
                            for iCurDFUnit = table.getn(tDFUnits), 1, -1 do
                                if tDFUnits[iCurDFUnit][M28UnitInfo.refiUnitMassCost] < iMaxThreatToAssign or (EntityCategoryContains(M28UnitInfo.refCategoryLandCombat - categories.EXPERIMENTAL, tDFUnits[iCurDFUnit].UnitId) and M28UnitInfo.GetUnitLifetimeCount(tDFUnits[iCurDFUnit]) > 3) then
                                    iCurAssignedThreat = iCurAssignedThreat + tDFUnits[iCurDFUnit][M28UnitInfo.refiUnitMassCost]
                                    M28Orders.IssueTrackedMove(tDFUnits[iCurDFUnit], tOtherLZData[M28Map.subrefMidpoint], 5, false, 'NegZDFN'..iLandZone..'To'..iOtherLZ, false)
                                    tDFUnits[iCurDFUnit][refiLastNegLZAssignment] = iOtherLZ
                                    if bDebugMessages == true then LOG(sFunctionRef..': Assigned DF unit '..tDFUnits[iCurDFUnit].UnitId..M28UnitInfo.GetUnitLifetimeCount(tDFUnits[iCurDFUnit])..' to the negligible threat zone '..iOtherLZ..'; iCurAssignedThreat='..iCurAssignedThreat..'; iMaxThreatToAssign='..iMaxThreatToAssign) end
                                    table.remove(tDFUnits, iCurDFUnit)
                                    if iCurAssignedThreat >= iMaxThreatToAssign then break end
                                end
                            end
                        end
                    end
                end

                if M28Utilities.IsTableEmpty(tiIndirectLZWithNegligibleEnemies) == false and M28Utilities.IsTableEmpty(tIndirectUnits) == false then
                    --Cycle through each zone and assign DF units
                    local iMaxThreatToAssign, iCurAssignedThreat
                    local bOnlyIncludeStructureThreat = not(M28Utilities.IsTableEmpty(tDFUnits)) --if we still have DF units available then we have already assigned enough DF units to handle the zone by themselves
                    for iEntry, iOtherLZ in tiIndirectLZWithNegligibleEnemies do
                        --Calc threat to assign
                        local tOtherLZData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iOtherLZ]
                        local tOtherLZTeamData = tOtherLZData[M28Map.subrefLZTeamData][iTeam]
                        iCurAssignedThreat = 0
                        if bOnlyIncludeStructureThreat then
                            iMaxThreatToAssign = (tOtherLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass] or 0) * 5
                        else
                            iMaxThreatToAssign = ((tOtherLZTeamData[M28Map.subrefTThreatEnemyCombatTotal] or 0) * 2 + (tOtherLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass] or 0)) * 5
                        end
                        --First assign any units last assigned to this zone
                        for iCurUnit = table.getn(tIndirectUnits), 1, -1 do
                            if tIndirectUnits[iCurUnit][refiLastNegLZAssignment] == iOtherLZ then
                                iCurAssignedThreat = iCurAssignedThreat + tIndirectUnits[iCurUnit][M28UnitInfo.refiUnitMassCost]
                                M28Orders.IssueTrackedMove(tIndirectUnits[iCurUnit], tOtherLZData[M28Map.subrefMidpoint], 5, false, 'NegZIF'..iLandZone..'To'..iOtherLZ, false)
                                if bDebugMessages == true then LOG(sFunctionRef..': Already Assigned IF unit '..tIndirectUnits[iCurUnit].UnitId..M28UnitInfo.GetUnitLifetimeCount(tIndirectUnits[iCurUnit])..' to the negligible threat zone '..iOtherLZ..'; iCurAssignedThreat='..iCurAssignedThreat..'; iMaxThreatToAssign='..iMaxThreatToAssign) end
                                table.remove(tIndirectUnits, iCurUnit)
                            end
                        end
                        if iCurAssignedThreat < iMaxThreatToAssign then
                            for iCurUnit = table.getn(tIndirectUnits), 1, -1 do
                                if tIndirectUnits[iCurUnit][M28UnitInfo.refiUnitMassCost] < iMaxThreatToAssign then
                                    iCurAssignedThreat = iCurAssignedThreat + tIndirectUnits[iCurUnit][M28UnitInfo.refiUnitMassCost]
                                    M28Orders.IssueTrackedMove(tIndirectUnits[iCurUnit], tOtherLZData[M28Map.subrefMidpoint], 5, false, 'NegZIF'..iLandZone..'To'..iOtherLZ, false)
                                    if bDebugMessages == true then LOG(sFunctionRef..': Assigned IF unit '..tIndirectUnits[iCurUnit].UnitId..M28UnitInfo.GetUnitLifetimeCount(tIndirectUnits[iCurUnit])..' to the negligible threat zone '..iOtherLZ..'; iCurAssignedThreat='..iCurAssignedThreat..'; iMaxThreatToAssign='..iMaxThreatToAssign) end
                                    tIndirectUnits[iCurUnit][refiLastNegLZAssignment] = iOtherLZ
                                    table.remove(tIndirectUnits, iCurUnit)
                                    if iCurAssignedThreat >= iMaxThreatToAssign then break end
                                end
                            end
                        end
                    end
                end


                --If still not found somewhere to support, check for nearby islands wanting support
                if bDebugMessages == true then LOG(sFunctionRef..': Checking for LZs to send DF units to support at time '..GetGameTimeSeconds()..' for LZ '..(iLandZone or 'nil')..' on island '..(tLZData[M28Map.subrefLZIslandRef] or 'nil')..', pre island iDFLZToSupport='..(iDFLZToSupport or 'nil')..'; is pathing to other islands empty='..tostring(tLZData[M28Map.subrefLZPathingToOtherIslands] or false)) end
                if not(iDFLZToSupport) and M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZPathingToOtherIslands]) == false and M28Utilities.IsTableEmpty(tDFUnits) == false then
                    --Do we have amphibious or hover units in our available units?
                    if bDebugMessages == true then LOG(sFunctionRef..': Is table of amphib combat empty='..tostring(M28Utilities.IsTableEmpty(EntityCategoryFilterDown(M28UnitInfo.refCategoryAmphibiousCombat, tDFUnits)))) end
                    tAmphibiousDFUnits = EntityCategoryFilterDown(M28UnitInfo.refCategoryAmphibiousCombat, tDFUnits)
                    bHaveAmphibious = not(M28Utilities.IsTableEmpty(tAmphibiousDFUnits))
                    if bHaveAmphibious then
                        local bConsiderAttackingEnemyBase = false
                        --If enemy has long range threat then consider sending experimentals to attack their base
                        if M28Team.tTeamData[iTeam][M28Team.refbDefendAgainstArti] or M28Utilities.IsTableEmpty(M28Team.tTeamData[iTeam][M28Team.reftEnemyArtiAndExpStructure]) == false then
                            local iAmphibiousCombatThreat = M28UnitInfo.GetCombatThreatRating(tAmphibiousDFUnits, false, false)
                            if bDebugMessages == true then LOG(sFunctionRef..': iAmphibiousCombatThreat='..iAmphibiousCombatThreat) end
                            if iAmphibiousCombatThreat >= 19000 then --Monkeylord is 20k
                                --Do we have at least as many land experimentals as the enemy? (otherwise we risk suiciding into their base)
                                local iEnemyExperimentalCount = 0
                                if M28Utilities.IsTableEmpty(M28Team.tTeamData[iTeam][M28Team.reftEnemyLandExperimentals]) == false then
                                    iEnemyExperimentalCount = table.getn(M28Team.tTeamData[iTeam][M28Team.reftEnemyLandExperimentals])
                                end
                                if iEnemyExperimentalCount > 0 then
                                    local iFriendlyExperimentalCount = 0
                                    for iBrain, oBrain in M28Team.tTeamData[iTeam][M28Team.subreftoFriendlyActiveM28Brains] do
                                        iFriendlyExperimentalCount = iFriendlyExperimentalCount + oBrain:GetCurrentUnits(M28UnitInfo.refCategoryLandExperimental)
                                    end
                                    if bDebugMessages == true then LOG(sFunctionRef..': iFriendlyExperimentalCount='..iFriendlyExperimentalCount..'; iEnemyExperimentalCount='..iEnemyExperimentalCount) end
                                    if iFriendlyExperimentalCount > iEnemyExperimentalCount then
                                        bConsiderAttackingEnemyBase = true
                                    end
                                else
                                    if bDebugMessages == true then LOG(sFunctionRef..': Enemy has no land experimentals so will attack') end
                                    bConsiderAttackingEnemyBase = true
                                end

                            end
                        end
                        local iDistanceThreshold
                        if bConsiderAttackingEnemyBase then
                            iDistanceThreshold = math.max(400, M28Utilities.GetDistanceBetweenPositions(tLZTeamData[M28Map.reftClosestEnemyBase], tLZData[M28Map.subrefMidpoint]) * 1.25)
                        else
                            iDistanceThreshold = M28Utilities.GetDistanceBetweenPositions(tLZTeamData[M28Map.reftClosestEnemyBase], tLZData[M28Map.subrefMidpoint]) * 0.75
                        end
                        if bDebugMessages == true then LOG(sFunctionRef..': bConsiderAttackingEnemyBase='..tostring(bConsiderAttackingEnemyBase)..'; iDistanceThreshold='..iDistanceThreshold) end

                        for iEntry, tPathingData in tLZData[M28Map.subrefLZPathingToOtherIslands] do
                            if bDebugMessages == true then LOG(sFunctionRef..': Considering island '..tPathingData[M28Map.subrefIslandNumber]..'; tPathingData[M28Map.subrefIslandTravelDist]='..tPathingData[M28Map.subrefIslandTravelDist]..'; iDistanceThreshold='..iDistanceThreshold..'; Does LZ want support='..tostring(M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][tPathingData[M28Map.subrefIslandClosestLZRef]][M28Map.subrefLZTeamData][iTeam][M28Map.subrefbLZWantsSupport])..'; tPathingData[M28Map.subrefIslandClosestLZRef]='..tPathingData[M28Map.subrefIslandClosestLZRef]) end
                            if tPathingData[M28Map.subrefIslandTravelDist] > iDistanceThreshold then break end

                            if M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][tPathingData[M28Map.subrefIslandClosestLZRef]][M28Map.subrefLZTeamData][iTeam][M28Map.subrefbLZWantsSupport] then
                                if (bDontCheckPlayableArea or (not(tbUnpathableLZ[tPathingData[M28Map.subrefIslandClosestLZRef]]) and M28Conditions.IsLocationInPlayableArea( M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][tPathingData[M28Map.subrefIslandClosestLZRef]][M28Map.subrefMidpoint]))) then
                                    iDFLZToSupport = tPathingData[M28Map.subrefIslandClosestLZRef]
                                    M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][tPathingData[M28Map.subrefIslandClosestLZRef]][M28Map.subrefLZTeamData][iTeam][M28Map.refbIslandBeachhead] = true
                                    if bDebugMessages == true then LOG(sFunctionRef..': Will support the closeest LZ ref, iDFLZToSupport='..iDFLZToSupport) end
                                    break
                                end
                            end
                        end
                    end
                end

                if not(iIndirectLZToSupport) then
                    iIndirectLZToSupport = (iClosestIndirectLZRef or iDFLZToSupport)
                end
            end

            if iDFLZToSupport > 0 and M28Utilities.IsTableEmpty(tDFUnits) == false then
                if bDebugMessages == true then LOG(sFunctionRef..': Want to support LZ '..iDFLZToSupport..'; Will adjust DF to get via point if it is far away; midpoint of iDFToSupport='..repru(M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iDFLZToSupport][M28Map.subrefMidpoint])..'; Midpoint of this LZ='..repru(tLZData[M28Map.subrefMidpoint])) end
                iDFLZToSupport = ReviseTargetLZIfFarAway(tLZData, iTeam, iPlateau, iLandZone, iDFLZToSupport, 2)
                RecordDFLandZoneTarget(tLZTeamData, iPlateau, iLandZone, iTeam, iDFLZToSupport, M28Map.subrefiLZOrWZTMovingToOtherZone)
                if bDebugMessages == true then LOG(sFunctionRef..': iDFLZToSupport after revising target for far away LZ='..iDFLZToSupport..'; Midpoint of this zone='..repru(M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iDFLZToSupport][M28Map.subrefMidpoint])) end

                for iUnit, oUnit in tDFUnits do
                    --Remove assignment value if the unit isnt part of this zone
                    if not(oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone) then
                        oUnit[refiCurrentAssignmentValue] = 0
                    else
                        --Attack-move if very long range (unless negligible nearby enemy threat)
                        if (oUnit[M28UnitInfo.refiDFRange] >= 60 and (not(oUnit[M28UnitInfo.refbLastShotBlocked]) or oUnit[M28UnitInfo.refiDFRange] >= 130)) or (oUnit[M28UnitInfo.refiDFMinRange] or 0) >= 20 then
                            --jericho - workaround for attackmove not working
                            if not(oUnit.UnitId == 'xnl0403') or DontHaveJerichoAttackTarget(oUnit) then
                                if bDebugMessages == true then LOG(sFunctionRef..': Will send unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' towards iDFLZToSupport='..iDFLZToSupport..' (unless ignoring due to being stuck)') end
                                --______________________________________________________________________________________________HaveSignificantEnemyThreatWithinRange(tLZData, tLZTeamData, iPlateau, iTeam, iSearchDistance,                   tStartPoint, iEnemyMassTotalThreshold, iOptionalSearchCategory,                                                                                                                                                                                                                 tOptionalAdditionalUnits, bOnlyIncludeDFUnits, bIncludeEnemyCombatRange, iOptionalSpeedThreshold, iOptionalMinEnemyMassRequiredUnlessInRange)
                                if GetGameTimeSeconds() - (oUnit[M28UnitInfo.refiLastWeaponEvent] or 0) <= 10 and M28Conditions.HaveSignificantEnemyThreatWithinRange(tLZData, tLZTeamData, iPlateau, iTeam, oUnit[M28UnitInfo.refiDFRange], oUnit:GetPosition(), 1500, M28UnitInfo.refCategoryLandCombat * categories.TECH3 + M28UnitInfo.refCategoryLandExperimental + M28UnitInfo.refCategoryT2PlusPD + M28UnitInfo.refCategoryFixedT2Arti + M28UnitInfo.refCategoryNavalSurface - categories.TECH1 + categories.COMMAND, tUnitsNearFatboyInFurtherAwayZones,    nil,        nil,                    oUnit:GetBlueprint().Physics.MaxSpeed, math.min(150, 0.05 * (oUnit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(oUnit)))) then
                                    if not(IgnoreOrderDueToStuckUnit(oUnit)) then
                                        M28Orders.IssueTrackedAggressiveMove(oUnit, M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iDFLZToSupport][M28Map.subrefMidpoint], 6, false, 'DFAMvLZ'..iDFLZToSupport..';'..iLandZone)
                                    end
                                else
                                    --Negligible enemy threat so just move
                                    if not(IgnoreOrderDueToStuckUnit(oUnit)) then
                                        M28Orders.IssueTrackedMove(oUnit, M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iDFLZToSupport][M28Map.subrefMidpoint], 6, false, 'DFXMvLZ'..iDFLZToSupport..';'..iLandZone)
                                    end
                                end
                            end
                        else
                            if not(IgnoreOrderDueToStuckUnit(oUnit)) then
                                if bDebugMessages == true then LOG('About to issue tracked moved to unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; Special micro active='..tostring(oUnit[M28UnitInfo.refbSpecialMicroActive])) end
                                M28Orders.IssueTrackedMove(oUnit, M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iDFLZToSupport][M28Map.subrefMidpoint], 6, false, 'DFMovLZ'..iDFLZToSupport..';'..iLandZone)
                            end
                        end
                    end
                end
                tDFUnits = nil
            end
            if bDebugMessages == true then LOG(sFunctionRef..': Deciding where to send IF units, iIndirectLZToSupport='..(iIndirectLZToSupport or 'nil')..'; is table of IF units empty='..tostring(M28Utilities.IsTableEmpty(M28Utilities.IsTableEmpty(tIndirectUnits)))) end
            if iIndirectLZToSupport > 0 and M28Utilities.IsTableEmpty(tIndirectUnits) == false then
                iIndirectLZToSupport = ReviseTargetLZIfFarAway(tLZData, iTeam, iPlateau, iLandZone, iIndirectLZToSupport, 2)
                --Attack-move if nearby enemy T2 arti (as had scenario where longer ranged IF unit moved towards enemy T2 arti when the arti was in its range)
                local bConsiderAttackMoveForNearbyUnits = not(M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits])) or not(M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefoNearbyEnemyLongRangeDFThreats]))
                local oLRUnitToAttackInstead
                local iLRRangeThreshold, iDistUntilInRangeOfClosestLREnemy, iCurDistUntilInRange
                if bConsiderAttackMoveForNearbyUnits then iLRRangeThreshold = 8 end

                function UpdateLongRangeUnitToAttackInstead(oUnit)
                    oLRUnitToAttackInstead = nil
                    if oUnit[M28UnitInfo.refiCombatRange] > 0 then --redundancy
                        iDistUntilInRangeOfClosestLREnemy = iLRRangeThreshold
                        if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]) == false then
                            for iEnemy, oEnemy in tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits] do
                                iCurDistUntilInRange = M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), oUnit:GetPosition()) - oUnit[M28UnitInfo.refiCombatRange]
                                if bDebugMessages == true then LOG(sFunctionRef..': dist until oUnit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' is in range of oEnemy='..oEnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oEnemy)..'is iCurDistUntilInRange='..iCurDistUntilInRange) end
                                if  iCurDistUntilInRange < iDistUntilInRangeOfClosestLREnemy then
                                    iDistUntilInRangeOfClosestLREnemy = iCurDistUntilInRange
                                    oLRUnitToAttackInstead = oEnemy
                                end
                            end
                        end
                        if iDistUntilInRangeOfClosestLREnemy > 0 and M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefoNearbyEnemyLongRangeDFThreats]) == false then
                            for iEnemy, oEnemy in tLZTeamData[M28Map.subrefoNearbyEnemyLongRangeDFThreats] do
                                iCurDistUntilInRange = M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), oUnit:GetPosition()) - oUnit[M28UnitInfo.refiCombatRange]
                                if bDebugMessages == true then LOG(sFunctionRef..': dist until oUnit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' is in range of oEnemy='..oEnemy.UnitId..M28UnitInfo.GetUnitLifetimeCount(oEnemy)..'is iCurDistUntilInRange='..iCurDistUntilInRange) end
                                if  iCurDistUntilInRange < iDistUntilInRangeOfClosestLREnemy then
                                    iDistUntilInRangeOfClosestLREnemy = iCurDistUntilInRange
                                    oLRUnitToAttackInstead = oEnemy
                                end
                            end
                        end
                    end
                    if bDebugMessages == true then LOG(sFunctionRef..': oLRUnitToAttackInstead after check='..(oLRUnitToAttackInstead.UnitId or 'nil')..(M28UnitInfo.GetUnitLifetimeCount(oLRUnitToAttackInstead) or 'nil')) end
                end
                for iUnit, oUnit in tIndirectUnits do
                    if not(oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone) then
                        if bDebugMessages == true then LOG(sFunctionRef..': Unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' is in a different zone to this so will set its asisgnment value to 0 so it can be assigned by that zone') end
                        oUnit[refiCurrentAssignmentValue] = 0
                    else
                        if bDebugMessages == true then LOG(sFunctionRef..': Do we want to ignore orders due to having a stuck unit? oUnit='..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..'; Ignore due to stuck unit='..tostring(IgnoreOrderDueToStuckUnit(oUnit) or false)) end
                        if not(IgnoreOrderDueToStuckUnit(oUnit)) then
                            if bConsiderAttackMoveForNearbyUnits then UpdateLongRangeUnitToAttackInstead(oUnit) end
                            if oLRUnitToAttackInstead then
                                M28Orders.IssueTrackedAggressiveMove(oUnit, oLRUnitToAttackInstead:GetPosition(), 6, false, 'IFMvAtLR'..iLandZone)
                            else
                                M28Orders.IssueTrackedMove(oUnit, M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iIndirectLZToSupport][M28Map.subrefMidpoint], 6, false, 'IFMovLZ'..iIndirectLZToSupport..';'..iLandZone)
                            end
                        end
                    end
                end
                tIndirectUnits = nil
            end
            local tRemainingLandUnits = {}
            if M28Utilities.IsTableEmpty(tDFUnits) == false then
                for iUnit, oUnit in tDFUnits do
                    table.insert(tRemainingLandUnits, oUnit)
                end
            end
            if M28Utilities.IsTableEmpty(tIndirectUnits) == false then
                for iUnit, oUnit in tIndirectUnits do
                    table.insert(tRemainingLandUnits, oUnit)
                end
            end
            if M28Utilities.IsTableEmpty(tRemainingLandUnits) == false then
                --Search for a zone with enemy units and attack it, if there is one
                if bDebugMessages == true then LOG(sFunctionRef..': Searching for other zones with enemy units, is subrefLZPathingToOtherLandZones empty='..tostring(M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZPathingToOtherLandZones]))) end
                if M28Utilities.IsTableEmpty(tLZData[M28Map.subrefLZPathingToOtherLandZones]) == false then
                    local bDontCheckPathability = not(M28Map.bIsCampaignMap) or (M28Map.rMapPotentialPlayableArea[3] <= M28Map.rMapPlayableArea[3] and M28Map.rMapPotentialPlayableArea[4] <= M28Map.rMapPlayableArea[4] and M28Map.rMapPotentialPlayableArea[1] >= M28Map.rMapPlayableArea[1] and M28Map.rMapPotentialPlayableArea[2] >= M28Map.rMapPlayableArea[2])
                    if bDebugMessages and not(bDontCheckPathability) then
                        LOG(sFunctionRef..': LZData midpoint='..repru(tLZData[M28Map.subrefMidpoint])..'; IsLocationInPlayableArea='..tostring(M28Conditions.IsLocationInPlayableArea(tLZData[M28Map.subrefMidpoint]))..'; Island ref='..(NavUtils.GetTerrainLabel(M28Map.refPathingTypeLand, tLZData[M28Map.subrefMidpoint]) or 'nil')..'; Can travel from midpoint to first available combat unit='..tostring(M28Conditions.CanTravelToDestinationWithinMapBounds(tLZData[M28Map.subrefMidpoint], tAvailableCombatUnits[1]:GetPosition()) or false, M28Map.refPathingTypeLand))
                        if not(M28Conditions.CanTravelToDestinationWithinMapBounds(tLZData[M28Map.subrefMidpoint], tAvailableCombatUnits[1]:GetPosition(), M28Map.refPathingTypeLand)) then
                            M28Conditions.CanTravelToDestinationWithinMapBounds(tLZData[M28Map.subrefMidpoint], tAvailableCombatUnits[1]:GetPosition(), M28Map.refPathingTypeLand, true)
                        end
                    end
                    for iEntry, tSubtable in tLZData[M28Map.subrefLZPathingToOtherLandZones] do
                        local tCurLZData = M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][tSubtable[M28Map.subrefLZNumber]]
                        if not(M28Overseer.bPacifistModeActive) or not(M28Conditions.IsZoneAPacifistZone(iPlateau, tSubtable[M28Map.subrefLZNumber])) then
                            local tCurZoneTeamData =tCurLZData[M28Map.subrefLZTeamData][iTeam]
                            if M28Utilities.IsTableEmpty(tCurZoneTeamData[M28Map.subrefTEnemyUnits]) == false then
                                if bDebugMessages == true then LOG(sFunctionRef..': Considering sending remaining land units to LZ='..tSubtable[M28Map.subrefLZNumber]..'; travel path in playable area='..tostring((M28Conditions.IsLocationInPlayableArea(tCurLZData[M28Map.subrefMidpoint]) and M28Conditions.CanTravelToDestinationWithinMapBounds(tLZData[M28Map.subrefMidpoint], tCurLZData[M28Map.subrefMidpoint], M28Map.refPathingTypeLand)))..'; tCurLZData[M28Map.subrefMidpoint]='..repru(tCurLZData[M28Map.subrefMidpoint])..'; rMapPlayableArea='..repru(M28Map.rMapPlayableArea)..'; Land pathing (island ref) of target LZ='..(NavUtils.GetTerrainLabel(M28Map.refPathingTypeLand, tCurLZData[M28Map.subrefMidpoint]) or 'nil')..'; Can first available combat unit travel to target midpoint='..tostring(M28Conditions.CanTravelToDestinationWithinMapBounds(tAvailableCombatUnits[1]:GetPosition(), tCurLZData[M28Map.subrefMidpoint], M28Map.refPathingTypeLand) or false)) end
                                if bDontCheckPathability or (M28Conditions.IsLocationInPlayableArea(tCurLZData[M28Map.subrefMidpoint]) and M28Conditions.CanTravelToDestinationWithinMapBounds(tLZData[M28Map.subrefMidpoint], tCurLZData[M28Map.subrefMidpoint], M28Map.refPathingTypeLand)) then
                                    if bDebugMessages == true then LOG(sFunctionRef..': Will record this zone as a target unless we have already recorded a zone to target, subreftiLandZoneTargetedByOurCombat='..(tLZTeamData[M28Map.subreftiLandZoneTargetedByOurCombat] or 'nil')) end
                                    if not(tLZTeamData[M28Map.subreftiLandZoneTargetedByOurCombat]) then --Only record if we havent already recorded above (or else we will end up overriding cur zone target); not sure if such a scenario could arise but best to be safe
                                        if bDebugMessages == true then LOG(sFunctionRef..': Will record target LZ='..tSubtable[M28Map.subrefLZNumber]..' as a target') end
                                        RecordDFLandZoneTarget(tLZTeamData, iPlateau, iLandZone, iTeam, tSubtable[M28Map.subrefLZNumber], M28Map.subrefiLZOrWZTMovingToOtherZone)
                                    end
                                    for iUnit, oUnit in tRemainingLandUnits do
                                        if not(oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone) then
                                            oUnit[refiCurrentAssignmentValue] = 0
                                        else
                                            if bDebugMessages == true then LOG(sFunctionRef..'; Will send unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' to target LZ '..tSubtable[M28Map.subrefLZNumber]..' unless unit is stuck') end
                                            if not(IgnoreOrderDueToStuckUnit(oUnit)) then
                                                M28Orders.IssueTrackedMove(oUnit, tCurLZData[M28Map.subrefMidpoint], 6, false, 'BkMvLZ'..tSubtable[M28Map.subrefLZNumber]..';'..iLandZone)
                                            end
                                        end
                                    end
                                    tRemainingLandUnits = nil
                                    break
                                else
                                    tbUnpathableLZ[tSubtable[M28Map.subrefLZNumber]] = true
                                end
                            end
                        end
                    end
                end
            end
            if bDebugMessages == true then LOG(sFunctionRef..': Finished searching for other zones to target, is tRemainingLandUnits empty='..tostring(M28Utilities.IsTableEmpty(tRemainingLandUnits))) end
            if M28Utilities.IsTableEmpty(tRemainingLandUnits) == false then
                if bDebugMessages == true then LOG(sFunctionRef..': Checking if can path to closest enemy base by land, Cur subrefLZIslandRef='..(tLZData[M28Map.subrefLZIslandRef] or 'nil')..'; ClosestEnemyBase land ref='..(NavUtils.GetLabel(M28Map.refPathingTypeLand, tLZTeamData[M28Map.reftClosestEnemyBase]) or 'nil')..'; In playable area='..tostring(M28Conditions.IsLocationInPlayableArea(tLZTeamData[M28Map.reftClosestEnemyBase]))) end
                if NavUtils.GetLabel(M28Map.refPathingTypeLand, tLZTeamData[M28Map.reftClosestEnemyBase]) == tLZData[M28Map.subrefLZIslandRef] then
                    if (bDontCheckPlayableArea or (M28Conditions.IsLocationInPlayableArea(tLZTeamData[M28Map.reftClosestEnemyBase]) and not(tbUnpathableLZ[M28Map.GetLandZoneFromPosition(tLZTeamData[M28Map.reftClosestEnemyBase])]))) then
                        if bDebugMessages == true then LOG(sFunctionRef..': Will send all land units to closest enemy base') end
                        local bKeepAdvance = bCanAdvance and tLZData[M28Map.subrefLZIslandRef]
                        for iUnit, oUnit in tRemainingLandUnits do
                            if bKeepAdvance then
                                local oBrain = oUnit:GetAIBrain()
                                bKeepAdvance = oBrain.M28AI and oBrain.BrainType == 'AI'
                            end
                            if not(oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone) then
                                oUnit[refiCurrentAssignmentValue] = 0
                            else
                                if not(IgnoreOrderDueToStuckUnit(oUnit)) then
                                    M28Orders.IssueTrackedMove(oUnit, tLZTeamData[M28Map.reftClosestEnemyBase], 6, false, 'MTDEnB'..iLandZone)
                                end
                            end
                        end
                        -- Already assigned. Do not replace the base move with an island patrol or cull these units.
                        if bKeepAdvance then tRemainingLandUnits = nil end
                    end
                end
                if M28Utilities.IsTableEmpty(tRemainingLandUnits) == false then
                    --If have amphibious or hover combat units then look for WZs that want support - primarily for campaign where islands are outside playable area
                    if bHaveAmphibious == nil and M28Utilities.IsTableEmpty(M28Map.tPondDetails) == false then

                        if M28Utilities.IsTableEmpty(tDFUnits) == false then
                            tAmphibiousDFUnits = EntityCategoryFilterDown(M28UnitInfo.refCategoryAmphibiousCombat, tDFUnits)
                        end
                        bHaveAmphibious = not(M28Utilities.IsTableEmpty(tAmphibiousDFUnits))
                    end
                    if bDebugMessages == true then LOG(sFunctionRef..': bHaveAmphibious='..tostring(bHaveAmphibious)..'; is table of ponds empty='..tostring(M28Utilities.IsTableEmpty(M28Map.tPondDetails))) end
                    if bHaveAmphibious and M28Utilities.IsTableEmpty(M28Map.tPondDetails) == false then
                        --Cycle through every pond, and if plateau is the same then consider moving here
                        local iAmphibiousLabelWanted = NavUtils.GetLabel(M28Map.refPathingTypeAmphibious, tLZData[M28Map.subrefMidpoint])
                        if iAmphibiousLabelWanted then
                            --Get amphbious antinavy and hover DF units
                            local bHaveAntiNavy = false
                            local bHaveHover = false
                            for iUnit, oUnit in tAmphibiousDFUnits do
                                if not(bHaveAntiNavy) and (oUnit[M28UnitInfo.refiAntiNavyRange] or 0) > 0 then
                                    bHaveAntiNavy = true
                                    if bHaveHover then break end
                                end
                                if not(bHaveHover) and EntityCategoryContains(categories.HOVER, oUnit.UnitId) then
                                    bHaveHover = true
                                    if bHaveAntiNavy then break end
                                end
                            end

                            local iWZToSupport
                            local iClosestWZToSupport = 10000
                            local iCurWZDist
                            if bDebugMessages == true then LOG(sFunctionRef..': bHaveHover='..tostring(bHaveHover)..'; bHaveAntiNavy='..tostring(bHaveAntiNavy)) end
                            for iPond, tPondSubtable in M28Map.tPondDetails do
                                --Ignore really small ponds
                                if bDebugMessages == true then LOG(sFunctionRef..': Considering iPond='..iPond..'; subrefiSegmentCount='..(tPondSubtable[M28Map.subrefiSegmentCount] or 'nil')..'; Pond amphibious midpoint label='..(NavUtils.GetLabel(M28Map.refPathingTypeAmphibious, tPondSubtable[M28Map.subrefPondMidpoint]) or 'nil')..'; iAmphibiousLabelWanted='..iAmphibiousLabelWanted) end
                                if tPondSubtable[M28Map.subrefiSegmentCount] >= 200 and NavUtils.GetLabel(M28Map.refPathingTypeAmphibious, tPondSubtable[M28Map.subrefPondMidpoint]) == iAmphibiousLabelWanted then
                                    --Is there a WZ in this pond wanting support?

                                    for iWZ, tWZData in tPondSubtable[M28Map.subrefPondWaterZones] do
                                        local tWZTeamData = tWZData[M28Map.subrefWZTeamData][iTeam]
                                        if bDebugMessages == true then LOG(sFunctionRef..': Considering iWZ='..iWZ..'; subrefbWZWantsSupport='..tostring(tWZTeamData[M28Map.subrefbWZWantsSupport])..'; Is midpoint in playable area='..tostring(M28Conditions.IsLocationInPlayableArea(tWZData[M28Map.subrefMidpoint]))..'; bHaveAntiNavy='..tostring(bHaveAntiNavy)..'; bHaveHover='..tostring(bHaveAntiNavy)..'; Amphibious label='..(NavUtils.GetLabel(M28Map.refPathingTypeAmphibious, tWZData[M28Map.subrefMidpoint]) or 'nil')..'; iAmphibiousLabelWanted='..(iAmphibiousLabelWanted or 'nil')..'; subrefbWZOnlySubmersibleEnemies='..tostring(tWZTeamData[M28Map.subrefbWZOnlySubmersibleEnemies] or false)..'; subrefbWZOnlyHoverEnemies='..tostring(tWZTeamData[M28Map.subrefbWZOnlyHoverEnemies] or false)) end
                                        if tWZTeamData[M28Map.subrefbWZWantsSupport] and not M28Navy.NemesisSkipPondSupport(iPond,iTeam)
                                            and (bHaveAntiNavy or not(tWZTeamData[M28Map.subrefbWZOnlySubmersibleEnemies])) and (bHaveHover or not(tWZTeamData[M28Map.subrefbWZOnlyHoverEnemies])) and NavUtils.GetLabel(M28Map.refPathingTypeAmphibious, tWZData[M28Map.subrefMidpoint]) == iAmphibiousLabelWanted then
                                            --Check in playable area
                                            if bDontCheckPlayableArea or M28Conditions.IsLocationInPlayableArea(tWZData[M28Map.subrefMidpoint]) then
                                                if not(M28Overseer.bPacifistModeActive) or not(M28Conditions.IsZoneAPacifistZone(0, iWZ)) then
                                                    iCurWZDist = M28Utilities.GetDistanceBetweenPositions(tWZData[M28Map.subrefMidpoint], tLZData[M28Map.subrefMidpoint])
                                                    if bDebugMessages == true then
                                                        LOG(sFunctionRef..': iCurWZDist='..iCurWZDist..'; iClosestWZToSupport='..iClosestWZToSupport..'; CanTravelToDestinationWithinMapBounds='..tostring(M28Conditions.CanTravelToDestinationWithinMapBounds(tLZData[M28Map.subrefMidpoint], tWZData[M28Map.subrefMidpoint], M28Map.refPathingTypeAmphibious) or false)..'; tLZData[M28Map.subrefMidpoint]='..repru(tLZData[M28Map.subrefMidpoint])..'; tWZData[M28Map.subrefMidpoint]='..repru(tWZData[M28Map.subrefMidpoint]))
                                                    end
                                                    if iCurWZDist < iClosestWZToSupport then
                                                        if bDontCheckPlayableArea or M28Conditions.CanTravelToDestinationWithinMapBounds(tLZData[M28Map.subrefMidpoint], tWZData[M28Map.subrefMidpoint], M28Map.refPathingTypeAmphibious) then
                                                            iClosestWZToSupport = iCurWZDist
                                                            iWZToSupport = iWZ
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                            end
                            if bDebugMessages == true then LOG(sFunctionRef..': iWZToSupport after searching all ponds='..(iWZToSupport or 'nil')) end
                            if iWZToSupport then
                                local tTargetDestination = M28Map.tPondDetails[M28Map.tiPondByWaterZone[iWZToSupport]][M28Map.subrefPondWaterZones][iWZToSupport][M28Map.subrefMidpoint]
                                local tbAmphibiousDFByEntityID = {}
                                for iUnit, oUnit in tAmphibiousDFUnits do
                                    tbAmphibiousDFByEntityID[oUnit.EntityId] = true
                                    if not(oUnit[M28UnitInfo.refbTreatAmphibiousUnitAsSubmarine]) and (oUnit[M28UnitInfo.refiAntiNavyRange] or 0) > 0 then
                                        oUnit[M28UnitInfo.refbTreatAmphibiousUnitAsSubmarine] = true
                                        M28Utilities.DelayChangeVariable(oUnit, M28UnitInfo.refbTreatAmphibiousUnitAsSubmarine, false, 120)
                                    end
                                    if not(oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone) then
                                        oUnit[refiCurrentAssignmentValue] = 0
                                    else
                                        if not(IgnoreOrderDueToStuckUnit(oUnit)) then
                                            M28Orders.IssueTrackedMove(oUnit, tTargetDestination, 6, false, 'AmpFWZ'..iWZToSupport)
                                        end
                                    end
                                end
                                --Remove entries from remaining land units
                                for iCurUnit = table.getn(tRemainingLandUnits), 1, -1 do
                                    if tbAmphibiousDFByEntityID[tRemainingLandUnits[iCurUnit].EntityId] then
                                        table.remove(tRemainingLandUnits, iCurUnit)
                                    end
                                end
                            end
                        end
                    end

                    --Campaign specific - send to main enemy campaign base
                    if bDebugMessages == true then LOG(sFunctionRef..': Considering if want to send to campaign base, is tRemainingLandUnits empty='..tostring(M28Utilities.IsTableEmpty(tRemainingLandUnits))..'; GetEnemyMainCampaignBase='..repru(M28Utilities.IsTableEmpty(M28Team.GetEnemyMainCampaignBase(iTeam)))) end
                    if M28Utilities.IsTableEmpty(tRemainingLandUnits) == false then
                        if M28Map.bIsCampaignMap and M28Utilities.IsTableEmpty(M28Team.GetEnemyMainCampaignBase(iTeam)) == false and NavUtils.GetLabel(M28Map.refPathingTypeHover, M28Team.GetEnemyMainCampaignBase(iTeam)) == iPlateau then
                            if NavUtils.GetLabel(M28Map.refPathingTypeLand, M28Team.GetEnemyMainCampaignBase(iTeam)) == tLZData[M28Map.subrefLZIslandRef] then
                                for iUnit, oUnit in tRemainingLandUnits do
                                    if not(oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone) then
                                        oUnit[refiCurrentAssignmentValue] = 0
                                    else
                                        if not(IgnoreOrderDueToStuckUnit(oUnit)) then
                                            M28Orders.IssueTrackedMove(oUnit, M28Team.GetEnemyMainCampaignBase(iTeam), 6, false, 'CmpEnB'..iLandZone)
                                        end
                                    end
                                end
                            else
                                --Do we have any amphibious or hover units?
                                if bDebugMessages == true then LOG(sFunctionRef..': Will send any hover and amphibious units we have to the enemy base') end
                                local tbGivenIndexUnitOrder = {}
                                for iUnit, oUnit in tRemainingLandUnits do
                                    if EntityCategoryContains(M28UnitInfo.refCategoryAmphibious + categories.HOVER, oUnit.UnitId) then
                                        if not(oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone) then
                                            oUnit[refiCurrentAssignmentValue] = 0
                                        else
                                            tbGivenIndexUnitOrder[iUnit] = true
                                            if not(IgnoreOrderDueToStuckUnit(oUnit)) then
                                                M28Orders.IssueTrackedMove(oUnit, M28Team.GetEnemyMainCampaignBase(iTeam), 6, false, 'CmpHEnB'..iLandZone)
                                            end
                                        end
                                    end
                                end
                                if M28Utilities.IsTableEmpty(tbGivenIndexUnitOrder) == false then
                                    for iCurUnit = table.getn(tRemainingLandUnits), 1, -1 do
                                        if tbGivenIndexUnitOrder[iCurUnit] then table.remove(tRemainingLandUnits, iCurUnit) end
                                    end
                                end
                            end
                        end
                        if M28Utilities.IsTableEmpty(tRemainingLandUnits) == false then
                            --Cant go to enemy base, so just follow land scouting path
                            if bDebugMessages == true then LOG(sFunctionRef..': Follow land scouting path if we have one, is patrol path empty='..tostring(M28Utilities.IsTableEmpty(M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iLandZone][M28Map.subreftPatrolPath]))) end
                            if M28Utilities.IsTableEmpty(M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iLandZone][M28Map.subreftPatrolPath]) == false then
                                --Patrol the land zone
                                for iUnit, oUnit in tRemainingLandUnits do
                                    if not(oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iLandZone) then
                                        oUnit[refiCurrentAssignmentValue] = 0
                                    else
                                        M28Orders.PatrolPath(oUnit, M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iLandZone][M28Map.subreftPatrolPath], false, 'SP', false, true)
                                    end
                                end
                            else
                                --Do nothing
                            end
                            --Consider ctrlking t1-T2 non-amphibious non-hover if have lots
                            if tRemainingLandUnits[1]:GetAIBrain()[M28Overseer.refbCloseToUnitCap] and not(tRemainingLandUnits[1]:GetAIBrain()[M28Overseer.refbRecentlyKilledIdleIslandUnit]) and table.getn(tRemainingLandUnits) >= 12 then
                                for iCurTech = 1, 2 do
                                    local toUnitsToKill = EntityCategoryFilterDown(M28UnitInfo.ConvertTechLevelToCategory(iCurTech) - M28UnitInfo.refCategoryAmphibious - categories.HOVER, tRemainingLandUnits)
                                    if M28Utilities.IsTableEmpty(toUnitsToKill) == false then
                                        tRemainingLandUnits[1]:GetAIBrain()[M28Overseer.refbRecentlyKilledIdleIslandUnit] = true
                                        M28Utilities.DelayChangeVariable(tRemainingLandUnits[1]:GetAIBrain(), M28Overseer.refbRecentlyKilledIdleIslandUnit, false, 5)
                                        if bDebugMessages == true then LOG(sFunctionRef..': Will kill unit rather than having it patrol due to unit cap, toUnitsToKill[1]='..toUnitsToKill[1].UnitId..M28UnitInfo.GetUnitLifetimeCount(toUnitsToKill[1])..'; iPlateau='..iPlateau..'; iLandZone='..iLandZone..'; TIme='..GetGameTimeSeconds()) end
                                        M28Orders.IssueTrackedKillUnit(toUnitsToKill[1])
                                        break
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    if bDebugMessages == true then LOG(sFunctionRef..': End of code for iLandZOne '..iLandZone..', bWantReinforcements='..tostring(bWantReinforcements)..'; bWantIndirectReinforcements='..tostring(bWantIndirectReinforcements)) end
    local bWantDFReinforcements = bWantReinforcements
    if bWantReinforcements then
        --Do we want to get indirect fire instead of direct fire as an override?
        if tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal] >= 400 then
            local iEnemyStructureThreatTotal = 0
            if M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefLZThreatEnemyStructureDFByRange]) == false then
                for iRange, iThreat in tLZTeamData[M28Map.subrefLZThreatEnemyStructureDFByRange] do
                    iEnemyStructureThreatTotal = iEnemyStructureThreatTotal + iThreat
                end
            end
            if tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal] < tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal] * 1.3 then
                --We have enough DF threat, if we want more indirect threat then no longer flag as wanting DF support and instead flag that we want indirect support
                if iEnemyStructureThreatTotal * 1.4 > math.max(50, tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal]) then
                    local iDFRatio = tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal] / math.max(1, tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal])
                    local iIndirectRatio = math.max(50, tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal]) / math.max(iEnemyStructureThreatTotal, 1)
                    if iIndirectRatio < iDFRatio then
                        if bDebugMessages == true then LOG(sFunctionRef..': Want more indirect units due to the ratio of indirect to DF units, iIndirectRatio='..iIndirectRatio..'; iDFRatio='..iDFRatio) end
                        bWantIndirectReinforcements = true
                        --Dont disable requesting DF reinforcements if we may be able to overwhelm with land experimentals
                        if tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal] > 5000 and M28Team.tTeamData[iTeam][M28Team.refiConstructedExperimentalCount] > 0 and M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]) == false then
                            if bDebugMessages == true then LOG(sFunctionRef..': Will still request DF reinforcements as well though') end
                        else
                            bWantDFReinforcements = false
                        end
                    end
                end
            end
            if bDebugMessages == true then LOG(sFunctionRef..': Finished checking override for reinforcement type, bWantDFReinforcements='..tostring(bWantDFReinforcements)..'; bWantIndirectReinforcements='..tostring(bWantIndirectReinforcements)..'; iEnemyStructureThreatTotal='..iEnemyStructureThreatTotal..'; tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal]='..tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal]..'; tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal]='..tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal]..'; tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal]='..tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal]) end
        end
    end
    if not(bWantIndirectReinforcements) and GetGameTimeSeconds() - (tLZTeamData[M28Map.subrefiTimeOfMMLFiringNearTMDOrShield] or -100) <= 30 then
        if bDebugMessages == true then LOG(sFunctionRef..': It has been '..GetGameTimeSeconds() - (tLZTeamData[M28Map.subrefiTimeOfMMLFiringNearTMDOrShield] or -100)..' since MML were firing near TMD so want more indirect fire so get more MML') end
        bWantIndirectReinforcements = true
    end
    if bWantDFReinforcements and not(bWantIndirectReinforcements) then
        --If we already have higher DF threat than enemy DF threat in this zone, then consider adjacent zones and whether we want some indirect fire threat here
        if bDebugMessages == true then LOG(sFunctionRef..': Considering if we want to change to requesting indirect units, tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal]='..tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal]..'; tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal]='..tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal]..'; tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal]='..tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal]) end
        if tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal] > tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal] and tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal] > tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal] then
            local iNearbyEnemyMobileDFThreat = (tLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal] or 0)
            local iNearbyEnemyStructureThreat = 0
            if tLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass] > 0 and M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subrefLZThreatEnemyStructureDFByRange]) == false then
                for iRange, iThreat in tLZTeamData[M28Map.subrefLZThreatEnemyStructureDFByRange] do
                    iNearbyEnemyStructureThreat = iNearbyEnemyStructureThreat + iThreat
                end
            end
            local iNearbyAllyMobileDFThreat = (tLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal] or 0)
            local iNearbyAllyMobileIndirectThreat = (tLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal] or 0)
            function UpdateForAdjacentLZ(tAdjLZTeamData)
                iNearbyEnemyMobileDFThreat = iNearbyEnemyMobileDFThreat + (tAdjLZTeamData[M28Map.subrefLZThreatEnemyMobileDFTotal] or 0)
                if tAdjLZTeamData[M28Map.subrefThreatEnemyStructureTotalMass] > 0 and M28Utilities.IsTableEmpty(tAdjLZTeamData[M28Map.subrefLZThreatEnemyStructureDFByRange]) == false then
                    for iRange, iThreat in tAdjLZTeamData[M28Map.subrefLZThreatEnemyStructureDFByRange] do
                        iNearbyEnemyStructureThreat = iNearbyEnemyStructureThreat + iThreat
                    end
                end
                iNearbyAllyMobileDFThreat = iNearbyAllyMobileDFThreat + (tAdjLZTeamData[M28Map.subrefLZThreatAllyMobileDFTotal] or 0)
                iNearbyAllyMobileIndirectThreat = iNearbyAllyMobileIndirectThreat + (tAdjLZTeamData[M28Map.subrefLZThreatAllyMobileIndirectTotal] or 0)
            end
            for _, iAdjLZ in tLZData[M28Map.subrefLZAdjacentLandZones] do
                UpdateForAdjacentLZ(M28Map.tAllPlateaus[iPlateau][M28Map.subrefPlateauLandZones][iAdjLZ][M28Map.subrefLZTeamData][iTeam])
            end
            if tLZData[M28Map.subrefDangerousNearbyPlateauAndZones] then
                for iEntry, tPlateauAndZone in tLZData[M28Map.subrefDangerousNearbyPlateauAndZones] do
                    UpdateForAdjacentLZ(M28Map.tAllPlateaus[tPlateauAndZone[1]][M28Map.subrefPlateauLandZones][tPlateauAndZone[2]][M28Map.subrefLZTeamData][iTeam])
                end
            end

            if bDebugMessages == true then LOG(sFunctionRef..': iNearbyEnemyMobileDFThreat='..iNearbyEnemyMobileDFThreat..'; iNearbyEnemyStructureThreat='..iNearbyEnemyStructureThreat..'; iNearbyAllyMobileDFThreat='..iNearbyAllyMobileDFThreat..'; iNearbyAllyMobileIndirectThreat='..iNearbyAllyMobileIndirectThreat) end
            if iNearbyEnemyMobileDFThreat < iNearbyAllyMobileDFThreat and iNearbyAllyMobileIndirectThreat < iNearbyEnemyStructureThreat then
                bWantIndirectReinforcements = true
            end
        end
    end

    --Enemy structure in nearby plateau that we can probably reach

    if bDebugMessages == true then LOG(sFunctionRef..': Checking if want to request indirect reinforcements for dif plateau threat, iPlateau='..iPlateau..'; iLandZone='..iLandZone..'; enemies in this or adjacent='..tostring(tLZTeamData[M28Map.subrefbEnemiesInThisOrAdjacentLZ])..'; bWantIndirectReinforcements='..tostring(bWantIndirectReinforcements)..'; Valid structure in other plateau='..tostring(tLZTeamData[M28Map.refoNearestStructureInOtherPlateauIfNoEnemiesHere])..'; Highest friendly land fac tech='..M28Team.tTeamData[iTeam][M28Team.subrefiHighestFriendlyLandFactoryTech]) end
    if not(tLZTeamData[M28Map.subrefbEnemiesInThisOrAdjacentLZ]) and not(bWantIndirectReinforcements) and M28UnitInfo.IsUnitValid(tLZTeamData[M28Map.refoNearestStructureInOtherPlateauIfNoEnemiesHere]) and M28Team.tTeamData[iTeam][M28Team.subrefiHighestFriendlyLandFactoryTech] >= 3 then
        bWantIndirectReinforcements = M28Conditions.IsNearbyStructureThatWeCanReachWithIndirect(tLZData, tLZTeamData, iTeam)
    end
    if not(bWantIndirectReinforcements) and M28Utilities.IsTableEmpty(tLZTeamData[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]) == false and not(tLZTeamData[M28Map.subrefbDangerousEnemiesInThisLZ]) and (tLZTeamData[M28Map.subrefLZbCoreBase] or tLZTeamData[M28Map.subrefMexCountByTech][3] > 0 or tLZTeamData[M28Map.subrefMexCountByTech][2] >= 3) then
        bWantIndirectReinforcements = true
    end

    UpdateIfLandZoneWantsSupport(tLZTeamData, iPlateau, iLandZone, iTeam, bWantDFReinforcements, bWantIndirectReinforcements)

    if bDebugMessages == true then
        LOG(sFunctionRef..': Just recorded if this LZ wants support, bWantDFReinforcements='..tostring(bWantDFReinforcements)..'; bWantIndirectReinforcements='..tostring(bWantIndirectReinforcements)..'; tLZTeamData[M28Map.subrefbLZWantsSupport] = '..tostring(tLZTeamData[M28Map.subrefbLZWantsSupport])..'; tLZTeamData[M28Map.subrefbLZWantsDFSupport]='..tostring(tLZTeamData[M28Map.subrefbLZWantsDFSupport])..'; subreftiLandZoneTargetedByOurCombat='..(tLZTeamData[M28Map.subreftiLandZoneTargetedByOurCombat] or 'nil')..'; refiTimeLastFailedToKiteDueToScoutIntel='..GetGameTimeSeconds() - (tLZTeamData[M28Map.refiTimeLastFailedToKiteDueToScoutIntel] or 0)) end
    M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerEnd)
end
