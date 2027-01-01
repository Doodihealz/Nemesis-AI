-- Rank ordinary construction by the bonuses actually defined by the
-- loaded ruleset. The engine still decides fit, path, safety and orders.
do
    local LandOwner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    local families
    local cache = {}

    -- These are preferences, not buff amounts. Read the latter from the
    -- provider family and the recipient's SIZE tag, not its footprint.
    local function Benefits(family, id)
        if not family or not Buffs then return 0 end
        if not cache[family] then cache[family] = {} end
        local saved = cache[family]
        if saved[id] then return saved[id] end
        families = families or import('/lua/sim/adjacencybuffs.lua')
        local bp = __blueprints[id]
        local eco = bp.Economy or {}
        local builder = (eco.BuildableCategory and eco.BuildableCategory[1]) or EntityCategoryContains(categories.SILO,id)
        local factory = EntityCategoryContains(categories.FACTORY + categories.SILO,id)
        local artillery = EntityCategoryContains(categories.ARTILLERY,id)
        local weapons, charged = bp.Weapon, false
        for _, w in weapons or {} do
            if (w.EnergyRequired or 0) > 0 then charged = true break end
        end
        local score = 0
        for _, name in families[family] or {} do
            local buff = Buffs[name]
            local _, _, n = string.find(name,'Size(%d+)$')
            local size = n and categories['SIZE' .. n]
            if size and buff and EntityCategoryContains(size,id) then
                for effect, mod in buff.Affects or {} do
                    local add = mod.Add or 0
                    if effect == 'RateOfFire' and weapons and weapons[1] and (n ~= '4' or artillery) then
                        score = score - add * (artillery and 8 or 1)
                    elseif effect == 'EnergyWeapon' and charged then
                        score = score - add
                    elseif effect == 'MassActive' and builder then
                        score = score - add * (factory and 3 or 0.4)
                    elseif effect == 'EnergyActive' and builder then
                        score = score - add * (factory and 1.5 or 0.2)
                    elseif effect == 'EnergyMaintenance' and (eco.MaintenanceConsumptionPerSecondEnergy or 0) > 0 then
                        score = score - add * math.min(2, eco.MaintenanceConsumptionPerSecondEnergy / 100)
                    elseif effect == 'MassProduction' then
                        score = score + add * (eco.ProductionPerSecondMass or 0) / 6
                    elseif effect == 'EnergyProduction' then
                        score = score + add * (eco.ProductionPerSecondEnergy or 0) / 500
                    end
                end
            end
        end
        saved[id] = score
        return score
    end

    local function SafeCore(brain, data, state)
        return data and state and (brain.NemesisScreenUntil or 0) <= GetGameTimeSeconds()
            and state[M28Map.subrefLZbCoreBase] and not data[M28Map.subrefbPacifistArea]
            and not state[M28Map.subrefLZbSharedHumanBase] and not state[M28Map.subrefbEnemiesInThisOrAdjacentLZ]
            and not state[M28Map.subrefbDangerousEnemiesInThisLZ] and not state[M28Map.subrefbLZWantsDFSupport]
            and (state[M28Map.refiEnemyAirToGroundThreat] or 0) <= 0
            and M28Utilities.IsTableEmpty(state[M28Map.subreftoAllNearbyEnemyT2ArtiUnits])
            and not M28Utilities.bLoudModActive and not M28Utilities.bQuietModActive
            and LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) == brain
    end

    local function Enabled(brain)
        return brain and brain.NemesisAI and not brain.NemesisFallback and not brain.Human
            and not brain.NemesisSeaUntil and GetGameTimeSeconds() >= 600
    end

    -- Keep target-specific shields, roll-off lanes, mass caps, upgrades,
    -- commander openings and existing strategic templates under native control.
    local locate = GetBlueprintAndLocationToBuild
    GetBlueprintAndLocationToBuild = function(brain, unit, action, category, radius, adjacency,
            origin, queued, neighbour, buildable, cheapest, zone, state, nested, blueprint)
        if not adjacency and not nested and not origin and not neighbour and not blueprint and unit
            and (action == refActionBuildSecondLandFactory or action == refActionBuildTML or action == refActionBuildEnergyStorage)
            and Enabled(brain) and (M28Orders.bDontConsiderCombinedArmy or unit.M28Active)
            and SafeCore(brain, zone, state) then
            adjacency = M28UnitInfo.refCategoryT3Power + M28UnitInfo.refCategoryT2Power
        end
        return locate(brain,unit,action,category,radius,adjacency,origin,queued,neighbour,
            buildable,cheapest,zone,state,nested,blueprint)
    end

    local function NeighbourTypes(id)
        if EntityCategoryContains(M28UnitInfo.refCategoryPower,id) then
            return categories.STRUCTURE * (categories.FACTORY + categories.SILO + categories.ARTILLERY
                + categories.SHIELD + categories.RADAR + categories.MASSFABRICATION + categories.OPTICS)
        elseif EntityCategoryContains(M28UnitInfo.refCategoryLandFactory + M28UnitInfo.refCategoryAirFactory
                + categories.SILO + M28UnitInfo.refCategoryMassFab * categories.TECH3,id) then
            return M28UnitInfo.refCategoryPower + M28UnitInfo.refCategoryHydro + M28UnitInfo.refCategoryMassFab
                + M28UnitInfo.refCategoryT1Mex
        elseif EntityCategoryContains(categories.RADAR + categories.OPTICS + M28UnitInfo.refCategoryEnergyStorage
                + M28UnitInfo.refCategoryFixedT3Arti,id) then
            return M28UnitInfo.refCategoryPower + M28UnitInfo.refCategoryHydro
        end
    end

    local function Useful(brain, id, near)
        if not M28UnitInfo.IsUnitValid(near) or near:GetAIBrain() ~= brain or near:GetFractionComplete() < 1
            or near:IsUnitState('Upgrading') or near:IsPaused() then return 0 end
        if EntityCategoryContains(categories.ARTILLERY,near.UnitId) then
            local w = near:GetWeaponByLabel('MainGun')
            if w and (w.AdjRoFMod or 1) <= 0.701 then return 0 end
        end
        local incoming = near.ConsumptionActive and Benefits(near:GetBlueprint().Adjacency,id) or 0
        return incoming + Benefits(__blueprints[id].Adjacency,near.UnitId)
    end

    -- Compare only the two leading neighbours. Give sites touching both
    -- priority if the second bonus does not require walking farther.
    local function SharedFace(valid, origin, half, neighbour, distance)
        if not neighbour or not valid[2] then return valid end
        local physics = neighbour:GetBlueprint().Physics
        if not physics or not physics.SkirtSizeX or not physics.SkirtSizeZ then return valid end
        local q = neighbour:GetPosition()
        local width, depth = half + physics.SkirtSizeX * 0.5, half + physics.SkirtSizeZ * 0.5
        local shared, closest = {}, 100000
        for _, p in valid do closest = math.min(closest, distance(origin,p)) end
        for _, p in valid do
            local dx, dz = math.abs(p[1]-q[1]), math.abs(p[3]-q[3])
            if distance(origin,p) <= closest + 0.25 and ((dx == width and dz < depth) or (dz == depth and dx < width)) then
                table.insert(shared,p)
            end
        end
        return shared[1] and shared or valid
    end

    local native = GetPotentialAdjacencyLocations
    GetPotentialAdjacencyLocations = function(brain, id, origin, radius, category, explicit, first)
        if category and not explicit and not first and id and origin and radius and radius > 0 and Enabled(brain) then
            local distance = M28Utilities.GetDistanceBetweenPositions
            local types = NeighbourTypes(id)
            if types then
                local data, state = M28Map.GetLandOrWaterZoneData(origin,true,brain.M28Team)
                if SafeCore(brain,data,state) then
                    local best, backup, top, second = nil, nil, 0, 0
                    local bound = math.min(radius, 22)
                    for _, near in brain:GetUnitsAroundPoint(types,origin,bound,'Ally') do
                        local value = Useful(brain,id,near)
                        if value > 0 then
                            local pos = near:GetPosition()
                            local _, cell = M28Map.GetLandOrWaterZoneData(pos,true,brain.M28Team)
                            if cell == state then
                                value = value / (1 + distance(origin,pos) / 20)
                                if value > top then
                                    second, backup, top, best = top, best, value, near
                                elseif value > second then second, backup = value, near end
                            end
                        end
                    end
                    -- Native explicit-anchor search still respects the queued
                    -- buildings, blacklists and reserved template sides.
                    if best then
                        local half = M28UnitInfo.GetBuildingSize(id) * 0.5
                        for _, anchor in {best, backup} do
                            local sites = native(brain,id,origin,radius,nil,anchor,false)
                            -- Spend a T1 mex face on a factory only if there
                            -- is no upgraded extractor there to cap instead.
                            local protect = not EntityCategoryContains(M28UnitInfo.refCategoryT1Mex,anchor.UnitId)
                            local valid = {}
                            local factories = brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryLandFactory,anchor:GetPosition(),25,'Ally')
                            for _, p in sites do
                                -- Native anchor geometry can extend beyond this
                                -- request's bound; reject it before mapping the zone.
                                local cell
                                if distance(origin,p) <= bound then
                                    local _, site = M28Map.GetLandOrWaterZoneData(p,true,brain.M28Team)
                                    cell = site
                                end
                                if cell == state
                                    and not IsBuildLocationBlockedByResources(data,half,p,protect)
                                    and not M28Conditions.IsTargetNearActiveNukeTarget(p,brain.M28Team,65) then
                                    local clear = true
                                    for _, fac in factories do
                                        local exit = fac.RollOffPoint
                                        if exit and exit[1] and exit[3] and distance(exit,p) < half + 2.5 then clear = false break end
                                    end
                                    if clear then table.insert(valid,p) end
                                end
                            end
                            if valid[1] then
                                if anchor == best then return SharedFace(valid,origin,half,backup,distance) end
                                return valid
                            end
                        end
                    end
                end
            end
        end
        return native(brain,id,origin,radius,category,explicit,first)
    end
end
