
do
    local LandOwner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    -- Wreck callbacks cover the whole map. Only a death witnessed by this
    -- brain (or its own loss) can authorize a one-time mass observation.
    local pending = {}
    local killed = OnKilled
    OnKilled = function(unit, source, kind, overkill)
        -- A destroyed shuttle must not block ground workers from taking over.
        local route=unit and (unit.NemesisLift or (unit.NemesisStops and unit.NemesisStops.route))
        if route and route.ship==unit then
            for i=1,3 do route[i].state.NemesisLiftUntil=nil end
            if route.owner.NemesisLiftOrder==route then route.owner.NemesisLiftOrder=nil end
        end
        -- A finished gun can die between commander decisions.
        if unit and unit.UnitId=='uab2104' and not unit.NemesisPassCounted and not unit:BeenDestroyed() then
            local owner=unit:GetAIBrain()
            if owner and owner.NemesisAI and owner.NemesisPass and owner.NemesisPass.goal and not owner.Human then
                M28Engineer.NemesisCountPassGun(owner.NemesisPass,unit)
            end
        end
        if unit and not unit[refbAlreadyRunUnitKilled] and unit.UnitId and unit.GetBlip
            and EntityCategoryContains(categories.EXPERIMENTAL - categories.AIR, unit.UnitId)
            and (overkill or 0) < 1 and M28Utilities.bM28AIInGame then
            local witnesses = {}
            for _, brain in ArmyBrains do
                if brain.NemesisAI and LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) then
                    local index = brain:GetArmyIndex()
                    local blip = unit:GetBlip(index)
                    if unit:GetAIBrain() == brain or (blip and blip:IsSeenNow(index)) then
                        table.insert(witnesses, brain)
                    end
                end
            end
            if witnesses[1] and unit:GetFractionComplete() >= 1 then
                local p = unit:GetPosition()
                local now = GetGameTimeSeconds()
                while pending[1] and (now - pending[1].time > 15 or table.getn(pending) >= 16) do
                    table.remove(pending, 1)
                end
                table.insert(pending, {x=p[1], z=p[3], id=unit.UnitId, time=now, witnesses=witnesses})
            end
        end
        return killed(unit, source, kind, overkill)
    end

    local function Snapshot(pos, mass, prop, settled)
        if prop and not prop.IsWreckage then return end
        local now = GetGameTimeSeconds()
        for i = table.getn(pending), 1, -1 do
            local loss = pending[i]
            -- Resource Vampirism can put a complete Monkeylord below 8k.
            -- Keep the lower gate local to its identified, witnessed wreck.
            local minimum = loss.id == 'url0402' and 6000 or 8000
            if now - loss.time > 15 then
                table.remove(pending, i)
            -- Several experimentals can die on the same patch of ground.
            -- A mismatched prop belongs to another entry, possibly older.
            elseif (not prop or not prop.AssociatedBP or prop.AssociatedBP == loss.id)
                and math.abs(pos[1] - loss.x) <= 2 and math.abs(pos[3] - loss.z) <= 2 then
                -- Some versions call the metadata-only hook before creating
                -- the prop. Prefer the concrete prop, including its one tick
                -- settle time. The first successful snapshot consumes loss.
                if not prop and not settled and (mass or 0) >= minimum then
                    ForkThread(function()
                        WaitTicks(2)
                        Snapshot(pos, mass, nil, true)
                    end)
                    return
                end
                if prop then
                    -- Prop.OnCreate can precede SetMaxReclaimValues. Delay
                    -- only a matching death and read the initial value once.
                    if not settled and (prop.MaxMassReclaim or 0) < minimum then
                        ForkThread(function()
                            WaitTicks(1)
                            if not prop:BeenDestroyed() then Snapshot(pos, mass, prop, true) end
                        end)
                        return
                    end
                    mass = (prop.MaxMassReclaim or mass or 0) * (prop.ReclaimLeft or 1)
                end
                if (mass or 0) < minimum then return end
                table.remove(pending, i)
                for _, brain in loss.witnesses do
                    local records = brain.NemesisObservedWrecks or {}
                    if table.getn(records) >= 12 then table.remove(records, 1) end
                    -- A wreck may settle across the waterline from the death.
                    table.insert(records, {x=pos[1], z=pos[3], mass=mass, time=now})
                    brain.NemesisObservedWrecks = records
                    -- The observation authorizes one local decision. Never store
                    -- the prop on the brain or poll it after losing sight.
                    if prop and M28Engineer.NemesisRecoverWreck then
                        M28Engineer.NemesisRecoverWreck(brain, records[table.getn(records)], pos, prop)
                    end
                end
                return
            end
        end
    end

    local created = OnCreateWreck
    OnCreateWreck = function(pos, mass, energy, prop)
        if pending[1] and pos then
            -- The legacy wreckage hook passes the prop in the energy slot.
            local wreck = prop or (type(energy) == 'table' and energy)
            Snapshot(pos, mass, wreck)
        end
        return created(pos, mass, energy, prop)
    end

    -- The prop may already have been consumed in transit. Reacquire it
    -- once, at the witnessed location, after the engineer lands in sight.
    local landed = OnTransportUnload
    OnTransportUnload = function(unit, transport, bone)
        local record = transport and transport.NemesisCargo
        landed(unit, transport, bone)
        if transport and transport.NemesisShuttleTick and not record and M28UnitInfo.IsUnitValid(unit)
            and EntityCategoryContains(categories.TECH1 * M28UnitInfo.refCategoryEngineer,unit.UnitId)
            and M28UnitInfo.IsUnitValid(transport) and transport:GetAIBrain()==unit:GetAIBrain()
            and transport.NemesisShuttlePlateau == transport[M28Air.refiTargetPlateauForDrop]
            and transport.NemesisShuttleZone == transport[M28Air.refiTargetZoneForDrop]
            and GetGameTimeSeconds()-transport.NemesisShuttleTick < 110
            and not transport[M28Air.refbCombatDrop] and (transport.NemesisStops or M28Air.NemesisWideFront(unit:GetAIBrain())) then
            unit.NemesisArrival = GetGameTimeSeconds()
        end
        if not record or record.delivered or not M28UnitInfo.IsUnitValid(unit)
            or not EntityCategoryContains(M28UnitInfo.refCategoryEngineer, unit.UnitId) then return end
        record.delivered = true
        transport.NemesisCargo = nil
        local brain = unit:GetAIBrain()
        if not brain.NemesisAI or transport:GetAIBrain() ~= brain then return end
        ForkThread(function()
            WaitTicks(2)
            if not M28UnitInfo.IsUnitValid(unit) or unit:GetAIBrain() ~= brain or unit:IsUnitState('Attached')
                or unit[M28UnitInfo.refbSpecialMicroActive] or unit[M28Engineer.refbPrimaryBuilder]
                or not LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) then return end
            local x,z = record.x,record.z
            local point = {x, GetSurfaceHeight(x,z), z}
            local vision = unit:GetBlueprint().Intel.VisionRadius or 0
            if M28Utilities.GetDistanceBetweenPositions(unit:GetPosition(), point) > vision - 2
                or not M28Engineer.NemesisSafeWreckZone(brain.M28Team, record.dropPlateau, record.dropZone, point)
                or brain:GetEconomyStoredRatio('MASS') >= 0.95 or not unit:IsIdleState() then return end
            for _, wreck in (GetReclaimablesInRect(Rect(x-2,z-2,x+2,z+2)) or {}) do
                if wreck.IsWreckage and not wreck:BeenDestroyed() and (wreck.MaxMassReclaim or 0) >= 8000
                    and (wreck.ReclaimLeft or 1) * wreck.MaxMassReclaim > 200 then
                    M28Engineer.NemesisTakeWreck(unit, wreck, record)
                    return
                end
            end
        end)
    end

    -- Reassess only after a witnessed defeat. Use public fixed spawns
    -- and land connections, never the positions of unseen enemy units.
    local function islandCleared(brain, start)
        local land = M28Utilities.NavUtils.GetLabel
        local home = land('Land', M28Map.GetPlayerStartPosition(brain))
        if not home or home <= 0 or not start or land('Land', start) ~= home then return false end
        local team = M28Team.tTeamData[brain.M28Team]
        local rivals = team and team[M28Team.subreftoEnemyBrains]
        if not rivals then return false end
        local overseas = false
        for _, rival in rivals do
            if not rival:IsDefeated() then
                local origin = M28Map.GetPlayerStartPosition(rival)
                if not origin or land('Land', origin) == home then return false end
                overseas = true
            end
        end
        return overseas
    end

    -- Only a witnessed death in a fixed-start elimination game can
    -- expose this opportunity. Wait for defeat and army cleanup, since
    -- commander death alone need not transfer control of any territory.
    local function claimAfterDefeat(brain, lost, start)
        WaitTicks(130)
        if not brain:IsDefeated() and lost:IsDefeated() then
            local now = GetGameTimeSeconds()
            brain.NemesisBreachUntil = now + 90
            if islandCleared(brain, start) then brain.NemesisSeaUntil = now + 750 end
        end
        for attempt = 1, 6 do
            if brain:IsDefeated() then return end
            if lost:IsDefeated() and M28Land.NemesisClaimStart(brain, start) then return end
            if attempt < 6 then WaitTicks(90) end
        end
    end

    -- After taking the local island, engineers may repeatedly queue docks
    -- on the same contested shore. Record our own losses, including lost
    -- foundations. Leave the other water zones available for relocation.
    local function recordYardLoss(unit)
        local owner = unit:GetAIBrain()
        if not owner or not owner.NemesisSeaUntil or owner:IsDefeated() then return end
        local now = GetGameTimeSeconds()
        if now >= owner.NemesisSeaUntil then return end
        local zone = M28Map.GetWaterZoneFromPosition(unit:GetPosition())
        if zone and zone > 0 then
            local docks = owner.NemesisDocks or {}
            docks[zone] = now + 145
            owner.NemesisDocks = docks
        end
    end

    -- An artillery kill can open an approach. Remember only a confirmed
    -- sighting, never assume an entire enemy sector has become safe.
    local function BatteryOpening(unit, source)
        if not M28UnitInfo.IsUnitValid(source) or not source.GetAIBrain
            or not EntityCategoryContains(M28UnitInfo.refCategoryFixedT3Arti, source.UnitId) then return end
        local brain = source:GetAIBrain()
        if not brain or not brain.NemesisAI or brain:IsDefeated() or brain.NemesisPersonality == 'nemesisaiturtle'
            or not import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').Active()
            or not LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) then return end
        -- A past sighting of a structure is insufficient to divert a wing
        -- on a global kill event. Check sight before reading the target.
        local index = brain:GetArmyIndex()
        local contact = unit.GetBlip and unit:GetBlip(index)
        if not contact or not contact:IsSeenNow(index) or contact:IsKnownFake(index)
            or unit:BeenDestroyed() or not unit.GetAIBrain then return end
        local victim = unit:GetAIBrain()
        if not victim or not IsEnemy(index,victim:GetArmyIndex())
            or not EntityCategoryContains(categories.STRUCTURE - categories.WALL, unit.UnitId)
            or unit:GetFractionComplete() < 1 then return end
        local now, p = GetGameTimeSeconds(), unit:GetPosition()
        if not p then return end
        local bp = unit:GetBlueprint()
        if not bp.CategoriesHash.DEFENSE and (bp.Economy.BuildCostMass or 0) < 300 then return end
        local shared = M28Team.tTeamData[brain.M28Team]
        shared.NemesisSalvo = {point={p[1], p[2], p[3]}, expires=now + 45}
        -- A new opening can shorten the normal 32-second interval. Never
        -- send another wing within 16 seconds of the previous one.
        if shared.NemesisLastWing and shared.NemesisNextWing then
            shared.NemesisNextWing = math.min(shared.NemesisNextWing, math.max(now+2, shared.NemesisLastWing+16))
        end
    end

    local death = OnKilled
    OnKilled = function(unit, source, kind, overkill)
        if unit and unit.UnitId and not unit[refbAlreadyRunUnitKilled] and unit.GetAIBrain
            and EntityCategoryContains(M28UnitInfo.refCategoryHydro, unit.UnitId)
            and not unit:BeenDestroyed() and unit:GetFractionComplete() == 1 then
            local owner = unit:GetAIBrain()
            if owner and owner.NemesisAI and not owner.Human then owner.NemesisHydroLossUntil = GetGameTimeSeconds() + 65 end
        end
        if source and source.UnitId and unit and unit.UnitId and not unit[refbAlreadyRunUnitKilled]
            and kind ~= 'Reclaimed' and kind ~= 'TransportDamage' and M28Utilities.bM28AIInGame then
            BatteryOpening(unit, source)
        end
        if kind and kind ~= 'Reclaimed' and unit and unit.UnitId and not unit[refbAlreadyRunUnitKilled]
            and unit.GetAIBrain and EntityCategoryContains(M28UnitInfo.refCategoryNavalFactory, unit.UnitId)
            and not unit:BeenDestroyed() then
            recordYardLoss(unit)
        end
        -- In Eradication a dead commander leaves a functioning army.
        -- Retire our spearhead on the death of the commander whose base
        -- the battery faces. Flank kills must not interrupt that duel.
        if unit and unit.UnitId and not unit[refbAlreadyRunUnitKilled] and unit.GetBlip
            and EntityCategoryContains(categories.COMMAND,unit.UnitId) and M28Utilities.bM28AIInGame
            and ScenarioInfo.Options and ScenarioInfo.Options.Victory=='eradication' and not M28Map.bIsCampaignMap then
            local lost=unit:GetAIBrain()
            for _,brain in ArmyBrains do
                if brain.NemesisAI and not brain.Human and lost and IsEnemy(brain:GetArmyIndex(),lost:GetArmyIndex()) then
                    local army = brain:GetArmyIndex()
                    local contact = unit:GetBlip(army)
                    if (source and source.GetArmy and not source:BeenDestroyed() and source:GetArmy()==army)
                        or (contact and contact:IsSeenNow(army) and not contact:IsKnownFake(army)) then
                        brain.NemesisSweepAt = GetGameTimeSeconds()+6
                    end
                end
                local line=brain.NemesisPass
                if line and line.goal and not brain.NemesisWithdraw and brain.NemesisAI and brain.NemesisCloseFront
                    and brain.NemesisSeeker and not brain.Human and not brain:IsDefeated() and lost
                    and IsEnemy(brain:GetArmyIndex(),lost:GetArmyIndex()) then
                    local army=brain:GetArmyIndex()
                    local blip=unit:GetBlip(army)
                    local ours=source and source.GetArmy and not source:BeenDestroyed() and source:GetArmy()==army
                    if (ours or (blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army)))
                        and M28Utilities.GetDistanceBetweenPositions(line.goal,M28Map.GetPlayerStartPosition(lost))<8 then
                        brain.NemesisWithdraw=true
                    end
                end
            end
        end
        if unit and unit.UnitId and not unit[refbAlreadyRunUnitKilled] and unit.GetBlip
            and EntityCategoryContains(categories.COMMAND, unit.UnitId) and M28Utilities.bM28AIInGame
            and ScenarioInfo.Options.Share == 'ShareUntilDeath' and ScenarioInfo.Options.Victory == 'demoralization'
            and ScenarioInfo.Options.TeamSpawn == 'fixed' then
            local lost = unit:GetAIBrain()
            for _, brain in ArmyBrains do
                if brain.NemesisAI and brain.NemesisCloseFront ~= nil and not brain:IsDefeated()
                    and lost and IsEnemy(brain:GetArmyIndex(), lost:GetArmyIndex()) then
                    local army = brain:GetArmyIndex()
                    local blip = unit:GetBlip(army)
                    if blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army) then
                        -- A witnessed local commander blast opens a short recovery
                        -- window even before the defeated army is cleaned up.
                        if brain.NemesisCloseFront and brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) == 0
                            and LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) == brain
                            and M28Utilities.GetDistanceBetweenPositions(unit:GetPosition(), M28Map.GetPlayerStartPosition(brain)) < 85 then
                            brain.NemesisPullbackUntil = GetGameTimeSeconds() + 65
                        end
                        -- A second witnessed blast during the first recovery can
                        -- leave the last factory exposed before the next wave.
                        local now = GetGameTimeSeconds()
                        if brain.NemesisCloseFront and not brain.NemesisSeaUntil and now < 360
                            and now < (brain.NemesisBreachUntil or 0) and not brain.NemesisLastLine
                            and LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) == brain
                            and brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) == 1
                            and M28Utilities.GetDistanceBetweenPositions(unit:GetPosition(), M28Map.GetPlayerStartPosition(brain)) < 85 then
                            brain.NemesisLastLine = {blast=unit:GetPosition(), start=now}
                        end
                        -- One surviving factory, no guns and a recent local blast.
                        -- Keep this separate from the second kill and the island plan.
                        if brain.NemesisCloseFront and now < 360 and not brain.NemesisBreachUntil
                            and not brain.NemesisReturnLine and not brain.NemesisFallback
                            and brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) == 1
                            and brain:GetCurrentUnits(M28UnitInfo.refCategoryPD) == 0
                            and M28Utilities.GetDistanceBetweenPositions(unit:GetPosition(), M28Map.GetPlayerStartPosition(brain)) < 85
                            and LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) == brain then
                            brain.NemesisReturnLine = {start = now}
                        end
                        ForkThread(claimAfterDefeat, brain, lost, M28Map.GetPlayerStartPosition(lost))
                    end
                end
            end
        end
        return death(unit, source, kind, overkill)
    end
end

do
    local function hostile(unit, source, air)
        if not source or not source.GetArmy or not unit.GetArmy or not unit.GetAIBrain then return false end
        local brain = unit:GetAIBrain()
        if not brain or not brain.NemesisAI or (source.BeenDestroyed and source:BeenDestroyed()) then return false end
        if not IsEnemy(unit:GetArmy(),source:GetArmy()) then return false end
        if not air then return true end
        local blip=source.GetBlip and source:GetBlip(brain:GetArmyIndex())
        return blip and blip:IsSeenNow(brain:GetArmyIndex()) and not blip:IsKnownFake(brain:GetArmyIndex())
            and source.UnitId and EntityCategoryContains(categories.AIR,source.UnitId)
    end
    local killed = OnKilled
    OnKilled = function(unit, source, kind, overkill)
        if unit and unit.UnitId and source and not unit[refbAlreadyRunUnitKilled] and kind ~= 'Reclaimed'
            and kind ~= 'TransportDamage' and EntityCategoryContains(M28UnitInfo.refCategoryMassStorage,unit.UnitId)
            and not unit:BeenDestroyed() and hostile(unit,source,false)
            and not (source.UnitId and EntityCategoryContains(categories.ENGINEER,source.UnitId)) then
            M28Engineer.NemesisMexRaid(unit,true)
        end
        return killed(unit,source,kind,overkill)
    end
    local damaged = OnDamaged
    local upgraded = M28UnitInfo.refCategoryT2Mex + M28UnitInfo.refCategoryT3Mex
    OnDamaged = function(unit, source)
        if unit and unit.UnitId and source and source.UnitId and EntityCategoryContains(upgraded,unit.UnitId)
            and not unit.Dead and hostile(unit,source,true) and GetGameTimeSeconds() >= (unit.NemesisAirCheck or 0) then
            unit.NemesisAirCheck = GetGameTimeSeconds()+5
            M28Engineer.NemesisMexRaid(unit,false)
        end
        return damaged(unit,source)
    end
end

do
    local Strategy = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua')
    local batteries = M28UnitInfo.refCategoryFixedT3Arti + M28UnitInfo.refCategoryExperimentalArti
        + M28UnitInfo.refCategoryFixedT2Arti + M28UnitInfo.refCategoryT3MobileArtillery
    -- Most projectiles and damage events are ordinary gunfire. Cache the
    -- category test by blueprint, never a unit, position or intelligence state.
    local kinds = {}
    local function weaponKind(source)
        local id = source and source.UnitId
        if not id then return end
        if kinds[id] == nil then
            kinds[id] = EntityCategoryContains(M28UnitInfo.refCategorySML,id) and 'nuclear'
                or EntityCategoryContains(batteries,id) and 'gun' or false
        end
        return kinds[id]
    end

    local function struck(unit, source)
        if not unit or not unit.UnitId or not source or not unit.GetAIBrain then return end
        if not source.UnitId then
            if source.BeenDestroyed and source:BeenDestroyed() then return end
            source = source.Launcher or source.unit or (source.GetLauncher and source:GetLauncher())
        end
        -- Reject ordinary gunfire before the observer's visibility query.
        local kind=weaponKind(source)
        if not kind or (kind=='nuclear' and not EntityCategoryContains(categories.STRUCTURE,source.UnitId)) then return end
        if unit:BeenDestroyed() then return end
        local brain=unit:GetAIBrain()
        if brain and brain.NemesisAI and Strategy.BatteryContact(brain, source) then
            local commander = EntityCategoryContains(categories.COMMAND,unit.UnitId)
            if commander and kind == 'gun' and not unit.Dead and not source.Dead and not source:BeenDestroyed()
                and IsEnemy(brain:GetArmyIndex(),source:GetArmy()) then
                unit.NemesisShellUntil = GetGameTimeSeconds()+12
                unit.NemesisShellPoint, unit.NemesisShellRadius = unit:GetPosition(), 5
            end
            M28Building.NemesisReportBattery(brain, source, kind == 'nuclear', commander,
                (commander or EntityCategoryContains(categories.STRUCTURE,unit.UnitId)) and unit:GetPosition())
        end
    end
    local shieldHit = OnShieldBubbleDamaged
    OnShieldBubbleDamaged = function(shield, source)
        struck(shield and shield.Owner,source)
        return shieldHit(shield,source)
    end

    -- Observe a launch only if our own intel can see the shooter. For
    -- launches behind fog, wait for the missile tracker or an actual hit.
    local created = ProjectileCreated
    ProjectileCreated = function(p, inWater)
        local source = p.Launcher
        local kind = weaponKind(source)
        if kind and p.GetCurrentTargetPosition and not p:BeenDestroyed() and M28Utilities.bM28AIInGame
            and (kind == 'gun' or (p.InnerRing and p.OuterRing)) then
            local point = p:GetCurrentTargetPosition()
            if point and (point[1] ~= 0 or point[3] ~= 0) then
                local weapon = p.CreatedByWeapon and p.CreatedByWeapon.Blueprint
                local radius = kind == 'gun' and (weapon and weapon.DamageRadius or 5) or
                    (type(p.OuterRing)=='table' and p.OuterRing.Radius or p.OuterRing)
                for _, brain in ArmyBrains do
                    if brain.NemesisAI and Strategy.BatteryContact(brain, source) then
                        M28Micro.NemesisIncoming(brain,p,source,point,tonumber(radius) or 50,kind == 'nuclear')
                    end
                end
            end
        end
        return created(p,inWater)
    end
    local hulls = import('/mods/nemesis-ai/lua/AI/NemesisExperimental.lua').RecoveryHull
    local hit = OnDamaged
    OnDamaged = function(unit, source)
        struck(unit,source)
        if unit and hulls[unit.UnitId] and not unit.Dead and not unit:BeenDestroyed()
            and unit:GetHealth() <= unit:GetMaxHealth()*0.25 then
            local brain = unit:GetAIBrain()
            if brain and brain.NemesisAI then
                unit.NemesisHullHit = GetGameTimeSeconds()
                M28Land.NemesisTriage(unit)
            end
        end
        return hit(unit,source)
    end
end
