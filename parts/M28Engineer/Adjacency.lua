-- Rank ordinary construction by the bonuses actually defined by the
-- loaded ruleset. The engine still decides fit, path, safety and orders.
do
    local LandOwner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    local BuildReach = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').BuildReach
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

    -- Preserve the centre of both possible roll-off lanes, even before the
    -- rally point settles, as well as the factory's current exit.
    local function ClearPowerPad(p, half, factories, state)
        local x, z = p[1], p[3]
        for _, factory in factories do
            local f = factory:GetPosition()
            if math.abs(x-f[1]) <= 6+half and math.abs(z-f[3]) < 1.5+half then return false end
            local exit = factory.RollOffPoint
            if exit and exit[1] and exit[3] and M28Utilities.GetDistanceBetweenPositions(exit,p) < 3.5+half then return false end
        end
        -- In CPU performance mode CanBuildAtLocation only checks the engine
        -- footprint. Check live reservations before several workers commit.
        for _, order in state[M28Map.subrefQueuedBuildings] or {} do
            local q, other = order[M28Map.subrefBuildingLocation], order[M28Map.subrefBuildingID]
            if q and other and M28UnitInfo.IsUnitValid(order[M28Map.subrefPrimaryBuilder]) then
                local gap = half + M28UnitInfo.GetBuildingSize(other)*0.5
                if math.abs(q[1]-x) < gap and math.abs(q[3]-z) < gap then return false end
            end
        end
        return true
    end

    -- Enumerate full shared edges on the actual build grid. Keep the paths
    -- short enough that expansion workers don't march back to the main base.
    local function PowerSite(brain, builder, id, half, reach)
        local team, origin = brain.M28Team, builder:GetPosition()
        local distance = M28Utilities.GetDistanceBetweenPositions
        local home = M28Map.GetPlayerStartPosition(brain)
        local core = home and distance(home,origin) <= 80
        local limit = half > 1 and 64 or (core and 48 or 42)
        local close = core and brain.NemesisCloseFront and GetGameTimeSeconds() >= 100
        local goal = close and brain.NemesisPass and brain.NemesisPass.goal
        if close and not goal then
            local _, intel = M28Map.GetLandOrWaterZoneData(home,true,team)
            goal = intel and intel[M28Map.reftClosestEnemyBase]
        end
        local family = __blueprints[id].Adjacency
        local production = M28UnitInfo.refCategoryAirFactory + M28UnitInfo.refCategoryLandFactory
        local anchors = production + M28UnitInfo.refCategoryMex + M28UnitInfo.refCategoryEnergyStorage
            + M28UnitInfo.refCategoryMassFab + categories.STRUCTURE * (categories.SILO + categories.SHIELD
            + categories.ARTILLERY * categories.TECH2 + categories.RADAR + categories.OPTICS)
        local candidates, factories = {}, {}
        local function offer(x,z,penalty,mex)
            local d = distance(origin,{x,0,z})
            if d > limit then return end
            if goal and (distance(home,{x,0,z}) > 43 or (x-home[1])*(goal[1]-home[1])
                + (z-home[3])*(goal[3]-home[3]) > 12*distance(home,goal)) then return end
            local score = math.max(0,d-reach) + d*0.12 + penalty
            table.insert(candidates,{x,z,score,mex})
        end
        for _, u in brain:GetUnitsAroundPoint(anchors,origin,limit+10,'Ally') do
            if not M28UnitInfo.IsUnitValid(u) then continue end
            local kind = u.UnitId
            if EntityCategoryContains(M28UnitInfo.refCategoryLandFactory,kind) then table.insert(factories,u) end
            if u:GetAIBrain() ~= brain or u:GetFractionComplete() < 1 then continue end
            -- Standard factories keep their footprint through an upgrade.
            -- For long T2 builds these are safer than surplus T1 factories.
            local upgrading = u:IsUnitState('Upgrading')
            if upgrading and (half == 1 or not EntityCategoryContains(production,kind)) then continue end
            local shape = u:GetBlueprint().Physics or {}
            local w, h = shape.SkirtSizeX, shape.SkirtSizeZ
            if not w or not h or math.mod(w,2) ~= 0 or math.mod(h,2) ~= 0 then continue end
            local value = Benefits(family,kind)
            if u.ConsumptionActive then value = value + Benefits(u:GetBlueprint().Adjacency,id) end
            if value <= 0 then continue end
            local p = u:GetPosition()
            -- Prefer production. A local mex with a real maintenance discount
            -- can still be better than crossing the base for a factory.
            local mex = EntityCategoryContains(M28UnitInfo.refCategoryMex,kind)
            -- Avoid covering a mex storage ring with a 6x6 generator.
            -- T1 radar is often reclaimed during a long T2 power build.
            if half > 1 and (mex or EntityCategoryContains(categories.RADAR * categories.TECH1,kind)) then continue end
            local penalty = half > 1 and 24 or 9
            if mex then
                -- Retain space for mass storage. Prefer fresh extractors over
                -- wrapping several generators around the same extractor.
                penalty = 17
                for _, near in u.AdjacentUnits or {} do
                    if M28UnitInfo.IsUnitValid(near) then penalty = penalty + 12 end
                end
            end
            if EntityCategoryContains(production,kind) then
                -- Expansion land factories can disappear during the long T2
                -- build. Prefer an air factory or an established higher tier.
                local transient = half > 1 and not upgrading and EntityCategoryContains(M28UnitInfo.refCategoryLandFactory * categories.TECH1,kind)
                penalty = transient and 32 or 0
            end
            penalty = penalty - value
            local dx, dz = w/2+half, h/2+half
            local zSpan, xSpan = math.abs(h/2-half), math.abs(w/2-half)
            -- A 6x6 skirt also fits centred on an 8x8 edge.
            local step = half > 1 and 1 or 2
            for side=-1,1,2 do
                for offset=-zSpan,zSpan,step do offer(p[1]+side*dx,p[3]+offset,penalty,mex) end
                for offset=-xSpan,xSpan,step do offer(p[1]+offset,p[3]+side*dz,penalty,mex) end
            end
        end
        -- A total ordering makes equal-distance placements deterministic.
        table.sort(candidates,function(a,b)
            if a[3] ~= b[3] then return a[3] < b[3] end
            if a[1] ~= b[1] then return a[1] < b[1] end
            return a[2] < b[2]
        end)
        for _, option in candidates do
            local x,z = option[1],option[2]
            local p = {x,GetSurfaceHeight(x,z),z}
            if not M28Conditions.IsLocationInPlayableArea(p) or not brain:CanBuildStructureAt(id,p) then continue end
            local pl,cell = M28Map.GetPlateauAndLandZoneReferenceFromPosition(p)
            if not pl or pl <= 0 or not cell or cell <= 0 then continue end
            local area,state = M28Map.GetLandOrWaterZoneData(p,true,team)
            if not area or not state or area[M28Map.subrefbPacifistArea] or state[M28Map.subrefLZbSharedHumanBase]
                or state[M28Map.subrefbDangerousEnemiesInThisLZ]
                or (state[M28Map.subrefbEnemiesInThisOrAdjacentLZ] and distance(origin,p) > reach)
                or not ClearPowerPad(p,half,factories,state)
                or IsBuildLocationBlockedByResources(area,half,p,not option[4])
                or M28Conditions.IsTargetNearActiveNukeTarget(p,team,65)
                or not CanBuildAtLocation(brain,id,p,pl,cell,nil,false,true,true,true,false)
                or M28Conditions.AreMobileLandUnitsInRect(Rect(x-half-0.3,z-half-0.3,x+half+0.3,z+half+0.3)) then continue end
            if distance(origin,p) <= reach or builder:CanPathTo(p) then return p end
        end
    end

    -- Resolve once before approach, queue and assist orders share the site.
    -- An unavailable pad leaves the job open for another builder or review.
    local function PlacePower(brain, builder, id, point)
        local bp = __blueprints[id]
        local half = bp.Physics and (bp.Physics.SkirtSizeX or 0) / 2
        if (bp.Adjacency ~= 'T1PowerGeneratorAdjacencyBuffs' and bp.Adjacency ~= 'T2PowerGeneratorAdjacencyBuffs')
            or (half ~= 1 and half ~= 3) or bp.Physics.SkirtSizeZ ~= half*2
            or brain.NemesisPersonality ~= 'nemesisai' or brain.Human or brain.NemesisFallback
            or M28Utilities.bLoudModActive or M28Utilities.bQuietModActive
            or not M28UnitInfo.IsUnitValid(builder) or builder:GetAIBrain() ~= brain
            or not (M28Orders.bDontConsiderCombinedArmy or builder.M28Active)
            or LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) ~= brain then return id,point end
        local reach = BuildReach(builder,id)
        if not reach then return id,point end
        local pad = PowerSite(brain,builder,id,half,reach)
        if pad then return id,pad end
        -- A remote expansion worker may have no consumers in its sector.
        -- Only use the existing emergency site during a real base blackout.
        if brain:GetEconomyStored('ENERGY') <= 5 and brain:GetEconomyTrend('ENERGY') <= 0 then
            local home = M28Map.GetPlayerStartPosition(brain)
            if home and M28Utilities.GetDistanceBetweenPositions(home,point) <= 42 then return id,point end
        end
        return nil,nil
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

    -- Keep explicit sites, templates and recursive searches under native control.
    local locate = GetBlueprintAndLocationToBuild
    GetBlueprintAndLocationToBuild = function(brain, unit, action, category, radius, adjacency,
            origin, queued, neighbour, buildable, cheapest, zone, state, nested, blueprint)
        if not adjacency and not nested and not origin and not neighbour and not blueprint and unit
            and (action == refActionBuildSecondLandFactory or action == refActionBuildTML or action == refActionBuildEnergyStorage)
            and Enabled(brain) and (M28Orders.bDontConsiderCombinedArmy or unit.M28Active)
            and SafeCore(brain, zone, state) then
            adjacency = M28UnitInfo.refCategoryT3Power + M28UnitInfo.refCategoryT2Power
        end
        local id,point = locate(brain,unit,action,category,radius,adjacency,origin,queued,neighbour,
            buildable,cheapest,zone,state,nested,blueprint)
        if id and point and not nested and not origin and not neighbour and not queued and not blueprint and unit and brain.NemesisAI
            and (action == refActionBuildPower or action == refActionBuildSecondPower or action == refActionBuildThirdPower
                or (not action and EntityCategoryContains(categories.COMMAND,unit.UnitId)))
            and EntityCategoryContains(M28UnitInfo.refCategoryT1Power + M28UnitInfo.refCategoryT2Power,id) then
            return PlacePower(brain,unit,id,point)
        end
        return id,point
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
