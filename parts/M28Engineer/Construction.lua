
-- Nemesis strategy, shared by standalone and mixed skirmishes.
do
    local LandOwner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    -- Match FA-Remaster InBuildRange (src/sim/build.cpp). A nil approach
    -- leaves the tracked build order, site reservation and engine fit checks
    -- intact. Keep deliberate staging moves and requested offsets.
    local BuildReach = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').BuildReach
    local approach = GetLocationToMoveForConstruction
    GetLocationToMoveForConstruction = function(builder, site, id, offset, force)
        if id and not force and (offset or 0) == 0 and (M28Orders.bDontConsiderCombinedArmy or builder.M28Active) then
            local brain = builder:GetAIBrain()
            if brain and brain.NemesisAI and not builder:IsUnitState('Moving')
                and (brain.NemesisCloseFront == nil or GetGameTimeSeconds() >= 150)
                and LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) then
                local reach = BuildReach(builder,id)
                if reach then
                    local pos = builder:GetPosition()
                    local dx, dz = pos[1]-site[1], pos[3]-site[3]
                    if dx*dx + dz*dz <= reach*reach then return end
                end
            end
        end
        return approach(builder, site, id, offset, force)
    end

    local storage = GetBPToAssignToMassStorage
    GetBPToAssignToMassStorage = function(plateau, zone, team, data, state, core, lowMass, needPower)
        local bp = storage(plateau, zone, team, data, state, core, lowMass, needPower)
        if bp > 0 or plateau == 0 or not core or M28Building.iLowestMassStorageTechAvailable ~= 1 then return bp end
        local mex = state[M28Map.subrefMexCountByTech]
        -- Close the mixed T1/T2 gap. The normal placement code still chooses
        -- the upgraded extractor, checks adjacency and reserves each slot.
        if mex[2] < 1 or mex[2] >= 4 or mex[1] == 0 or mex[3] > 0
            or not state[M28Map.subrefLZbCoreBase] or state[M28Map.subrefbDangerousEnemiesInThisLZ]
            or state[M28Map.subrefbLZWantsDFSupport] or state[M28Map.refiEnemyAirToGroundThreat] ~= 0
            or M28Utilities.IsTableEmpty(data[M28Map.subrefLZOrWZMassStorageLocationsAvailable]) then return bp end
        local economy = M28Team.tTeamData[team]
        local reserve = economy[M28Team.subrefiTeamMassStored]
        if (needPower and economy[M28Team.subrefiTeamNetEnergy] < 0)
            or reserve < 180 or ((lowMass or economy[M28Team.subrefiTeamNetMass] < 0) and reserve < 400)
            or not LandOwner(team, M28Team, M28Map, M28Overseer) then return bp end
        return 5
    end

    -- Raise the total, not the per-engineer budget. The normal allocator
    -- subtracts engineers already working and validates buildable locations.
    local assign = ConsiderActionToAssign
    -- Spend a small reserve once per base update. Limit emergency placement
    -- to the actual start zone. Leave the expansion engineers in the field.
    local cover = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').FighterCover
    local function GuardHome(priority, data, state, team, plateau, zone, available, assigned)
        local now = GetGameTimeSeconds()
        if now < 120 or now > 780 or now < (state.NemesisWatchAir or 0)
            or state[M28Map.subrefLZbSharedHumanBase] or data[M28Map.subrefbPacifistArea] then return end
        local brain = LandOwner(team,M28Team,M28Map,M28Overseer)
        local plan = cover(brain,M28Team,M28Map,M28Overseer,M28UnitInfo,M28Utilities)
        if not plan or not plan.risk or not plan.acu then return end
        state.NemesisWatchAir = now + 5
        local home = M28Map.GetPlayerStartPosition(brain)
        if M28Map.GetLandOrWaterZoneData(home) ~= data or not available[1][1]
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) < 1
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) < 3
            or brain:GetEconomyStored('ENERGY') < 250 or brain:GetEconomyStored('MASS') < 65 then return end
        local air = brain:GetCurrentUnits(M28UnitInfo.refCategoryAirFactory)
        local guns = brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryStructureAA,home,38,'Ally')
        local action
        if now >= 145 and not guns[1] then
            action = refActionBuildAA
        elseif air == 0 and now >= 130 then
            action = refActionBuildAirFactory
        elseif now >= 210 and not guns[2] then
            action = refActionBuildAA
        elseif air < 2 and now >= 270 and brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) >= 6
            and brain:GetEconomyStored('MASS') >= 225 and brain:GetEconomyStoredRatio('ENERGY') >= 0.5 then
            action = refActionBuildAirFactory
        elseif (plan.alert or plan.outnumbered and now >= 255) and not guns[3] then
            action = refActionBuildAA
        end
        if action then
            assign(action,1,10,nil,true,false,priority,data,state,team,plateau,zone,available,assigned,false)
        end
    end

    local function Opening(action, priority, data, state, team, plateau, zone, available, assigned)
        local now = GetGameTimeSeconds()
        if now < 25 or state.NemesisBudgetTime == now then return end
        local owner = ArmyBrains[state[M28Map.reftiClosestFriendlyM28BrainIndex]]
        if not owner or not owner.NemesisAI or owner.M28Team ~= team then return end
        state.NemesisBudgetTime = now
        if not LandOwner(team, M28Team, M28Map, M28Overseer) then return end
        local base = M28Map.GetPlayerStartPosition(owner)
        local midpoint = data[M28Map.subrefMidpoint]
        if not base or M28Utilities.GetDistanceBetweenPositions(base, midpoint) > 25 then return end
        local eco = M28Team.tTeamData[team]
        local pass=owner.NemesisPass and owner.NemesisCloseFront and owner.NemesisSeeker and not owner.Human
            and not owner.M28Easy and not owner.NemesisFallback and not M28Map.bIsCampaignMap
            and not M28Overseer.bNoRushActive and not M28Overseer.bPacifistModeActive
        if now >= (pass and 134 or 210) and M28Building.iLowestEnergyStorageTechAvailable == 1
            and not state[M28Map.subrefbDangerousEnemiesInThisLZ] and (pass or not state[M28Map.subrefbLZWantsDFSupport])
            and eco[M28Team.subrefiLowestEnergyStorageCount] == 0 and (pass or eco[M28Team.subrefiTeamNetEnergy] > 0)
            and owner:GetEconomyStoredRatio('ENERGY') > (pass and 0.21 or 0.90) and owner:GetEconomyStored('MASS') >= (pass and 175 or 350)
            and owner:GetCurrentUnits(M28UnitInfo.refCategoryEnergyStorage) == 0
            and owner:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) >= (pass and 1 or 2)
            and not M28Utilities.bLoudModActive and not M28Utilities.bQuietModActive then
            -- A single buffer enables earlier overcharge. Never chase a
            -- full bank by spamming storage or spend the last mass on it.
            assign(refActionBuildEnergyStorage, 1, 5, nil, false, false, priority,
                data, state, team, plateau, zone, available, assigned, false)
        end
    end
    -- Shield only an asset worth protecting. A transient army, isolated
    -- radar, another shield or a pile of storage is not an anchor.
    local critical = M28UnitInfo.refCategoryGameEnder + M28UnitInfo.refCategorySML
        + M28UnitInfo.refCategorySMD + M28UnitInfo.refCategoryFixedT3Arti
    local valuable = critical + M28UnitInfo.refCategoryT2Mex + M28UnitInfo.refCategoryT3Mex
        + (M28UnitInfo.refCategoryPower + M28UnitInfo.refCategoryFactory) * (categories.TECH2 + categories.TECH3)
        + M28UnitInfo.refCategoryMassFab * categories.TECH3
    local function WorthShielding(target, second)
        if not target or not target.UnitId or not M28UnitInfo.IsUnitValid(target)
            or not EntityCategoryContains(categories.STRUCTURE, target.UnitId) then return false end
        if EntityCategoryContains(critical, target.UnitId) then return true end
        return not second and target:GetFractionComplete() >= 1 and EntityCategoryContains(valuable, target.UnitId)
    end

    -- A lost storage ring is evidence about one extractor. Keep the evidence
    -- in its team's land zone, never in the shared list of buildable sites.
    local upgradedMex = M28UnitInfo.refCategoryT2Mex + M28UnitInfo.refCategoryT3Mex
    local function key(p) return math.floor(p[1])*8192 + math.floor(p[3]) end
    local function adjacent(a,b)
        local x,z = math.abs(a[1]-b[1]),math.abs(a[3]-b[3])
        return (x < 0.2 and math.abs(z-2) < 0.2) or (z < 0.2 and math.abs(x-2) < 0.2)
    end

    function NemesisMexRaid(unit, storage)
        local brain = unit:GetAIBrain()
        if not brain or not brain.NemesisAI or brain.Human
            or not LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer) then return end
        local now, hit = GetGameTimeSeconds(), unit:GetPosition()
        local nearby = storage and brain:GetUnitsAroundPoint(upgradedMex,hit,2.4,'Ally') or {unit}
        for _,mex in nearby do
            if M28UnitInfo.IsUnitValid(mex) and mex:GetAIBrain() == brain and mex:GetFractionComplete() == 1 then
                local pos = mex:GetPosition()
                if (not storage or adjacent(hit,pos)) and GetTerrainHeight(pos[1],pos[3]) >= GetSurfaceHeight(pos[1],pos[3]) then
                    local _,state = M28Map.GetLandOrWaterZoneData(pos,true,brain.M28Team)
                    if state then
                        local raids = state.NemesisMexRaids or {}
                        local id = key(pos)
                        local r = raids[id] or {pos=pos}
                        -- Count a single bomb taking four storage units as one raid.
                        if not r.last or now > r.last+180 then r.count = 1
                        elseif now > r.last+15 then r.count = math.min(3,r.count+1) end
                        r.last,r.mex = now,mex
                        raids[id],state.NemesisMexRaids = r,raids
                    end
                end
            end
        end
    end

    local function inside(spec, center, point)
        local r = spec.ShieldSize * 0.5 - 0.25
        local x,z = center[1]-point[1],center[3]-point[3]
        local y = center[2] + (spec.ShieldVerticalOffset or 0) - point[2]
        return r > 0 and x*x + y*y + z*z <= r*r
    end

    -- An unfinished, switched-off or depleted dome still occupies its
    -- site. It prevents duplicates but cannot authorize exposed storage.
    local function coverage(brain, r, slot)
        local present = false
        for _,s in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryFixedShield,r.pos,35,'Ally') do
            if M28UnitInfo.IsUnitValid(s) then
                local def = s:GetBlueprint().Defense.Shield
                local at = s:GetPosition()
                if def and def.ShieldSize and inside(def,at,r.pos) then
                    present = true
                    if not slot then return s end
                    if s:GetFractionComplete() == 1 and s.MyShield and inside(def,at,slot)
                        and M28UnitInfo.GetCurrentAndMaximumShield(s,false) > 0 then return true,true end
                end
            end
        end
        return present,false
    end

    local function safeSlots(team,state,positions)
        if not state or not state.NemesisMexRaids or not positions then return positions end
        local brain = LandOwner(team,M28Team,M28Map,M28Overseer)
        if not brain then return positions end
        local safe = {}
        for _,slot in positions do
            local allow = true
            for _,r in state.NemesisMexRaids do
                if adjacent(slot,r.pos) then
                    local _,live = coverage(brain,r,slot)
                    if not live then allow=false break end
                end
            end
            if allow then table.insert(safe,slot) end
        end
        return safe
    end

    -- A down or unfinished generator can come back online. Count its
    -- planned sphere too, using the live size after a Cybran upgrade.
    local function domes(brain, target, radius)
        local result = {}
        for _,unit in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryFixedShield, target, radius, 'Ally') do
            if M28UnitInfo.IsUnitValid(unit) and not EntityCategoryContains(categories.AIRSTAGINGPLATFORM,unit.UnitId) then
                local spec = unit:GetBlueprint().Defense.Shield
                local live = unit.MyShield
                if spec and spec.ShieldSize and not (live and live.ShieldType == 'Personal') then
                    local p = unit:GetPosition()
                    local size = live and live.Size or spec.ShieldSize
                    local y = p[2] + (live and live.ShieldVerticalOffset or spec.ShieldVerticalOffset or 0)
                    result[table.getn(result)+1] = {p[1], y, p[3], size*0.5}
                end
            end
        end
        return result
    end

    -- The engine shares damage between intersecting spheres. Even a
    -- narrow intersection relays a full spill, so count links, not area.
    local function links(neighbours, point, height, radius)
        local count = 0
        for _,d in neighbours do
            local x,y,z = point[1]-d[1],height-d[2],point[3]-d[3]
            local reach = radius + d[4]
            if x*x + y*y + z*z < reach*reach then count = count + 1 end
        end
        return count
    end

    local function alreadyCovered(brain, target, second)
        local p = target:GetPosition()
        local wanted = second and 2 or 1
        for _,d in domes(brain,p,35) do
            local x,y,z = p[1]-d[1],p[2]-d[2],p[3]-d[3]
            local inset = d[4]-2
            if inset > 0 and x*x + y*y + z*z <= inset*inset then
                wanted = wanted-1
                if wanted == 0 then return true end
            end
        end
        return false
    end

    -- Use the regular first-shield task. Critical infrastructure keeps its
    -- priority, while an exposed mex needn't wait for the experimental era.
    local firstShield = GetBPMinTechAndUnitForFixedShields
    local t2Shield = {'ueb4202','uab4202','urb4202','xsb4202'}
    GetBPMinTechAndUnitForFixedShields = function(data,state,team,core,low,power,second,zone,plateau)
        local bp,tech,target = firstShield(data,state,team,core,low,power,second,zone,plateau)
        -- A covered high-value unit may keep winning the native ranking.
        -- Retry on a private list so the next exposed asset gets its turn.
        if bp > 0 and target and plateau ~= 0 then
            local owner = LandOwner(team,M28Team,M28Map,M28Overseer)
            if owner and (not WorthShielding(target,second) or alreadyCovered(owner,target,second)) then
                local open = {}
                local field = M28Map.reftoLZUnitWantingFixedShield
                for _,u in state[field] or {} do
                    if u ~= target and WorthShielding(u,second) and not alreadyCovered(owner,u,second) then
                        open[table.getn(open)+1] = u
                    end
                end
                if open[1] then
                    local view = setmetatable({[field]=open},{__index=state})
                    bp,tech,target = firstShield(data,view,team,core,low,power,second,zone,plateau)
                else
                    bp,target = 0,nil
                end
            end
        end
        local raids = state.NemesisMexRaids
        if not raids or second or plateau == 0 or (bp > 0 and WorthShielding(target,false))
            or not LandOwner(team,M28Team,M28Map,M28Overseer) then return bp,tech,target end
        local now,best = GetGameTimeSeconds(),nil
        local eco = M28Team.tTeamData[team]
        local active = false
        for id,r in raids do
            local mex = r.mex
            if not M28UnitInfo.IsUnitValid(mex) and now >= (r.check or 0) then
                -- During a T2 to T3 upgrade the old unit can disappear
                -- before its replacement is complete. Allow that handoff.
                local owner = M28Team.GetFirstActiveM28Brain(team)
                mex = owner:GetUnitsAroundPoint(upgradedMex,r.pos,0.8,'Ally')[1]
                r.mex,r.check = mex,now+5
            end
            if not M28UnitInfo.IsUnitValid(mex) or not mex:GetAIBrain().NemesisAI or mex:GetAIBrain().M28Team ~= team then
                r.lost = r.lost or now
                if now > r.lost+20 then raids[id]=nil else active=true end
            else
                active,r.lost = true,nil
                if mex:GetFractionComplete() == 1 and now >= (r.retry or 0)
                    and not state[M28Map.subrefLZbSharedHumanBase] and not state[M28Map.subrefbDangerousEnemiesInThisLZ]
                    and not eco[M28Team.subrefbTeamIsStallingEnergy] then
                    local brain = mex:GetAIBrain()
                    local spec = __blueprints[t2Shield[brain:GetFactionIndex()]]
                    if spec
                        and brain:GetEconomyStoredRatio('ENERGY') > 0.35
                        and brain:GetEconomyTrend('ENERGY')*10 >= (spec.Economy.MaintenanceConsumptionPerSecondEnergy or 0)
                        and (brain:GetEconomyStored('MASS') >= math.min(200,spec.Economy.BuildCostMass)
                            or (not low and brain:GetEconomyIncome('MASS') >= 1.4)) then
                        local generator = coverage(brain,r)
                        if generator then r.generator,r.retry = generator,now+15
                        elseif (mex[refiFailedShieldConstructionCount] or 0) >= 5 then r.retry = now+40
                        elseif not best or r.count > best.count or (r.count==best.count and r.last > best.last) then best=r end
                    end
                end
            end
        end
        if not active then state.NemesisMexRaids=nil end
        if best then return 10,2,best.mex end
        return bp,tech,target
    end

    -- Keep the native pick if spacing costs us another protected asset,
    -- the roll-off path, or the only usable pad. Special templates own
    -- their exact sites. The normal scorer breaks ties among better pads.
    local site = GetBestBuildLocationForTarget
    local function separate(builder, bp, target, options, limit, pos, shield, avoid)
        local brain = builder:GetAIBrain()
        local radius = shield.ShieldSize*0.5
        local offset = shield.ShieldVerticalOffset or 0
        local neighbours = domes(brain,target,limit+radius+35)
        local y = GetSurfaceHeight(pos[1],pos[3])
        local best = links(neighbours,pos,y+offset,radius)
        if best == 0 then return pos end
        local keep = {}
        for _,u in brain:GetUnitsAroundPoint(valuable, pos, radius, 'Ally') do
            if M28UnitInfo.IsUnitValid(u) and inside(shield,{pos[1],y,pos[3]},u:GetPosition()) then
                keep[table.getn(keep)+1] = u:GetPosition()
            end
        end
        local function covers(p)
            for _,asset in keep do
                if not inside(shield,p,asset) then return false end
            end
            return true
        end
        local function usable(p)
            local plateau,zone = M28Map.GetPlateauAndLandZoneReferenceFromPosition(p)
            return (plateau or 0)>0 and (zone or 0)>0
                and CanBuildAtLocation(brain,bp,p,plateau,zone,nil,false,true,true,true,false)
                and NavUtils.CanPathTo('Land',builder:GetPosition(),p)
        end
        local pads = {}
        for _,p in options do
            local x,z = p[1]-target[1],p[3]-target[3]
            local h = GetSurfaceHeight(p[1],p[3])
            local dy = h + offset - target[2]
            local count = links(neighbours,p,h+offset,radius)
            if (count < best or (count == best and pads[1])) and x*x+z*z <= limit*limit
                and x*x+z*z+dy*dy <= (radius-2.5)*(radius-2.5)
                and covers({p[1],h,p[3]}) and M28Conditions.IsLocationInPlayableArea(p)
                and brain:CanBuildStructureAt(bp,p)
                and usable(p) then
                if count < best then best,pads = count,{} end
                pads[table.getn(pads)+1] = p
            end
        end
        if pads[1] then
            return site(builder,bp,target,pads,limit,true,false,true,avoid) or pos
        end
        return pos
    end

    GetBestBuildLocationForTarget = function(builder, bp, target, options, radius, retry, exact, overlap, avoid)
        if target and bp and options and EntityCategoryContains(M28UnitInfo.refCategoryMassStorage,bp)
            and builder:GetAIBrain().NemesisAI then
            local team = builder:GetAIBrain().M28Team
            local _,state = M28Map.GetLandOrWaterZoneData(target,true,team)
            options = safeSlots(team,state,options)
            if not options[1] then return end
        end
        if not target or not bp or not EntityCategoryContains(M28UnitInfo.refCategoryFixedShield, bp)
            or not builder:GetAIBrain().NemesisAI
            or not LandOwner(builder:GetAIBrain().M28Team, M28Team, M28Map, M28Overseer) then
            return site(builder, bp, target, options, radius, retry, exact, overlap, avoid)
        end
        local shield = __blueprints[bp].Defense.Shield
        if not shield or not shield.ShieldSize then return end
        local r = shield.ShieldSize * 0.5 - 0.25
        local offset = shield.ShieldVerticalOffset or 0
        if r <= math.abs(offset) then return end
        local limit = math.sqrt(r*r - offset*offset)
        local _,state = M28Map.GetLandOrWaterZoneData(target,true,builder:GetAIBrain().M28Team)
        local raid = state and state.NemesisMexRaids and state.NemesisMexRaids[key(target)]
        if raid then
            -- Include all four storage centres within the dome.
            limit = limit - 2
            if limit <= 0 then return end
        end
        local pos = site(builder, bp, target, options, math.min(radius or limit, limit), retry, exact, overlap, avoid)
        if pos then
            local dx, dz = pos[1]-target[1], pos[3]-target[3]
            local dy = GetSurfaceHeight(pos[1],pos[3]) + offset - (target[2] or GetSurfaceHeight(target[1],target[3]))
            if dx*dx + dz*dz + dy*dy <= r*r then
                if exact or not options or not target[2] or builder:GetAIBrain().Human then return pos end
                return separate(builder,bp,target,options,math.min(radius or limit,limit),pos,shield,avoid)
            end
        end
    end

    local function EmergencyOnly(action, state)
        if not state[M28Map.subrefLZbCoreBase] and not state[M28Map.subrefWZbCoreBase]
            and (state[M28Map.subrefLZSValue] or 0) < 3000 then return false end
        if action == refActionBuildAA then
            local air = state[M28Map.refiEnemyAirToGroundThreat] or 0
            return air > math.max(0, state[M28Map.subrefLZOrWZThreatAllyGroundAA] or 0)
                and M28Utilities.IsTableEmpty(EntityCategoryFilterDown(M28UnitInfo.refCategoryStructureAA,
                    state[M28Map.subreftoLZOrWZAlliedUnits] or {}))
        end
        local direct = state[M28Map.subrefLZThreatEnemyMobileDFTotal] or 0
        return state[M28Map.subrefbDangerousEnemiesInThisLZ] and direct > (state[M28Map.subrefLZThreatAllyMobileDFTotal] or 0)
            and (state[M28Map.subrefLZThreatEnemyBestMobileIndirectRange] or 0) <= 0
            and M28Utilities.IsTableEmpty(state[M28Map.subrefLZThreatAllyStructureDFByRange])
            and M28Utilities.IsTableEmpty(EntityCategoryFilterDown(M28UnitInfo.refCategoryPD,
                state[M28Map.subreftoLZOrWZAlliedUnits] or {}))
    end
    -- Incoming records can outlive a reassignment. Check the actual trip
    -- and its current order before blocking a move in the other direction.
    local function Counterflow(state, team, plateau, zone, target)
        local incoming = state[M28Map.subrefTEngineersTravelingHere]
        if not incoming then return false end
        for _, u in incoming do
            if M28UnitInfo.IsUnitValid(u) and not u:IsUnitState('Attached') then
                local refs = u[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam]
                local from = refs and refs[team]
                local to = u[M28Land.reftiPlateauAndLZToMoveTo]
                local action = u[refiAssignedAction]
                local q = u[M28Orders.reftiLastOrders]
                local order = q and q[1] and q[1][M28Orders.subrefiOrderType]
                if from and from[1] == plateau and from[2] == target and to and to[1] == plateau and to[2] == zone
                    and ((action == refActionMoveToLandZone and order == M28Orders.refiOrderIssueMove)
                    or (action == refActionAttackMoveToLandZone and order == M28Orders.refiOrderIssueAggressiveMove))
                    and not u:IsIdleState() then return true end
            end
        end
        return false
    end

    -- Keep a worker out of the return trip only. Restore the original pool
    -- before the next request so local builds, reclaim and repairs can use it.
    local function transfer(action, tech, bp, extra, skipDemand, additive, priority,
            data, state, team, plateau, zone, available, assigned, water, faction, noAssist, spare)
        local now = GetGameTimeSeconds()
        local held, ready
        for level = tech, 3 do
            local pool = available[level]
            for i = (pool and table.getn(pool) or 0), 1, -1 do
                local last = pool[i].NemesisTrip
                if last and last.plateau == plateau and last.from == extra and now < last.expires then
                    held = held or {}
                    table.insert(held, {pool, i, table.remove(pool, i)})
                else
                    ready = true
                end
            end
        end
        if ready then
            local before = table.getn(assigned)
            assign(action, tech, bp, extra, skipDemand, additive, priority,
                data, state, team, plateau, zone, available, assigned, water, faction, noAssist, spare)
            for i = before + 1, table.getn(assigned) do
                local u = assigned[i]
                local to = u[M28Land.reftiPlateauAndLZToMoveTo]
                if u[refiAssignedAction] == action and to and to[1] == plateau and to[2] == extra then
                    u.NemesisTrip = {plateau = plateau, from = zone, expires = now + 90}
                end
            end
        end
        if held then
            for i = table.getn(held), 1, -1 do
                local pool, index, u = held[i][1], held[i][2], held[i][3]
                table.insert(pool, math.min(index, table.getn(pool) + 1), u)
            end
        end
    end

    local online = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').ParagonOnline
    -- At 140 build power this costs about 105 mass and 5605 energy per
    -- second. M28 income figures are per tick. Keep production running.
    local function CanStartYolona(brain, builder, state, team, skirt)
        if not brain.NemesisAI or brain.M28Team ~= team or brain:GetFactionIndex() ~= M28UnitInfo.refFactionSeraphim
            or not state[M28Map.subrefLZbCoreBase] or state[M28Map.subrefbDangerousEnemiesInThisLZ]
            or state[M28Map.subrefbLZWantsDFSupport] or (state[M28Map.refiEnemyAirToGroundThreat] or 0) > 0
            or M28Utilities.bLoudModActive or M28Utilities.bQuietModActive or not categories.xsb2401
            or (brain[M28Economy.refiGrossMassBaseIncome] or 0) < 30
            or (brain[M28Economy.refiGrossEnergyBaseIncome] or 0) < 1500
            or not LandOwner(team, M28Team, M28Map, M28Overseer) then return false end
        local eco = M28Team.tTeamData[team]
        if eco[M28Team.subrefbTeamIsStallingMass] or eco[M28Team.subrefbTeamIsStallingEnergy]
            or eco[M28Team.refbUnableToBuildArtiOrGameEnders] or brain[M28Overseer.refbCloseToUnitCap]
            or brain:GetEconomyStoredRatio('ENERGY') < 0.5 or brain:GetEconomyStoredRatio('MASS') < 0.25
            or (eco[M28Team.subrefiTeamNetEnergy] or 0) < 0 or (eco[M28Team.subrefiTeamNetMass] or 0) < 0
            or M28Conditions.GetNumberOfUnderConstructionUnitsOfCategoryInOtherCoreZones(state, team, M28UnitInfo.refCategoryGameEnder) > 0 then
            return false
        end
        -- GetCurrentUnits misses foundations and builders still en route.
        for _, ally in eco[M28Team.subreftoFriendlyActiveM28Brains] do
            for _, silo in ally:GetListOfUnits(categories.xsb2401, false, false) do
                if M28UnitInfo.IsUnitValid(silo) then return false end
            end
        end
        for _, engineer in (eco[M28Team.subreftTeamEngineersBuildingExperimentals] or {}) do
            if M28UnitInfo.IsUnitValid(engineer) then
                for _, order in (engineer[reftQueuedBuildings] or {}) do
                    if order[subrefBuildingID] == 'xsb2401' then return false end
                end
            end
        end
        -- Use the actual T3 builder. This checks CanBuild, army restrictions and the footprint.
        return M28Factory.GetBlueprintThatCanBuildOfCategory(brain, categories.xsb2401, builder,
            nil, nil, nil, nil, nil, skirt) == 'xsb2401'
    end

    -- Scope the choice to this one normal allocator call. Other requests
    -- still use the original experimental and game-ender policies.
    local yolonaZone, batteryZone, paragonZone, czarZone
    local chooseProject = GetCategoryToBuildOrAssistFromAction
    GetCategoryToBuildOrAssistFromAction = function(action, tech, brain, factions, data, state, plateau, zone)
        if czarZone and state == czarZone and action == refActionBuildAirExperimental then
            return categories.uaa0310, M28UnitInfo.refFactionAeon
        end
        if paragonZone and state == paragonZone and action == refActionBuildGameEnder then
            return categories.xab1401, M28UnitInfo.refFactionAeon
        end
        if batteryZone and state == batteryZone and action == refActionBuildGameEnder then
            return categories.xsb2302, M28UnitInfo.refFactionSeraphim
        end
        if yolonaZone and state == yolonaZone and action == refActionBuildGameEnder then
            return categories.xsb2401, M28UnitInfo.refFactionSeraphim
        end
        return chooseProject(action, tech, brain, factions, data, state, plateau, zone)
    end

    local function RequestYolona(priority, data, state, team, plateau, zone, available, assigned)
        local now = GetGameTimeSeconds()
        if now < (state.NemesisNextYolonaCheck or 0) then return end
        local builders = available[3]
        local brain = builders[1]:GetAIBrain()
        if not brain.NemesisAI or brain:GetFactionIndex() ~= M28UnitInfo.refFactionSeraphim then return end
        state.NemesisNextYolonaCheck = now + 10
        local lead = builders[table.getn(builders)]
        if not M28UnitInfo.IsUnitValid(lead) or lead:GetAIBrain() ~= brain
            or M28UnitInfo.GetUnitFaction(lead) ~= M28UnitInfo.refFactionSeraphim
            or not M28Utilities.IsTableEmpty(M28Team.tTeamData[team][M28Team.subreftTeamEngineersBuildingExperimentals])
            or M28Conditions.HaveActiveGameEnderTemplateLogic(state)
            or not CanStartYolona(brain, lead, state, team)
            or GetPartCompleteBuildingInZone(team, plateau, zone, M28UnitInfo.refCategoryExperimentalLevel, false, 0) then return end
        for _, queued in (state[M28Map.subrefQueuedBuildings] or {}) do
            if EntityCategoryContains(M28UnitInfo.refCategoryExperimentalLevel, queued[M28Map.subrefBuildingID])
                and M28UnitInfo.IsUnitValid(queued[M28Map.subrefPrimaryBuilder]) then return end
        end
        -- Use available engineers only. Let the allocator find a legal site,
        -- reserve it, issue the order, subtract existing BP and track assists.
        yolonaZone = state
        assign(refActionBuildGameEnder, 3, 140, nil, true, false, priority,
            data, state, team, plateau, zone, available, assigned, false, M28UnitInfo.refFactionSeraphim)
        yolonaZone = nil
    end

    -- Check the actual gun and the first pad the template can use. Require
    -- several current contacts so a lone outpost cannot justify the cost.
    local function HasBatteryTargets(brain, team, pad, id)
        local industry = M28UnitInfo.refCategoryT2Mex + M28UnitInfo.refCategoryT3Mex
            + M28UnitInfo.refCategoryT3Power + M28UnitInfo.refCategoryMassFab + M28UnitInfo.refCategoryParagon
        local army = brain:GetArmyIndex()
        for _, w in __blueprints[id].Weapon or {} do
            if w.WeaponCategory == 'Artillery' and (w.MaxRadius or 0) > 0 and (w.Damage or 0) > 0 then
                local count, value = 0, 0
                for _, unit in brain:GetUnitsAroundPoint(industry, pad, w.MaxRadius, 'Enemy') do
                    local blip = M28UnitInfo.IsUnitValid(unit) and unit:GetBlip(army)
                    if blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army)
                        and unit:GetFractionComplete() == 1 and not M28UnitInfo.IsUnitUnderwater(unit) then
                        local pos = unit:GetPosition()
                        local range = M28Utilities.GetDistanceBetweenPositions(pad, pos)
                        if range >= (w.MinRadius or 0) and range <= w.MaxRadius
                            and not M28Conditions.IsTargetNearActiveNukeTarget(pos, team, 65) then
                            count = count + 1
                            value = value + (unit:GetBlueprint().Economy.BuildCostMass or 0)
                            if count >= 3 and value >= 3000 then return true end
                        end
                    end
                end
            end
        end
        return false
    end

    local LandDuel = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandDuel
    -- Start a conventional siege before we have a working silo. If missiles
    -- came first, leave that investment and its assistants on normal policy.
    -- Once we request a gun, later silos do not interrupt the battery.
    local function RequestBattery(priority, data, state, team, plateau, zone, available, assigned)
        local now = GetGameTimeSeconds()
        if now < 1320 or now < (state.NemesisNextBattery or 0) or not categories.xsb2302
            or M28Utilities.bLoudModActive or M28Utilities.bQuietModActive then return end
        local builders = available[3]
        local lead = builders[table.getn(builders)]
        if not M28UnitInfo.IsUnitValid(lead) then return end
        local brain = lead:GetAIBrain()
        if not brain.NemesisAI or brain.M28Team ~= team
            or brain:GetFactionIndex() ~= M28UnitInfo.refFactionSeraphim
            or not LandDuel(brain, M28Team, M28Map, M28Overseer)
            or M28UnitInfo.GetUnitFaction(lead) ~= M28UnitInfo.refFactionSeraphim
            or not (M28Orders.bDontConsiderCombinedArmy or lead.M28Active)
            or state[M28Map.subrefLZbSharedHumanBase] or data[M28Map.subrefbPacifistArea]
            or state[M28Map.subrefbDangerousEnemiesInThisLZ] or state[M28Map.subrefbLZWantsDFSupport]
            or (state[M28Map.refiEnemyAirToGroundThreat] or 0) > 0 then return end
        state.NemesisNextBattery = now + 8
        local eco = M28Team.tTeamData[team]
        local mass = brain[M28Economy.refiGrossMassBaseIncome] or 0
        if mass < 18 or (brain[M28Economy.refiGrossEnergyBaseIncome] or 0) < 600
            or brain:GetEconomyStoredRatio('ENERGY') < 0.45 or brain:GetEconomyStored('MASS') < 1200
            or eco[M28Team.subrefbTeamIsStallingMass] or eco[M28Team.subrefbTeamIsStallingEnergy]
            or eco[M28Team.refbUnableToBuildArtiOrGameEnders]
            or brain:GetCurrentUnits(categories.EXPERIMENTAL * categories.MOBILE) < 2 then return end
        if not brain.NemesisBatteryFirst
            and brain:GetCurrentUnits(M28UnitInfo.refCategorySML * categories.STRUCTURE) > 0 then return end

        -- Existing foundations and reservations consume this request. Income
        -- is measured per tick. The limit controls these extra requests only.
        local guns = M28UnitInfo.refCategoryFixedT3Arti
        local count = 0
        for _, gun in brain:GetListOfUnits(guns, false, false) do
            if M28UnitInfo.IsUnitValid(gun) then
                if gun:GetFractionComplete() < 1 then return end
                count = count + 1
            end
        end
        if count >= math.min(8, math.max(2, math.floor(mass / 9))) then return end
        for _, queued in state[M28Map.subrefQueuedBuildings] or {} do
            if queued[M28Map.subrefBuildingID] and EntityCategoryContains(guns, queued[M28Map.subrefBuildingID])
                and M28UnitInfo.IsUnitValid(queued[M28Map.subrefPrimaryBuilder]) then return end
        end
        if not lead:CanBuild('xsb2302') or M28UnitInfo.IsUnitRestricted('xsb2302', brain:GetArmyIndex())
            or not HasBatteryTargets(brain, team, lead:GetPosition(), 'xsb2302') then return end
        brain.NemesisBatteryFirst = true
        batteryZone = state
        assign(refActionBuildGameEnder, 3, 160, nil, true, false, priority,
            data, state, team, plateau, zone, available, assigned, false, M28UnitInfo.refFactionSeraphim)
        batteryZone = nil
        state.NemesisNextBattery = now + 35
        return true
    end

    -- Commit one protected siege project against visible industry. Use native
    -- template selection, engineer accounting and assistance for every request.
    local function ParagonSurge(owner,priority,data,state,team,plateau,zone,available,assigned)
        local now = GetGameTimeSeconds()
        if not owner or not owner.NemesisAI or owner.NemesisFallback
            or owner.M28Team ~= team or (owner.NemesisScreenUntil or 0) > now
            or state[M28Map.subrefLZbSharedHumanBase] or state[M28Map.subrefbEnemiesInThisOrAdjacentLZ]
            or (state[M28Map.refiEnemyAirToGroundThreat] or 0) > 0 or data[M28Map.subrefbPacifistArea] then return end
        state.NemesisSurgeCheck = now + 2
        if not online(owner,M28Team,M28Map,M28Overseer,M28UnitInfo) then return end
        for _, engineer in available[3] do
            if not M28UnitInfo.IsUnitValid(engineer) or engineer:GetAIBrain() ~= owner
                or not (M28Orders.bDontConsiderCombinedArmy or engineer.M28Active) then return end
        end
        local defense = owner.NemesisSMDPlan
        if defense and defense.threat > defense.ready then return end
        local aeon = M28UnitInfo.refFactionAeon
        local function request(action,bp)
            if available[3] and available[3][1] then
                assign(action,3,bp,nil,true,false,priority,data,state,team,plateau,zone,
                    available,assigned,false,aeon)
            end
        end
        -- A bare Paragon must not wait for the entire flight to finish.
        -- Give its first shield a builder before committing the air crew.
        if now >= (state.NemesisCoverParagon or 0) then
            state.NemesisCoverParagon = now+45
            for _,p in owner:GetListOfUnits(categories.xab1401,false,true) do
                if M28UnitInfo.IsUnitValid(p) and p:GetFractionComplete() == 1
                    and not p[refbActiveUnitShieldingThread]
                    and M28Utilities.IsTableEmpty(p[M28Building.reftoShieldsProvidingCoverage]) then
                    local _,home = M28Map.GetLandOrWaterZoneData(p:GetPosition(),true,team)
                    if home == state then
                        assign(refActionBuildShield,3,30,p,true,false,priority,data,state,team,plateau,zone,
                            available,assigned,false)
                        if not available[3][1] then return end
                        break
                    end
                end
            end
        end
        -- Completed mobile experimentals already repeat on their original
        -- pad. Give the Czar first pick of the crew and keep assisting it.
        local lead = available[3][table.getn(available[3])]
        local czar = categories.uaa0310 and lead and M28UnitInfo.GetUnitFaction(lead) == aeon
            and lead:CanBuild('uaa0310') and not M28UnitInfo.IsUnitRestricted('uaa0310',owner:GetArmyIndex())
        if czar then
            local before = table.getn(available[3])
            -- The allocator's last-size hint describes the core only. Let
            -- this request reach the nearby pad search when it is due.
            local sizes = tiLastBuildingSizeFromActionForTeam[team]
            local hint = sizes[refActionBuildAirExperimental]
            if hint and now >= (state.NemesisNextCzarPad or 0)
                and (data[M28Map.subrefBuildLocationSegmentCountBySize][hint] or 0) == 0 then
                sizes[refActionBuildAirExperimental] = nil
            end
            czarZone = state
            request(refActionBuildAirExperimental,720)
            czarZone = nil
            if hint and not sizes[refActionBuildAirExperimental] then
                sizes[refActionBuildAirExperimental] = hint
            end
            -- A large pad remains vulnerable until the engineer arrives.
            -- Avoid starting a second mobile project over the reservation.
            if table.getn(available[3]) < before then state.NemesisCzarUntil = now+25 end
            if not available[3][1] then return end
        end
        local teamData = M28Team.tTeamData[team]
        if now >= (owner.NemesisNextSiege or 0) and not teamData[M28Team.refbUnableToBuildArtiOrGameEnders]
            and not M28Utilities.bLoudModActive and not M28Utilities.bQuietModActive then
            owner.NemesisNextSiege = now + 12
            local guns = M28UnitInfo.refCategoryExperimentalArti * categories.STRUCTURE
            local lead = available[3][table.getn(available[3])]
            local pending = not M28Utilities.IsTableEmpty(owner:GetListOfUnits(guns,false,false))
            for _, order in state[M28Map.subrefQueuedBuildings] or {} do
                local id = order[M28Map.subrefBuildingID]
                if id and EntityCategoryContains(guns,id)
                    and M28UnitInfo.IsUnitValid(order[M28Map.subrefPrimaryBuilder]) then pending = true end
            end
            if not pending and M28UnitInfo.GetUnitFaction(lead) == aeon
                and owner:GetCurrentUnits(categories.MOBILE * categories.EXPERIMENTAL) > 0 then
                local id = M28Factory.GetBlueprintThatCanBuildOfCategory(owner,guns,lead)
                if id and lead:CanBuild(id) and not M28UnitInfo.IsUnitRestricted(id,owner:GetArmyIndex())
                    and HasBatteryTargets(owner,team,lead:GetPosition(),id) then
                    request(refActionBuildGameEnder,240)
                end
            end
        end
        if czar and now < (state.NemesisCzarUntil or 0) then return end
        if owner[M28Map.refbCanPathToEnemyBaseWithLand] then
            request(refActionBuildLandExperimental,240)
            if not czar then request(refActionBuildAirExperimental,120) end
        elseif not czar then
            request(refActionBuildAirExperimental,240)
        end
    end

    local function FirstBattery(builder, team, state, template, plan)
        if not M28UnitInfo.IsUnitValid(builder) or not builder:GetAIBrain().NemesisAI
            or not import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').Active()
            or M28Utilities.bLoudModActive or M28Utilities.bQuietModActive
            or not state[M28Map.subrefLZbCoreBase] or state[M28Map.subrefbDangerousEnemiesInThisLZ]
            or state[M28Map.subrefbLZWantsDFSupport] or (state[M28Map.refiEnemyAirToGroundThreat] or 0) > 0 then return end
        local brain = builder:GetAIBrain()
        local eco = M28Team.tTeamData[team]
        local guns = M28UnitInfo.refCategoryFixedT3Arti
        if LandOwner(team, M28Team, M28Map, M28Overseer) ~= brain or brain[M28Overseer.refbCloseToUnitCap]
            or brain:GetFactionIndex() == M28UnitInfo.refFactionSeraphim
            or eco[M28Team.refbUnableToBuildArtiOrGameEnders] or eco[M28Team.refbBuiltParagon]
            or eco[M28Team.subrefbTeamIsStallingMass] or eco[M28Team.subrefbTeamIsStallingEnergy]
            or (brain[M28Economy.refiGrossMassBaseIncome] or 0) < 20
            or (brain[M28Economy.refiGrossEnergyBaseIncome] or 0) < 600
            or brain:GetEconomyStoredRatio('MASS') < 0.3 or brain:GetEconomyStoredRatio('ENERGY') < 0.5
            or not M28Utilities.DoesCategoryContainCategory(guns + M28UnitInfo.refCategoryExperimentalArti, plan)
            or M28Utilities.DoesCategoryContainCategory(guns, plan, true) then return end
        for _, gun in brain:GetListOfUnits(guns, false, false) do
            if M28UnitInfo.IsUnitValid(gun) then return end
        end
        for _, order in state[M28Map.subrefQueuedBuildings] or {} do
            if EntityCategoryContains(guns, order[M28Map.subrefBuildingID])
                and M28UnitInfo.IsUnitValid(order[M28Map.subrefPrimaryBuilder]) then return end
        end
        local id = M28Factory.GetBlueprintThatCanBuildOfCategory(brain, guns, builder,
            nil, nil, nil, nil, nil, template[M28Map.subrefiMaxArtiSkirtSize])
        if not id then return end
        for _, pad in template[M28Map.subrefGEArtiLocations] do
            if brain:CanBuildStructureAt(id, pad) then
                if not M28Conditions.IsTargetNearActiveNukeTarget(pad, team, 65)
                    and HasBatteryTargets(brain, team, pad, id) then return categories[id] end
                return
            end
        end
    end

    -- Templates reassess their weapon after building shields. Narrow the choice
    -- only for an open, legal pad and restore the original plan for later slots.
    local startWeapon = GETemplateStartBuildingArtiOrGameEnder
    GETemplateStartBuildingArtiOrGameEnder = function(available, byFaction, data, state, plateau, zone,
            team, template, index, aeon, sera, uef, cybran, first)
        local key = M28Map.refiLastGameEnderTemplateCategory
        local original
        if sera and state[key] and M28UnitInfo.IsUnitValid(sera)
            and CanStartYolona(sera:GetAIBrain(), sera, state, team, template[M28Map.subrefiMaxArtiSkirtSize]) then
            for _, pad in template[M28Map.subrefGEArtiLocations] do
                if sera:GetAIBrain():CanBuildStructureAt('xsb2401', pad) then
                    original = state[key]
                    state[key] = categories.xsb2401
                    break
                end
            end
        end
        local choice = original and categories.xsb2401
        if state[key] and not sera and not (aeon and EntityCategoryContains(state[key], 'xab1401')) then
            choice = FirstBattery(aeon or uef or cybran or first, team, state, template, state[key])
            if choice then original, state[key] = state[key], choice end
        end
        local tried = startWeapon(available, byFaction, data, state, plateau, zone,
            team, template, index, aeon, sera, uef, cybran, first)
        if original and state[key] == choice then state[key] = original end
        return tried
    end

    local function clearExit(fight, point)
        for _, gun in fight.guards do
            local dx, dz = gun.pos[1] - fight.home[1], gun.pos[3] - fight.home[3]
            if dx*dx + dz*dz < (gun.radius+10)*(gun.radius+10)
                or dx*(point[1]-fight.home[1]) + dz*(point[3]-fight.home[3]) >= 0 then return false end
        end
        return true
    end

    -- Feed the normal zone allocator one expansion crew at a time. The
    -- path list is sorted by distance. Look a short distance past the first
    -- viable marker for clusters that will repay the journey sooner.
    local function SendSurveyor(data, state, team, plateau, zone, available, assigned, priority)
        local now = GetGameTimeSeconds()
        if now < 85 or now < (state.NemesisNextSurvey or 0)
            or state[M28Map.subrefLZbSharedHumanBase]
            or not M28Utilities.IsTableEmpty(data[M28Map.subrefMexUnbuiltLocations]) then return end
        -- A standoff on one approach need not shut down the other side
        -- of the base. Keep a worker at home and check the exit as well
        -- as the existing zone path and destination safety checks.
        local fight = available[1][1]:GetAIBrain().NemesisIncursion
        if not fight or now >= fight.untilTime or not available[1][2] then fight = nil end
        if not fight and (state[M28Map.subrefbEnemiesInThisOrAdjacentLZ]
            or state[M28Map.subrefbDangerousEnemiesInThisLZ] or state[M28Map.subrefbLZWantsDFSupport]) then return end
        local owner = LandOwner(team, M28Team, M28Map, M28Overseer)
        local paths = data[M28Map.subrefLZPathingToOtherLandZones]
        if not owner or owner.NemesisPersonality == 'nemesisaiturtle' or not paths or not paths[1]
            or available[1][1]:GetAIBrain() ~= owner or now < (owner.NemesisSurveyAfter or 0)
            or M28Team.tTeamData[team][M28Team.subrefbTeamIsStallingEnergy] then return end
        local opening = now < 900
        if opening and ((now < 300 and owner:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) >= 3
                and owner:GetEconomyStored('MASS') < 180)
            or (owner.NemesisCloseFront and now < 360 and not fight)
            or owner:GetCurrentUnits(M28UnitInfo.refCategoryMex) < 3
            or owner:GetCurrentUnits(M28UnitInfo.refCategoryEngineer) < (fight and 3 or 4)) then return end
        local zones = M28Map.tAllPlateaus[plateau][M28Map.subrefPlateauLandZones]
        state.NemesisNextSurvey = now + (opening and 6 or 12)
        local cursor = state.NemesisSurveyCursor or 0
        local limit = math.min(800, 60 + now * 0.9)
        local best, chosen, score
        for i = cursor + 1, cursor + 48 do
            local path = paths[i]
            if not path or path[M28Map.subrefLZTravelDist] > limit then
                state.NemesisSurveyCursor = 0
                break
            end
            state.NemesisSurveyCursor = i
            local dest = path[M28Map.subrefLZNumber]
            local area = zones[dest]
            local intel = area and area[M28Map.subrefLZTeamData][team]
            local markers = area and area[M28Map.subrefMexUnbuiltLocations]
            if dest ~= zone and markers and markers[1] and intel and now >= (intel.NemesisLiftUntil or 0) and intel[M28Map.subrefTbWantBP]
                and not intel[M28Map.subrefLZbCoreBase] and not intel[M28Map.subrefLZbSharedHumanBase]
                and not area[M28Map.subrefbPacifistArea]
                and (intel[M28Map.refiNonM28TeammateFactoryCount] or 0) == 0
                and not intel[M28Map.subrefbEnemiesInThisOrAdjacentLZ]
                and not intel[M28Map.subrefbDangerousEnemiesInThisLZ]
                and (intel[M28Map.refiEnemyAirToGroundThreat] or 0) == 0
                and now - (intel[M28Map.refiTimeLastRunFromEnemyLand] or 0) >= 30
                and M28Utilities.IsTableEmpty(intel[M28Map.subrefTEngineersTravelingHere])
                and (not fight or (path[M28Map.subrefLZTravelDist] < 125 and clearExit(fight, area[M28Map.subrefMidpoint])))
                and now >= (intel.NemesisSurveyRetry or 0) then
                local dist = path[M28Map.subrefLZTravelDist]
                local cost = dist / (1 + 0.4 * math.min(3, table.getn(markers) - 1))
                if (not score or cost < score)
                    and not M28Conditions.IsTargetNearActiveNukeTarget(area[M28Map.subrefMidpoint], team, 65) then
                    local need = GetBPByTechWantedForAlternativeLandZone(plateau, team, data, dest, i, 1, false, false, true, true)
                    if need and (need[1] or 0) > 0 then
                        best, chosen, score = dest, intel, cost
                        limit = math.min(limit, dist + 65)
                    end
                end
            end
        end
        if not best then return end
        local before = table.getn(available[1])
        assign(refActionMoveToLandZone, 1, 5, best, true, true, priority, data, state,
            team, plateau, zone, {available[1], {}, {}}, assigned, false)
        if table.getn(available[1]) < before then
            state.NemesisSurveyCursor = 0
            owner.NemesisSurveyAfter = now + (opening and 14 or 30)
            chosen.NemesisSurveyRetry = now + (opening and 65 or 150)
        end
    end

    -- Work from completed structures in the starting cluster. The unbuilt
    -- marker list drops a deposit as soon as its foundation appears.
    -- The land sequence can commit both builders to generators
    -- and miss the first shipyard. On separated duel starts leave the
    -- hydro, power and port build order to the naval opening planner.
    local function separatedStart(brain)
        if brain[M28Map.refbCanPathToEnemyBaseWithLand] ~= false or brain.NemesisPersonality ~= 'nemesisai' then return false end
        local team = M28Team.tTeamData[brain.M28Team]
        local own = team and team[M28Team.subreftoFriendlyHumanAndAIBrains]
        local other = team and team[M28Team.subreftoEnemyBrains]
        return own and own[1] == brain and not own[2] and other and other[1] and not other[2]
    end

    -- This only admits an existing emergency request from the threat planner.
    -- Once the zone has a gun (even under construction), the normal limits apply.
    local function allowFirstGun(owner, data, state)
        local now = GetGameTimeSeconds()
        return now >= 240 and now < 960 and not data[M28Map.subrefbPacifistArea]
            and not state[M28Map.subrefLZbSharedHumanBase]
            and (LandDuel(owner, M28Team, M28Map, M28Overseer,true)
                -- Between minutes four and ten, an outnumbered Cybran base
                -- can answer the planner's first emergency request before
                -- the local mobile screen is overrun. Never order a second gun.
                or (now < 600 and owner.NemesisCloseFront == false
                    and state[M28Map.subrefLZbCoreBase] and state[M28Map.subrefbDangerousEnemiesInThisLZ]
                    and owner[M28Map.refbCanPathToEnemyBaseWithLand] and not owner.NemesisFallback
                    and not owner.NemesisSeaUntil and owner:GetFactionIndex() == M28UnitInfo.refFactionCybran))
            and M28Utilities.IsTableEmpty(EntityCategoryFilterDown(M28UnitInfo.refCategoryPD,
                state[M28Map.subreftoLZOrWZAlliedUnits] or {}))
    end

    function NemesisOpeningStep(brain)
        local now = GetGameTimeSeconds()
        if not brain.NemesisAI or brain.Human or brain.NemesisOpeningDone or now >= 145 or separatedStart(brain)
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) ~= 1
            or not LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) then return end
        local home = M28Map.GetPlayerStartPosition(brain)
        local data, state = M28Map.GetLandOrWaterZoneData(home, true, brain.M28Team)
        if not state or not state[M28Map.subrefLZbCoreBase] or state[M28Map.subrefLZbSharedHumanBase]
            or state[M28Map.subrefbDangerousEnemiesInThisLZ] then return end
        local plan = brain.NemesisOpening
        if not plan then
            plan = {core=0, last=now, count=-1}
            for _, site in data[M28Map.subrefLZOrWZMexLocations] do
                if M28Utilities.GetDistanceBetweenPositions(site, home) <= 30 then plan.core = plan.core + 1 end
            end
            -- With multiple accessible deposits, let the normal planner
            -- split mass and power between the commander and engineers.
            -- A sparse start still benefits from the guaranteed power plan.
            if plan.core >= 2 and LandDuel(brain,M28Team,M28Map,M28Overseer,true) then
                brain.NemesisOpeningDone = true
                return
            end
            for _, site in data[M28Map.subrefHydroLocations] or {} do
                if M28Utilities.GetTravelDistanceBetweenPositions(home, site, M28Map.refPathingTypeLand) <= 90 then
                    plan.hydro = true
                    break
                end
            end
            brain.NemesisOpening = plan
        end
        if plan.time == now then return plan.step, plan.pending end
        local function completed(category, radius, own)
            local count, pending = 0, nil
            for _, unit in brain:GetUnitsAroundPoint(category, home, radius, 'Ally') do
                if M28UnitInfo.IsUnitValid(unit) and (not own or unit:GetAIBrain() == brain) then
                    if unit:GetFractionComplete() >= 1 then count = count + 1
                    else pending = unit end
                end
            end
            return count, pending
        end
        local power, pending = completed(M28UnitInfo.refCategoryT1Power, 36, true)
        local step, count = refActionBuildPower, power
        -- On an outnumbered Cybran start, four early extractors can stall
        -- the first escorts. Keep the two-generator opening for close rushes,
        -- nearby hydros and sparse starts. Still hand off on low power below.
        local extraPower = brain.NemesisCloseFront == false and plan.core >= 4 and not plan.hydro
            and brain:GetFactionIndex() == M28UnitInfo.refFactionCybran
        local generators = extraPower and 3 or 2
        if power >= generators then
            local mex, building = completed(M28UnitInfo.refCategoryMex, 30, false)
            step, count, pending = refActionBuildMex, generators + mex, building
            if mex >= plan.core then
                local hydro, site = completed(M28UnitInfo.refCategoryHydro, 90, false)
                if not plan.hydro or hydro > 0 then
                    brain.NemesisOpeningDone, brain.NemesisOpening = true, nil
                    return
                end
                step, pending = refActionBuildHydro, site
            end
        end
        if count ~= plan.count or pending ~= plan.pending then plan.last = now end
        -- Hand back blocked sites and unavailable blueprints. A remote hydro
        -- needs more travel time than the nearby generators and extractors.
        if now - plan.last > (step == refActionBuildHydro and 40 or 18)
            or (power >= 2 and brain:GetEconomyStored('ENERGY') < 180) then
            brain.NemesisOpeningDone, brain.NemesisOpening = true, nil
            return
        end
        plan.time, plan.count, plan.step, plan.pending = now, count, step, pending
        return step, pending
    end

    -- Team-wide power reclaim can mark every T1 generator at once.
    -- Reserve the same two completed generators across zones and crews
    -- until this army has two independent higher-tech sources online.
    local function powerReserve(brain)
        local keep = {}
        if brain:GetEconomyStoredRatio('ENERGY') >= 0.6 and brain:GetEconomyTrend('ENERGY') >= 0 then
            local online = 0
            for _, unit in brain:GetListOfUnits(M28UnitInfo.refCategoryT2Power + M28UnitInfo.refCategoryT3Power, false, true) do
                if M28UnitInfo.IsUnitValid(unit) and unit:GetFractionComplete() == 1 and not unit:IsPaused()
                    and not unit[refbDontIncludeAsPartCompleteBuildingForConstruction] then
                    online = online + 1
                    if online >= 2 then return keep end
                end
            end
        end
        local first, second
        for _, unit in brain:GetListOfUnits(M28UnitInfo.refCategoryT1Power, false, true) do
            if M28UnitInfo.IsUnitValid(unit) and unit:GetFractionComplete() == 1 then
                if not first or unit:GetEntityId() < first:GetEntityId() then
                    first, second = unit, first
                elseif not second or unit:GetEntityId() < second:GetEntityId() then
                    second = unit
                end
            end
        end
        if first then keep[first] = true end
        if second then keep[second] = true end
        return keep
    end

    local function protectPower(list)
        local reserves = {}
        for i = table.getn(list), 1, -1 do
            local unit = list[i]
            if M28UnitInfo.IsUnitValid(unit) and EntityCategoryContains(M28UnitInfo.refCategoryT1Power, unit.UnitId) then
                local owner = unit:GetAIBrain()
                if owner.NemesisAI and not owner.Human then
                    reserves[owner] = reserves[owner] or powerReserve(owner)
                    if reserves[owner][unit] then
                        unit[refbDontIncludeAsPartCompleteBuildingForConstruction] = nil
                        table.remove(list, i)
                    end
                end
            end
        end
    end

    -- A lost hydro can attract every spare worker back to the exposed
    -- spot. Let one T1 engineer restore inexpensive local power first.
    local function restorePower(data, state, team, plateau, zone, available, assigned, priority)
        local brain = available[1][1]:GetAIBrain()
        local now = GetGameTimeSeconds()
        if not brain.NemesisAI or now < (brain.NemesisPowerCheck or 0)
            or brain[M28Overseer.refbCloseToUnitCap] or state[M28Map.subrefLZbSharedHumanBase]
            or state[M28Map.subrefbDangerousEnemiesInThisLZ] or state[M28Map.subrefbLZWantsDFSupport]
            or LandOwner(team, M28Team, M28Map, M28Overseer) ~= brain then return end
        brain.NemesisPowerCheck = now + 4
        local lost = now < (brain.NemesisHydroLossUntil or 0)
        if not lost and (now < 85 or now > 360 or brain:GetCurrentUnits(M28UnitInfo.refCategoryHydro) < 1
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) < 3 or brain:GetEconomyStored('MASS') < 75) then return end
        if brain:GetCurrentUnits(M28UnitInfo.refCategoryT2Power + M28UnitInfo.refCategoryT3Power) > 0 then return end
        local deficit = lost and (brain:GetEconomyStoredRatio('ENERGY') < 0.3 or brain:GetEconomyTrend('ENERGY') < 0)
        local charging=brain.NemesisPass and brain.NemesisSeeker and brain.NemesisCloseFront
            and not brain.NemesisGunReady and not brain.Human and not brain.NemesisFallback and not brain.NemesisSeaUntil
            and now>=150 and now<300 and brain:GetEconomyIncome('ENERGY')<28
        if brain:GetCurrentUnits(M28UnitInfo.refCategoryT1Power) >= (charging and 6 or deficit and 5 or 2) then return end
        local before = table.getn(available[1])
        assign(refActionBuildPower, 1, 5, nil, true, false, priority, data, state,
            team, plateau, zone, {available[1], {}, {}}, assigned, false)
        return table.getn(available[1]) < before
    end

    -- Dedicated shield crews test a single, most expensive blueprint before
    -- choosing an engineer. BlackOps can make that a 12x12 UEF installation
    -- even for Cybran engineers on 6x6 pads. Keep the rapid shield rotation
    -- whenever that test can succeed. Otherwise use ordinary shield placement.
    local function blockedShieldPads(state, team)
        local targets = state[M28Map.reftoUnitsForSpecialShieldProtection]
        if not targets or state[M28Map.subrefLZbSharedHumanBase]
            or not LandOwner(team, M28Team, M28Map, M28Overseer) then return end

        -- Match AssignEngineerToShieldDefenceDuty, including unfinished assets.
        local target, value = nil, 0
        for _, unit in targets do
            if M28UnitInfo.IsUnitValid(unit) then
                local invested = (unit[M28UnitInfo.refiUnitMassCost] or M28UnitInfo.GetUnitMassCost(unit)) * unit:GetFractionComplete()
                if invested > value then target, value = unit, invested end
            end
        end
        if not target or target[M28Building.reftArtiTemplateRefs] or target[refbActiveUnitShieldingThread]
            or not WorthShielding(target, false) then return end
        local brain = target:GetAIBrain()
        local pads = target[M28Building.reftLocationsForPriorityShield]
        if not brain.NemesisAI or brain.Human or brain.M28Team ~= team or not pads or not pads[1] then return end

        local now = GetGameTimeSeconds()
        if now < (target.NemesisNextShieldProbe or 0) then return true end
        local factory = target[M28Building.refoNearbyFactoryOfFaction]
        local category = M28UnitInfo.refCategoryFixedShield
        if factory then
            if not M28UnitInfo.IsUnitValid(factory) or M28UnitInfo.GetUnitFaction(factory) ~= M28UnitInfo.refFactionUEF then return end
            category = category * categories.UEF - categories.EXPERIMENTAL
        end
        local probe = M28Factory.GetMostExpensiveBlueprintOfCategory(category)
        if not probe or M28UnitInfo.GetBuildingSize(probe) <= M28UnitInfo.GetBuildingSize('xsb4202') then return end
        for _, pad in pads do
            if brain:CanBuildStructureAt(probe, pad) then return end
        end
        target.NemesisNextShieldProbe = now + 5
        if coverage(brain, {pos = target:GetPosition()}) then return true end
        return true, target
    end

    -- Ordinary storage still has its original fallback. Extra requests may
    -- only claim a free side of a completed, owned hydro in this zone.
    local hydroRequest

    -- Hydro storage and artillery retrofits use the same 2x2 perimeter search.
    local function PerimeterSite(brain, builder, data, state, radius, gun)
        local team = brain.M28Team
        if not data or not state or not brain.NemesisAI
            or brain.NemesisFallback or M28Utilities.bLoudModActive or M28Utilities.bQuietModActive
            or state[M28Map.subrefLZbSharedHumanBase] or data[M28Map.subrefbPacifistArea]
            or state[M28Map.subrefbDangerousEnemiesInThisLZ] or state[M28Map.subrefbLZWantsDFSupport]
            or (state[M28Map.refiEnemyAirToGroundThreat] or 0) > 0
            or LandOwner(team, M28Team, M28Map, M28Overseer) ~= brain
            or not (M28Orders.bDontConsiderCombinedArmy or builder.M28Active) then return end
        local id = M28Factory.GetBlueprintThatCanBuildOfCategory(brain,
            gun and M28UnitInfo.refCategoryT1Power or M28UnitInfo.refCategoryEnergyStorage * categories.TECH1,
            builder, false, false, true)
        if not id then return end
        local skirt = __blueprints[id].Physics
        if not skirt or skirt.SkirtSizeX ~= 2 or skirt.SkirtSizeZ ~= 2 then return end
        local distance = M28Utilities.GetDistanceBetweenPositions
        local origin = builder:GetPosition()
        local reach = BuildReach(builder, id)
        local home = gun and brain.NemesisCloseFront and M28Map.GetPlayerStartPosition(brain)
        local goal = home and ((brain.NemesisPass and brain.NemesisPass.goal) or state[M28Map.reftClosestEnemyBase])
        local best, limit = nil, math.min(radius or 48, 48)
        local function consider(x, z, factories)
            local point = {x, GetSurfaceHeight(x,z), z}
            local d = distance(origin, point)
            if d >= limit or not M28Conditions.IsLocationInPlayableArea(point) then return end
            if home and (not goal or distance(home,point) > 43 or
                (x-home[1])*(goal[1]-home[1]) + (z-home[3])*(goal[3]-home[3]) > 12*distance(home,goal)) then return end
            local pl, cell = M28Map.GetPlateauAndLandZoneReferenceFromPosition(point)
            if not pl or pl <= 0 or not cell or cell <= 0 then return end
            local area, site = M28Map.GetLandOrWaterZoneData(point, true, team)
            if site ~= state or area ~= data or IsBuildLocationBlockedByResources(data, 1, point, true)
                or not CanBuildAtLocation(brain, id, point, pl, cell, nil, false, true, true, true, false)
                or M28Conditions.IsTargetNearActiveNukeTarget(point, team, 65) then return end
            -- The fast placement path skips the native queue scan.
            for _, order in state[M28Map.subrefQueuedBuildings] or {} do
                local p, bp = order[M28Map.subrefBuildingLocation], order[M28Map.subrefBuildingID]
                if p and bp and M28UnitInfo.IsUnitValid(order[M28Map.subrefPrimaryBuilder]) then
                    local gap = 1 + M28UnitInfo.GetBuildingSize(bp) * 0.5
                    if math.abs(p[1]-x) < gap and math.abs(p[3]-z) < gap then return end
                end
            end
            for _, factory in factories do
                local exit = factory.RollOffPoint
                if exit and exit[1] and exit[3] and distance(exit,point) < 3.5 then return end
            end
            if (reach and d <= reach) or builder:CanPathTo(point) then best, limit = point, d end
        end
        local targets
        if gun then
            targets = {gun}
        else
            targets = EntityCategoryFilterDown(M28UnitInfo.refCategoryHydro,
                state[M28Map.subreftoLZOrWZAlliedUnits] or {})
        end
        for _, target in targets do
            if M28UnitInfo.IsUnitValid(target) and target:GetAIBrain() == brain
                and target:GetFractionComplete() >= 1 and not target:IsUnitState('Upgrading') then
                local pos, shape = target:GetPosition(), target:GetBlueprint().Physics
                local size = shape and shape.SkirtSizeX
                local eligible
                if gun then eligible = size == 8 or size == 2
                else eligible = size == 6 end
                if eligible and size == shape.SkirtSizeZ
                    and distance(origin, pos) < limit + size then
                    local factories = brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryLandFactory, pos, 16, 'Ally')
                    local edge = size * 0.5 + 1
                    -- Existing strategic templates reserve all but their north face.
                    local reserved = gun and gun[M28Building.reftArtiTemplateRefs]
                    for side = -edge, edge, 2 * edge do
                        for offset = 2-edge, edge-2, 2 do
                            if not reserved then consider(pos[1]+side, pos[3]+offset, factories) end
                            if not reserved or side < 0 then consider(pos[1]+offset, pos[3]+side, factories) end
                        end
                    end
                end
            end
        end
        if best then return id, best end
    end

    local function StorageSite(brain, builder, data, state, radius)
        if data and data[M28Map.subrefHydroLocations] and data[M28Map.subrefHydroLocations][1] then
            return PerimeterSite(brain, builder, data, state, radius)
        end
    end

    local function FillPerimeter(priority, data, state, team, plateau, zone, available, assigned, power)
        local now = GetGameTimeSeconds()
        local brain = LandOwner(team, M28Team, M28Map, M28Overseer)
        if not brain or brain.NemesisFallback or M28Utilities.bLoudModActive or M28Utilities.bQuietModActive then return end
        local cooldown = power and 'NemesisBatteryAfter' or 'NemesisStorageAfter'
        state[power and 'NemesisPowerCheck' or 'NemesisStorageCheck'] = now + 12
        local eco = M28Team.tTeamData[team]
        if now < (brain[cooldown] or 0) or now < (brain.NemesisScreenUntil or 0) or brain[M28Overseer.refbCloseToUnitCap]
            or (brain[M28Economy.refiGrossMassBaseIncome] or 0) < 5
            or brain:GetEconomyStored('MASS') < 900 or brain:GetEconomyStoredRatio('ENERGY') < 0.65
            or eco[M28Team.subrefbTeamIsStallingMass] or eco[M28Team.subrefbTeamIsStallingEnergy]
            or (eco[M28Team.subrefiTeamNetEnergy] or 0) <= 0
            or state[M28Map.subrefbDangerousEnemiesInThisLZ] or state[M28Map.subrefbLZWantsDFSupport]
            or state[M28Map.subrefLZbSharedHumanBase] or data[M28Map.subrefbPacifistArea] then return end
        local action = power and refActionBuildPower or refActionBuildEnergyStorage
        local category = power and M28UnitInfo.refCategoryPower or M28UnitInfo.refCategoryEnergyStorage
        for _, order in state[M28Map.subrefQueuedBuildings] or {} do
            local id = order[M28Map.subrefBuildingID]
            if id and EntityCategoryContains(category, id)
                and M28UnitInfo.IsUnitValid(order[M28Map.subrefPrimaryBuilder]) then return end
        end
        local sites = data[M28Map.subrefHydroLocations]
        if power then
            sites = {}
            for _, gun in EntityCategoryFilterDown(M28UnitInfo.refCategoryFixedT3Arti + M28UnitInfo.refCategoryFixedT2Arti,
                    state[M28Map.subreftoLZOrWZAlliedUnits] or {}) do
                if M28UnitInfo.IsUnitValid(gun) and gun:GetAIBrain() == brain and gun:GetFractionComplete() == 1
                    and not gun:IsUnitState('Upgrading') and not gun:IsPaused() then
                    local weapon = gun:GetWeaponByLabel('MainGun')
                    -- Stop at a 20% reload reduction. One standard T3 reactor
                    -- contributes as much as sixteen T1 cells on a large gun.
                    if weapon and (weapon.AdjRoFMod or 1) > 0.801 then table.insert(sites, gun) end
                end
            end
            if not sites[1] then return end
        end
        local distance = M28Utilities.GetDistanceBetweenPositions
        local worker, tier, index, id, point
        local best, attempts = 48, 0
        -- Test a bounded set of actual pairs. One surrounded gun must
        -- not keep starving other batteries in the same construction zone.
        for level = 1, 3 do
            for i, candidate in available[level] do
                if M28UnitInfo.IsUnitValid(candidate) and candidate:GetAIBrain() == brain
                    and (M28Orders.bDontConsiderCombinedArmy or candidate.M28Active)
                    and not candidate[M28UnitInfo.refbSpecialMicroActive] and not candidate:IsUnitState('Attached') then
                    for _, site in sites do
                        local d = distance(candidate:GetPosition(), power and site:GetPosition() or site)
                        if d < best and attempts < 6 then
                            if power then
                                local bp, pad = PerimeterSite(brain, candidate, data, state, 48, site)
                                attempts = attempts + 1
                                if bp then
                                    worker, tier, index, best = candidate, level, i, d
                                    id, point = bp, pad
                                end
                            else
                                worker, tier, index, best = candidate, level, i, d
                            end
                        end
                    end
                end
            end
        end
        if not worker then return end
        if power then
            -- A regular power request can be converted to assistance for
            -- an unrelated reactor. Reserve this exact pad in the native
            -- tracked queue instead, using the normal approach and priority.
            local move = GetLocationToMoveForConstruction(worker, point, id, 0, false)
            if move then
                M28Orders.IssueTrackedMoveAndBuild(worker, point, id, move, 1, false, 'NemArti')
            else
                M28Orders.IssueTrackedBuild(worker, point, id, false, 'NemArti')
            end
            TrackEngineerAction(worker, action, true, priority)
            table.insert(assigned, table.remove(available[tier], index))
            brain[cooldown] = now + 12
            return
        end
        if not StorageSite(brain, worker, data, state, 48) then return end
        local crew = {{},{},{}}
        crew[tier][1] = worker
        local sizes = tiLastBuildingSizeFromActionForTeam[team]
        local saved = sizes[action]
        sizes[action] = nil
        hydroRequest = state
        assign(action, 1, 5, nil, true, false, priority,
            data, state, team, plateau, zone, crew, assigned, false)
        hydroRequest = nil
        sizes[action] = saved
        if not crew[tier][1] then
            table.remove(available[tier], index)
            brain[cooldown] = now + 24
        end
    end

    local function FillHydro(priority, data, state, team, plateau, zone, available, assigned)
        local now = GetGameTimeSeconds()
        if now < 480 or now < (state.NemesisStorageCheck or 0) or not data[M28Map.subrefHydroLocations]
            or not data[M28Map.subrefHydroLocations][1] or M28Building.iLowestEnergyStorageTechAvailable ~= 1 then return end
        FillPerimeter(priority, data, state, team, plateau, zone, available, assigned, false)
    end

    local function SupplyBattery(priority, data, state, team, plateau, zone, available, assigned)
        local now = GetGameTimeSeconds()
        if now < 900 or now < (state.NemesisPowerCheck or 0) or M28Overseer.bUnitRestrictionsArePresent
            or not state[M28Map.subrefLZbCoreBase] or state[M28Map.subrefbEnemiesInThisOrAdjacentLZ]
            or (state[M28Map.refiEnemyAirToGroundThreat] or 0) > 0 then return end
        if not M28Utilities.IsTableEmpty(state[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]) then return end
        FillPerimeter(priority, data, state, team, plateau, zone, available, assigned, true)
    end

    ConsiderActionToAssign = function(action, tech, bp, extra, skipDemand, additive, priority,
            data, state, team, plateau, zone, available, assigned, water, faction, noAssist, spare)
        if action==refActionAssistSMD and not extra and not water then
            extra=NemesisFirstRound(state,team)
        end
        if (action==refActionRepairUnit or action==refActionRepairAllyUnit) and type(extra)=='table' and extra.UnitId
            and EntityCategoryContains(M28UnitInfo.refCategoryMex,extra.UnitId) and M28UnitInfo.IsUnitValid(extra)
            and NemesisMexUnsafe(LandOwner(team,M28Team,M28Map,M28Overseer),extra:GetPosition()) then return end
        -- On a close land front, the dual-role battery covers early air.
        -- Keep engineers available for guns and extractors through T2.
        if action == refActionBuildAirFactory and not water and GetGameTimeSeconds() < 600
            and not state[M28Map.subrefLZbSharedHumanBase] and not data[M28Map.subrefbPacifistArea]
            and not M28Overseer.bNoRushActive and not M28Overseer.bPacifistModeActive and not M28Map.bIsCampaignMap then
            local owner = LandOwner(team, M28Team, M28Map, M28Overseer)
            if owner and owner.NemesisAI and owner.NemesisCloseFront and owner.NemesisSeeker and owner.NemesisPass
                and not owner.Human and not owner.M28Easy and not owner.NemesisFallback and not owner.NemesisSeaUntil
                and owner:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) >= 1
                and owner:GetCurrentUnits(M28UnitInfo.refCategoryAirFactory) == 0 then
                if state[M28Map.subrefLZbCoreBase] and owner:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) < 3
                    and not M28UnitInfo.IsUnitRestricted('uab0101',owner:GetArmyIndex()) then
                    return assign(refActionBuildLandFactory,1,bp,nil,skipDemand,false,priority,
                        data,state,team,plateau,zone,available,assigned,false,faction,noAssist,spare)
                end
                return
            end
        end
        if action == refActionSpecialShieldDefence and not water and available and available[3] and available[3][1] then
            local blocked, target = blockedShieldPads(state, team)
            if blocked then
                if target then
                    assign(refActionBuildShield, 3, math.min(30, bp), target, skipDemand, additive, priority,
                        data, state, team, plateau, zone, available, assigned, false, faction, noAssist, spare)
                end
                return
            end
        end
        -- The stock loader also admits higher tiers for a T1 request.
        -- Share only its T1 list so a scarce advanced engineer stays at work.
        if action==refActionLoadOntoTransport and tech==1 and not water and available then
            local waiting=state[M28Map.reftoTransportsWaitingForUnits]
            local ship=waiting and not waiting[2] and waiting[1]
            if ship and ship.NemesisLift and ship.NemesisLift.expires>GetGameTimeSeconds() then
                available={available[1] or {},{},{}}
            end
        end
        -- Only advance the first air factory for a viable three-stop route.
        -- Use the native builder and leave emergency and hydro work alone.
        if not water and state[M28Map.subrefLZbCoreBase] and not state[M28Map.subrefbDangerousEnemiesInThisLZ]
            and (spare or action==refActionAssistLandFactory or action==refActionReclaimArea or action==refActionMoveToLandZone
                or action==refActionBuildMex or action==refActionBuildLandFactory or action==refActionBuildPower)
            and not faction and not state[M28Map.subrefLZbSharedHumanBase] and not data[M28Map.subrefbPacifistArea]
            and not M28Overseer.bAirFactoriesCantBeBuilt and available and available[1] and available[1][1]
            and GetGameTimeSeconds()>=92 and GetGameTimeSeconds()<150 and GetGameTimeSeconds()>=(state.NemesisRunway or 0) then
            local brain=available[1][1]:GetAIBrain()
            if brain.NemesisAI and not (brain.NemesisCloseFront and brain.NemesisSeeker and brain.NemesisPass)
                and brain:GetCurrentUnits(M28UnitInfo.refCategoryAirFactory)==0
                and brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory)>=1
                and brain:GetCurrentUnits(M28UnitInfo.refCategoryMex)>=3
                and brain:GetEconomyStored('MASS')>=120 and brain:GetEconomyStored('ENERGY')>=400
                and M28Air.NemesisExpansionPlan(brain) then
                state.NemesisRunway=GetGameTimeSeconds()+16
                assign(refActionBuildAirFactory,1,10,nil,true,false,priority,data,state,team,plateau,zone,available,assigned,false)
                if not available[1][1] then return end
            end
        end
        -- Reserve one free engineer before a routine expansion or assist job
        -- takes it. Prioritize finishing the existing shield over starting one.
        if state.NemesisMexRaids and not water and not spare and available
            and (action == refActionBuildMex or action == refActionReclaimArea or action == refActionMoveToLandZone
                or action == refActionAttackMoveToLandZone or action == refActionAssistLandFactory
                or action == refActionAssistAirFactory or action == refActionBuildMassStorage
                or action == refActionBuildSecondMassStorage)
            and GetGameTimeSeconds() >= (state.NemesisShieldCheck or 0)
            and not state[M28Map.subrefbDangerousEnemiesInThisLZ] and not state[M28Map.subrefLZbSharedHumanBase]
            and not M28Team.tTeamData[team][M28Team.subrefbTeamIsStallingEnergy]
            and LandOwner(team,M28Team,M28Map,M28Overseer) then
            local advanced = (available[2] and available[2][1]) or (available[3] and available[3][1])
            if advanced or (available[1] and available[1][1]) then
                state.NemesisShieldCheck = GetGameTimeSeconds()+2
                local unfinished
                for _,r in state.NemesisMexRaids do
                    local s = r.generator
                    if M28UnitInfo.IsUnitValid(s) and M28UnitInfo.IsUnitValid(r.mex) and s:GetFractionComplete() < 1
                        and s:GetAIBrain() == r.mex:GetAIBrain() and s:GetAIBrain().M28Team == team then
                        unfinished = s
                        break
                    end
                end
                if unfinished then
                    assign(refActionRepairUnit,1,5,unfinished,true,false,priority,data,state,team,plateau,zone,available,assigned,false)
                elseif advanced then
                    local amount,level,mex = GetBPMinTechAndUnitForFixedShields(data,state,team,
                        state[M28Map.subrefLZbCoreBase],true,false,false,zone,plateau)
                    if amount > 0 and mex and state.NemesisMexRaids and state.NemesisMexRaids[key(mex:GetPosition())] then
                        assign(refActionBuildShield,level,10,mex,true,false,priority,data,state,team,plateau,zone,available,assigned,false)
                    end
                end
            end
        end
        if state.NemesisMexRaids and (action == refActionBuildMassStorage or action == refActionBuildSecondMassStorage)
            and M28Utilities.IsTableEmpty(safeSlots(team,state,data[M28Map.subrefLZOrWZMassStorageLocationsAvailable])) then return end
        if action == refActionReclaimFriendlyUnit and not extra and state[M28Map.subreftoUnitsToReclaim]
            and LandOwner(team, M28Team, M28Map, M28Overseer) then
            local list = state[M28Map.subreftoUnitsToReclaim]
            protectPower(list)
            if not list[1] then return end
        end
        if not water and state[M28Map.subrefLZbCoreBase] and available and available[1] and available[1][1]
            and (action == refActionBuildHydro or action == refActionAssistLandFactory or action == refActionAssistAirFactory
                or action == refActionReclaimArea or action == refActionBuildMassStorage or spare)
            and restorePower(data, state, team, plateau, zone, available, assigned, priority) and not available[1][1]
            and not available[2][1] and not available[3][1] then return end
        if not water and available and available[1] and available[1][1] and state[M28Map.subrefLZbCoreBase]
            and (GetGameTimeSeconds() >= 145 or not available[1][1]:GetAIBrain().NemesisOpening)
            and (spare or action == refActionAssistLandFactory or action == refActionAssistAirFactory
                or (available[1][2] and (action == refActionReclaimArea or action == refActionBuildMassStorage))) then
            SendSurveyor(data, state, team, plateau, zone, available, assigned, priority)
        end
        if not water and plateau and plateau > 0 and available and available[1] and available[2] and available[3]
            and (spare or available[1][2] or available[2][2] or available[3][2])
            and action ~= refActionBuildEmergencyPD and action ~= refActionBuildAA
            and action ~= refActionBuildSMD and action ~= refActionAssistSMD and action ~= refActionBuildPower then
            FillHydro(priority, data, state, team, plateau, zone, available, assigned)
            if spare or available[1][2] or available[2][2] or available[3][2] then
                SupplyBattery(priority, data, state, team, plateau, zone, available, assigned)
            end
        end
        -- Give a fresh landing an extractor before routine outpost work.
        -- Leave any remaining factory and support demand in place.
        if not water and tech == 1 and not faction and (action==refActionBuildLandFactory or action==refActionBuildAirFactory
                or action==refActionReclaimArea or action==refActionMoveToLandZone or spare)
            and available and available[1] and available[1][1] and available[1][1].NemesisArrival
            and GetGameTimeSeconds()-available[1][1].NemesisArrival < 12
            and not state[M28Map.subrefbDangerousEnemiesInThisLZ]
            and (state[M28Map.subrefTThreatEnemyCombatTotal] or 0) <= 0
            and (state[M28Map.refiEnemyAirToGroundThreat] or 0) <= 0
            and not state[M28Map.subrefLZbSharedHumanBase] and not data[M28Map.subrefbPacifistArea]
            and (not state.NemesisClaimedAt or GetGameTimeSeconds()-state.NemesisClaimedAt > 15)
            and data[M28Map.subrefMexUnbuiltLocations] and data[M28Map.subrefMexUnbuiltLocations][1]
            and LandOwner(team,M28Team,M28Map,M28Overseer)==available[1][1]:GetAIBrain() then
            local before = table.getn(available[1])
            state.NemesisClaimedAt = GetGameTimeSeconds()
            assign(refActionBuildMex,1,5,nil,true,false,priority,data,state,team,plateau,zone,available,assigned,false)
            if before > table.getn(available[1]) and not available[1][1] then return end
        end
        if not water and tech == 1 and GetGameTimeSeconds() < 145 and state[M28Map.subrefLZbCoreBase]
            and (action == refActionBuildHydro or action == refActionBuildPower or action == refActionBuildMex
                or action == refActionBuildLandFactory or action == refActionBuildAirFactory)
            and available and available[1] and available[1][1] then
            local unit = available[1][1]
            local owner = unit:GetAIBrain()
            if owner.NemesisAI and data == M28Map.GetLandOrWaterZoneData(M28Map.GetPlayerStartPosition(owner)) then
                local step, pending = NemesisOpeningStep(owner)
                if step == refActionBuildPower then
                    if pending then
                        M28Orders.IssueTrackedRepair(unit, pending, false, 'NemPgen', false)
                        TrackEngineerAction(unit, refActionBuildPower, false, priority)
                        table.insert(assigned, table.remove(available[1], 1))
                    end
                    return
                elseif step then
                    return assign(step, 1, step == refActionBuildMex and 15 or 10, nil, true, false,
                        priority, data, state, team, plateau, zone, available, assigned, false)
                end
            end
        end
        -- A fresh hydro can pull the last builder back into the barrage.
        -- Let the normal queue consider extractor repairs and other work
        -- while stored power can carry a damaged starting base.
        if not water and action == refActionBuildHydro and state[M28Map.subrefLZbCoreBase] then
            local owner = LandOwner(team, M28Team, M28Map, M28Overseer)
            if owner and owner.NemesisCloseFront and owner.NemesisBreachUntil and not owner.NemesisSeaUntil
                and GetGameTimeSeconds() < math.min(owner.NemesisBreachUntil, 360)
                and owner:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) == 1
                and owner:GetCurrentUnits(M28UnitInfo.refCategoryMex) <= 2
                and owner:GetEconomyStored('ENERGY') >= 3000 then return end
        end
        -- Skip only fresh shipyard requests. Repairs, naval production,
        -- other shores and the rest of the engineer queue stay available.
        if water and action == refActionBuildNavalFactory then
            local owner = LandOwner(team, M28Team, M28Map, M28Overseer)
            local retry = owner and owner.NemesisDocks and owner.NemesisDocks[zone]
            if retry and GetGameTimeSeconds() < retry then return end
        end
        if action == refActionBuildShield or action == refActionBuildSecondShield then
            if LandOwner(team, M28Team, M28Map, M28Overseer) and not WorthShielding(extra, action == refActionBuildSecondShield) then return end
        elseif action == refActionBuildEmergencyPD or action == refActionBuildAA or action == refActionBuildSecondPD
            or action == refActionFortifyFirebase or action == refActionSAMCreep or action == refActionBuildWall then
            local owner = LandOwner(team, M28Team, M28Map, M28Overseer)
            if owner and not (action == refActionBuildEmergencyPD and not water
                and allowFirstGun(owner, data, state)) then
                if action ~= refActionBuildEmergencyPD and action ~= refActionBuildAA then return end
                if not EmergencyOnly(action, state) then return end
                -- Do not import engineers to fortify a quiet or already lost position.
                skipDemand = true
            end
        end
        if not water and available and state[M28Map.subrefLZbCoreBase] and available[3] and available[3][1]
            and not state[M28Map.subrefbDangerousEnemiesInThisLZ] and not state[M28Map.subrefbLZWantsDFSupport]
            and action ~= refActionBuildEmergencyPD and action ~= refActionBuildAA and action ~= refActionBuildPower
            and action ~= refActionBuildSMD and action ~= refActionAssistSMD and action ~= refActionBuildShield
            and action ~= refActionBuildSecondShield and action ~= refActionAssistShield
            and (state.NemesisSurgeCheck or 0) <= GetGameTimeSeconds() then
            local power,project = NemesisParagonBudget(action, data, state, team, available[3])
            if project then
                assign(refActionRepairUnit, 3, power, project, true, false, priority,
                    data, state, team, plateau, zone, available, assigned, false, nil, true)
            elseif power then
                paragonZone = state
                assign(refActionBuildGameEnder, 3, power, nil, true, false, priority,
                    data, state, team, plateau, zone, available, assigned, false, M28UnitInfo.refFactionAeon, true)
                paragonZone = nil
            end
            ParagonSurge(ArmyBrains[state[M28Map.reftiClosestFriendlyM28BrainIndex]],
                priority,data,state,team,plateau,zone,available,assigned)
        end
        if not water and not spare and plateau and plateau > 0 and state[M28Map.subrefLZbCoreBase]
            and available and available[3] and available[3][1]
            and action ~= refActionBuildEmergencyPD and action ~= refActionBuildAA
            and action ~= refActionBuildSMD and action ~= refActionAssistSMD and action ~= refActionBuildPower then
            if not RequestBattery(priority, data, state, team, plateau, zone, available, assigned) then
                RequestYolona(priority, data, state, team, plateau, zone, available, assigned)
            end
        end
        if not water and plateau and plateau > 0 and state[M28Map.subrefLZbCoreBase]
            and available and available[1] and available[1][1] and not spare
            and action ~= refActionBuildEmergencyPD and action ~= refActionBuildPower
            and action ~= refActionBuildMex and action ~= refActionBuildHydro and action ~= refActionBuildSMD then
            GuardHome(priority,data,state,team,plateau,zone,available,assigned)
        end
        if not water and state[M28Map.subrefLZbCoreBase] and not spare and GetGameTimeSeconds() < 360 then
            Opening(action, priority, data, state, team, plateau, zone, available, assigned)
        end
        -- Start separate extractors in parallel where the grid can support it.
        -- The allocator subtracts existing work and reserves individual sites.
        if action == refActionBuildMex and tech == 1 and bp and bp > 0 and bp < 15 and not water and not additive
            and not state[M28Map.subrefLZbSharedHumanBase] and not state[M28Map.subrefbEnemiesInThisOrAdjacentLZ]
            and data[M28Map.subrefMexUnbuiltLocations] and data[M28Map.subrefMexUnbuiltLocations][2]
            and not state[M28Map.subrefbDangerousEnemiesInThisLZ] and state[M28Map.refiEnemyAirToGroundThreat] == 0
            and (state[M28Map.refiNonM28TeammateFactoryCount] or 0) == 0
            and GetGameTimeSeconds() - (state[M28Map.refiTimeLastRunFromEnemyLand] or 0) >= 30
            and M28Utilities.IsTableEmpty(state[M28Map.subrefTEngineersTravelingHere])
            and M28Team.tTeamData[team][M28Team.subrefiTeamAverageEnergyPercentStored] > 0.25
            and not M28Team.tTeamData[team][M28Team.subrefbTeamIsStallingEnergy] then
            -- A factory-heavy opening needs its first wreck field. Keep
            -- the normal extractor crew while the lines are starving.
            local owner = LandOwner(team, M28Team, M28Map, M28Overseer)
            if owner and (GetGameTimeSeconds() >= 300 or owner:GetEconomyStored('MASS') >= 100
                or owner:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) < 3) then
                bp = math.max(bp, data[M28Map.subrefMexUnbuiltLocations][3] and 15 or 10)
            end
        end
        -- A repeated request raises the existing shortfall. Count its delta
        -- once, even if the caller asks for additional build power.
        local requests = state[M28Map.subreftiBPWantedByAction]
        local prior = requests and requests[action]
        if prior and prior > 0 and tech == 1 and action == refActionBuildMex and not skipDemand
            and LandOwner(team, M28Team, M28Map, M28Overseer) then
            local need = state[M28Map.subrefTBuildPowerByTechWanted]
            local before = need[1] or 0
            assign(action, tech, bp, extra, skipDemand, additive, priority,
                data, state, team, plateau, zone, available, assigned, water, faction, noAssist, spare)
            if requests[action] > prior and (need[1] or 0) - before >= requests[action] then
                need[1] = need[1] - prior
            end
            return
        end
        if not water and skipDemand and type(extra) == 'number' and not faction
            and (action == refActionMoveToLandZone or action == refActionAttackMoveToLandZone)
            and not state[M28Map.subrefbDangerousEnemiesInThisLZ]
            and LandOwner(team, M28Team, M28Map, M28Overseer) then
            if extra == zone then return end
            local target = M28Map.tAllPlateaus[plateau][M28Map.subrefPlateauLandZones][extra]
            local dest = target and target[M28Map.subrefLZTeamData][team]
            if dest then
                local core = dest[M28Map.subrefLZbCoreBase]
                if tech==1 and not core and GetGameTimeSeconds()<(dest.NemesisLiftUntil or 0) then return end
                if dest[M28Map.subrefbDangerousEnemiesInThisLZ] then
                    if not core then return end
                elseif available and assigned and tech and tech >= 1 and tech <= 3 then
                    -- Combined requests include zero-demand tiers. Match only
                    -- the first positive tier and leave the rest outstanding.
                    local demand = dest[M28Map.subrefTBuildPowerByTechWanted]
                    if demand and action == refActionMoveToLandZone and additive and bp then
                        for tier = tech, 3 do
                            if (demand[tier] or 0) > 0 then
                                tech = tier
                                bp = math.min(bp, demand[tier])
                                break
                            end
                        end
                    end
                    local wanted = dest[M28Map.subreftiBPWantedByAction]
                    local mex = wanted and wanted[refActionBuildMex] or 0
                    if tech == 1 and not core and mex <= 0 then
                        if Counterflow(state, team, plateau, zone, extra) then return end
                        -- A crowded outpost can feed several requests. Send
                        -- up to two standard T1 builders per routine batch.
                        if bp and bp > 10 and available[1] and available[1][5] then bp = 10 end
                        return transfer(action, tech, bp, extra, skipDemand, additive, priority,
                            data, state, team, plateau, zone, available, assigned, water, faction, noAssist, spare)
                    end
                end
            end
        end
        return assign(action, tech, bp, extra, skipDemand, additive, priority,
            data, state, team, plateau, zone, available, assigned, water, faction, noAssist, spare)
    end

    local reclaimers = M28UnitInfo.refCategoryEngineer * categories.LAND
        - categories.COMMAND - categories.SUBCOMMANDER - categories.EXPERIMENTAL

    -- Only act on confirmed, currently visible threats. A whole land
    -- zone being contested says little about a particular factory exit.
    -- Check real terrain at the final, snapped pad. The engine already
    -- raises the muzzle and target, so pass ground heights, not unit Y.
    function NemesisFiringLane(brain,site,goal)
        local dx,dz=goal[1]-site[1],goal[3]-site[3]
        local length=math.sqrt(dx*dx+dz*dz)
        if length<1 then return false end
        dx,dz=dx/length,dz/length
        local start={site[1],GetTerrainHeight(site[1],site[3]),site[3]}
        -- Keep the wall ring and its immediate approaches on the same shelf.
        for i=-2,2,2 do
            for j=-2,2,2 do
                if math.abs(GetTerrainHeight(start[1]+i,start[3]+j)-start[2])>0.55 then return false end
            end
        end
        local function clear(depth,side)
            local x,z=start[1]+dx*depth-dz*side,start[3]+dz*depth+dx*side
            local target={x,0,z}
            if not M28Conditions.IsLocationInPlayableArea(target) then return false end
            target[2]=GetTerrainHeight(x,z)
            return not brain:CheckBlockingTerrain(start,target,'None')
        end
        -- A crest can hide the middle of the approach while leaving
        -- a distant summit visible. Reject those blind pockets first.
        local reach=math.min(39,length)
        if not clear(reach,0) or not clear(reach*0.66,0) or not clear(reach*0.34,0) then return false end
        local count=0
        for _,sign in {-1,1} do
            if clear(reach*0.58,sign*7) then count=count+1 end
            if clear(reach,sign*11) then count=count+1 end
        end
        return count>=2
    end

    -- One lifetime credit per finished Seeker. Only the near lane
    -- contributes, even if the forward garrison is already online.
    function NemesisCountPassGun(line,gun)
        if gun.NemesisPassCounted or gun:GetFractionComplete()<1 or (line.finished or 0)>=4 then return end
        local dist=M28Utilities.GetDistanceBetweenPositions
        local p=gun:GetPosition()
        local progress=dist(line.node,line.goal)-dist(p,line.goal)
        if progress>5 and dist(p,line.node)<progress+10 then
            gun.NemesisPassCounted=true
            line.finished=(line.finished or 0)+1
        end
    end

    function NemesisBuilderExposed(brain, pos, radius, minimum, margin)
        local army = brain:GetArmyIndex()
        for _, enemy in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryDangerousToLand + categories.COMMAND, pos, radius, 'Enemy') do
            local blip = M28UnitInfo.IsUnitValid(enemy) and enemy:GetBlip(army)
            if blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army)
                and M28Utilities.GetDistanceBetweenPositions(pos, enemy:GetPosition()) <= math.max(minimum, (enemy[M28UnitInfo.refiCombatRange] or 0) + margin) then
                return true
            end
        end
        return false
    end

    -- Remember observed fire around each mass point across assignments.
    -- A second builder must not immediately inherit the first one's risk.
    local function checkMexRisk(brain)
        return brain and brain.NemesisAI and not brain.Human and brain.NemesisCloseFront and brain.NemesisPass
    end

    function NemesisMexUnsafe(brain,p)
        if not checkMexRisk(brain)
            or not p or brain.NemesisFallback or brain.NemesisSeaUntil
            or LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer)~=brain then return false end
        local now=GetGameTimeSeconds()
        local line=brain.NemesisPass
        local sites=line.mexRisk or {}
        line.mexRisk=sites
        local key=math.floor(p[1]+0.5)*8192+math.floor(p[3]+0.5)
        local site=sites[key] or {}
        sites[key]=site
        if now<(site.check or 0) then return now<(site.stop or 0) end
        site.check=now+1
        local army=brain:GetArmyIndex()
        local dist=M28Utilities.GetDistanceBetweenPositions
        for _,v in brain:GetUnitsAroundPoint(categories.COMMAND+M28UnitInfo.refCategoryDangerousToLand,p,55,'Enemy') do
            local blip=M28UnitInfo.IsUnitValid(v) and v:GetBlip(army)
            if blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army) and IsEnemy(army,v:GetAIBrain():GetArmyIndex()) then
                local acu=EntityCategoryContains(categories.COMMAND,v.UnitId)
                if dist(p,v:GetPosition())<=math.max(acu and 37 or 17,(v[M28UnitInfo.refiCombatRange] or 0)+(acu and 12 or 4)) then
                    site.stop=math.max(site.stop or 0,now+(acu and 20 or 9))
                end
            end
        end
        return now<(site.stop or 0)
    end

    local chooseSite=GetBestBuildLocationForTarget
    GetBestBuildLocationForTarget=function(u,id,origin,spots,radius,tried,direct,overlap,away)
        if spots and spots[1] and u and u.GetAIBrain and id and EntityCategoryContains(M28UnitInfo.refCategoryMex,id)
            and checkMexRisk(u:GetAIBrain()) then
            local safe={}
            for _,p in spots do
                if not NemesisMexUnsafe(u:GetAIBrain(),p) then table.insert(safe,p) end
            end
            if not safe[1] then return end
            spots=safe
        end
        return chooseSite(u,id,origin,spots,radius,tried,direct,overlap,away)
    end

    local unfinishedMex=GetPartCompleteBuildingInZone
    GetPartCompleteBuildingInZone=function(team,plateau,zone,category,water,ignore)
        local u=unfinishedMex(team,plateau,zone,category,water,ignore)
        -- Keep searching after a dangerous foundation. The caller's
        -- offset already excludes earlier jobs in the same zone.
        local skipped = ignore or 0
        while not water and M28UnitInfo.IsUnitValid(u) and EntityCategoryContains(M28UnitInfo.refCategoryMex,u.UnitId) do
            local owner = LandOwner(team,M28Team,M28Map,M28Overseer)
            if not NemesisMexUnsafe(owner,u:GetPosition()) then break end
            skipped = skipped + 1
            local candidate = unfinishedMex(team,plateau,zone,category,water,skipped)
            if candidate == u then return end
            u = candidate
        end
        return u
    end
    -- Shoreline engineers can be between navigation cells. Only for a
    -- missing cell, search from a resource in the task's assigned zone.
    -- Stock placement still checks legality, reservations and pathing.
    local function resourceZone(position)
        local plateau, cell = M28Map.GetPlateauAndLandZoneReferenceFromPosition(position)
        if (cell or 0) > 0 then
            local region = M28Map.tAllPlateaus and M28Map.tAllPlateaus[plateau]
            local cells = region and region[M28Map.subrefPlateauLandZones]
            return cells and cells[cell]
        end
        local water = M28Map.GetWaterZoneFromPosition(position)
        local pond = water and M28Map.tiPondByWaterZone and M28Map.tiPondByWaterZone[water]
        local region = pond and pond > 0 and M28Map.tPondDetails and M28Map.tPondDetails[pond]
        local cells = region and region[M28Map.subrefPondWaterZones]
        return cells and cells[water]
    end
    local locate = GetBlueprintAndLocationToBuild
    GetBlueprintAndLocationToBuild = function(brain, unit, action, category, radius, adjacency,
            origin, queued, neighbour, buildable, cheapest, zone, state, nested, blueprint)
        -- A Kennel pod can assist a generator without being able to
        -- start it. Decline only confirmed impossible power requests.
        if unit and unit.UnitId == 'xea3204' and category and not blueprint and brain and brain.NemesisAI
            and (action == refActionBuildPower or action == refActionBuildSecondPower or action == refActionBuildThirdPower)
            and unit:GetAIBrain() == brain and LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) == brain then
            local choices = EntityCategoryGetUnitList(category)
            local unsupported = choices[1] ~= nil
            for _, id in choices do
                if unit:CanBuild(id) ~= false then
                    unsupported = false
                    break
                end
            end
            if unsupported then return nil, nil end
        end
        local recoveredFrom
        -- The ACU passes a category instead of a build action. Only expand
        -- that category for an unmapped origin, never on ordinary placement.
        if brain and brain.NemesisAI and unit and not origin and not nested
            and (action == refActionBuildMex or action == refActionBuildHydro or action == refActionBuildMassStorage
                or (not action and category)) and unit:GetAIBrain() == brain then
            local position = unit:GetPosition()
            if not resourceZone(position) then
                local key
                if action == refActionBuildMex or (not action and category
                    and M28Utilities.DoesCategoryContainCategory(M28UnitInfo.refCategoryMex, category, true)) then
                    key = M28Map.subrefMexUnbuiltLocations
                elseif action == refActionBuildHydro then
                    key = M28Map.subrefHydroUnbuiltLocations
                elseif action == refActionBuildMassStorage then
                    key = M28Map.subrefLZOrWZMassStorageLocationsAvailable
                end
                if key then
                    if not zone or not radius or radius <= 0 or not unit.CanPathTo then return nil, nil end
                    local best = radius
                    for _, point in (zone[key] or {}) do
                        local dist = M28Utilities.GetDistanceBetweenPositions(position, point)
                        if dist <= best and resourceZone(point) == zone and unit:CanPathTo(point) then
                            origin, best = point, dist
                        end
                    end
                    if not origin then return nil, nil end
                    recoveredFrom = position
                end
            end
        end
        -- A naval staging yard with an incidental shield is not a dome.
        if action == refActionBuildShield and category and not blueprint and origin
            and brain and brain.NemesisAI and not brain.Human and state and not state[M28Map.subrefLZbSharedHumanBase]
            and GetTerrainHeight(origin[1], origin[3]) >= GetSurfaceHeight(origin[1], origin[3])
            and LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) then
            category = category - categories.AIRSTAGINGPLATFORM
        end
        local id, point = locate(brain, unit, action, category, radius, adjacency, origin, queued,
            neighbour, buildable, cheapest, zone, state, nested, blueprint)
        -- Re-centering can select a different marker. Enforce the original
        -- constraints again before applying the usual workforce safeguards.
        if recoveredFrom and (not id or not point or resourceZone(point) ~= zone
            or M28Utilities.GetDistanceBetweenPositions(recoveredFrom, point) > radius
            or not unit:CanPathTo(point)) then return nil, nil end
        if brain and brain.NemesisAI and state and state.NemesisMexRaids
            and (action == refActionBuildMassStorage or action == refActionBuildSecondMassStorage) then
            -- An exposed slot is deliberately withheld, not a failed search.
            if point then return id,point end
            return nil,nil
        end
        -- The opening is over. Don't send the last builders back to
        -- a shelled hydro pad while the base still has a power reserve.
        -- Only veto a fresh build at a site under observed fire.
        if action == refActionBuildHydro and brain and brain.NemesisAI and brain.NemesisCloseFront
            and state and state[M28Map.subrefLZbCoreBase] and state[M28Map.subrefbEnemiesInThisOrAdjacentLZ]
            and not nested and not queued and not state[M28Map.subrefLZbSharedHumanBase]
            and GetGameTimeSeconds() >= 360 and EntityCategoryContains(reclaimers, unit.UnitId)
            and brain:GetCurrentUnits(reclaimers) <= 2 and brain:GetEconomyStored('ENERGY') >= 1800
            and LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer) then
            if id and point and NemesisBuilderExposed(brain, point, 36, 16, 3) then return nil, nil end
            return id, point
        end
        -- While rebuilding the workforce, keep the last two T1 builders
        -- out of contested outer expansion lanes. Home mexes stay eligible.
        if action == refActionBuildMex and brain and brain.NemesisAI and brain.NemesisCloseFront and state and not nested
            and state[M28Map.subrefbEnemiesInThisOrAdjacentLZ] and not state[M28Map.subrefLZbSharedHumanBase]
            and GetGameTimeSeconds() >= 240 and EntityCategoryContains(categories.TECH1 * categories.ENGINEER * categories.LAND,unit.UnitId)
            and brain:GetCurrentUnits(reclaimers) <= 2 and LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer) then
            if id and point then
                local home = M28Map.GetPlayerStartPosition(brain)
                if M28Utilities.GetDistanceBetweenPositions(home, unit:GetPosition()) < 27
                    and M28Utilities.GetDistanceBetweenPositions(home, point) > 36 then return nil, nil end
            end
            return id, point
        end
        return id, point
    end
    -- Keep ordinary production behind the pass. Only re-site a new build
    -- if the native choice would put it on the approach or outside the base.
    -- Hydro pads, shipyards, repairs and the opening queue keep their sites.
    local industrySite = GetBlueprintAndLocationToBuild
    GetBlueprintAndLocationToBuild = function(brain, unit, action, category, radius, adjacency,
            origin, queued, neighbour, buildable, cheapest, zone, state, nested, blueprint)
        if action == refActionBuildEnergyStorage and not nested and not origin and not blueprint
            and brain and brain.NemesisAI and unit and state and (hydroRequest == state or GetGameTimeSeconds() >= 480) then
            local storage, pad = StorageSite(brain, unit, zone, state, radius)
            if storage or hydroRequest == state then return storage, pad end
        end
        local id, point = industrySite(brain,unit,action,category,radius,adjacency,
            origin,queued,neighbour,buildable,cheapest,zone,state,nested,blueprint)
        if id and point and EntityCategoryContains(M28UnitInfo.refCategoryMex,id) and NemesisMexUnsafe(brain,point) then return nil,nil end
        -- Spend the T1 defense budget on the Seeker line. Decline the
        -- Erupter before reserving a site or assigning its assistants.
        if id=='uab2104' and brain and brain.NemesisPass and brain.NemesisAI and brain.NemesisSeeker
            and not brain.Human and not brain.NemesisFallback and not brain.NemesisSeaUntil then return nil,nil end
        if id=='uab2101' and brain and brain.NemesisAI and not brain.Human then return nil,nil end
        if nested or not id or not point or not brain.NemesisAI or not brain.NemesisCloseFront
            or brain.NemesisSeaUntil or brain.NemesisFallback or GetGameTimeSeconds()<100
            or not EntityCategoryContains(M28UnitInfo.refCategoryLandFactory + M28UnitInfo.refCategoryAirFactory
                + M28UnitInfo.refCategoryPower, id)
            or LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer)~=brain then return id,point end

        local home = M28Map.GetPlayerStartPosition(brain)
        local area, intel = M28Map.GetLandOrWaterZoneData(home,true,brain.M28Team)
        local goal = (brain.NemesisPass and brain.NemesisPass.goal) or (intel and intel[M28Map.reftClosestEnemyBase])
        if not area or not intel or intel[M28Map.subrefLZbSharedHumanBase] or not goal then return id,point end
        local distance = M28Utilities.GetDistanceBetweenPositions
        local length = math.max(1,distance(home,goal))
        local x,z = (goal[1]-home[1])/length,(goal[3]-home[3])/length
        local function inside(p)
            local dx,dz = p[1]-home[1],p[3]-home[3]
            return dx*dx+dz*dz<=43*43 and dx*x+dz*z<=12
        end
        if inside(point) then return id,point end

        -- Never recall the front ACU or a distant expansion crew to place
        -- a generator. Leave the request open for a home engineer instead.
        local reach = EntityCategoryContains(categories.COMMAND,unit.UnitId) and 33 or 62
        if distance(unit:GetPosition(),home)>reach or M28Conditions.IsTargetNearActiveNukeTarget(home,brain.M28Team,65) then
            return nil,nil
        end
        local pl,cell = M28Map.GetPlateauAndLandZoneReferenceFromPosition(home)
        if not pl or pl<=0 or not cell or cell<=0 then return nil,nil end
        local options = GetPotentialBuildLocationsNearLocation(brain,area,pl,cell,M28UnitInfo.GetBuildingSize(id),4)
        local rear = {}
        for _,p in options or {} do
            if inside(p) then table.insert(rear,p) end
        end
        if rear[1] then
            local spot = GetBestBuildLocationForTarget(unit,id,home,rear,43,true,false,true)
            if spot and inside(spot) and unit:CanPathTo(spot)
                and not M28Conditions.IsTargetNearActiveNukeTarget(spot,brain.M28Team,65) then return id,spot end
        end
        return nil,nil
    end

    -- Stock high-value callbacks reach every team, including ones that never
    -- saw the loss. For Nemesis the witness callback owns this decision.
    local highValue = HighValueReclaimOrder
    HighValueReclaimOrder = function(team, prop, point)
        if not LandOwner(team, M28Team, M28Map, M28Overseer) then
            return highValue(team, prop, point)
        end
    end

    function NemesisSafeWreckZone(team, plateau, zone, point)
        local land = M28Map.tAllPlateaus[plateau]
        local data = land and land[M28Map.subrefPlateauLandZones][zone]
        local state = data and data[M28Map.subrefLZTeamData][team]
        if state and not data[M28Map.subrefbPacifistArea]
            and not state[M28Map.subrefbDangerousEnemiesInThisLZ]
            and (state[M28Map.subrefTThreatEnemyCombatTotal] or 0) == 0
            and (state[M28Map.refiEnemyAirToGroundThreat] or 0) == 0
            and M28Conditions.IsLocationInPlayableArea(point)
            and not M28Conditions.IsTargetNearActiveNukeTarget(point, team, 65) then
            return data, state
        end
    end

    function NemesisRecoverWreck(brain, record, point, prop)
        local team = brain.M28Team
        if not brain.NemesisAI or brain.M28IsDefeated or not M28Map.bReclaimManagerActive
            or not LandOwner(team, M28Team, M28Map, M28Overseer)
            or prop:BeenDestroyed() or brain:GetEconomyStoredRatio('MASS') >= 0.95 then return end
        local plateau, zone = M28Map.GetPlateauAndLandZoneReferenceFromPosition(point)
        if not zone or zone <= 0 then return end
        local data, state = NemesisSafeWreckZone(team, plateau, zone, point)
        if not data then return end
        local island = NavUtils.GetTerrainLabel(M28Map.refPathingTypeLand, point)
        if not island or island <= 0 or island ~= data[M28Map.subrefLZIslandRef] then return end

        -- One responder per witnessing brain. Prefer a short approach and
        -- high build power without taking an engineer off an existing task.
        local best, cost
        for _, unit in brain:GetUnitsAroundPoint(reclaimers, point, 70, 'Ally') do
            if M28UnitInfo.IsUnitValid(unit) and unit:GetAIBrain() == brain
                and not unit[refiAssignedAction] and not unit[refbPrimaryBuilder]
                and not unit[M28UnitInfo.refbSpecialMicroActive] and unit:GetFractionComplete() >= 1
                and unit:IsIdleState() and not unit:IsPaused() and not unit:IsUnitState('Attached') then
                local pos = unit:GetPosition()
                local p, z = M28Map.GetPlateauAndLandZoneReferenceFromPosition(pos)
                if p == plateau and z == zone and NavUtils.GetTerrainLabel(M28Map.refPathingTypeLand, pos) == island then
                    local bp = unit:GetBlueprint()
                    local walk = math.max(0, M28Utilities.GetDistanceBetweenPositions(pos, point) - (bp.Economy.MaxBuildDistance or 5))
                    local score = walk / math.max(1, bp.Physics.MaxSpeed or 1) + 100 / math.max(1, bp.Economy.BuildRate or 1)
                    if not cost or score < cost then best, cost = unit, score end
                end
            end
        end
        if best then
            NemesisTakeWreck(best, prop, record)
        elseif not state[M28Map.subrefLZbCoreBase]
            and M28Utilities.GetDistanceBetweenPositions(point, data[M28Map.subrefMidpoint]) <= 65 then
            record.dropPlateau, record.dropZone = plateau, zone
            brain.NemesisRecoverUntil = record.time + 60
        end
    end

    -- Forced reissue appends a new record on success. A rejected request
    -- can leave an unrelated queue, even an older order for the same prop.
    local function lastOrder(worker)
        local orders = worker[M28Orders.reftiLastOrders]
        return orders and orders[worker[M28Orders.refiOrderCount]]
    end

    function NemesisTakeWreck(best, prop, record)
        local previous = lastOrder(best)
        M28Orders.IssueTrackedReclaim(best, prop, true, 'NAIWreck', false, true)
        local order = lastOrder(best)
        if not order or order == previous
            or order[M28Orders.subrefiOrderType] ~= M28Orders.refiOrderIssueReclaim
            or order[M28Orders.subrefoOrderUnitTarget] ~= prop then return end

        best[refiLastReclaimTargetValue] = record.mass
        local a, b = M28Map.GetReclaimSegmentsFromLocation(prop.CachePosition)
        TrackEngineerAction(best, refActionReclaimArea, false, 1, nil, {a, b})
        record.collecting = true
    end

    -- One fallback site per witnessed defeat. An engineer can afford the
    -- longer walk while the old factory is still producing. Keep an ACU
    -- rebuilding from scratch within build range of the extractor ring.
    local landLine = M28UnitInfo.refCategoryLandFactory * categories.TECH1
    function NemesisFallbackSite(brain, builder, emergency)
        if LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) ~= brain then return end
        local home = M28Map.GetPlayerStartPosition(brain)
        local centre = {ScenarioInfo.size[1]/2, 0, ScenarioInfo.size[2]/2}
        local direction = M28Utilities.GetAngleFromAToB(centre, home) + (emergency and 0 or 30)
        local target = M28Utilities.MoveInDirection(home, direction, emergency and 12 or 30, true, true, false)
        if not target or not M28Conditions.IsLocationInPlayableArea(target) then return end
        local bp = M28Factory.GetBlueprintThatCanBuildOfCategory(brain, landLine, builder)
        local skirt = bp and __blueprints[bp].Physics
        if not skirt or not skirt.SkirtSizeX or not skirt.SkirtSizeZ or not builder:CanBuild(bp) then return end
        local dx, dz = math.mod(skirt.SkirtSizeX,2)/2, math.mod(skirt.SkirtSizeZ,2)/2
        local x, z = math.floor(target[1]+0.5-dx)+dx, math.floor(target[3]+0.5-dz)+dz
        local spot = GetBestBuildLocationForTarget(builder, bp, {x,GetTerrainHeight(x,z),z}, {}, emergency and 4 or 5, false, true, true)
        if not spot or not M28Conditions.IsLocationInPlayableArea(spot) or M28Conditions.IsTargetNearActiveNukeTarget(spot, brain.M28Team, 65) then return end
        local group = NavUtils.GetLabel('Land', spot)
        if not group or group <= 0 or group ~= NavUtils.GetLabel('Land', builder:GetPosition()) then return end
        for _, f in brain:GetListOfUnits(M28UnitInfo.refCategoryLandFactory, false, false) do
            if M28UnitInfo.IsUnitValid(f) and f:GetFractionComplete() < 1 then return end
        end
        for _, builder in brain:GetListOfUnits(M28UnitInfo.refCategoryEngineer, false, true) do
            for _, order in builder[reftQueuedBuildings] or {} do
                local id = order[subrefBuildingID]
                if id and EntityCategoryContains(M28UnitInfo.refCategoryLandFactory, id) then return end
            end
        end
        return spot, bp
    end

    -- Use one available T1 engineer per check. Only help a working
    -- aircraft line when the island has spare labor and stored resources.
    local function reinforceAir(brain, unit, team)
        local now = GetGameTimeSeconds()
        if now >= brain.NemesisSeaUntil or now < (brain.NemesisWingCheck or 0)
            or unit:IsUnitState('Attached') or unit[M28UnitInfo.refbSpecialMicroActive]
            or not (M28Orders.bDontConsiderCombinedArmy or unit.M28Active)
            or LandOwner(team, M28Team, M28Map, M28Overseer) ~= brain then return false end
        brain.NemesisWingCheck = now + 5
        if brain:GetCurrentUnits(M28UnitInfo.refCategoryEngineer) < 24
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryAirAA) >= 8
            or brain:GetEconomyStored('MASS') <= 170 or brain:GetEconomyStored('ENERGY') <= 1650 then return false end
        for _, factory in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryAirFactory, unit:GetPosition(), 55, 'Ally') do
            if M28UnitInfo.IsUnitValid(factory) and factory:GetAIBrain() == brain and not factory:IsPaused()
                and factory:IsUnitState('Building') and factory:GetFractionComplete() == 1
                and table.getn(factory:GetGuards() or {}) < 4 then
                local order = factory:GetFocusUnit()
                if M28UnitInfo.IsUnitValid(order) and EntityCategoryContains(M28UnitInfo.refCategoryAirAA + M28UnitInfo.refCategoryTorpBomber, order.UnitId) then
                    M28Orders.IssueTrackedGuard(unit, factory, false, 'NemWing', false)
                    if (unit[M28Orders.refiOrderCount] or 0) == 0 then return false end
                    TrackEngineerAction(unit, refActionAssistAirFactory, true, 1)
                    return true
                end
            end
        end
        return false
    end

    -- Native area assist owns the work queue. Add capacity beside productive
    -- factories only, leaving SmartEngineerStations free to reclaim while idle.
    local stations = M28UnitInfo.refCategoryHive + M28UnitInfo.refCategoryKennel
    local production = (M28UnitInfo.refCategoryLandFactory + M28UnitInfo.refCategoryAirFactory)
        * (categories.TECH2 + categories.TECH3)
    tiActionCategory[refActionBuildHive] = stations
    tiActionOrder[refActionBuildHive] = M28Orders.refiOrderIssueBuild

    local canFund = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').CanFundOptionalBuild
    local function supportProduction(data, state, team, available, assigned)
        local brain = ArmyBrains[state[M28Map.reftiClosestFriendlyM28BrainIndex]]
        if not brain or not brain.NemesisAI or brain.M28Team ~= team then return end
        local now = GetGameTimeSeconds()
        if now < 240 or now < (brain.NemesisStationAfter or 0) or now < (state.NemesisStationCheck or 0)
            or state[M28Map.subrefbDangerousEnemiesInThisLZ] or state[M28Map.subrefbLZWantsDFSupport]
            or (state[M28Map.refiEnemyAirToGroundThreat] or 0) > 0 then return end
        state.NemesisStationCheck = now + 12
        local faction = brain:GetFactionIndex()
        local id = faction == M28UnitInfo.refFactionUEF and 'xeb0104' or faction == M28UnitInfo.refFactionCybran and 'xrb0104'
        if not id or not __blueprints[id] or not categories[id] or brain[M28Overseer.refbCloseToUnitCap]
            or not LandOwner(team, M28Team, M28Map, M28Overseer) then return end
        local eco = M28Team.tTeamData[team]
        local income = brain[M28Economy.refiGrossMassBaseIncome] or 0
        local stored = brain:GetEconomyStored('MASS')
        -- Income is per simulation tick. Keep the next production cycle funded.
        if income < 3 or (brain[M28Economy.refiGrossEnergyBaseIncome] or 0) < 30
            or eco[M28Team.subrefbTeamIsStallingMass] or eco[M28Team.subrefbTeamIsStallingEnergy]
            or stored < 300 or brain:GetEconomyStored('ENERGY') < 1800 then return end

        local owned = brain:GetListOfUnits(stations, false, false)
        for _, station in owned do
            if M28UnitInfo.IsUnitValid(station) and (station:GetFractionComplete() < 1 or station:IsUnitState('Upgrading')) then return end
        end
        local target, best
        for _, factory in brain:GetUnitsAroundPoint(production, data[M28Map.subrefMidpoint], 36, 'Ally') do
            if M28UnitInfo.IsUnitValid(factory) and factory:GetAIBrain() == brain and not factory:IsPaused()
                and factory:GetFractionComplete() == 1 and factory:IsUnitState('Building') then
                local point = factory:GetPosition()
                local covered = false
                for _, station in owned do
                    if M28UnitInfo.IsUnitValid(station) then
                        local bp = station:GetBlueprint()
                        local range = bp.Economy.MaxBuildDistance or bp.AI.StagingPlatformScanRadius or 15
                        if M28Utilities.GetDistanceBetweenPositions(station:GetPosition(), point) <= range then
                            covered = true
                            local upgrade = bp.General.UpgradesTo
                            if income >= 6 and stored >= 700 and upgrade and __blueprints[upgrade]
                                and not station:IsPaused() and not station:IsUnitState('Reclaiming')
                                and station:CanBuild(upgrade) and not M28UnitInfo.IsUnitRestricted(upgrade, brain:GetArmyIndex())
                                and canFund(brain, station, upgrade, 12, 100, 500) then
                                M28Orders.IssueTrackedUpgrade(station, upgrade, false, 'NemStation')
                                brain.NemesisStationAfter = now + 45
                                return
                            end
                            break
                        end
                    end
                end
                if not covered then
                    local score = M28UnitInfo.GetUnitTechLevel(factory) * 10 - table.getn(factory:GetGuards() or {})
                    if not best or score > best then target, best = point, score end
                end
            end
        end
        if not target or not available or table.getn(owned) >= math.min(3, 1 + math.floor(income / 10))
            or stored < __blueprints[id].Economy.BuildCostMass + 100
            or M28Conditions.IsTargetNearActiveNukeTarget(target, team, 65) then return end
        for _, worker in assigned do
            if worker[refiAssignedAction] == refActionBuildHive and worker:GetAIBrain() == brain then return end
        end
        for tech = 2, 3 do
            for index, builder in available[tech] do
                if M28UnitInfo.IsUnitValid(builder) and builder:GetAIBrain() == brain
                    and EntityCategoryContains(reclaimers, builder.UnitId) and not builder:IsUnitState('Attached')
                    and not builder[M28UnitInfo.refbSpecialMicroActive] and not builder:IsPaused() and builder:CanBuild(id)
                    and not M28UnitInfo.IsUnitRestricted(id, brain:GetArmyIndex())
                    and canFund(brain, builder, id, 12, 100, 500) then
                    local _, site = GetBlueprintAndLocationToBuild(brain, builder, refActionBuildHive, categories[id],
                        13, nil, target, false, nil, nil, false, data, state, nil, id)
                    if not site or M28Utilities.GetDistanceBetweenPositions(site, target) > 13 then return end
                    local label = NavUtils.GetLabel('Land', site)
                    if not label or label <= 0 or label ~= NavUtils.GetLabel('Land', builder:GetPosition()) then return end
                    local move = GetLocationToMoveForConstruction(builder, site, id, 0, false)
                    if move then
                        M28Orders.IssueTrackedMoveAndBuild(builder, site, id, move, 1, false, 'NemStation')
                    else
                        M28Orders.IssueTrackedBuild(builder, site, id, false, 'NemStation')
                    end
                    if (builder[M28Orders.refiOrderCount] or 0) == 0 then return end
                    TrackEngineerAction(builder, refActionBuildHive, true, 1)
                    table.remove(available[tech], index)
                    table.insert(assigned, builder)
                    brain.NemesisStationAfter = now + 60
                    return
                end
            end
        end
    end

    -- A normal expansion can also supply the engineer. Take the mass first,
    -- then consider one airfield on a safe, disconnected coast.
    local function outpostBuild(data, state, team, available, assigned)
        local worker = available[1] and available[1][1]
        local island = data[M28Map.subrefLZIslandRef]
        if not island or island <= 0 or not M28UnitInfo.IsUnitValid(worker) then return end
        local brain = worker:GetAIBrain()
        local now = GetGameTimeSeconds()
        if not brain.NemesisAI or brain.NemesisPersonality ~= 'nemesisai' or brain.NemesisFallback
            or brain.NemesisOutpostOrdered or now < 270 or now > 1140 or now < (state.NemesisFieldCheck or 0)
            or brain[M28Overseer.refbCloseToUnitCap] or state[M28Map.subrefbEnemiesInThisOrAdjacentLZ]
            or state[M28Map.subrefbDangerousEnemiesInThisLZ] or state[M28Map.subrefLZbSharedHumanBase]
            or data[M28Map.subrefbPacifistArea] or (state[M28Map.refiEnemyAirToGroundThreat] or 0) > 0
            or worker:IsUnitState('Attached') or worker[M28UnitInfo.refbSpecialMicroActive]
            or not (M28Orders.bDontConsiderCombinedArmy or worker.M28Active)
            or not EntityCategoryContains(M28UnitInfo.refCategoryEngineer - categories.COMMAND, worker.UnitId)
            or LandOwner(team, M28Team, M28Map, M28Overseer) ~= brain then return end
        state.NemesisFieldCheck = now + 6
        local origin = worker:GetPosition()
        local home = M28Map.GetPlayerStartPosition(brain)
        local main = home and NavUtils.GetLabel('Land', home)
        if not main or main <= 0 or main == island or NavUtils.GetLabel('Land', origin) ~= island
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) < 7
            or brain:GetNumUnitsAroundPoint(M28UnitInfo.refCategoryAirFactory + M28UnitInfo.refCategoryNavalFactory,
                origin, 90, 'Ally') > 0 then return end
        local plan = brain.NemesisIslandFlight
        local expedition = plan and now <= plan.expires
        if expedition then
            if plan.island ~= island or not plan.loaded then return end
        else
            if not M28Utilities.IsTableEmpty(data[M28Map.subrefMexUnbuiltLocations])
                or (data[M28Map.subrefLZTotalSegmentCount] or 0) < 160 then return end
            local owned = false
            for _, mex in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryMex, origin, 80, 'Ally') do
                if M28UnitInfo.IsUnitValid(mex) and mex:GetAIBrain() == brain and mex:GetFractionComplete() == 1
                    and NavUtils.GetLabel('Land', mex:GetPosition()) == island then owned = true break end
            end
            if not owned then return end
        end
        for _, order in state[M28Map.subrefQueuedBuildings] or {} do
            local id = order[M28Map.subrefBuildingID]
            if id and EntityCategoryContains(categories.FACTORY, id) then return end
        end
        local id, site = GetBlueprintAndLocationToBuild(brain, worker, refActionBuildAirFactory,
            M28UnitInfo.refCategoryAirFactory * categories.TECH1, 36, nil, origin, false, nil, nil, false, data, state)
        if not id or not site or NavUtils.GetLabel('Land', site) ~= island or not worker:CanBuild(id)
            or M28Conditions.IsTargetNearActiveNukeTarget(site, team, 65) then return end
        -- A crew on a bare island has no local income to collect. Let
        -- established mass production fund that flight's single airfield.
        if not canFund(brain, worker, id, 12, 65, 600) and (not expedition
            or (brain[M28Economy.refiGrossMassBaseIncome] or 0) < 2 or brain:GetEconomyStored('ENERGY') < 900) then return end
        local move = GetLocationToMoveForConstruction(worker, site, id, 0, false)
        if move and (NavUtils.GetLabel('Land', move) ~= island or not worker:CanPathTo(move)) then return end
        local previous = lastOrder(worker)
        if move then
            M28Orders.IssueTrackedMoveAndBuild(worker, site, id, move, 1, false, 'NemOutpost', false)
        else
            M28Orders.IssueTrackedBuild(worker, site, id, false, 'NemOutpost')
        end
        local order = lastOrder(worker)
        if not order or order == previous or order[M28Orders.subrefsOrderBlueprint] ~= id then return end
        TrackEngineerAction(worker, refActionBuildAirFactory, true, 1)
        table.insert(assigned, table.remove(available[1], 1))
        brain.NemesisOutpostOrdered = true
        return true
    end

    -- Only divert an available engineer after a kill. Parking one during
    -- the opening costs crucial extractors and leaves the ACU exposed.
    local filter = FilterToAvailableEngineersByTech
    FilterToAvailableEngineersByTech = function(engineers, core, data, state, team, plateau, zone, water)
        local available, assigned = filter(engineers, core, data, state, team, plateau, zone, water)
        if available and not water and data and state and outpostBuild(data, state, team, available, assigned)
            and not available[1][1] and not available[2][1] and not available[3][1] then return nil, assigned end
        if core and not water and plateau and plateau > 0 then
            supportProduction(data, state, team, available, assigned)
            if available and not available[1][1] and not available[2][1] and not available[3][1] then return nil, assigned end
        end
        local unit = available and available[1] and available[1][1]
        if water or not core or not M28UnitInfo.IsUnitValid(unit) then return available, assigned end
        local brain = unit:GetAIBrain()
        if brain.NemesisSeaUntil and not brain.NemesisAirUntil and reinforceAir(brain, unit, team) then
            table.remove(available[1], 1)
            table.insert(assigned, unit)
            if not available[1][1] and not available[2][1] and not available[3][1] then available = nil end
            return available, assigned
        end
        local window = brain.NemesisBreachUntil
        if not window or not brain.NemesisCloseFront or not brain.NemesisAI or not EntityCategoryContains(M28UnitInfo.refCategoryEngineer,unit.UnitId)
            or brain.NemesisFallback or brain.NemesisLineWindow == window or unit:IsUnitState('Attached') then return available, assigned end
        local now = GetGameTimeSeconds()
        if now > window or now < (brain.NemesisSiteCheck or 0) or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) ~= 1
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) < 2 or brain:GetEconomyStored('MASS') < 120
            or brain:GetEconomyStored('ENERGY') < 1300 then return available, assigned end
        brain.NemesisSiteCheck = now + 6
        local site, bp = NemesisFallbackSite(brain, unit, false)
        local move = site and GetLocationToMoveForConstruction(unit, site, bp, 0, true)
        if not move then return available, assigned end
        M28Orders.IssueTrackedMoveAndBuild(unit, site, bp, move, 1, false, 'NemWorker', false)
        if (unit[M28Orders.refiOrderCount] or 0) == 0 then return available, assigned end
        TrackEngineerAction(unit, refActionBuildLandFactory, true, 1)
        brain.NemesisLineWindow = window
        brain.NemesisFallback = {where=site, start=now, stop=now+155, worker=true}
        table.remove(available[1], 1)
        table.insert(assigned, unit)
        if not available[1][1] and not available[2][1] and not available[3][1] then available = nil end
        return available, assigned
    end
end
