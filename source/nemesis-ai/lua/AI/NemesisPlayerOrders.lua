-- Orders for units lent by a human. Share Nemesis intel and budgeting,
-- never the army-wide planner: the rest of this army belongs to the player.
local visible = import('/mods/nemesis-ai/lua/AI/NemesisIntel.lua').Visible
local funded = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').CanFundOptionalBuild
local nearby = import('/mods/nemesis-ai/lua/AI/NemesisReclaim.lua').Nearby
local restricted = import('/lua/game.lua').IsRestricted
local targets = (categories.MOBILE + categories.STRUCTURE) - categories.INSIGNIFICANTUNIT - categories.WALL

local function distance(a, b)
    local x, z = a[1]-b[1], a[3]-b[3]
    return x*x + z*z
end

-- A player's queued orders always win. On release cancel only an unchanged
-- single tactical order. Never cancel a build, upgrade or factory queue.
local function remember(unit, enemy)
    local cmd = unit:GetCommandQueue()[1]
    if cmd then
        unit.NemesisPlayerOrder = {kind=cmd.commandType, id=cmd.targetId, x=cmd.x, z=cmd.z, enemy=enemy}
    end
end

function Release(unit)
    local order = unit.NemesisPlayerOrder
    unit.NemesisPlayerOrder, unit.NemesisNextReview = nil, nil
    if not order or unit:IsUnitState('BlockCommandQueue') then return end
    local queue = unit:GetCommandQueue()
    local cmd = queue[1]
    if cmd and not queue[2] and cmd.commandType == order.kind and cmd.targetId == order.id
        and (order.id or (order.x and order.x == cmd.x and order.z == cmd.z)) then
        IssueClearCommands({unit})
    end
end

local function weaponRange(unit, layer)
    local reach = 0
    local source = unit:GetCurrentLayer()
    for _, w in unit:GetBlueprint().Weapon or {} do
        local allowed = w.FireTargetLayerCapsTable and w.FireTargetLayerCapsTable[source]
        if allowed and not w.ManualFire and not w.NukeWeapon and w.WeaponCategory ~= 'Death'
            and (not layer or string.find('|'..allowed..'|', '|'..layer..'|', 1, true)) then
            reach = math.max(reach, w.MaxRadius or 0)
        end
    end
    return reach
end

-- Mission props can remain visible enemies even when the script forbids
-- combat. A unit that can take damage may still be a damage-threshold objective.
local function protected(enemy)
    return enemy:IsUnitState('DoNotTarget') or enemy.CanTakeDamage == false
end

local function targetable(brain, enemy)
    return visible(brain, enemy) and not enemy:IsUnitState('Attached') and not protected(enemy)
end

local function engage(brain, unit, cats)
    local reach = weaponRange(unit)
    if reach == 0 then return end
    local pos = unit:GetPosition()
    local radius = reach
    if cats.MOBILE and not cats.COMMAND then radius = math.max(reach, cats.AIR and 180 or 95) end
    local best, value
    for _, enemy in brain:GetUnitsAroundPoint(targets, pos, radius, 'Enemy') do
        if targetable(brain, enemy) then
            local range = weaponRange(unit, enemy:GetCurrentLayer())
            local d = distance(pos, enemy:GetPosition())
            if range > 0 and (d <= range*range or (cats.MOBILE and not cats.COMMAND)) then
                local c = enemy:GetBlueprint().CategoriesHash
                local weight = c.COMMAND and 12 or c.EXPERIMENTAL and 8
                    or (cats.ARTILLERY and c.ANTIAIR) and 7 or c.ENGINEER and 5
                    or c.MASSEXTRACTION and 4 or 3
                local score = weight / (1 + d/(range*range)) / (1 + enemy:GetHealth()/12000)
                if not value or score > value or (score == value and enemy:GetEntityId() < best:GetEntityId()) then
                    best, value = enemy, score
                end
            end
        end
    end
    if best then
        IssueAttack({unit}, best)
        remember(unit, best)
        return true
    end
end

local function assist(brain, unit, repairsOnly)
    local pos = unit:GetPosition()
    local best, rank
    for _, ally in brain:GetUnitsAroundPoint(categories.STRUCTURE + categories.EXPERIMENTAL, pos, 42, 'Ally') do
        if not ally.Dead and ally:GetAIBrain() == brain and ally ~= unit then
            local health = ally:GetHealth() / math.max(1, ally:GetMaxHealth())
            local priority
            if ally:GetFractionComplete() < 1 then
                if not repairsOnly then priority = 2 end
            elseif health < 0.98 then
                priority = 3-health
            end
            if priority then
                local score = priority / (1 + distance(pos, ally:GetPosition())/900)
                if not rank or score > rank then best, rank = ally, score end
            end
        end
    end
    if best then
        IssueRepair({unit}, best)
        remember(unit)
        return true
    end
end

-- Share a short list of confirmed contacts between idle groups. Distant
-- contacts guide a move, they never grant sight of a hidden unit.
local function advance(brain, unit, state, now)
    if now >= (state.nextIntel or 0) then
        state.nextIntel, state.contacts = now + 40, {}
        local size = ScenarioInfo.size
        if not size or not size[1] or not size[2] then return end
        local x,z = size[1]/2, size[2]/2
        for _, enemy in brain:GetUnitsAroundPoint(targets, {x,0,z}, math.sqrt(x*x+z*z), 'Enemy') do
            if targetable(brain, enemy) then
                table.insert(state.contacts, enemy)
                if table.getn(state.contacts) >= 64 then break end
            end
        end
    end
    local pos = unit:GetPosition()
    local best, dist, contact
    for _, enemy in state.contacts do
        if targetable(brain, enemy) then
            local point = enemy:GetPosition()
            local d = distance(pos, point)
            if (not dist or d < dist) and weaponRange(unit, enemy:GetCurrentLayer()) > 0 then
                best, dist, contact = point, d, enemy
            end
        end
    end
    if best and (unit:GetBlueprint().CategoriesHash.AIR or unit:CanPathTo(best)) then
        IssueAggressiveMove({unit}, best)
        remember(unit, contact)
    end
end

-- Keep civilian and scripted structures out of the build plan. Use only
-- products the delegated builder can actually make in this mission.
local function buildable(unit, category)
    local best
    for _, id in EntityCategoryGetUnitList(category) do
        if (not best or id < best) and unit:CanBuild(id) and not restricted(id, unit.Army) then best = id end
    end
    return best
end

local function resource(brain, unit, state, pos, now, kind, category, radius)
    local id = buildable(unit, categories.TECH1 * categories.STRUCTURE * category)
    if not id then return end
    local best, dist
    for _, marker in import('/lua/sim/markerutilities.lua').GetMarkersByType(kind) or {} do
        local point = marker.position
        local d = distance(pos, point)
        if d < radius*radius and (not dist or d < dist) and now >= (state.sites[marker] or 0)
            and brain:CanBuildStructureAt(id, point) and unit:CanPathTo(point) then
            best, dist = marker, d
        end
    end
    if best then
        state.sites[best] = now + 200
        IssueBuildMobile({unit}, best.position, id, {})
        return true
    end
end

local function salvage(brain, unit, state, now, c, radius)
    if not c.RECLAIM then return end
    -- Use short claims so two delegated engineers do not chase one rock.
    -- Clear expired entries together, even if a prop was destroyed.
    if now >= (state.cleanClaims or 0) then
        state.claims = state.claims or {}
        for prop, untilTick in state.claims do
            if now >= untilTick or prop:BeenDestroyed() then state.claims[prop] = nil end
        end
        state.cleanClaims = now + 100
    end
    local best = nearby(brain, unit, radius, function(prop)
        return now >= (state.claims[prop] or 0)
    end)
    if best then
        local site = best.CachePosition or best:GetPosition()
        for _,enemy in brain:GetUnitsAroundPoint(targets, site, 30, 'Enemy') do
            if visible(brain,enemy) and weaponRange(enemy,unit:GetCurrentLayer()) > 0 then return end
        end
        IssueReclaim({unit}, best)
        remember(unit)
        state.claims[best] = now + 150
        unit.NemesisNextReview = now + 5
        return true
    end
end

local function engineer(brain, unit, state, now, c)
    if not c.MOBILE or c.POD then return assist(brain, unit) end
    local short = not c.COMMAND and (brain:GetEconomyStored('MASS') < 36 or brain:GetEconomyStored('ENERGY') < 100)
    if assist(brain, unit, short) then return end
    if short then
        if not salvage(brain, unit, state, now, c, 36) then assist(brain, unit) end
        return
    end
    local pos = unit:GetPosition()
    state.sites = state.sites or {}
    if brain:GetEconomyStored('ENERGY') >= 360 and brain:GetEconomyStored('MASS') >= 36
        and resource(brain, unit, state, pos, now, 'Mass', categories.MASSEXTRACTION, c.COMMAND and 22 or 55) then return end
    if not c.COMMAND and brain:GetEconomyStored('MASS') >= 160 and brain:GetEconomyStored('ENERGY') >= 800
        and resource(brain, unit, state, pos, now, 'Hydrocarbon', categories.HYDROCARBON, 65) then return end
    return salvage(brain, unit, state, now, c, c.COMMAND and 10 or 36)
end

-- Explicit factory delegation may fill an idle line. AUTO alone never
-- reaches this path. Prefer the highest affordable conventional line unit.
local products = {}
local function produce(brain, unit, c)
    if c.ORBITALSYSTEM or c.EXTERNALFACTORYUNIT or c.EXPERIMENTAL then return end
    local list = products[unit.UnitId]
    if not list then
        local kind = c.AIR and (categories.AIR * categories.ANTIAIR)
            or c.NAVAL and (categories.NAVAL * categories.DIRECTFIRE)
            or (categories.LAND * categories.DIRECTFIRE)
        list = EntityCategoryGetUnitList(categories.MOBILE * kind - categories.ENGINEER
            - categories.SCOUT - categories.EXPERIMENTAL - categories.TRANSPORTFOCUS - categories.COMMAND)
        table.sort(list, function(a,b)
            local x,y = __blueprints[a],__blueprints[b]
            local cx,cy = x.CategoriesHash,y.CategoriesHash
            local tx,ty = cx.TECH3 and 3 or cx.TECH2 and 2 or 1,cy.TECH3 and 3 or cy.TECH2 and 2 or 1
            if tx ~= ty then return tx > ty end
            if cx.SNIPEMODE ~= cy.SNIPEMODE then return not cx.SNIPEMODE end
            if x.Economy.BuildCostMass ~= y.Economy.BuildCostMass then
                return x.Economy.BuildCostMass < y.Economy.BuildCostMass
            end
            return a < b
        end)
        products[unit.UnitId] = list
    end
    for _, id in list do
        if unit:CanBuild(id) and not restricted(id, unit.Army) and funded(brain, unit, id, 8, 50, 300) then
            IssueBuildFactory({unit}, id, 1)
            return
        end
    end
end

function Review(brain, unit, state)
    local now = GetGameTick()
    if now < (unit.NemesisNextReview or 0) then return end
    unit.NemesisNextReview = now + 12
    if unit:IsPaused() or unit:IsUnitState('Attached') or unit:IsUnitState('TransportLoading')
        or unit:IsUnitState('Upgrading') or unit:IsUnitState('Enhancing') or unit:IsUnitState('Building') then return end
    -- A cutscene or objective change can protect an existing target.
    -- Release verifies that the command is still ours and has no queued orders.
    local order = unit.NemesisPlayerOrder
    if order and order.enemy and visible(brain, order.enemy) and protected(order.enemy) then
        Release(unit)
    end
    if not unit:IsIdleState() or unit:GetCommandQueue()[1] then return end
    unit.NemesisPlayerOrder = nil
    local c = unit:GetBlueprint().CategoriesHash
    if c.STRUCTURE and c.FACTORY then return produce(brain, unit, c) end
    if c.SILO or c.NUKE then return end
    if engage(brain, unit, c) then return end
    if c.COMMAND or c.ENGINEER then
        unit.NemesisNextReview = now + 25
        return engineer(brain, unit, state, now, c)
    end
    if c.MOBILE and not c.TRANSPORTFOCUS and weaponRange(unit) > 0 then
        unit.NemesisNextReview = now + 30
        advance(brain, unit, state, now)
    end
end
