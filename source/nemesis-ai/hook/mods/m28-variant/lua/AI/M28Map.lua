
do
    local LandOwner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    -- A commander and its last factory can die in the same beat. The
    -- active count updates after the last brain becomes unavailable.
    -- Drop this stale base relocation, leaving death processing intact.
    local relocate = ConsiderUpdatingPlayerStartPositionForDestroyedFactory
    ConsiderUpdatingPlayerStartPositionForDestroyedFactory = function(team, factory, victim)
        local data = M28Team.tTeamData[team]
        if not data or not victim then return end
        local first = M28Team.GetFirstActiveM28Brain(team)
        if victim.NemesisAI or (first and first.NemesisAI) then
            if victim.M28IsDefeated or not first or not factory[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam] then return end
            for i = 1, M28Team.iTotalTeamCount do
                local other = M28Team.tTeamData[i]
                if not other or ((other[M28Team.subrefiActiveM28BrainCount] or 0) > 0
                    and not M28Team.GetFirstActiveM28Brain(i)) then return end
            end
        end
        return relocate(team, factory, victim)
    end

    -- A simultaneous commander loss can leave the team count one update
    -- behind the list of surviving bases. With no allied brain the water
    -- zone refresh cannot select a primary enemy. Keep initial setup intact.
    local refreshWater = RecordClosestAllyAndEnemyBaseForEachWaterZone
    RecordClosestAllyAndEnemyBaseForEachWaterZone = function(team, refresh, nearestOnly)
        if refresh then
            local data = M28Team.tTeamData[team]
            local friends = data and data[M28Team.subreftoFriendlyHumanAndAIBrains]
            if not friends then return end
            for _, brain in friends do
                if not brain.M28IsDefeated then return refreshWater(team, refresh, nearestOnly) end
            end
            return
        end
        return refreshWater(team, refresh, nearestOnly)
    end
end
