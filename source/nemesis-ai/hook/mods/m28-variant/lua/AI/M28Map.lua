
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

-- The pathing override can be recorded at the moving unit instead of
-- its last sighting. Resolve only the missing contact, without caching
-- a guess on the shared grid or changing another observer's result.
do
    local lookup = GetPathingOverridePlateauAndLandZone
    local map = getfenv(1)
    local owner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner

    local function contactZone(point, unit)
        local observer
        -- Each team records its own position vector. Equality by coordinates
        -- would conflate teams that saw a unit in the same place.
        for team, position in unit[M28UnitInfo.reftLastKnownPositionByTeam] or {} do
            if position == point then
                if observer then return end
                observer = team
            end
        end
        if not observer or not owner(observer, M28Team, map, M28Overseer)
            or not EntityCategoryContains(categories.LAND, unit.UnitId)
            or point[2] <= iMapWaterHeight or GetTerrainHeight(point[1], point[3]) <= iMapWaterHeight then return end
        local hover = NavUtils.GetLabel(refPathingTypeHover, point)
        local region = (hover or 0) > 0 and tAllPlateaus[hover]
        local zones = region and region[subrefPlateauLandZones]
        if not zones or (NavUtils.GetLabel(refPathingTypeLand, point) or 0) <= 0 then return end
        local best, span
        for id, data in zones do
            local mid = data[subrefMidpoint]
            if id > 0 and mid then
                local d = VDist2(point[1], point[3], mid[1], mid[3])
                if (not best or d < span or (d == span and id < best))
                    and NavUtils.CanPathTo(refPathingTypeLand, point, mid) then
                    best, span = id, d
                end
            end
        end
        if best then return hover, best end
    end

    GetPathingOverridePlateauAndLandZone = function(point, strict, unit)
        local plateau, zone = lookup(point, strict, unit)
        if not zone and strict and unit then
            local alt, reachable = contactZone(point, unit)
            if reachable then return alt, reachable end
        end
        return plateau, zone
    end
end
