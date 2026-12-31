-- BlackOps owns the transform, weapons and animations. Nemesis owns only
-- its Basilisk's mode bit; existing movement and targeting managers keep control.
local Visible = import('/mods/nemesis-ai/lua/AI/NemesisIntel.lua').Visible
local toggle = 'RULEUTC_WeaponToggle' -- BRL0401 script bit 1: set = siege.
local scanLimit, allyLimit = 192, 256
local interval, dwell = 3, 12

local function Active(brain)
    return brain and brain.NemesisAI and not brain.Human and brain.BrainType ~= 'Human'
        and not brain.NemesisRetired and not brain.M28IsDefeated and not brain:IsDefeated()
end

local function DistanceSquared(a, b)
    local x, z = a[1] - b[1], a[3] - b[3]
    return x*x + z*z
end

local function AnimationLock(unit)
    local animation = unit.AnimationManipulator
    local duration = animation and animation:GetAnimationDuration()
    -- BlackOps waits for the full duration even though it plays at rate 1.5.
    -- TestToggleCaps reads blueprint caps in Remastered, not its live lock.
    return math.max(dwell, type(duration) == 'number' and duration + 1 or 0)
end

local function Scene(brain, unit)
    local point = unit:GetPosition()
    local enemies = brain:GetUnitsAroundPoint(categories.LAND + categories.NAVAL + categories.STRUCTURE,
        point, 180, 'Enemy') or {}
    local targets, near, visibleCount = {}, false, 0
    for _, enemy in enemies do
        -- Visibility precedes position, blueprint, layer and army access.
        if Visible(brain, enemy) then
            visibleCount = visibleCount+1
            if visibleCount > scanLimit then return false, 'crowded' end
            local bp = enemy:GetBlueprint()
            local c = bp.CategoriesHash or {}
            if not c.AIR then
                local pos = enemy:GetPosition()
                local distance = DistanceSquared(point, pos)
                if distance <= 65*65 and (c.DIRECTFIRE or c.INDIRECTFIRE or c.EXPERIMENTAL or c.COMMAND) then
                    near = true
                end
                if distance >= 20*20 and distance <= 180*180 then
                    targets[table.getn(targets)+1] = {point=pos, distance=distance,
                        value=(bp.Economy or {}).BuildCostMass or 0,
                        combat=not c.INSIGNIFICANTUNIT and not c.WALL and not c.BENIGN
                            and (c.DIRECTFIRE or c.INDIRECTFIRE or c.STRUCTURE or c.COMMAND or c.EXPERIMENTAL)}
                end
            end
        elseif enemy.GetBlip then
            local army = brain:GetArmyIndex()
            local blip = enemy:GetBlip(army)
            if blip and not IsDestroyed(blip) and not blip:IsKnownFake(army)
                and ((blip.IsOnRadar and blip:IsOnRadar(army))
                    or (blip.IsOnOmni and blip:IsOnOmni(army))
                    or (blip.IsOnSonar and blip:IsOnSonar(army))) then
                -- Auto targeting can choose a radar victim whose live position
                -- we cannot inspect for allied splash safety.
                return false, 'unconfirmed target'
            end
        end
    end
    if near then return false, 'close threat' end
    if not targets[1] then return false, 'no targets' end

    -- ShoulderGuns chooses its own victim. Check every visible victim it can
    -- select, rather than just the cluster that made siege attractive. Child
    -- plasma and lingering damage require more space than DamageRadius=3.
    local allies = brain:GetUnitsAroundPoint(categories.LAND + categories.NAVAL + categories.STRUCTURE,
        point, 220, 'Ally') or {}
    if table.getn(allies) > allyLimit then return false, 'crowded allies' end
    for _, ally in allies do
        if ally ~= unit and not IsDestroyed(ally) and not ally.Dead then
            local p = ally:GetPosition()
            for _, target in targets do
                if DistanceSquared(p, target.point) < 30*30 then return false, 'friendly splash' end
            end
        end
    end

    local vx, _, vz = unit:GetVelocity()
    local movingAway = false
    for _, target in targets do
        if target.combat and target.distance >= 90*90 and target.distance <= 165*165 then
            local count, value = 0, 0
            for _, other in targets do
                if other.combat and DistanceSquared(target.point, other.point) <= 16*16 then
                    count, value = count + 1, value + other.value
                end
            end
            if count >= 3 and value >= 450 then
                -- A retreat order may not have reached M28's retreat timestamp
                -- yet. Never halve speed while moving away from this cluster.
                local away = (vx or 0)*(target.point[1]-point[1]) + (vz or 0)*(target.point[3]-point[3])
                if away >= -0.1 then
                    -- The 90-range rack and assault guns overtake siege on
                    -- an open approach. Reserve the transform for standoffs.
                    -- Remastered velocity is displacement per 0.1s tick.
                    if vx*vx + vz*vz > 0.04*0.04 then return false, 'advancing' end
                    return true, 'cluster'
                end
                movingAway = true
            end
        end
    end
    return false, movingAway and 'moving away' or 'no cluster'
end

-- Public narrow entry for controlled engine validation as well as the worker.
-- Returns its decision reason and whether a mode change was actually accepted.
function Review(brain, unit, now)
    if not Active(brain) or not unit or IsDestroyed(unit) or unit.Dead or unit.UnitId ~= 'brl0401'
        or unit:GetAIBrain() ~= brain or unit:GetFractionComplete() < 1
        or not unit.SetScriptBit or not unit.GetScriptBit then return 'inactive', false end
    local siege = unit:GetScriptBit(toggle)
    local state = unit.NemesisBasiliskMode
    if not state then
        state = {mode=siege, lockUntil=siege and now+AnimationLock(unit) or now}
        unit.NemesisBasiliskMode = state
    elseif state.mode ~= siege then
        -- Another transform was observed. Do not reverse its animation.
        state.mode, state.lockUntil, state.ready = siege, now+AnimationLock(unit), nil
    end

    -- These are M28UnitInfo's shared runtime fields in both layouts. No unit
    -- or order ownership is taken from M28, including while it dodges/retreats.
    local emergency = unit:IsUnitState('Attached') or unit:IsUnitState('TransportLoading')
        or unit:GetHealth() < 0.55*unit:GetMaxHealth()
        or unit.M28UnitSpecialMicroActive
        or now - (unit.M28UnitTimeLstRetr or -100) < 12
    local desired, reason = false, 'withdraw'
    if not emergency then desired, reason = Scene(brain, unit) end
    if desired then
        -- Also catch movement between samples, including a brief pause at
        -- a turn in the path. Require a full stationary observation window.
        local point = unit:GetPosition()
        if state.anchor and DistanceSquared(state.anchor, point) > 2*2 then
            desired, reason = false, 'advancing'
        elseif not state.ready then
            state.ready, state.anchor = now, {point[1],point[2],point[3]}
        end
        state.emptySince = nil
    end
    if not desired then state.ready, state.anchor = nil, nil end
    if siege == desired then return reason, false end
    if now < state.lockUntil then return 'animation lock', false end
    if desired and now - state.ready < interval then return 'confirm cluster', false end
    -- Safety exits bypass dwell after the actual transform has completed.
    -- Sparse contacts get a short grace period to avoid repeated unpacking.
    if not desired and not emergency and reason == 'no cluster' then
        state.emptySince = state.emptySince or now
        if now - state.emptySince < 6 then return 'cluster grace', false end
    else
        state.emptySince = nil
    end
    unit:SetScriptBit(toggle, desired)
    local accepted = unit:GetScriptBit(toggle) == desired
    state.mode, state.lockUntil = unit:GetScriptBit(toggle), now+AnimationLock(unit)
    if accepted then state.emptySince = nil end
    return reason, accepted
end

local function Worker(brain)
    while Active(brain) do
        local units = brain:GetListOfUnits(categories.brl0401, false) or {}
        local now = GetGameTimeSeconds()
        -- Bound a single beat without starving later units in large armies.
        local count = table.getn(units)
        local first = brain.NemesisBasiliskCursor or 1
        if first > count then first = 1 end
        for i = first, math.min(first+7, count) do Review(brain, units[i], now) end
        brain.NemesisBasiliskCursor = first+8
        WaitSeconds(count > 0 and interval or 8)
    end
    brain.NemesisBasiliskThread = nil
end

function Start(brain)
    if not Active(brain) or brain.NemesisBasiliskThread or not __blueprints
        or not __blueprints.brl0401 or not categories.brl0401 then return false end
    local blackops = false
    for _, mod in __active_mods or {} do
        if mod.uid == '9e8ea941-c306-aaaf-b367-u00000026000' then blackops = true break end
    end
    if not blackops then return false end
    brain.NemesisBasiliskThread = brain:ForkThread(Worker)
    return true
end
