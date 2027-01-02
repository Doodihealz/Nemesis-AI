-- @NEMESIS PART MissileLaunch


-- Filter only the launcher's target records. The geometry helper is
-- also called by an opposing commander deciding whether to dodge.
do
    local owner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    local record = RecordIfUnitIsProtectedFromTMLByTMD
    RecordIfUnitIsProtectedFromTMLByTMD = function(target, launcher, defenses, specific)
        local brain = launcher and launcher.GetAIBrain and launcher:GetAIBrain()
        if not brain or not brain.NemesisAI or not defenses or not defenses[1]
            or owner(brain.M28Team, M28Team, M28Map, M28Overseer) ~= brain then
            return record(target, launcher, defenses, specific)
        end
        local army = brain:GetArmyIndex()
        local known = {}
        for _, defense in defenses do
            local blip = defense.GetBlip and defense:GetBlip(army)
            if blip and not blip:IsKnownFake(army) and blip:IsSeenNow(army) then
                table.insert(known, defense)
            end
        end
        -- An unseen addition cannot invalidate an existing coverage record.
        if specific and not known[1] then return end
        return record(target, launcher, known, specific)
    end
end

do
    local LandOwner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    -- A tactical missile has a small blast. Target the visible stationary
    -- worker, not an old wreck location or a hidden reclaim order.
    local reclaimers = M28UnitInfo.refCategoryEngineer * categories.LAND * (categories.TECH2 + categories.TECH3)
    local interceptors = M28UnitInfo.refCategoryTMD + categories.MOBILE * categories.ANTIMISSILE
    local function ReclaimerAt(brain, launcher, wreck, now, radius, damage, minimum, maximum)
        local origin = launcher:GetPosition()
        local point = {wreck.x, GetSurfaceHeight(wreck.x, wreck.z), wreck.z}
        if M28Utilities.GetDistanceBetweenPositions(origin, point) > maximum + 24 then return end
        local index = brain:GetArmyIndex()
        for _, worker in brain:GetUnitsAroundPoint(reclaimers, point, 24, 'Enemy') do
            local blip = worker:GetBlip(index)
            if blip and blip:IsSeenNow(index) and worker:IsUnitState('Reclaiming')
                and not worker:IsUnitState('Moving') and not worker:IsUnitState('Attached')
                and worker:GetHealth() <= damage and not worker[refbProtectedByTerrain]
                and now - (worker[refiTimeOfLastLaunch] or -100) > 30
                and (worker[M28Air.refiStrikeDamageAssigned] or 0) < worker:GetHealth() then
                local pos = worker:GetPosition()
                local dist = M28Utilities.GetDistanceBetweenPositions(origin, pos)
                local reach = worker:GetBlueprint().Economy.MaxBuildDistance or 5
                if dist >= math.max(32, minimum + 1) and dist < maximum - 1
                    and M28Utilities.GetDistanceBetweenPositions(pos, point) <= reach + 2
                    and M28Conditions.IsLocationInPlayableArea(pos)
                    and GetTerrainHeight(pos[1], pos[3]) >= GetSurfaceHeight(pos[1], pos[3]) - 0.1
                    and not M28Conditions.IsTargetNearActiveNukeTarget(pos, brain.M28Team, 65)
                    and M28Utilities.IsTableEmpty(brain:GetUnitsAroundPoint(categories.ALLUNITS, pos, radius + 5, 'Ally'))
                    and not M28Logic.NemesisShielded(brain, worker, 0) then
                    local area, state = M28Map.GetLandOrWaterZoneData(pos, true, brain.M28Team)
                    if not state or area[M28Map.subrefbPacifistArea] or (state[M28Map.refiModDistancePercent] or 0) <= 0.6 then return end
                    for _, defense in brain:GetUnitsAroundPoint(interceptors, origin, dist + 64, 'Enemy') do
                        local contact = defense:GetBlip(index)
                        if contact and contact:IsSeenNow(index)
                            and IsTMDProtectingUnitFromTML(defense, worker, launcher, 1) then return end
                    end
                    local peak = M28Utilities.MoveInDirection(origin, M28Utilities.GetAngleFromAToB(origin, pos), 31, true)
                    peak[2] = peak[2] + 60
                    if not M28Logic.IsLineBlocked(brain, peak, pos, radius, false) then return worker end
                end
            end
        end
    end

    local function OfferReclaimer(launcher)
        local brain = launcher:GetAIBrain()
        local records = brain.NemesisObservedWrecks
        if not records or not records[1] or not brain.NemesisAI
            or not LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer)
            or launcher[refbActiveMissileChecker] or launcher[refbSpecialLauncherTargeting]
            or (not launcher[refbMissileRecentlyBuilt] and launcher:GetTacticalSiloAmmoCount() < 1) then return end
        local now = GetGameTimeSeconds()
        if now - (launcher[refiTimeLastFiredMissile] or -100) <= 6 then return end
        local radius, damage, minimum, maximum = M28UnitInfo.GetLauncherAOEStrikeDamageMinAndMaxRange(launcher)
        maximum = math.min(maximum, launcher[M28UnitInfo.refiManualRange] or 0)
        if radius < 1 or radius > 4 or damage < 2000 or damage >= 10000 or maximum <= 32 then return end
        local checked = 0
        for i = table.getn(records), 1, -1 do
            local wreck = records[i]
            if not wreck.tactical and not wreck.collecting and not wreck.flight and now - wreck.time < 35 and wreck.mass >= 8000 then
                local worker = ReclaimerAt(brain, launcher, wreck, now, radius, damage, minimum, maximum)
                if worker then
                    local list = launcher[reftUnprotectedUnitTargetsForThisTML] or {}
                    for _, other in list do if other == worker then return end end
                    launcher[reftUnprotectedUnitTargetsForThisTML] = list
                    table.insert(list, worker)
                    local offer = {worker=worker, wreck=wreck, time=now}
                    launcher.NemesisTacticalOffer = offer
                    brain.NemesisTacticalOffer = offer
                    -- The stock selector can sleep before a retry. Withdraw
                    -- the mobile candidate before any subsequent decision.
                    ForkThread(function()
                        WaitTicks(1)
                        if brain.NemesisTacticalOffer == offer then brain.NemesisTacticalOffer = nil end
                        if launcher.NemesisTacticalOffer == offer then launcher.NemesisTacticalOffer = nil end
                        for n, unit in list do
                            if unit == worker then table.remove(list, n) break end
                        end
                    end)
                    return
                end
                checked = checked + 1
                if checked >= 3 then return end
            end
        end
    end

    local choose = ConsiderLaunchingMissile or NemesisConsiderLaunchingMissile
    ConsiderLaunchingMissile = function(launcher, weapon)
        if M28UnitInfo.IsUnitValid(launcher) and EntityCategoryContains(M28UnitInfo.refCategoryTML, launcher.UnitId) then
            OfferReclaimer(launcher)
        end
        if M28UnitInfo.IsUnitValid(launcher) then
            local brain = launcher:GetAIBrain()
            if brain.NemesisAI and not brain.Human then
                return NemesisConsiderLaunchingMissile(launcher, weapon)
            end
        end
        return choose(launcher, weapon)
    end

    local record = RecordTMLMissileTarget
    RecordTMLMissileTarget = function(launcher, target)
        local offer = launcher.NemesisTacticalOffer
        if offer and offer.worker == target then offer.wreck.tactical = true end
        return record(launcher, target)
    end
    -- The builder can be reassigned between placement and OnStartBuild.
    -- Recover only a valid asset actually covered by this shield.
    local assignShield = AssignShieldToGameEnder
    AssignShieldToGameEnder = function(shield, builder, backup)
        local brain = builder:GetAIBrain()
        if not backup and not builder[M28Engineer.refoUnitActivelyShielding] and brain.NemesisAI
            and LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) then
            local p = shield:GetPosition()
            local _, state = M28Map.GetLandOrWaterZoneData(p, true, brain.M28Team)
            local spec = shield:GetBlueprint().Defense.Shield
            if not state or not spec or not spec.ShieldSize then return end
            local best = spec.ShieldSize * spec.ShieldSize * 0.25
            for _, target in (state[M28Map.reftoUnitsForSpecialShieldProtection] or {}) do
                if M28UnitInfo.IsUnitValid(target) then
                    local q = target:GetPosition()
                    local x, y, z = p[1]-q[1], p[2]+(spec.ShieldVerticalOffset or 0)-q[2], p[3]-q[3]
                    local d = x*x + y*y + z*z
                    if d <= best then best, backup = d, target end
                end
            end
            if not backup then return end
        end
        return assignShield(shield, builder, backup)
    end
end

do
    local Strategy = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua')
    local guns = M28UnitInfo.refCategoryFixedT3Arti + M28UnitInfo.refCategoryExperimentalArti
    local fixed = guns * categories.STRUCTURE
    local function ReturnFire(gun, afterSalvo)
        local brain = gun:GetAIBrain()
        if not brain.NemesisBatteries or not brain.NemesisAI or brain.M28IsDefeated
            or not (M28Orders.bDontConsiderCombinedArmy or gun.M28Active)
            or gun[M28UnitInfo.refbSpecialMicroActive] or not EntityCategoryContains(guns,gun.UnitId)
            or not Strategy.LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer)
            or (not M28Utilities.bFAFActive and gun.UnitId == 'url0401') then return end
        local radius, damage, minimum, maximum, salvo = M28UnitInfo.GetLauncherAOEStrikeDamageMinAndMaxRange(gun)
        if not maximum or (radius or 0) <= 0 or (damage or 0) <= 0 or (not afterSalvo
            and (gun[refbSalvoDelayActive] or ((salvo or 1) > 1 and gun[M28UnitInfo.refiLastWeaponEvent]))) then return end

        local origin, team = gun:GetPosition(), brain.M28Team
        local now=GetGameTimeSeconds()
        local function safe(pos)
            local dist=M28Utilities.GetDistanceBetweenPositions(origin,pos)
            if dist<(minimum or 0) or dist>maximum or not M28Conditions.IsLocationInPlayableArea(pos)
                or M28Conditions.IsTargetNearActiveNukeTarget(pos,team,65) then return end
            local area,state=M28Map.GetLandOrWaterZoneData(pos,true,team)
            if not area or not state or area[M28Map.subrefbPacifistArea]
                or not M28Utilities.IsTableEmpty(brain:GetUnitsAroundPoint(categories.ALLUNITS,pos,2*radius+3,'Ally')) then return end
            local accuracy=GetArtiValueFactorForShotFailures(state[M28Map.subrefiIneffectiveArtiShotCount] or 0)
            if accuracy>=0.5 then return accuracy end
        end
        local score,point
        local target,entry=Strategy.BatteryTarget(brain,function(u,record)
            if not EntityCategoryContains(categories.STRUCTURE,u.UnitId) or M28UnitInfo.IsUnitUnderwater(u)
                or (record.reservedUntil and now<record.reservedUntil and (record.assigned or 0)>=u:GetHealth()) then return end
            point=u:GetPosition()
            local accuracy=safe(point)
            if not accuracy then return end
            score=M28Logic.GetDamageFromBomb(brain,point,radius,damage,2,2,false,0.25,1,0.4,true,0.25,false)
            if score and score>0 then score=score*accuracy return true end
        end)
        if not target then
            entry=Strategy.RememberedBattery(brain,now,function(pos,record)
                if record.reservedUntil and now<record.reservedUntil then return end
                local accuracy=safe(pos)
                if not accuracy then return end
                score=record.value*record.confidence*accuracy
                return score>500 and score>(gun[refiLastTargetValue] or 0)
            end)
            if not entry then return end
            point=entry.point
        end
        local old=gun[M28Orders.reftiLastOrders] and gun[M28Orders.reftiLastOrders][1]
        M28Orders.IssueTrackedGroundAttack(gun,point,1,false,'NemCounter',false,target)
        local order=gun[M28Orders.reftiLastOrders] and gun[M28Orders.reftiLastOrders][1]
        if not order or order[M28Orders.subrefiOrderType]~=M28Orders.refiOrderIssueGroundAttack
            or not order[M28Orders.subreftOrderPosition]
            or M28Utilities.GetDistanceBetweenPositions(order[M28Orders.subreftOrderPosition],point)>=1 then return end
        if afterSalvo then gun[refbSalvoDelayActive]=false end
        gun[refiLastTargetValue],gun[refiTimeLastGotBestArtiTarget]=score,now
        if not target then entry.probed=true end
        if old~=order then
            entry.assigned=(now<(entry.reservedUntil or 0) and entry.assigned or 0)+damage
            entry.reservedUntil=now+6
            IncreaseArtiShotCount(point, team, gun.UnitId == 'url0401' and 0.1 or 1)
        end
        return true
    end

    local ordinary = GetT3ArtiTarget
    GetT3ArtiTarget = function(gun, afterSalvo)
        if M28UnitInfo.IsUnitValid(gun) and ReturnFire(gun, afterSalvo) then return end
        return ordinary(gun, afterSalvo)
    end

    -- A splash or a Scathis barrage can report dozens of hits in one tick.
    -- Wake completed fixed guns only when the leading source changes.
    function NemesisReportBattery(brain, source, nuclear, commander, impact)
        if not brain.NemesisAI or brain.M28IsDefeated or not Strategy.BatteryContact(brain, source)
            or not Strategy.LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) then return end
        local now = GetGameTimeSeconds()
        local list = brain.NemesisBatteries or {}
        local leader = list[1] and list[1].expires > now and list[1].unit
        local priority = nuclear and 4 or (EntityCategoryContains(guns, source.UnitId) and 3 or 1)
        -- Refresh a contact in place. Removing expired sources ahead of
        -- it shifts its slot, so reinserting at the old index leaves a gap.
        local record
        for i = table.getn(list), 1, -1 do
            local previous = list[i]
            if not previous or not previous.weight or previous.expires <= now then
                table.remove(list,i)
            elseif previous.unit == source then
                record = previous
            end
        end
        if record then
            if now - record.time < 3 and (not commander or record.critical > now) then return end
        else
            record = {unit=source, critical=0, scout=0}
            table.insert(list, record)
        end
        if commander then record.critical = now + 24 end
        record.time, record.expires = now, now + (nuclear and 150 or priority == 3 and 55 or 25)
        record.blip=source:GetBlip(brain:GetArmyIndex())
        -- An incoming round near home is a reason to look for a reachable
        -- gun. A distant artillery duel or a nuclear alert is not.
        if impact and not nuclear then
            local home=M28Map.GetPlayerStartPosition(brain,false)
            if home and M28Utilities.GetDistanceBetweenPositions(home,impact)<=65
                and M28Utilities.GetDistanceBetweenPositions(home,source:GetPosition())<=140 then
                record.firedFrom=source:GetPosition()
                record.homeUntil=now+22
                brain.NemesisHomeFireUntil=record.homeUntil
            end
        end
        if EntityCategoryContains(categories.STRUCTURE,source.UnitId) and not M28UnitInfo.IsUnitUnderwater(source) then
            local pos=source:GetPosition()
            record.point={pos[1],pos[2],pos[3]}
            record.value=(source:GetBlueprint().Economy.BuildCostMass or 0)*0.25
            record.probed=false
        end
        record.weight = priority
        Strategy.RankBatteries(list,now)
        if list[7] and table.remove(list) == record then return end
        brain.NemesisBatteries = list
        if leader ~= list[1].unit and now >= (brain.NemesisCounterReady or 0) then
            brain.NemesisCounterReady = now + 4
            if brain:GetCurrentUnits(fixed) > 0 then
                for _, gun in brain:GetListOfUnits(fixed,false,true) do
                    if M28UnitInfo.IsUnitValid(gun) and gun:GetFractionComplete() >= 1 then ReturnFire(gun,false) end
                end
            end
        end
    end
end

-- The inherited area-refinement path calls the exported helper directly.
-- Do not inspect another army's build rate or the contents of a missile silo.
do
    local original=IsSMDBlockingTarget
    IsSMDBlockingTarget=function(brain,target,origin,delay,adjust,units)
        if not brain or not brain.NemesisAI or brain.Human then return original(brain,target,origin,delay,adjust,units) end
        return NemesisIntel.Blocking(brain,target,origin,delay,adjust,units)
    end
end

-- A completed friendly extractor is evidence that this exact marker
-- worked. Never treat an enemy death, failed foundation or upgrade as one.
do
    local lost = OnMexDeath
    OnMexDeath = function(p, id, serial, army, complete, duplicate)
        local brain = ArmyBrains[army]
        if brain and complete and not duplicate and p and __blueprints[id] and EntityCategoryContains(categories.TECH1, id)
            and GetTerrainHeight(p[1],p[3]) >= GetSurfaceHeight(p[1],p[3]) then
            local now = GetGameTimeSeconds()
            local sites
            -- Preserve the opening escort plan and its own release deadline.
            if brain.NemesisOutnumbered and now < 720 then
                sites = brain.NemesisLostMex or {}
                brain.NemesisLostMex = sites
            elseif now < 1200 and brain.NemesisAI and brain.NemesisPersonality == 'nemesisai' and not brain.Human then
                sites = brain.NemesisRaidSites or {}
                brain.NemesisRaidSites = sites
            end
            if sites then
                local key = math.floor(p[1] * 2 + 0.5) * 32768 + math.floor(p[3] * 2 + 0.5)
                sites[key] = {p = p, id = id, expires = now + 150, retry = now + 4}
            end
        end
        return lost(p, id, serial, army, complete, duplicate)
    end
end

-- The launch platform can die while its missile is still airborne.
-- Unconfirmed coverage must not cancel the commander's dodge.
do
    local protects = IsTMDProtectingUnitFromTML
    IsTMDProtectingUnitFromTML = function(defense,unit,launcher,size,origin)
        if not unit or IsDestroyed(unit) or unit.Dead then return false end
        if unit:GetAIBrain().NemesisAI then
            if not defense or IsDestroyed(defense) or defense.Dead then return false end
            if not launcher or IsDestroyed(launcher) or launcher.Dead then
                if not origin then return false end
                launcher = nil
            end
        end
        return protects(defense,unit,launcher,size,origin)
    end
end

-- Shield reservations belong to the game ender's own land zone.
do
    local reserve = ReserveLocationsForGameEnder
    ReserveLocationsForGameEnder = function(unit)
        if M28Map.NemesisStructureZoneReady(unit,false) then return reserve(unit) end
    end
end
