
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

-- A cached segment can outlive its plateau or predate team setup.
-- Never create partial zone tables to satisfy a delayed callback.
function NemesisZoneTeam(team, plateau, zone)
    if not team or not plateau or not zone then return end
    local region, cells, teams
    if plateau == 0 then
        local pond = tiPondByWaterZone and tiPondByWaterZone[zone]
        region = pond and tPondDetails and tPondDetails[pond]
        cells = region and region[subrefPondWaterZones]
        teams = cells and cells[zone] and cells[zone][subrefWZTeamData]
    else
        region = tAllPlateaus and tAllPlateaus[plateau]
        cells = region and region[subrefPlateauLandZones]
        teams = cells and cells[zone] and cells[zone][subrefLZTeamData]
    end
    return teams and teams[team]
end

-- Structure bookkeeping uses exact land cells, with a water fallback
-- for submerged extractors. A nearest-zone lookup can select a neighbor.
function NemesisStructureZoneReady(unit, allowWater)
    if not M28UnitInfo.IsUnitValid(unit) or IsDestroyed(unit) then return false end
    local brain = unit:GetAIBrain()
    if not brain.NemesisAI then return true end
    if brain.M28IsDefeated then return false end
    local pos = unit:GetPosition()
    local plateau, zone = GetPlateauAndLandZoneReferenceFromPosition(pos)
    if (zone or 0) > 0 then return NemesisZoneTeam(brain.M28Team,plateau,zone) end
    if allowWater then return NemesisZoneTeam(brain.M28Team,0,GetWaterZoneFromPosition(pos)) end
    return false
end
