function ConsiderAllInLandPushOnACU(aiBrain, oACU)
    local bDebugMessages = false if M28Profiler.bGlobalDebugOverride == true then   bDebugMessages = true end
    local sFunctionRef = 'ConsiderAllInLandPushOnACU'
    M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerStart)
    --Separate to the snipe logic, this instead considers if we have enough threat in the vicinity to do an all-in push with just our tanks
    if M28UnitInfo.IsUnitValid(oACU) and not(aiBrain.M28IsDefeated) then
        local iEnemyACUThreat = M28UnitInfo.GetCombatThreatRating({ oACU}, true)
        if bDebugMessages == true then LOG(sFunctionRef..': iEnemyACUThreat='..iEnemyACUThreat..'; ACU owner='..oACU:GetAIBrain().Nickname..'; our brain='..aiBrain.Nickname..'; Time='..GetGameTimeSeconds()) end
        if iEnemyACUThreat <= 3000 then
            local tNearbyFriendlyTanks = aiBrain:GetUnitsAroundPoint(M28UnitInfo.refCategoryMobileDFLand - M28UnitInfo.refCategorySkirmisher - categories.COMMAND, oACU:GetPosition(), 60, 'Ally')
            if M28Utilities.IsTableEmpty(tNearbyFriendlyTanks) == false then
                local iFriendlyTankThreat = M28UnitInfo.GetCombatThreatRating(tNearbyFriendlyTanks, false)
                if bDebugMessages == true then LOG(sFunctionRef..': iFriendlyTankThreat='..iFriendlyTankThreat) end
                if iFriendlyTankThreat > math.max(800, iEnemyACUThreat + math.max(400, iEnemyACUThreat * 0.4)) then --Min wanted for an unupgraded enemy ACU
                    local tEnemyThreat = oACU:GetAIBrain():GetUnitsAroundPoint(M28UnitInfo.refCategoryMobileDFLand + M28UnitInfo.refCategoryPD  - M28UnitInfo.refCategorySkirmisher + categories.COMMAND, oACU:GetPosition(), 90, 'Ally')
                    local iEnemyTotalThreat = M28UnitInfo.GetCombatThreatRating(tEnemyThreat, true)
                    if bDebugMessages == true then LOG(sFunctionRef..': iEnemyTotalThreat='..iEnemyTotalThreat) end
                    if iFriendlyTankThreat > iEnemyTotalThreat then
                        --Doublecheck the threat incase we have lost intel of the units near the ACU
                        local iTeam = aiBrain.M28Team
                        if oACU[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1] then
                            local iACUPlateau = oACU[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1]
                            local iACULandZone = oACU[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2]
                            local tACULZData = M28Map.tAllPlateaus[iACUPlateau][M28Map.subrefPlateauLandZones][iACULandZone]
                            local tACULZTeamData = tACULZData[M28Map.subrefLZTeamData][iTeam]
                            local toNearbyEnemies = {}
                            if M28Utilities.IsTableEmpty( tACULZTeamData[M28Map.reftoNearestDFEnemies]) == false then
                                for iEnemy, oEnemy in tACULZTeamData[M28Map.reftoNearestDFEnemies] do
                                    if not(oEnemy.Dead) and oEnemy[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iACULandZone and M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), oACU:GetPosition()) - (oEnemy[M28UnitInfo.refiDFRange] or 0) <= 60 then
                                        table.insert(toNearbyEnemies, oEnemy)
                                    end
                                end
                            end
                            if M28Utilities.IsTableEmpty(tACULZData[M28Map.subrefLZAdjacentLandZones]) == false then
                                for _, iAdjLZ in tACULZData[M28Map.subrefLZAdjacentLandZones] do
                                    local tAdjLZData = M28Map.tAllPlateaus[iACUPlateau][M28Map.subrefPlateauLandZones][iAdjLZ]
                                    local tAdjLZTeamData = tAdjLZData[M28Map.subrefLZTeamData][iTeam]
                                    if M28Utilities.IsTableEmpty( tAdjLZTeamData[M28Map.reftoNearestDFEnemies]) == false then
                                        for iEnemy, oEnemy in tAdjLZTeamData[M28Map.reftoNearestDFEnemies] do
                                            if not(oEnemy.Dead) and oEnemy[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == iACULandZone and M28Utilities.GetDistanceBetweenPositions(oEnemy:GetPosition(), oACU:GetPosition()) - (oEnemy[M28UnitInfo.refiDFRange] or 0) <= 60 then
                                                table.insert(toNearbyEnemies, oEnemy)
                                            end
                                        end
                                    end
                                end
                            end
                            if M28Utilities.IsTableEmpty(toNearbyEnemies) == false then
                                local iEnemyNearbyThreat = M28UnitInfo.GetCombatThreatRating(toNearbyEnemies, true)
                                if iEnemyNearbyThreat > iEnemyTotalThreat then
                                    if bDebugMessages == true then LOG(sFunctionRef..': Going on our memory the enemy has a larger threat than getunitsaroundpoint would indicate, iEnemyTotalThreat before update='..iEnemyTotalThreat..'; iEnemyNearbyThreat='..iEnemyNearbyThreat) end
                                    iEnemyTotalThreat = iEnemyNearbyThreat
                                end
                            end
                            if iFriendlyTankThreat > iEnemyTotalThreat then
                                --Suicide all the tanks into the ACU
                                if bDebugMessages == true then LOG(sFunctionRef..': Will suicide tanks into enemy ACU') end
                                AssignACUAttackGridSlot(tNearbyFriendlyTanks, oACU)
                                for iUnit, oUnit in tNearbyFriendlyTanks do
                                    if not(oUnit[M28UnitInfo.refbSpecialMicroActive]) then
                                        ForkThread(MoveLandUnitNearACU, oUnit, oACU)
                                        if bDebugMessages == true then LOG(sFunctionRef..': Will send unit '..oUnit.UnitId..M28UnitInfo.GetUnitLifetimeCount(oUnit)..' to suicide into enemy ACU') end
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
