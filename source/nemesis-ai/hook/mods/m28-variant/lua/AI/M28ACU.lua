
do
    -- Adapted from maudlin27/M28AI 8c273a93 (v331, CC BY-NC-SA 4.0).
    -- The installed upgrade may no longer be in the desired queue. Walk
    -- its entire prerequisite chain, including longer modded branches.
    local cleanUpgrades = RemovePreferredUpgradesThatWeAlreadyHave
    RemovePreferredUpgradesThatWeAlreadyHave = function(acu, blueprint)
        local brain = acu:GetAIBrain()
        local queue = acu[reftPreferredUpgrades]
        local options = blueprint and blueprint.Enhancements
        if not brain.NemesisAI or brain.Human or brain.M28Easy or not options or not acu.HasEnhancement then
            return cleanUpgrades(acu, blueprint)
        end
        if not queue or not queue[1] then return end
        local superseded = {}
        if (acu[refiUpgradeCount] or 0) > 0 then
            for id, spec in options do
                if spec.Prerequisite and acu:HasEnhancement(id) then
                    local parent = spec.Prerequisite
                    while parent and not superseded[parent] do
                        superseded[parent] = true
                        parent = options[parent] and options[parent].Prerequisite
                    end
                end
            end
        end
        local done = acu[M28UnitInfo.reftiTimeOfLastEnhancementComplete]
        local now = GetGameTimeSeconds()
        local count, n = table.getn(queue), 0
        for i=1,count do
            local id = queue[i]
            if id and not superseded[id] and not acu:HasEnhancement(id)
                and (not done or not done[id] or now - done[id] >= 0.5) then
                n = n + 1
                queue[n] = id
            end
        end
        for i=count,n+1,-1 do queue[i] = nil end
    end

    -- An engineer can spend a minute reaching and finishing a hydro.
    -- Use that time on the starting factory. Tag the guard order itself
    -- so any replacement order ends our control of the assist.
    local function helpOpening(brain, acu, site)
        if acu:IsPaused() or acu:IsUnitState('Attached') or acu:IsUnitState('Upgrading') then return true end
        local orders = acu[M28Orders.reftiLastOrders]
        local helping = orders and orders[1] and orders[1].NemesisOpeningAssist and not orders[2]
        if not helping and (not acu:IsIdleState() or acu:GetCommandQueue()[1]) then return true end
        local mass, energy = brain:GetEconomyStored('MASS'), brain:GetEconomyStored('ENERGY')
        -- Start the second line only when incoming hydro power can cover
        -- the finish. Keep the normal factory choice on disconnected maps.
        if site and site:GetAIBrain() == brain and site:GetFractionComplete() >= 0.65
            and mass >= 150 and energy >= 650
            and brain[M28Map.refbCanPathToEnemyBaseWithLand] and not brain[M28Overseer.refbCloseToUnitCap]
            and brain:GetCurrentUnits(M28UnitInfo.refCategoryFactory) == 1 then
            ACUBuildUnit(brain, acu, M28UnitInfo.refCategoryLandFactory, 16, 30,
                M28Engineer.tiActionAdjacentCategory[M28Engineer.refActionBuildLandFactory], M28UnitInfo.refCategoryEngineer)
            if acu:GetCommandQueue()[1] then return true end
        end
        if helping then return true end
        if mass < 45 or energy < 300 then return end
        for _, factory in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryLandFactory, acu:GetPosition(), 16, 'Ally') do
            if M28UnitInfo.IsUnitValid(factory) and factory:GetAIBrain() == brain and factory:GetFractionComplete() == 1
                and not factory:IsPaused() and factory:IsUnitState('Building') and not factory:IsUnitState('Upgrading')
                and M28UnitInfo.IsUnitValid(factory:GetFocusUnit()) then
                M28Orders.IssueTrackedGuard(acu, factory, false, 'NemFirstLine', false)
                orders = acu[M28Orders.reftiLastOrders]
                if orders and orders[1] and orders[1][M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueGuard
                    and orders[1][M28Orders.subrefoOrderUnitTarget] == factory then
                    orders[1].NemesisOpeningAssist = true
                    orders[1].NemesisSoloAssist = brain.NemesisCloseFront == nil
                    return true
                end
            end
        end
    end

    -- Use the normal factory opener, then share the economy sequence with
    -- starting engineers. Combat and emergency retreat stay with GetACUOrder.
    -- A distant hydro can take the first engineer a minute. On a connected
    -- duel front, give that time to the first factory or its successor.
    local LandDuel = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandDuel
    -- A distant hydro can finish after the starting energy bank runs out.
    -- Keep the engineer on it and use one commander build after the second
    -- extractor. Shorter routes finish faster without this detour.
    local function bridgeHydro(brain, acu)
        if GetGameTimeSeconds() >= 65 or acu.NemesisHydroPower or brain.NemesisCloseFront
            or not acu:IsIdleState() or acu:GetCommandQueue()[1]
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) ~= 2
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) ~= 1
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryPower) > 0
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryHydro) > 0
            or brain:GetEconomyStored('MASS') < 200 or brain:GetEconomyStored('ENERGY') < 1200
            or not LandDuel(brain, M28Team, M28Map, M28Overseer, true) then return end
        local home = M28Map.GetPlayerStartPosition(brain)
        if M28Utilities.GetDistanceBetweenPositions(acu:GetPosition(), home) > 20 then return end
        local data, state = M28Map.GetLandOrWaterZoneData(home, true, brain.M28Team)
        if not state or not state[M28Map.subrefLZbCoreBase] or state[M28Map.subrefLZbSharedHumanBase]
            or state[M28Map.subrefbDangerousEnemiesInThisLZ] or data[M28Map.subrefbPacifistArea] then return end
        local nearest = 91
        for _, site in data[M28Map.subrefHydroLocations] or {} do
            nearest = math.min(nearest, M28Utilities.GetTravelDistanceBetweenPositions(home, site, M28Map.refPathingTypeLand))
        end
        if nearest < 75 or nearest > 90 then return end
        acu.NemesisHydroPower = true
        ACUBuildUnit(brain, acu, M28UnitInfo.refCategoryT1Power, 16, 36, M28UnitInfo.refCategoryLandFactory)
        return acu:GetCommandQueue()[1]
    end

    local initial = GetACUEarlyGameOrders
    GetACUEarlyGameOrders = function(brain, acu)
        if brain.NemesisAI and acu[refbDoingInitialBuildOrder] and not acu.NemesisRegroup
            and not acu[M28UnitInfo.refbSpecialMicroActive] and GetGameTimeSeconds() < 145
            and (M28Orders.bDontConsiderCombinedArmy or acu.M28Active) then
            if brain[M28Overseer.refbFirstBomber] and not brain.Human and not M28Map.bIsCampaignMap
                and not M28Overseer.bNoRushActive and not M28Overseer.bPacifistModeActive
                and not M28UnitInfo.IsUnitRestricted('ueb0101', brain:GetArmyIndex()) then
                brain[M28Overseer.refbFirstBomber] = false
            end
            local step, pending = M28Engineer.NemesisOpeningStep(brain)
            if not step and bridgeHydro(brain, acu) then return end
            if step and M28Utilities.GetDistanceBetweenPositions(acu:GetPosition(), M28Map.GetPlayerStartPosition(brain)) <= 35 then
                if acu:IsUnitState('Building') or acu:IsUnitState('Repairing') or acu:IsUnitState('Enhancing') then return end
                if step == M28Engineer.refActionBuildPower then
                    ACUBuildUnit(brain, acu, M28UnitInfo.refCategoryT1Power, 16, 36, M28UnitInfo.refCategoryLandFactory)
                elseif step == M28Engineer.refActionBuildMex then
                    ACUBuildUnit(brain, acu, M28UnitInfo.refCategoryT1Mex, 3, 40, nil, nil, M28Map.GetPlayerStartPosition(brain))
                elseif pending and M28Utilities.GetDistanceBetweenPositions(acu:GetPosition(), pending:GetPosition()) <= 26 then
                    M28Orders.IssueTrackedRepair(acu, pending, false, 'NemHydro', false)
                elseif (brain.NemesisCloseFront ~= nil or LandDuel(brain,M28Team,M28Map,M28Overseer,true)) and not helpOpening(brain, acu, pending) then
                    return initial(brain, acu)
                end
                return
            end
        end
        return initial(brain, acu)
    end

    -- When surrounded, walking the commander out to a remote hydro leaves
    -- the land factory exposed to a second approach. Keep the opening at
    -- home, then hand back to the usual expansion and combat controller.
    local hydro = ACUActionAssistHydro
    ACUActionAssistHydro = function(brain, acu, zone, state, building)
        if brain.NemesisCloseFront and GetGameTimeSeconds() < 130
            and M28Utilities.GetDistanceBetweenPositions(acu:GetPosition(), M28Map.GetPlayerStartPosition(brain)) <= 15
            and (not building or M28Utilities.GetDistanceBetweenPositions(acu:GetPosition(), building:GetPosition()) > 16) then
            if brain:GetCurrentUnits(M28UnitInfo.refCategoryPower) < 2
                and not M28UnitInfo.IsUnitRestricted('ueb1101', brain:GetArmyIndex()) then
                return ACUActionBuildPower(brain, acu)
            end
        end
        return hydro(brain, acu, zone, state, building)
    end

    local engage = AttackNearestEnemyWithACU
    AttackNearestEnemyWithACU = function(plateau, zone, data, state, acu, radius, reportDistance)
        if acu.NemesisEngineering then return false, 10000 end
        -- The search adds ten units for local contacts. Keep short-range
        -- pursuit in reach of the factory while the first generators finish.
        if GetGameTimeSeconds() < 125 and acu:GetAIBrain().NemesisCloseFront then
            radius = math.min(radius or 60, 16)
        end
        return engage(plateau, zone, data, state, acu, radius, reportDistance)
    end

    -- Solo adaptive armies with several land approaches can lose the
    -- only factory before the first army forms. If an engineer has a
    -- nearby hydro underway, finish it and cover the factory's approaches.
    local order = GetACUOrder
    local battery = M28UnitInfo.refCategoryPD * categories.TECH1
    local response = (M28UnitInfo.refCategoryMobileDFLand + M28UnitInfo.refCategoryIndirect + battery)
        - categories.SCOUT - categories.COMMAND - categories.ENGINEER
    local function distance(x, y) return M28Utilities.GetDistanceBetweenPositions(x, y) end
    local function seen(unit, army)
        local blip = M28UnitInfo.IsUnitValid(unit) and unit:GetBlip(army)
        return blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army)
    end

    local function anchor(acu, rush, point)
        local home = rush.home
        local pos = acu:GetPosition()
        if distance(home, point) <= 26 or distance(pos, home) > 36 then return end
        -- A routine move can also be a pursuit of an exposed escort.
        -- Only redirect a chase toward the last confirmed commander.
        local chasing = false
        for _, guard in rush.guards do
            if guard.hold and distance(point, guard.pos) <= 5 then chasing = true break end
        end
        if not chasing then return end
        local angle = M28Utilities.GetAngleFromAToB(home, point)
        local edge = M28Utilities.MoveInDirection(home, angle, 24, true, true, false)
        if M28Conditions.IsLocationInPlayableArea(edge) and NavUtils.CanPathTo('Land', pos, edge)
            and not M28Conditions.IsTargetNearActiveNukeTarget(edge, acu:GetAIBrain().M28Team, 65) then return edge end
    end

    -- Sample the home fight once per decision window. Remember only visible
    -- contacts. If a hurt commander is losing ground, keep the normal finish.
    local light = ((categories.MOBILE * categories.LAND - categories.COMMAND - categories.SCOUT)
        + M28UnitInfo.refCategoryMex + M28UnitInfo.refCategoryPower) * (categories.TECH1 + categories.TECH2)
    local function watchHome(brain, acu, now)
        local previous = brain.NemesisIncursion
        brain.NemesisIncursion = nil
        if M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive or M28Map.bIsCampaignMap
            or (now < 145 and brain.NemesisOpening) or acu.NemesisDuel or brain.NemesisFallback
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) < 1 then return end
        local home, army = M28Map.GetPlayerStartPosition(brain), brain:GetArmyIndex()
        local hold = false
        local guards, blocked = {}, {}
        for _, u in brain:GetUnitsAroundPoint(categories.COMMAND, home, 54, 'Enemy') do
            if seen(u, army) then
                local hp = u:GetHealth() + (u.MyShield and M28UnitInfo.GetCurrentAndMaximumShield(u, true) or 0)
                local last = previous and previous.untilTime >= now and previous.blocked[u]
                local loss = last and last.hp - hp or 0
                local gun = math.max(22, u[M28UnitInfo.refiDFRange] or 0)
                local guard = {pos = u:GetPosition(), radius = gun + 2}
                table.insert(guards, guard)
                if hp > 3500 and (hp >= 0.68 * acu:GetHealth() or hp > 0.60 * u:GetMaxHealth()
                    or (loss < 90 and hp > 0.43 * u:GetMaxHealth())) then
                    blocked[u] = {hp = hp}
                    if last and hp >= 0.70 * u:GetMaxHealth() and hp >= 0.84 * acu:GetHealth()
                        and distance(home, guard.pos) <= 46 then hold, guard.hold = true, true end
                else
                    return
                end
            end
        end
        if not guards[1] then return end
        -- Once a screen exists, let the commander exploit a single
        -- retreat. Multiple approaches still need a defender at home.
        local strength = brain:GetCurrentUnits(response)
        local targets = {}
        hold = hold and (strength < 4 or guards[2] ~= nil)
        for _, enemy in brain:GetUnitsAroundPoint(light, home, 52, 'Enemy') do
            if seen(enemy, army) and enemy:GetHealth() <= 1450
                and not M28Conditions.IsTargetNearActiveNukeTarget(enemy:GetPosition(), brain.M28Team, 65) then
                table.insert(targets, {unit = enemy, assigned = 0})
                if table.getn(targets) == 24 then break end
            end
        end
        brain.NemesisIncursion = {home = home, anchor = anchor, hold = hold, guards = guards, blocked = blocked, targets = targets,
            untilTime = now + 3, available = math.min(6, math.floor(0.6 * strength))}
        M28Team.tTeamData[brain.M28Team].NemesisWatchUntil = now + 5
    end
    local function resistRush(brain, target, now)
        local rush = brain.NemesisIncursion
        return rush and rush.untilTime >= now and rush.blocked[target] and target:GetHealth() > 3500
    end

    local function focusSupport(brain, acu, now, home, best, target)
        if now >= (acu.NemesisFocusCheck or 0) then
            acu.NemesisFocusCheck = now + 3
            acu.NemesisLastBearing = M28Utilities.GetAngleFromAToB(home, target)
            for _, unit in brain:GetUnitsAroundPoint(response, target, 48, 'Ally') do
                if M28UnitInfo.IsUnitValid(unit) and unit:GetAIBrain() == brain
                    and unit:GetFractionComplete() == 1 and not unit:IsUnitState('Attached')
                    and (M28Orders.bDontConsiderCombinedArmy or unit.M28Active) and not unit[M28UnitInfo.refbSpecialMicroActive]
                    and (not EntityCategoryContains(categories.STRUCTURE, unit.UnitId)
                        or distance(unit:GetPosition(), target) <= (unit[M28UnitInfo.refiDFRange] or 0)) then
                    M28Orders.IssueTrackedAttack(unit, best, false, 'NemIntercept', false)
                end
            end
        end
    end

    local duelThreats = M28UnitInfo.refCategoryDangerousToLand + categories.SHIELD + categories.COMMAND
    local lightEscort = categories.LAND * categories.MOBILE * categories.TECH1 - categories.COMMAND - categories.SHIELD

    local function releaseDuel(acu, push, now)
        if push then
            acu.NemesisDuel = nil
            acu.NemesisDuelCheck = now + 12
            -- A dodge or retreat may already have replaced our order.
            local orders = acu[M28Orders.reftiLastOrders]
            if orders and push.order and orders[1] == push.order then
                M28Orders.IssueTrackedClearCommands(acu)
            end
        end
        return false
    end

    -- Finish a visible, isolated commander before it can repair. Only close
    -- a short gap from firing range. Recheck every decision, even mid-attack.
    local function finishDuel(brain, acu, now)
        local push = acu.NemesisDuel
        local hp = acu:GetHealth()
        -- Require a healthy hull to start, then let the blast and fire
        -- budget govern whether we can safely keep the gun on target.
        if hp < (push and 5100 or 8000) or now > 900 or acu:IsUnitState('Building') or acu:IsUnitState('Repairing')
            or acu:IsUnitState('Enhancing') or acu:IsUnitState('Attached') or acu:IsUnitState('Capturing')
            or acu:IsUnitState('Reclaiming') or brain.NemesisFallback or acu.NemesisBreakUntil
            or acu.NemesisWithdrawUntil then return releaseDuel(acu, push, now) end
        local army, pos, target = brain:GetArmyIndex(), acu:GetPosition()
        for _, enemy in brain:GetUnitsAroundPoint(categories.COMMAND, pos, 40, 'Enemy') do
            if seen(enemy, army) then
                if target then return releaseDuel(acu, push, now) end
                target = enemy
            end
        end
        if not target or (push and target ~= push.target) then return releaseDuel(acu, push, now) end
        local health = target:GetHealth() + (target.MyShield and M28UnitInfo.GetCurrentAndMaximumShield(target, true) or 0)
        if health > 3000 or health <= 0 then return releaseDuel(acu, push, now) end
        local where = target:GetPosition()
        local gap = distance(pos, where)
        local reach = math.min(30, acu[M28UnitInfo.refiDFRange] or 20)
        if gap > (push and reach + 5 or reach - 2)
            or M28Conditions.IsTargetNearActiveNukeTarget(pos, brain.M28Team, 65)
            or M28Conditions.IsTargetNearActiveNukeTarget(where, brain.M28Team, 65) then return releaseDuel(acu, push, now) end
        local label = NavUtils.GetLabel('Land', pos)
        if not label or label <= 0 or label ~= NavUtils.GetLabel('Land', where) then return releaseDuel(acu, push, now) end
        local blast, _, weapon = M28UnitInfo.GetDeathWeaponDamageAOEAndTable(target)
        if not blast or not weapon then return releaseDuel(acu, push, now) end
        -- Count both blast rings against hull alone, plus incoming fire.
        -- Allow for return fire at 1.5 times the target's remaining HP,
        -- a 2,100 HP reserve and another 800 HP per visible light escort.
        local margin = hp - math.max(2000, blast) - (weapon.NukeOuterRingDamage or 0) - 2100 - 1.5 * health
        if margin <= 0 then return releaseDuel(acu, push, now) end
        for _, enemy in brain:GetUnitsAroundPoint(duelThreats, where, 35, 'Enemy') do
            if enemy ~= target and seen(enemy, army) then
                if not EntityCategoryContains(lightEscort, enemy.UnitId) then return releaseDuel(acu, push, now) end
                margin = margin - 800
                if margin <= 0 then return releaseDuel(acu, push, now) end
            end
        end
        if not push then
            push = {target = target, untilTime = now + 32, next = now + 7, health = health, start = pos}
            acu.NemesisDuel = push
        elseif now >= push.untilTime or distance(pos, push.start) > 35 then
            return releaseDuel(acu, push, now)
        elseif now >= push.next then
            if health > push.health - 180 then return releaseDuel(acu, push, now) end
            push.next, push.health = now + 7, health
        end
        brain.NemesisIncursion = nil
        focusSupport(brain, acu, now, M28Map.GetPlayerStartPosition(brain), target, where)
        -- Attack orders brake at the edge of firing range. Match a retreat
        -- with short tracked moves until there is room for the next salvo.
        if gap > reach - 8 then
            M28Orders.IssueTrackedMove(acu, where, 1, false, 'NemClose', false)
        else
            M28Orders.IssueTrackedAttack(acu, target, false, 'NemDuel', false)
        end
        local orders = acu[M28Orders.reftiLastOrders]
        push.order = orders and orders[1]
        return true
    end

    local function intercept(brain, acu, now, home, pos)
        local best, score, range
        local army = brain:GetArmyIndex()
        for _, enemy in brain:GetUnitsAroundPoint(categories.COMMAND, pos, 44, 'Enemy') do
            if seen(enemy, army) then
                local d = distance(pos, enemy:GetPosition())
                local cost = enemy:GetHealth() + 55*d
                if not score or cost < score then best, score, range = enemy, cost, d end
            end
        end
        if not best then return false end
        local target = best:GetPosition()
        if resistRush(brain, best, now) then return false end
        focusSupport(brain, acu, now, home, best, target)
        if M28UnitInfo.GetUnitHealthPercent(acu) > 0.49
            and (range < 22 or (distance(home,target) < 35 and range <= 30)) then
            M28Orders.IssueTrackedAttack(acu, best, false, 'NemFocus', false)
            return true
        end
        return false
    end

    -- If the planned second gun is within firing distance, offset it
    -- away from the attacker and turn toward the map interior. Check
    -- the actual location again after footprint and terrain adjustment.
    local function coveredSite(brain, home, angle, site, anchor)
        local army = brain:GetArmyIndex()
        for _, hostile in brain:GetUnitsAroundPoint(categories.COMMAND, home, 30, 'Enemy') do
            if seen(hostile, army) then
                local from = hostile:GetPosition()
                if distance(from, site) < 25 then
                    local heading = M28Utilities.GetAngleFromAToB(from, home)
                    local turn = math.mod(angle - heading + 540, 360) - 180
                    -- Split the guns across the base against visible artillery.
                    -- Use the first gun's range to keep the new site close
                    -- enough to cover home, allowing for footprint rounding.
                    for _, gun in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryIndirect, home, 40, 'Enemy') do
                        if seen(gun, army) then
                            local reach = anchor and anchor[M28UnitInfo.refiDFRange]
                            if not reach or distance(from, home) > reach - 1 then return end
                            return M28Utilities.MoveInDirection(home, heading + (turn < 0 and 90 or -90), 6, true, true, false), from, reach
                        end
                    end
                    return M28Utilities.MoveInDirection(home, heading + (turn < 0 and -49 or 49), 4, true, true, false), from
                end
            end
        end
    end

    -- After one confirmed defeat, intercept a weaker second commander
    -- before it can withdraw. Leave dodging and emergency retreat intact.
    local function counterattack(brain, acu, now)
        local hp = acu:GetHealth()
        -- Preserve enough health to take the enemy death blast and
        -- covering fire. Stop pressing when the health lead disappears.
        if hp <= 4100 or acu:IsUnitState('Building') or acu:IsUnitState('Repairing')
            or acu:IsUnitState('Enhancing') then return false end
        local pos, home = acu:GetPosition(), M28Map.GetPlayerStartPosition(brain)
        if distance(pos, home) >= 34 or M28Conditions.IsTargetNearActiveNukeTarget(pos, brain.M28Team, 65) then return false end
        local army = brain:GetArmyIndex()
        local target
        for _, enemy in brain:GetUnitsAroundPoint(categories.COMMAND, pos, 34, 'Enemy') do
            if seen(enemy, army) then
                if target then return false end
                target = enemy
            end
        end
        if not target or target:GetHealth() + 600 >= hp then return false end
        local where = target:GetPosition()
        if distance(home, where) >= 43 or M28Conditions.IsTargetNearActiveNukeTarget(where, brain.M28Team, 65) then return false end
        local label = NavUtils.GetLabel('Land', pos)
        if not label or label ~= NavUtils.GetLabel('Land', where) then return false end
        if resistRush(brain, target, now) then return false end
        focusSupport(brain, acu, now, home, target, where)
        if distance(pos, where) > 15 then
            M28Orders.IssueTrackedMove(acu, where, 2, false, 'NemPress', false)
        else
            M28Orders.IssueTrackedAttack(acu, target, false, 'NemFinish', false)
        end
        return true
    end

    -- Cover the retreat behind the original guns. Reuse one foundation
    -- through dodges and hand control back as soon as it finishes.
    local function lastLine(brain, acu, now, line)
        if line.done or now >= line.start + 64 or brain.NemesisSeaUntil or brain.NemesisFallback
            or acu:IsUnitState('Enhancing') or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive then return false end
        local home, pos = M28Map.GetPlayerStartPosition(brain), acu:GetPosition()
        if distance(pos, home) > 40 or M28Conditions.IsTargetNearActiveNukeTarget(pos, brain.M28Team, 65) then return false end
        if acu:IsUnitState('Repairing') or acu:IsUnitState('Building') then return line.site and not line.online end
        -- Focus the screen on the next visible commander while normal
        -- movement and retreat continue to run for our own commander.
        if line.online then
            intercept(brain, acu, now, home, pos)
            return false
        end
        if not line.site then
            if now > line.start + 10 or M28UnitInfo.GetUnitHealthPercent(acu) > 0.44
                or brain:GetEconomyStored('MASS') < 180 or brain:GetEconomyStored('ENERGY') < 1550 then return false end
            local bp = M28Factory.GetBlueprintThatCanBuildOfCategory(brain, battery, acu)
            local skirt = bp and __blueprints[bp].Physics
            if not skirt or not skirt.SkirtSizeX or not skirt.SkirtSizeZ or not acu:CanBuild(bp) then return false end
            local centre = {ScenarioInfo.size[1]/2, 0, ScenarioInfo.size[2]/2}
            local angle = M28Utilities.GetAngleFromAToB(home, centre)
            local turn = math.mod(M28Utilities.GetAngleFromAToB(home, line.blast) - angle + 540, 360) - 180
            local point = M28Utilities.MoveInDirection(home, angle + (turn < 0 and -150 or 150), 7, true, true, false)
            if not point then return false end
            local dx, dz = math.mod(skirt.SkirtSizeX,2)/2, math.mod(skirt.SkirtSizeZ,2)/2
            local x, z = math.floor(point[1]+0.5-dx)+dx, math.floor(point[3]+0.5-dz)+dz
            local spot = M28Engineer.GetBestBuildLocationForTarget(acu,bp,{x,GetTerrainHeight(x,z),z},{},5,false,true,true)
            if not spot or not M28Conditions.IsLocationInPlayableArea(spot)
                or M28Conditions.IsTargetNearActiveNukeTarget(spot, brain.M28Team, 65) then return false end
            local label = NavUtils.GetLabel('Land', spot)
            if not label or label <= 0 or label ~= NavUtils.GetLabel('Land', pos) then return false end
            line.site, line.bp = spot, bp
        end
        if now < (line.check or 0) then return true end
        line.check = now + 3
        for _, gun in brain:GetUnitsAroundPoint(battery, line.site, 2, 'Ally') do
            if M28UnitInfo.IsUnitValid(gun) and gun:GetAIBrain() == brain then
                if gun:GetFractionComplete() < 1 then
                    M28Orders.IssueTrackedRepair(acu, gun, false, 'NemRelay', false)
                    return true
                end
                line.online = true
                intercept(brain, acu, now, home, pos)
                return false
            end
        end
        if now >= line.start + 36 then
            line.done = true
            return false
        end
        M28Orders.IssueTrackedBuild(acu, line.site, line.bp, false, 'NemRelay', false)
        return true
    end

    -- After a local kill, a wounded ACU can reach the surviving factory
    -- before the next assault. Assist it only while the route is still clear.
    local function rallyAfterBlast(brain, acu, now)
        local rally = brain.NemesisReturnLine
        if now >= rally.start + 35 or brain.NemesisLastLine or brain.NemesisSeaUntil or brain.NemesisFallback
            or M28UnitInfo.GetUnitHealthPercent(acu) >= 0.48 or acu:IsUnitState('Building')
            or acu:IsUnitState('Repairing') or acu:IsUnitState('Enhancing') or acu:IsUnitState('Attached')
            or acu:IsUnitState('Capturing') or acu:IsUnitState('Reclaiming') then return false end
        local home, pos = M28Map.GetPlayerStartPosition(brain), acu:GetPosition()
        if distance(pos, home) >= 56 or M28Conditions.IsTargetNearActiveNukeTarget(home, brain.M28Team, 65) then return false end
        for _, rival in brain:GetUnitsAroundPoint(categories.COMMAND, home, 24, 'Enemy') do
            if seen(rival, brain:GetArmyIndex()) then return false end
        end
        for _, f in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryLandFactory, home, 20, 'Ally') do
            if M28UnitInfo.IsUnitValid(f) and f:GetAIBrain() == brain and not f:IsPaused()
                and f:GetFractionComplete() == 1 and not f:IsUnitState('Upgrading')
                and NavUtils.CanPathTo(M28Map.refPathingTypeLand, pos, home) then
                rally.active = true
                M28Orders.IssueTrackedGuard(acu, f, false, 'NemHome', false)
                return true
            end
        end
        return false
    end

    local function defend(brain, acu, now)
        local home, pos = M28Map.GetPlayerStartPosition(brain), acu:GetPosition()
        local d = distance(pos, home)
        if d > 35 or M28UnitInfo.GetUnitHealthPercent(acu) < 0.35 then return false end
        if acu:IsUnitState('Building') and acu:GetFocusUnit() then return acu.NemesisHydroStart or now < 105 end
        local mex = brain:GetCurrentUnits(M28UnitInfo.refCategoryMex)
        local income = brain:GetEconomyIncome('ENERGY')
        if mex >= 2 and income < 9 and now < 105 then
            for _, u in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryHydro, home, 26, 'Ally') do
                if M28UnitInfo.IsUnitValid(u) and u:GetFractionComplete() < 1 then
                    acu.NemesisHydroStart = true
                    if acu:GetFocusUnit() ~= u then
                        M28Orders.IssueTrackedRepair(acu, u, false, 'NemHydro', false)
                    end
                    return true
                end
            end
        end
        if not acu.NemesisHydroStart then return false end
        local count, anchor = 0, nil
        for _, u in brain:GetUnitsAroundPoint(battery, home, 20, 'Ally') do
            if M28UnitInfo.IsUnitValid(u) then
                count = count + 1
                anchor = u
                if u:GetFractionComplete() < 1 then
                    M28Orders.IssueTrackedRepair(acu, u, false, 'NemCover', false)
                    return true
                end
            end
        end
        local reserve = acu.NemesisFocusCheck and now > acu.NemesisFocusCheck and brain:GetEconomyStored('ENERGY') >= 1500
        if count < 2 and mex >= 2 and (income >= 4 or reserve) and brain:GetEconomyStored('MASS') > 140
            and now < 350 and (acu.NemesisGunAttempts or 0) < 8 then
            local centre = {ScenarioInfo.size[1]/2, 0, ScenarioInfo.size[2]/2}
            local angle = M28Utilities.GetAngleFromAToB(home, centre)
            local site = M28Utilities.MoveInDirection(home, angle + 65 * count, 8, true, true, false)
            local point, approach, reach
            if count == 1 and acu.NemesisGunAttempts == 1 and site then
                point, approach, reach = coveredSite(brain, home, angle, site, anchor)
            end
            if not point and reserve and acu.NemesisLastBearing then
                -- Cover the other approach after the first commander withdraws.
                approach = nil
                local turn = math.mod(acu.NemesisLastBearing - angle + 540, 360) - 180
                local other = angle + (turn > 0 and -55 or 55)
                point = M28Utilities.MoveInDirection(home, other, 9, true, true, false)
            end
            if point then
                local bp = M28Factory.GetBlueprintThatCanBuildOfCategory(brain, battery, acu)
                if bp and acu:CanBuild(bp) and point and __blueprints[bp].Physics.SkirtSizeX and __blueprints[bp].Physics.SkirtSizeZ then
                    local skirt = __blueprints[bp].Physics
                    local dx,dz = math.mod(skirt.SkirtSizeX,2)/2, math.mod(skirt.SkirtSizeZ,2)/2
                    local x,z = math.floor(point[1]+0.5-dx)+dx, math.floor(point[3]+0.5-dz)+dz
                    local spot = M28Engineer.GetBestBuildLocationForTarget(acu,bp,{x,GetTerrainHeight(x,z),z},{},4,false,true,true)
                    if spot and distance(spot,home) < 20
                        and (not reach or (distance(spot, approach) <= reach and distance(spot, anchor:GetPosition()) >= 8
                            and M28Conditions.IsLocationInPlayableArea(spot)
                            and not M28Conditions.IsTargetNearActiveNukeTarget(spot, brain.M28Team, 65)))
                        and (not approach or distance(spot, approach) > distance(site, approach)) then
                        acu.NemesisGunAttempts = (acu.NemesisGunAttempts or 0) + 1
                        if approach then acu.NemesisCrossfireUntil = math.min(now + 145, 360) end
                        M28Orders.IssueTrackedBuild(acu,spot,bp,false,'NemCover',false)
                        return true
                    end
                end
            end
            if site and M28Factory.GetBlueprintThatCanBuildOfCategory(brain, battery, acu) then
                acu.NemesisGunAttempts = (acu.NemesisGunAttempts or 0) + 1
                ACUBuildUnit(brain, acu, battery, 3, 6, nil, nil, site)
                return true
            end
        end
        -- Turn the post-kill surplus into reinforcements at an existing factory.
        if now < (brain.NemesisBreachUntil or 0) and mex >= 2 and brain:GetEconomyStored('MASS') >= 75
            and brain:GetEconomyStored('ENERGY') >= 650 and not brain:GetUnitsAroundPoint(categories.COMMAND, pos, 34, 'Enemy')[1] then
            local fac = M28UnitInfo.refCategoryLandFactory * categories.TECH1
            for _, f in brain:GetUnitsAroundPoint(fac, home, 18, 'Ally') do
                if M28UnitInfo.IsUnitValid(f) and f:GetAIBrain() == brain and not f:IsPaused()
                    and f:IsUnitState('Building') and not f:IsUnitState('Upgrading') then
                    M28Orders.IssueTrackedGuard(acu, f, false, 'NemReinforce', false)
                    return true
                end
            end
        end
        if d > 7 and now > 85 then
            -- A healthy commander still inside the starting base can
            -- finish a nearby interception before falling back to the factory.
            if d <= 16 and M28UnitInfo.GetUnitHealthPercent(acu) >= 0.91
                and intercept(brain, acu, now, home, pos) then return true end
            M28Orders.IssueTrackedMove(acu, home, 2, false, 'NemHold', false)
            return true
        end
        return intercept(brain, acu, now, home, pos)
    end

    -- After losing the only factory in a local commander fight, rebuild
    -- behind surviving fire cover. Keep the existing retreat if exposed.
    local landLine = M28UnitInfo.refCategoryLandFactory * categories.TECH1
    local function startLine(brain, acu, now)
        local window = brain.NemesisPullbackUntil
        if not window or now >= window or window == brain.NemesisLastRebuild or now < (acu.NemesisSiteCheck or 0)
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) > 0
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) < 1 or M28UnitInfo.GetUnitHealthPercent(acu) < 0.33
            or acu:IsUnitState('Building') or acu:IsUnitState('Repairing')
            or brain:GetEconomyStored('MASS') < 240 or brain:GetEconomyStored('ENERGY') < 1600 then return false end
        local home = M28Map.GetPlayerStartPosition(brain)
        if distance(acu:GetPosition(), home) > 45 then return false end
        local army = brain:GetArmyIndex()
        for _, threat in brain:GetUnitsAroundPoint(categories.COMMAND, home, 35, 'Enemy') do
            local blip = M28UnitInfo.IsUnitValid(threat) and threat:GetBlip(army)
            if blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army) then return false end
        end
        local defended = false
        for _, guard in brain:GetUnitsAroundPoint(response, home, 32, 'Ally') do
            if M28UnitInfo.IsUnitValid(guard) and guard:GetAIBrain() == brain and guard:GetFractionComplete() == 1
                and guard ~= acu and not guard:IsUnitState('Attached') then
                defended = true
                break
            end
        end
        if not defended then return false end
        acu.NemesisSiteCheck = now + 6
        local site, bp = M28Engineer.NemesisFallbackSite(brain, acu, true)
        if not site then return false end
        brain.NemesisLastRebuild = window
        brain.NemesisFallback = {where=site, bp=bp, start=now, check=now+4, stop=now+110}
        M28Orders.IssueTrackedBuild(acu, site, bp, false, 'NemRefit', false)
        return true
    end

    local function restoreLine(brain, acu, now)
        local r = brain.NemesisFallback
        if not r then return startLine(brain, acu, now) end
        if now > r.stop or M28UnitInfo.GetUnitHealthPercent(acu) < 0.27
            or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive then
            brain.NemesisFallback = nil
            return false
        end
        -- The engineer takes care of its own site. Keep the commander
        -- fighting on the original line until the rear one is viable.
        if r.worker and now < r.start+60 then return false end
        if r.check and now < r.check then return not r.worker end
        local f = r.factory
        if not f and not r.cover then
            for _, candidate in brain:GetUnitsAroundPoint(landLine, r.where, 4, 'Ally') do
                if M28UnitInfo.IsUnitValid(candidate) and candidate:GetAIBrain() == brain then
                    f = candidate
                    r.factory = f
                    break
                end
            end
        end
        if f and (not M28UnitInfo.IsUnitValid(f) or f:GetAIBrain() ~= brain) then
            if not r.cover then
                brain.NemesisFallback = nil
                return false
            end
            -- Finish withdrawing, but don't stay to guard a destroyed line.
            r.factory = nil
            r.stop = math.min(r.stop, now + 10)
        end
        if not r.cover then
            if r.worker then
                if not f then
                    brain.NemesisFallback = nil
                    return false
                end
                if f:GetFractionComplete() < 0.7 or acu:IsUnitState('Building') then return false end
            elseif not f or f:GetFractionComplete() < 1 then
                -- A dodge can erase the construction queue. Resume the same
                -- foundation without demanding the initial reserves again.
                if now > r.start + 70 then
                    brain.NemesisFallback = nil
                    return false
                end
                if acu:IsUnitState('Building') or acu:IsUnitState('Repairing') then return acu:GetFocusUnit() == f end
                r.check = now + 2
                if f then
                    if acu:GetFocusUnit() ~= f then M28Orders.IssueTrackedRepair(acu, f, false, 'NemResume', false) end
                elseif now <= r.start + 27 then
                    M28Orders.IssueTrackedBuild(acu, r.where, r.bp, false, 'NemRefit', false)
                else
                    brain.NemesisFallback = nil
                    return false
                end
                return true
            end
            local bearing = M28Utilities.GetAngleFromAToB(M28Map.GetPlayerStartPosition(brain), r.where)
            local cover = M28Utilities.MoveInDirection(r.where, bearing, 12, true, true, false)
            if not cover or not M28Conditions.IsLocationInPlayableArea(cover)
                or NavUtils.GetLabel('Land', cover) ~= NavUtils.GetLabel('Land', r.where)
                or M28Conditions.IsTargetNearActiveNukeTarget(cover, brain.M28Team, 65) then
                brain.NemesisFallback = nil
                return false
            end
            r.cover = cover
            r.stop = math.min(r.stop, now + 70)
        end
        if not r.dangerCheck or r.dangerCheck <= now then
            r.dangerCheck = now + 3
            if M28Conditions.IsTargetNearActiveNukeTarget(r.cover, brain.M28Team, 65) then
                brain.NemesisFallback = nil
                return false
            end
        end
        if distance(acu:GetPosition(), r.cover) <= 5 then
            if not r.hold then r.hold = now + 30 end
            if now >= r.hold and not brain:GetUnitsAroundPoint(response, r.where, 55, 'Enemy')[1] then
                brain.NemesisFallback = nil
                return false
            end
        else
            if r.travel and now < r.travel then return true end
            r.travel = now + 2
            M28Orders.IssueTrackedMove(acu, r.cover, 3, false, 'NemBehind', false)
        end
        return true
    end

    -- After winning the island, leave exposed dock construction to spare
    -- engineers. Use the commander's build power on home production.
    local function canDelegateDock(brain, acu, now)
        return brain.NemesisSeaUntil and now < brain.NemesisSeaUntil
            and (M28Orders.bDontConsiderCombinedArmy or acu.M28Active)
            and not acu[M28UnitInfo.refbSpecialMicroActive]
            and brain:GetCurrentUnits(M28UnitInfo.refCategoryEngineer) >= 6
    end

    -- A cleared island needs a second air line before the first HQ upgrades.
    -- Use the commander's normal construction search near the reclaimed base.
    local function secondAir(brain, acu, now)
        if acu.NemesisHangar then
            if now >= acu.NemesisHangar + 48 or not acu:IsUnitState('Building') then return false end
            local target = acu:GetFocusUnit()
            return M28UnitInfo.IsUnitValid(target) and EntityCategoryContains(M28UnitInfo.refCategoryAirFactory, target.UnitId)
                and M28UnitInfo.GetUnitHealthPercent(acu) > 0.72
        end
        if not acu.BVStarted or now >= brain.NemesisSeaUntil or now < (acu.NemesisHangarCheck or 0)
            or acu:IsUnitState('Enhancing') or acu:IsUnitState('Attached') or acu:IsUnitState('Repairing')
            or acu:IsUnitState('Building') or M28UnitInfo.GetUnitHealthPercent(acu) < 0.8 then return false end
        acu.NemesisHangarCheck = now + 4
        if brain:GetCurrentUnits(M28UnitInfo.refCategoryAirFactory) ~= 1
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) < 2
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) < 6
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryEngineer) < 16
            or brain:GetEconomyStored('MASS') < 475 or brain:GetEconomyStored('ENERGY') < 1600 then return false end
        local pos = acu:GetPosition()
        local home = M28Map.GetPlayerStartPosition(brain)
        local label = NavUtils.GetLabel('Land', pos)
        if not label or label <= 0 or label ~= NavUtils.GetLabel('Land', home)
            or distance(pos, home) < 48 or M28Conditions.IsTargetNearActiveNukeTarget(pos, brain.M28Team, 65)
            or acu:IsUnitState('Capturing') or acu:IsUnitState('Reclaiming') then return false end
        for _, enemy in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryDangerousToLand, pos, 36, 'Enemy') do
            if seen(enemy, brain:GetArmyIndex()) then return false end
        end
        for _, f in brain:GetListOfUnits(M28UnitInfo.refCategoryAirFactory, false, false) do
            if M28UnitInfo.IsUnitValid(f) and (f:GetFractionComplete() < 1 or distance(f:GetPosition(), pos) < 44) then return false end
        end
        local category = M28UnitInfo.refCategoryAirFactory * categories.TECH1
        if not M28Factory.GetBlueprintThatCanBuildOfCategory(brain, category, acu) then return false end
        ACUBuildUnit(brain, acu, category, 5, 12, nil, nil, pos)
        local queue = acu[M28Orders.reftiLastOrders]
        local first = queue and queue[1]
        acu.NemesisHangar = now
        return first and first[M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueBuild
    end

    local function helpHome(brain, acu, now, home)
        if now < (acu.NemesisHarborCheck or 0) then return true end
        local best, rank
        for _, f in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryAirFactory + M28UnitInfo.refCategoryLandFactory, home, 45, 'Ally') do
            if M28UnitInfo.IsUnitValid(f) and f:GetAIBrain() == brain and not f:IsPaused() and f:GetFractionComplete() == 1 then
                local air = EntityCategoryContains(M28UnitInfo.refCategoryAirFactory, f.UnitId)
                local score = distance(f:GetPosition(), home) + (air and 0 or 50)
                if not rank or score < rank then best, rank = f, score end
            end
        end
        if best then
            acu.NemesisHarborCheck = now + 5
            M28Orders.IssueTrackedGuard(acu, best, false, 'NemHarbor', false)
        elseif distance(acu:GetPosition(), home) > 18 then
            acu.NemesisHarborCheck = now + 3
            M28Orders.IssueTrackedMove(acu, home, 2, false, 'NemHarbor', false)
        else
            return false
        end
        return true
    end

    local goToWater = MoveACUToNearbyWaterForFactory
    MoveACUToNearbyWaterForFactory = function(brain, acu, data, minValue)
        local now = GetGameTimeSeconds()
        if canDelegateDock(brain, acu, now) then
            local home = M28Map.GetPlayerStartPosition(brain)
            if M28Conditions.IsTargetNearActiveNukeTarget(home, brain.M28Team, 65) then return end
            if minValue then
                -- The opening planner requires a move first. Hand off to
                -- the factory on its next pass, even after reaching home.
                acu.NemesisRegroup = now + 85
                return M28Orders.IssueTrackedMove(acu, home, 2, false, 'NemHarbor', false)
            end
            if helpHome(brain, acu, now, home) then return end
        end
        return goToWater(brain, acu, data, minValue)
    end

    -- A high-mass opening can still be short of power. The parent's
    -- extractor search leaves the radius nil in this combination.
    local buildMex = ACUActionBuildMex
    ACUActionBuildMex = function(brain, acu, radius)
        if not radius and brain.NemesisAI and acu[refbDoingInitialBuildOrder]
            and brain[M28Economy.refiGrossEnergyBaseIncome] < 12 and brain[M28Economy.refiGrossMassBaseIncome] >= 6 then
            radius = 30
        end
        return buildMex(brain, acu, radius)
    end

    local earlyOrders = GetACUEarlyGameOrders
    GetACUEarlyGameOrders = function(brain, acu)
        -- Tracked builds are rejected while a dodge owns the commander.
        -- Retry on the next decision after the timed maneuver, leaving the
        -- combat order and the parent's expiry handling intact.
        if brain.NemesisAI and acu[refbDoingInitialBuildOrder] and acu[M28UnitInfo.refbSpecialMicroActive]
            and (acu[M28UnitInfo.refiGameTimeToResetMicroActive] or -1) >= GetGameTimeSeconds() then return end
        if acu.NemesisRegroup then
            local now = GetGameTimeSeconds()
            if now < acu.NemesisRegroup and canDelegateDock(brain, acu, now)
                and not acu:IsUnitState('Building') and not acu:IsUnitState('Enhancing')
                and not acu:IsUnitState('Repairing') and not acu:IsUnitState('Capturing') then
                local home = M28Map.GetPlayerStartPosition(brain)
                if not M28Conditions.IsTargetNearActiveNukeTarget(home, brain.M28Team, 65)
                    and helpHome(brain, acu, now, home) then return end
            end
            acu.NemesisRegroup = nil
        end
        return earlyOrders(brain, acu)
    end

    -- With one land opponent and a single working production line,
    -- cover a forward retreat route before the commander crosses midfield.
    local function coverApproach(brain, acu, now)
        if now < 125 or now >= 215 or brain.NemesisFallback or acu:IsUnitState('Enhancing') then return false end
        if acu.NemesisPostTime then
            return acu:IsUnitState('Building') and now < acu.NemesisPostTime + 44
                and M28UnitInfo.GetUnitHealthPercent(acu) > 0.88
        end
        -- On a contested island the first veterans can snowball a small lead.
        -- Cover the crossing before the ACUs meet, keeping a reserve for tanks.
        local veterans = acu.BVStarted
        if acu:IsUnitState('Building') or brain:GetEconomyStored('MASS') < (veterans and 190 or 240)
            or brain:GetEconomyStored('ENERGY') < 3000
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) ~= 1
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) < 4
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryEnergyStorage) > 0
            or M28UnitInfo.GetUnitHealthPercent(acu) < 0.95 then return false end
        local home, pos = M28Map.GetPlayerStartPosition(brain), acu:GetPosition()
        local d = distance(pos, home)
        if d < 49 or d > (veterans and 72 or 60) or not M28Factory.NemesisIslandOpponent(brain)
            or M28Conditions.IsTargetNearActiveNukeTarget(pos, brain.M28Team, 65)
            or brain:GetUnitsAroundPoint(battery, pos, 20, 'Ally')[1] then return false end
        local army = brain:GetArmyIndex()
        for _, enemy in brain:GetUnitsAroundPoint(categories.COMMAND, pos, 48, 'Enemy') do
            local blip = M28UnitInfo.IsUnitValid(enemy) and enemy:GetBlip(army)
            if blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army) then return false end
        end
        if not M28Factory.GetBlueprintThatCanBuildOfCategory(brain, battery, acu) then return false end
        acu.NemesisPostTime = now
        ACUBuildUnit(brain, acu, battery, 4, 9, nil, nil, pos)
        return true
    end

    -- A losing duel can oscillate between chase and withdrawal every tick.
    -- Stay behind the gun for one regroup, without disabling projectile dodges.
    local function breakDuel(brain, acu, now)
        if now < 140 or now > 520 or brain.NemesisFallback or acu:IsUnitState('Enhancing') then return false end
        if not acu.NemesisBreakUntil and M28UnitInfo.GetUnitHealthPercent(acu) > 0.55 then return false end
        local pos, home = acu:GetPosition(), M28Map.GetPlayerStartPosition(brain)
        local dist = distance(pos, home)
        if M28Conditions.IsTargetNearActiveNukeTarget(home, brain.M28Team, 65) then
            acu.NemesisBreakUntil = nil
            return false
        end
        if not acu.NemesisBreakUntil or acu.NemesisBreakUntil < now then
            acu.NemesisBreakUntil = nil
            if dist < 48 or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) < 1 then return false end
            local army = brain:GetArmyIndex()
            for _, enemy in brain:GetUnitsAroundPoint(categories.COMMAND, pos, 38, 'Enemy') do
                local blip = M28UnitInfo.IsUnitValid(enemy) and enemy:GetBlip(army)
                if blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army)
                    and enemy:GetHealth() > acu:GetHealth() + 1300 then
                    acu.NemesisBreakUntil = now + 95
                    break
                end
            end
        end
        if not acu.NemesisBreakUntil then return false end
        if dist < 32 then
            if now >= (acu.NemesisHelp or 0) then
                acu.NemesisHelp = now + 6
                for _, gun in brain:GetUnitsAroundPoint(battery, home, 70, 'Ally') do
                    if M28UnitInfo.IsUnitValid(gun) and gun:GetAIBrain() == brain and gun:GetFractionComplete() == 1 then
                        M28Orders.IssueTrackedGuard(acu, gun, false, 'NemHold', false)
                        return true
                    end
                end
                acu.NemesisBreakUntil = nil
                return false
            end
        elseif now >= (acu.NemesisBreakMove or 0) then
            acu.NemesisBreakMove = now + 1
            M28Orders.IssueTrackedMove(acu, home, 2, false, 'NemBack', false)
        end
        return true
    end

    -- A lone island rival can raid the expansion before a second factory
    -- opens. Walk with the first tanks, cover the resource cluster once,
    -- and give control back to the regular land commander.
    local function holdExpansion(brain, acu, now)
        if now < 90 or now >= 780 or brain.NemesisFallback or acu:IsUnitState('Enhancing')
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) == 0 then return false end
        local home = M28Map.GetPlayerStartPosition(brain)
        local pos = acu:GetPosition()
        local health = M28UnitInfo.GetUnitHealthPercent(acu)
        local d = distance(pos, home)
        if now > 125 and d >= 45 and health < 0.65 and not acu.NemesisWithdrawUntil then
            acu.NemesisWithdrawUntil = now + 85
        end
        if acu.NemesisWithdrawUntil then
            if d < 18 or now >= acu.NemesisWithdrawUntil or M28Conditions.IsTargetNearActiveNukeTarget(home, brain.M28Team, 65) then
                acu.NemesisWithdrawUntil = nil
            else
                if now >= (acu.NemesisNextMove or 0) then
                    acu.NemesisNextMove = now + 2
                    M28Orders.IssueTrackedMove(acu, home, 3, false, 'NemExit', false)
                end
                return true
            end
        end
        if now >= 225 or health <= 0.75 or acu.NemesisPostDone then return false end
        local point = brain.NemesisLane
        if not acu.NemesisMarch then
            if now >= 138 or acu:IsUnitState('Building') or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) < 3
                or brain:GetEconomyIncome('ENERGY') < 6 or d > 25 then return false end
            acu.NemesisMarch = true
        end
        if M28Conditions.IsTargetNearActiveNukeTarget(point, brain.M28Team, 65) then
            acu.NemesisPostDone = true
            return false
        end
        if acu:IsUnitState('Building') then return true end
        if distance(pos, point) > 10 then
            if now >= (acu.NemesisNextMove or 0) then
                acu.NemesisNextMove = now + 2
                M28Orders.IssueTrackedMove(acu, point, 3, false, 'NemPost', false)
            end
            return true
        end
        if not acu.NemesisPostGun and brain:GetEconomyStored('MASS') > 95 then
            acu.NemesisPostGun = true
            if not brain:GetUnitsAroundPoint(battery, point, 15, 'Ally')[1]
                and M28Factory.GetBlueprintThatCanBuildOfCategory(brain, battery, acu) then
                ACUBuildUnit(brain, acu, battery, 4, 7, nil, nil, point)
                return true
            end
        end
        if now < 180 then return true end
        acu.NemesisPostDone = true
        return false
    end

    -- Refill nearby mass points during the lull after a breakthrough.
    -- Stay within build range so the commander can still cover the factory.
    local function recoverIncome(brain, acu, now)
        if now >= 360 or now >= (brain.NemesisBreachUntil or 0) or brain.NemesisSeaUntil
            or brain.NemesisFallback or brain.NemesisLastLine or now < (acu.NemesisMexCheck or 0)
            or acu:IsUnitState('Building') or acu:IsUnitState('Repairing') or acu:IsUnitState('Enhancing')
            or acu:IsUnitState('Capturing') or acu:IsUnitState('Reclaiming') or acu:IsUnitState('Attached')
            or M28UnitInfo.GetUnitHealthPercent(acu) < 0.5 or brain:GetEconomyStored('MASS') < 180
            or brain:GetEconomyStored('ENERGY') < 2000 or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) >= 4
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) < 1 then return false end
        acu.NemesisMexCheck = now + 5
        local pos, home = acu:GetPosition(), M28Map.GetPlayerStartPosition(brain)
        if distance(pos, home) > 15 or M28Conditions.IsTargetNearActiveNukeTarget(pos, brain.M28Team, 65) then return false end
        local army = brain:GetArmyIndex()
        for _, u in brain:GetUnitsAroundPoint(categories.COMMAND + M28UnitInfo.refCategoryLandCombat
            + M28UnitInfo.refCategoryBomber + M28UnitInfo.refCategoryIndirect, home, 36, 'Enemy') do
            if seen(u, army) then return false end
        end
        local data, state = M28Map.GetLandOrWaterZoneData(pos, true, brain.M28Team)
        if not data or not state or not state[M28Map.subrefLZbCoreBase] then return false end
        local reach = math.min(10, (acu:GetBlueprint().Economy.MaxBuildDistance or 10) - 1)
        local bp, site = M28Engineer.GetBlueprintAndLocationToBuild(brain, acu, nil, M28UnitInfo.refCategoryT1Mex,
            reach, nil, nil, false, nil, nil, nil, data, state)
        if not bp or not site or distance(site, pos) > reach or distance(site, home) > 14
            or not brain:CanBuildStructureAt(bp, site) or not M28Conditions.IsLocationInPlayableArea(site)
            or M28Conditions.IsTargetNearActiveNukeTarget(site, brain.M28Team, 65) then return false end
        -- Unlike normal expansion, respect an engineer's existing reservation
        -- even when our commander could take the same site first.
        local p, z = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(site)
        if (p or 0) <= 0 or not z or not M28Engineer.CanBuildAtLocation(brain, bp, site, p, z, nil, false, true, false, false, true) then return false end
        M28Orders.IssueTrackedBuild(acu, site, bp, false, 'NemRecover', false)
        return (acu[M28Orders.refiOrderCount] or 0) > 0
    end

    -- The army takes over the front when advanced production is established.
    -- Keep this role through losses so a temporary loss of tech never sends
    -- the commander chasing the army that broke through.
    local equipment = import('/lua/enhancementcommon.lua')
    local function forwardHydro(brain, home, pos, limit)
        local node
        for _, u in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryHydro, home, 65, 'Ally') do
            if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain() == brain and u:GetFractionComplete() == 1 then
                local p = u:GetPosition()
                if distance(p, home) > 30 and distance(p, pos) < limit then node = p break end
            end
        end
        if not node or M28Conditions.IsTargetNearActiveNukeTarget(node, brain.M28Team, 65) then return end
        return node
    end

    -- Cover the exposed hydro with cheap dual-role guns while the land
    -- HQ upgrades. Stop adding guns when the approach clears.
    local seeker = M28UnitInfo.refCategoryStructureAA * categories.TECH1
    local arc = {0, 40, -40, 75, -75, 130}
    local function holdCrossing(brain, acu, now)
        if now < 150 or brain.NemesisSeaUntil or brain.NemesisFallback or acu.NemesisEngineering
            or acu:IsUnitState('Enhancing') or acu:IsUnitState('Attached') or acu:IsUnitState('Repairing') or acu:IsUnitState('Reclaiming')
            or M28UnitInfo.GetUnitHealthPercent(acu) < 0.68 or M28Overseer.bNoRushActive
            or M28Overseer.bPacifistModeActive or brain[M28Overseer.refbCloseToUnitCap] then return false end
        if acu:IsUnitState('Building') then
            local unit = acu:GetFocusUnit()
            return unit and EntityCategoryContains(seeker, unit.UnitId)
        end
        if now < (acu.NemesisPostWork or 0) then return true end
        if now < (acu.NemesisPostCheck or 0) then return false end
        acu.NemesisPostCheck = now + 2
        if brain:GetEconomyStored('MASS') < 30 or brain:GetEconomyStored('ENERGY') < 480
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) < 5
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) < 2 then return false end
        local home, pos = M28Map.GetPlayerStartPosition(brain), acu:GetPosition()
        local node = forwardHydro(brain, home, pos, 36)
        if not node then return false end
        local target
        local armyIndex = brain:GetArmyIndex()
        for _, enemy in brain:GetUnitsAroundPoint(response + categories.COMMAND, node, 62, 'Enemy') do
            if seen(enemy, armyIndex) then target = enemy:GetPosition() break end
        end
        if not target then return false end
        if distance(home, pos) > distance(home, node) + 4 and now > 230 then
            local back = M28Utilities.MoveInDirection(node, M28Utilities.GetAngleFromAToB(node, home), 9, true, true, false)
            if acu:CanPathTo(back) then
                M28Orders.IssueTrackedMove(acu, back, 2, false, 'NemStay', false)
                acu.NemesisPostWork = now + 4
                return true
            end
        end
        local count = 0
        for _, u in brain:GetUnitsAroundPoint(seeker, node, 24, 'Ally') do
            if M28UnitInfo.IsUnitValid(u) then count = count + 1 end
        end
        if count >= table.getn(arc) or not acu:CanBuild('uab2104') or not M28Factory.GetBlueprintThatCanBuildOfCategory(brain, seeker, acu) then return false end
        local angle = M28Utilities.GetAngleFromAToB(node, target)
        local aim = M28Utilities.MoveInDirection(node, angle + arc[count + 1], 11, true, true, false)
        if distance(aim, pos) > 22 or not NavUtils.CanPathTo('Land', pos, aim) then return false end
        ACUBuildUnit(brain, acu, seeker, 4, 8, nil, nil, aim)
        acu.NemesisPostWork = now + 2
        return true
    end

    -- A forward hydro can be the only power source between us and a rush.
    -- In a solo eradication game, fall back behind it to unlock engineering
    -- and cover the approach before the other armies arrive.
    local heavyPost = M28UnitInfo.refCategoryPD * categories.TECH2
    local postAngles = {180, 90, -90, 0}
    local function secureHydro(brain, acu, now, gunFirst)
        if not brain.NemesisCloseFront or now < 165 or now > 1000 or brain.NemesisSeaUntil or brain.NemesisFallback
            or brain[M28Overseer.refbCloseToUnitCap] or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive
            or not ScenarioInfo.Options or ScenarioInfo.Options.Victory ~= 'eradication'
            or acu:IsUnitState('Attached') or acu:IsUnitState('Reclaiming')
            or M28UnitInfo.GetUnitHealthPercent(acu) < 0.61 then return false end
        local team = M28Team.tTeamData[brain.M28Team]
        if not team or not team[M28Team.subreftoEnemyBrains] or table.getn(team[M28Team.subreftoEnemyBrains]) < 3 then return false end
        if acu:IsUnitState('Enhancing') then return now < (acu.NemesisBoostUntil or 0) end
        if acu:IsUnitState('Building') or acu:IsUnitState('Repairing') then
            local unit = acu:GetFocusUnit()
            return unit and acu.NemesisHydroFront and EntityCategoryContains(heavyPost + battery, unit.UnitId)
        end
        if now < (acu.NemesisTowerCheck or 0) then return now < (acu.NemesisTowerWork or 0) end
        acu.NemesisTowerCheck = now + 2
        if brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) < 5 or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) < (gunFirst and brain.NemesisPass and 1 or 2) then return false end
        local home, pos = M28Map.GetPlayerStartPosition(brain), acu:GetPosition()
        local node = forwardHydro(brain, home, pos, 55)
        if not node then return false end
        local armyIndex = brain:GetArmyIndex()
        local near = 999
        for _, enemy in brain:GetUnitsAroundPoint(response + categories.COMMAND, pos, 55, 'Enemy') do
            if seen(enemy, armyIndex) then
                local p = enemy:GetPosition()
                near = math.min(near, distance(pos, p))
                if distance(p, node) < distance(p, home) and distance(p, node) < 55 then acu.NemesisHydroFront = node end
            end
        end
        if not acu.NemesisHydroFront or distance(acu.NemesisHydroFront, node) > 2 then return false end
        local count = 0
        for _, u in brain:GetUnitsAroundPoint(heavyPost, node, 26, 'Ally') do
            if M28UnitInfo.IsUnitValid(u) then count = count + 1 end
        end
        if count >= table.getn(postAngles) then return false end
        local mass, energy = brain:GetEconomyStored('MASS'), brain:GetEconomyStored('ENERGY')
        local forward = M28Utilities.GetAngleFromAToB(home, node)
        if gunFirst and acu:HasEnhancement('HeatSink') then
            brain.NemesisGunReady = true
            return false
        end
        if not gunFirst and (acu:HasEnhancement('AdvancedEngineering') or acu:HasEnhancement('T3Engineering')) then
            if mass < 75 or energy < 750 then return false end
            local id = M28Factory.GetBlueprintThatCanBuildOfCategory(brain, heavyPost, acu)
            if not id or not acu:CanBuild(id) or M28UnitInfo.IsUnitRestricted(id, armyIndex) then return false end
            local aim = M28Utilities.MoveInDirection(node, forward + postAngles[count + 1], 9, true, true, false)
            if count == 0 and acu.UnitId == 'url0001' and id == 'urb2301'
                and brain.NemesisPersonality == 'nemesisai' and team[M28Team.subreftoEnemyBrains][4]
                and distance(node, home) > 42 and distance(pos, home) < distance(node, home) then
                local threats = 0
                for _, enemy in brain:GetUnitsAroundPoint(response + categories.COMMAND, home, 80, 'Enemy') do
                    if seen(enemy, armyIndex) then
                        threats = threats + 1
                        if threats >= 6 then break end
                    end
                end
                if threats >= 6 then
                    local inside = M28Utilities.MoveInDirection(node, forward + 180, 16, true, true, false)
                    if distance(pos, inside) <= 26 and NavUtils.CanPathTo('Land', pos, inside)
                        and not M28Conditions.IsTargetNearActiveNukeTarget(inside, brain.M28Team, 65) then
                        aim = inside
                    end
                end
            end
            if not NavUtils.CanPathTo('Land', pos, aim) then return false end
            ACUBuildUnit(brain, acu, heavyPost, 4, 9, nil, nil, aim)
        else
            -- Retreat to upgrade only after covering the approach. The
            -- Quantum Accelerator doubles the stock Aeon ACU fire rate.
            if gunFirst then
                if now > 425 or mass < 65 or energy < 1600 then return false end
            elseif now > 430 or mass < 90 or energy < 1700 then return false end
            local id = gunFirst and 'HeatSink' or 'AdvancedEngineering'
            local enhancements = acu:GetBlueprint().Enhancements
            local e = enhancements and enhancements[id]
            local restricted = equipment.GetRestricted()
            if not e or not e.Slot or (restricted and restricted[id])
                or (equipment.GetEnhancements(acu:GetEntityId()) or {})[e.Slot] ~= e.Prerequisite then return false end
            local covered = false
            if gunFirst and brain.NemesisPass and distance(pos,node) <= 23 and near > 23 and M28UnitInfo.GetUnitHealthPercent(acu) > 0.85 then
                for _, gun in brain:GetUnitsAroundPoint(categories.uab2104,pos,20,'Ally') do
                    if M28UnitInfo.IsUnitValid(gun) and gun:GetAIBrain() == brain and gun:GetFractionComplete()==1 then
                        covered=true
                        break
                    end
                end
            end
            if not covered and distance(pos, home) > 32 then
                local goal = M28Utilities.MoveInDirection(node, forward + 180, math.max(19, distance(home, node) - 29), true, true, false)
                if not acu:CanPathTo(goal) then return false end
                M28Orders.IssueTrackedMove(acu, goal, 2, false, 'NemPostBack', false)
            elseif (covered or near > 29) and M28UnitInfo.GetUnitHealthPercent(acu) > 0.76 and now > (acu.NemesisBoostRetry or 0) then
                M28Orders.IssueTrackedEnhancement(acu, id, false, 'NemPostUpgrade')
                acu.NemesisBoostUntil = now + 135
                acu.NemesisBoostRetry = now + 50
            else
                return false
            end
        end
        acu.NemesisTowerWork = now + 2
        return true
    end

    local industry = M28UnitInfo.refCategoryLandFactory + M28UnitInfo.refCategoryAirFactory
    local projects = industry + M28UnitInfo.refCategoryMex + M28UnitInfo.refCategoryPower
    local army = M28UnitInfo.refCategoryLandCombat + M28UnitInfo.refCategoryMobileNavalSurface
        + M28UnitInfo.refCategoryAirToGround - categories.COMMAND - categories.ENGINEER
    local function engineerRole(brain, acu, now)
        if acu.NemesisEngineering then return true end
        if now < (acu.NemesisRoleCheck or 240) or acu[refbDoingInitialBuildOrder] then return false end
        acu.NemesisRoleCheck = now + 8
        local tier = brain[M28Economy.refiOurHighestFactoryTechLevel] or 0
        if tier < 2 then return false end
        local team = M28Team.tTeamData[brain.M28Team]
        -- A distant tech report alone should not recall a healthy solo ACU
        -- across the map. The combat controller still owns all retreat checks.
        local opponents = team[M28Team.subreftoEnemyBrains]
        if tier == 2 and now < 900 and brain.NemesisCloseFront == false
            and opponents and opponents[1] and opponents[2]
            and not opponents[1].M28IsDefeated and not opponents[2].M28IsDefeated
            and LandDuel(brain,M28Team,M28Map,M28Overseer,true)
            and M28UnitInfo.GetUnitHealthPercent(acu) >= 0.8
            and M28Utilities.GetDistanceBetweenPositions(acu:GetPosition(),M28Map.GetPlayerStartPosition(brain)) > 85 then
            return false
        end
        if tier < 3 and (team[M28Team.subrefiHighestEnemyGroundTech] or 0) < 3 then
            -- Keep the regular duel commander available for the center fight
            -- through the T2 transition. Normal retreat and upgrade checks still run.
            if now < 1080 and LandDuel(brain, M28Team, M28Map, M28Overseer) then return false end
            if brain:GetCurrentUnits(army) < 12 or brain:GetCurrentUnits(industry * categories.TECH2) < 2
                or brain:GetCurrentUnits(M28UnitInfo.refCategoryT2Mex + M28UnitInfo.refCategoryT3Mex) < 4 then return false end
        end
        acu.NemesisEngineering = true
        releaseDuel(acu, acu.NemesisDuel, now)
        return true
    end

    -- A dodge can replace an enhancement without the native cancellation
    -- timestamp. Observe actual T3 work, then require two quiet seconds
    -- without it before backing off. Pauses and completion are not failures.
    local function holdCancelledTech3(acu, id)
        if not acu or acu.Dead then return false end
        local brain = acu:GetAIBrain()
        if not brain.NemesisAI or brain.Human or brain.M28Easy or brain.NemesisFallback
            or M28Map.bIsCampaignMap or not (M28Orders.bDontConsiderCombinedArmy or acu.M28Active)
            or not EntityCategoryContains(categories.COMMAND, acu.UnitId) then
            acu.NemesisT3Retry = nil
            return false
        end
        local now = GetGameTimeSeconds()
        local history = acu.NemesisT3Retry
        if history and history.owner ~= brain then history = nil acu.NemesisT3Retry = nil end
        if acu:HasEnhancement('T3Engineering') then acu.NemesisT3Retry = nil return false end
        local started = acu[M28UnitInfo.refsLastEnhancementStarted]
        local cancelled = acu[M28UnitInfo.refiTimeLastCanceledUpgrade]
        local active = acu:IsUnitState('Upgrading') or acu:IsUnitState('Enhancing')
        if active and started == 'T3Engineering' then
            history = history or {owner=brain}
            history.started, history.missing, history.stamp = true, nil, cancelled
            acu.NemesisT3Retry = history
        elseif history and history.started and not acu:IsPaused() then
            local orders = acu[M28Orders.reftiLastOrders]
            local first = orders and orders[1]
            -- A still-queued script can briefly lose its engine state.
            local replaced = not first or first[M28Orders.subrefiOrderType] ~= M28Orders.refiOrderEnhancement
                or first[M28Orders.subrefsOrderBlueprint] ~= 'T3Engineering'
            if replaced or not acu:GetCommandQueue()[1] or (cancelled and cancelled ~= history.stamp) then
                history.missing = history.missing or now
                if now - history.missing >= 2 then
                    local repeated = history.lastCancel and now - history.lastCancel < 300
                    history.retryUntil = now + (repeated and 120 or 60)
                    history.lastCancel, history.started, history.missing = now, false, nil
                end
            else history.missing = nil end
        elseif history then
            history.missing = nil
        end
        return id == 'T3Engineering' and history
            and (history.started or now < (history.retryUntil or 0)) or false
    end

    -- Check the actual slot. Installing a conflicting enhancement through
    -- the normal order helper would first dismantle the existing one.
    local function upgrade(brain, acu, now)
        if now < (acu.NemesisUpgradeCheck or 0) or M28UnitInfo.GetUnitHealthPercent(acu) < 0.8
            or now - (acu[refiTimeLastWantedToRun] or 0) < 10 then return false end
        acu.NemesisUpgradeCheck = now + 4
        local installed = equipment.GetEnhancements(acu:GetEntityId()) or {}
        local restricted = equipment.GetRestricted()
        local enhancements = acu:GetBlueprint().Enhancements
        if not enhancements then return false end
        local function ready(id)
            local e = enhancements[id]
            return e and e.Slot and not (restricted and restricted[id]) and installed[e.Slot] == e.Prerequisite
        end
        local advanced = acu:HasEnhancement('AdvancedEngineering') or acu:HasEnhancement('T3Engineering')
        local id
        if not advanced and ready('AdvancedEngineering') then id = 'AdvancedEngineering'
        elseif acu.UnitId == 'uel0001' and ready('LeftPod') then id = 'LeftPod'
        elseif acu.UnitId == 'uel0001' and ready('RightPod') then id = 'RightPod'
        elseif advanced and ready('T3Engineering') and not M28Orders.NemesisHoldTech3(acu,'T3Engineering')
            and not holdCancelledTech3(acu,'T3Engineering') then id = 'T3Engineering' end
        if not id or not M28Conditions.SafeToUpgradeUnit(acu) then return false end
        local e = enhancements[id]
        local rate = acu:GetBuildRate() / e.BuildTime
        local mass, power = e.BuildCostMass * rate, e.BuildCostEnergy * rate
        -- Income is per tick. Budget the actual drain and a short buffer
        -- without demanding the full upgrade cost in storage.
        if (brain[M28Economy.refiGrossMassBaseIncome] or 0) * 10 < mass * 1.5
            or (brain[M28Economy.refiGrossEnergyBaseIncome] or 0) * 10 < power * 1.35
            or brain:GetEconomyStored('MASS') < math.min(e.BuildCostMass, mass * 8)
            or brain:GetEconomyStored('ENERGY') < math.min(e.BuildCostEnergy, power * 12)
            or brain:GetEconomyStoredRatio('ENERGY') < 0.45 then return false end
        M28Orders.IssueTrackedEnhancement(acu, id, false, 'NemEngineering')
        return true
    end

    local function helpIndustry(brain, acu, now, home)
        if now < (acu.NemesisWorkCheck or 0) then return end
        acu.NemesisWorkCheck = now + 4
        local orders = acu[M28Orders.reftiLastOrders]
        local current = orders and orders[1] and orders[1][M28Orders.subrefoOrderUnitTarget]
        local pos = acu:GetPosition()
        local label = NavUtils.GetLabel('Land', pos)
        local needPower = brain:GetEconomyStoredRatio('ENERGY') < 0.5
        local needMass = brain:GetEconomyStoredRatio('MASS') < 0.25
        local best, score, repair
        for _, target in brain:GetUnitsAroundPoint(projects, home, 36, 'Ally') do
            if M28UnitInfo.IsUnitValid(target) and target:GetAIBrain() == brain and not target:IsPaused()
                and not target[M28Engineer.refbDontIncludeAsPartCompleteBuildingForConstruction] then
                local site = target:GetPosition()
                local unfinished = target:GetFractionComplete() < 1
                local upgrading = target:IsUnitState('Upgrading')
                local value
                if unfinished or upgrading then
                    if EntityCategoryContains(M28UnitInfo.refCategoryPower, target.UnitId) then
                        value = needPower and 150 or 65
                    elseif EntityCategoryContains(M28UnitInfo.refCategoryMex, target.UnitId) then
                        value = needMass and 130 or 85
                    else value = 80 end
                elseif target:IsUnitState('Building') and EntityCategoryContains(industry, target.UnitId)
                    and M28UnitInfo.IsUnitValid(target:GetFocusUnit()) then
                    value = 50 + 12 * M28UnitInfo.GetUnitTechLevel(target)
                end
                if value then
                    value = value - distance(pos,site) - 3 * table.getn(target:GetGuards() or {})
                    if target == current then value = value + 20 end
                    if (not score or value > score) and label and label > 0 and NavUtils.GetLabel('Land',site) == label
                        and not M28Conditions.IsTargetNearActiveNukeTarget(site,brain.M28Team,65) then
                        best, score, repair = target, value, unfinished
                    end
                end
            end
        end
        if best and best ~= current then
            if repair then M28Orders.IssueTrackedRepair(acu,best,false,'NemGrowth',false)
            else M28Orders.IssueTrackedGuard(acu,best,false,'NemIndustry',false) end
        elseif not best and distance(pos, home) > 15 then
            M28Orders.IssueTrackedMove(acu,home,6,false,'NemHome',false)
        end
    end

    -- This is the first strategic decision after the normal ACU controller
    -- updates its zone, overcharge, evasion, upgrade safety and support.
    local seekCover
    local tele = HaveTelesnipeAction
    HaveTelesnipeAction = function(acu, data, state, brain, team, plateau, zone)
        if not acu.NemesisEngineering or not brain.NemesisAI then
            return tele(acu, data, state, brain, team, plateau, zone)
        end
        if acu[M28UnitInfo.refbSpecialMicroActive] or acu:IsUnitState('Attached')
            or acu:IsUnitState('Upgrading') or acu:IsUnitState('Enhancing') then return true end
        local now = GetGameTimeSeconds()
        local home = M28Map.GetPlayerStartPosition(brain)
        if plateau == 0 or state[M28Map.subrefbDangerousEnemiesInThisLZ]
            or (state[M28Map.subrefTThreatEnemyCombatTotal] or 0) > 0
            or M28Conditions.IsTargetNearActiveNukeTarget(home,team,65)
            or not state[M28Map.subrefLZbCoreBase] then
            if DoesACUWantToReturnToCoreBase(plateau,zone,data,state,acu) then
                ConsiderIfACUNeedsEmergencySupport(plateau,zone,data,state,acu)
                if ConsiderRunningToNearestShield(acu,data,state,team,plateau,zone) then return true end
            end
            ReturnACUToCoreBase(acu,data,state,brain,team,plateau,zone)
            return true
        end
        if now < (acu.NemesisShellUntil or 0) and distance(acu:GetPosition(),home) <= 42 then
            seekCover(brain,acu,now)
            return true
        end
        if distance(acu:GetPosition(),home) > 42 then
            M28Orders.IssueTrackedMove(acu,home,5,false,'NemHome',false)
        elseif not upgrade(brain, acu, now) then
            helpIndustry(brain, acu, now, home)
        end
        return true
    end
    -- A long walk is not a reason to buy a gun. Preserve the native
    -- upgrade queue and economy checks, then fund these combat-only upgrades
    -- when the commander reaches the enemy base or a confirmed land fight.
    local distantGuns = {HeavyAntiMatterCannon=true, CrysalisBeam=true, HeatSink=true,
        FAF_CrysalisBeamAdvanced=true, CoolingUpgrade=true, RateOfFire=true}
    local gunCommanders = {uel0001=true, ual0001=true, url0001=true, xsl0001=true}
    local gunTargets = (M28UnitInfo.refCategoryLandCombat + M28UnitInfo.refCategoryIndirect
        + M28UnitInfo.refCategoryPD) * categories.LAND + categories.COMMAND
    local function deferDistantGun(acu, id, state)
        local brain = acu:GetAIBrain()
        if not distantGuns[id] or not gunCommanders[acu.UnitId]
            or not (M28Orders.bDontConsiderCombinedArmy or acu.M28Active)
            or not LandDuel(brain,M28Team,M28Map,M28Overseer,true)
            or (brain[M28Overseer.refiDistanceToNearestEnemyBase] or 0) < 600 then return false end
        local pos = acu:GetPosition()
        if not state then
            local _, here = M28Map.GetLandOrWaterZoneData(pos,true,brain.M28Team)
            state = here
        end
        local enemy = state and state[M28Map.reftClosestEnemyBase]
        if not enemy or distance(pos,enemy) <= 225 then return false end
        local army, mass = brain:GetArmyIndex(), 0
        for _, unit in brain:GetUnitsAroundPoint(gunTargets,pos,170,'Enemy') do
            if seen(unit,army) then
                local gap = distance(pos,unit:GetPosition())
                if gap <= 170 and EntityCategoryContains(categories.COMMAND,unit.UnitId) then return false end
                if gap <= 120 then
                    local economy = unit:GetBlueprint().Economy
                    mass = mass + (economy and economy.BuildCostMass or 0)
                    if mass >= 450 then return false end
                end
            end
        end
        return true
    end
    local wanted = GetACUUpgradeWanted
    GetACUUpgradeWanted = function(acu, ...)
        if acu.NemesisEngineering then return nil, false end
        local id,ignore=wanted(acu,unpack(arg))
        if id=='T3Engineering' and (M28Orders.NemesisHoldTech3(acu,id)
            or holdCancelledTech3(acu,id)) then return nil,false end
        if id and not ignore and deferDistantGun(acu,id,arg[3]) then return nil,false end
        return id,ignore
    end
    local snipe = IsTargetSuitableSnipeTarget
    IsTargetSuitableSnipeTarget = function(acu, ...)
        if acu.NemesisEngineering then return false, 10000 end
        return snipe(acu, unpack(arg))
    end

    GetACUOrder = function(brain, acu)
        -- Under sustained contact the opening controller may never get a
        -- quiet turn to release the commander. It can then request a second,
        -- conflicting withdrawal in the same decision as combat management.
        -- Only retire the original opening. Rebuilding a lost base can
        -- deliberately turn initial orders back on.
        if brain.NemesisAI and brain.NemesisCloseFront and not acu.NemesisOpeningReleased
            and not brain.Human and not brain.M28Easy and not M28Map.bIsCampaignMap
            and not M28Overseer.bNoRushActive and not M28Overseer.bPacifistModeActive
            and (M28Orders.bDontConsiderCombinedArmy or acu.M28Active)
            and EntityCategoryContains(categories.COMMAND, acu.UnitId) then
            if not acu[refbDoingInitialBuildOrder] then
                acu.NemesisOpeningReleased = true
            elseif GetGameTimeSeconds() >= (acu.NemesisOpeningReview or 270)
                and not acu[M28UnitInfo.refbSpecialMicroActive] and not acu:IsUnitState('Building')
                and not acu:IsUnitState('Repairing') and not acu:IsUnitState('Enhancing') then
                acu.NemesisOpeningReview = GetGameTimeSeconds() + 6
                if brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) >= 3
                    and brain:GetCurrentUnits(M28UnitInfo.refCategoryPower + M28UnitInfo.refCategoryHydro) >= 2
                    and brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) >= 1 then
                    acu[refbDoingInitialBuildOrder] = false
                    acu.NemesisOpeningReleased = true
                    brain.NemesisOpeningDone, brain.NemesisOpening = true, nil
                end
            end
        end
        if brain.NemesisAI and not brain.Human and not brain.M28Easy and not M28Map.bIsCampaignMap
            and (M28Orders.bDontConsiderCombinedArmy or acu.M28Active)
            and EntityCategoryContains(categories.COMMAND, acu.UnitId)
            and engineerRole(brain, acu, GetGameTimeSeconds()) then
            acu[refbUseACUAggressively] = false
            acu[refbACUAvailableToDoSnipeAttack] = false
            return order(brain, acu)
        end
        if brain.NemesisAI and not brain.Human and not brain.M28Easy
            and (brain.NemesisCloseFront or brain.NemesisLane or brain.NemesisPersonality == 'nemesisai')
            and (M28Orders.bDontConsiderCombinedArmy or acu.M28Active) and not acu[M28UnitInfo.refbSpecialMicroActive]
            and not acu:IsUnitState('Upgrading') and EntityCategoryContains(categories.COMMAND, acu.UnitId) then
            local now = GetGameTimeSeconds()
            if brain.NemesisPersonality == 'nemesisai' and (acu.NemesisDuel
                or (now >= 45 and now <= 900 and now >= (acu.NemesisDuelCheck or 0))) then
                if M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive or M28Map.bIsCampaignMap
                    or not ScenarioInfo.Options or ScenarioInfo.Options.Victory ~= 'demoralization' then
                    releaseDuel(acu, acu.NemesisDuel, now)
                else
                    acu.NemesisDuelCheck = now + 2
                    if finishDuel(brain, acu, now) then return end
                end
            end
            if brain.NemesisCloseFront and now < 720 and now >= (acu.NemesisWatchAfter or 80) then
                acu.NemesisWatchAfter = now + 2
                watchHome(brain, acu, now)
            end
            if not (brain.NemesisCloseFront or brain.NemesisLane) then return order(brain, acu) end
            if brain.NemesisSeaUntil and secondAir(brain, acu, now) then return end
            if brain.NemesisSeeker and now <= 690 and acu.UnitId == 'ual0001' then
                if not brain.NemesisPass and now >= 219 and secureHydro(brain, acu, now, true) then return end
                if not brain.NemesisPass and holdCrossing(brain, acu, now) then return end
            elseif secureHydro(brain, acu, now) then return end
            if brain.NemesisCloseFront and not acu.NemesisMarch and not brain.NemesisSeaUntil then
                if coverApproach(brain, acu, now) then return end
                if acu.NemesisPostTime and breakDuel(brain, acu, now) then return end
            end
            if brain.NemesisCloseFront and now < (acu.NemesisCrossfireUntil or 0)
                and now < (brain.NemesisBreachUntil or 0) and not brain.NemesisSeaUntil
                and counterattack(brain, acu, now) then return end
            if brain.NemesisLastLine and now < brain.NemesisLastLine.start + 64 and not brain.NemesisLastLine.done
                and lastLine(brain, acu, now, brain.NemesisLastLine) then return end
            if brain.NemesisReturnLine and rallyAfterBlast(brain, acu, now) then return end
            if brain.NemesisCloseFront and recoverIncome(brain, acu, now) then return end
            if brain.NemesisLane and holdExpansion(brain, acu, now) then return end
            if not brain.NemesisCloseFront then return order(brain, acu) end
            local team = M28Team.tTeamData[brain.M28Team]
            if (brain.NemesisFallback or brain.NemesisPullbackUntil) and restoreLine(brain, acu, now) then return end
            -- A wounded commander with no production can still cover its
            -- extractors. Don't pursue surviving escorts into the next base.
            if brain.NemesisPullbackUntil and now < brain.NemesisPullbackUntil
                and M28UnitInfo.GetUnitHealthPercent(acu) < 0.65
                and not acu:IsUnitState('Building') and brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) == 0 then
                local home = M28Map.GetPlayerStartPosition(brain)
                local d = distance(acu:GetPosition(), home)
                if d > 12 and d < 85 and brain:GetCurrentUnits(M28UnitInfo.refCategoryMex) >= 1
                    and not brain:GetUnitsAroundPoint(categories.COMMAND, home, 40, 'Enemy')[1] then
                    M28Orders.IssueTrackedMove(acu, home, 3, false, 'NemRegroup', false)
                    return
                end
            end
            if now >= 32 and now < 360 and team and table.getn(team[M28Team.subreftoEnemyBrains]) >= 3
                and brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) > 0 and defend(brain, acu, now) then return end
        end
        return order(brain, acu)
    end

    -- Follow the local path segment. A stopped navigator still remembers
    -- its last waypoint, especially while the commander is enhancing.
    local LandOwner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    local moveCommand = 2  -- FA CommandType.Move, distinct from the AI's tracked move
    local function heading(acu, pos)
        local nav = acu:GetNavigator()
        local x,z
        if nav and nav:GetStatus() == 2 then
            local point = nav:GetCurrentTargetPos()
            x,z = point[1]-pos[1], point[3]-pos[3]
        else
            -- The first beat of a move can precede navigator activation.
            local order = acu:GetCommandQueue()[1]
            if not order or order.commandType ~= moveCommand or order.targetId then return end
            x,z = order.x-pos[1], order.z-pos[3]
        end
        local length = math.sqrt(x*x + z*z)
        if length >= 1 then return x/length, z/length, length end
    end

    local function openSpace(brain, from, x, z, label)
        local point = {x, 0, z}
        if not M28Conditions.IsLocationInPlayableArea(point) then return end
        point[2] = GetTerrainHeight(x,z)
        if point[2] < GetSurfaceHeight(x,z) or NavUtils.GetLabel('Land',point) ~= label
            or NavUtils.GetLabel('Land',{(x+from[1])/2, 0, (z+from[3])/2}) ~= label
            or brain:GetUnitsAroundPoint(categories.STRUCTURE,point,1.6,'Ally')[1]
            or M28Conditions.IsTargetNearActiveNukeTarget(point,brain.M28Team,65) then return end
        local _, state = M28Map.GetLandOrWaterZoneData(point,true,brain.M28Team)
        local enemy = state and state[M28Map.reftoNearestDFEnemies]
        if enemy and M28Conditions.CloseToEnemyUnit(point,enemy,2,brain.M28Team,true)
            and not M28Conditions.CloseToEnemyUnit(from,enemy,2,brain.M28Team,true) then return end
        return point
    end

    local function beside(brain, from, x, z, dx, dz, lateral)
        local label = NavUtils.GetLabel('Land',from)
        if not label or label <= 0 then return end
        local side = lateral < 0 and -3.3 or 3.3
        local point = openSpace(brain,from,x-dz*side,z+dx*side,label)
        if point then return point end
        if math.abs(lateral) < 1.2 then
            return openSpace(brain,from,x+dz*side,z-dx*side,label)
        end
    end

    local function available(unit, brain)
        return M28UnitInfo.IsUnitValid(unit) and unit:GetAIBrain() == brain
            and (M28Orders.bDontConsiderCombinedArmy or unit.M28Active)
            and not unit[M28UnitInfo.refbSpecialMicroActive] and not unit[M28UnitInfo.refbUnitStuckAlternating]
            and not unit:IsUnitState('Attached') and unit:GetFractionComplete() >= 1
    end

    -- A shot can arrive just as attack-move brakes a withdrawal. The
    -- default dodge then follows the new attack heading, sometimes into
    -- the shell. Preserve the dodge distance and use the retreat side.
    function M28Orders.NemesisDodgeSide(acu, dodge)
        local brain = acu:GetAIBrain()
        if not brain.NemesisAI or not brain.NemesisCloseFront or brain.Human or brain.M28Easy
            or not (M28Orders.bDontConsiderCombinedArmy or acu.M28Active)
            or not EntityCategoryContains(categories.COMMAND, acu.UnitId)
            or not LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer) then return end
        local pos, home, goal = acu:GetPosition(), M28Map.GetPlayerStartPosition(brain), acu.NemesisKiteDodgePoint
        if not goal or acu:IsUnitState('Attached') or acu:IsUnitState('Enhancing') or acu:IsUnitState('Building') then return end
        local hx,hz = home[1]-pos[1],home[3]-pos[3]
        local dx,dz = dodge[1]-pos[1],dodge[3]-pos[3]
        local rx,rz = goal[1]-pos[1],goal[3]-pos[3]
        local base,step,back = math.sqrt(hx*hx+hz*hz), math.sqrt(dx*dx+dz*dz), math.sqrt(rx*rx+rz*rz)
        if base < 14 or base > 58 or step < 1.5 or step > 6 or back < 2
            or dx*hx+dz*hz > -0.4*step*base or rx*hx+rz*hz <= 0 then return end
        local vx,_,vz = acu:GetVelocity()
        -- Avoid reversing at speed. The original sidestep is quicker.
        if vx*vx+vz*vz > 0.0064 then return end
        local label = NavUtils.GetLabel('Land',pos)
        if not label or label <= 0 then return end
        local x,z = hx/base+rx/back,hz/base+rz/back
        local scale = step/math.sqrt(x*x+z*z)
        local point = openSpace(brain,pos,pos[1]+x*scale,pos[3]+z*scale,label)
        if point and not brain:GetUnitsAroundPoint(categories.FACTORY,point,6,'Ally')[1]
            and acu:CanPathTo(point) then return point end
    end

    -- An attack-move will brake as soon as the gun is in range. In a
    -- close defence keep crossing the line of fire instead of stopping
    -- on the impact point. Keep the original attack if neither side fits.
    function M28Orders.NemesisStrafe(acu, target)
        local brain = acu:GetAIBrain()
        if not brain.NemesisAI or not brain.NemesisCloseFront or not available(acu,brain)
            or not acu:IsUnitState('Moving') or acu:IsUnitState('Building') or acu:IsUnitState('Enhancing')
            or not LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer) then return end
        local now = GetGameTimeSeconds()
        if now < (acu.NemesisStrafeAfter or 0) then return end
        local pos = acu:GetPosition()
        local home = M28Map.GetPlayerStartPosition(brain)
        local range = acu[M28UnitInfo.refiDFRange] or 0
        local dist = M28Utilities.GetDistanceBetweenPositions(pos, target)
        if dist < math.max(10,range - 3) or dist > range or M28Utilities.GetDistanceBetweenPositions(pos,home) > 55 then return end
        local label = NavUtils.GetLabel('Land',pos)
        if not label or label <= 0 then return end
        local dx,dz = (target[1]-pos[1])/dist, (target[3]-pos[3])/dist
        local vx,_,vz = acu:GetVelocity()
        local lateral = dx*vz-dz*vx
        if math.abs(lateral) < 0.04 then lateral = dx*(home[3]-pos[3])-dz*(home[1]-pos[1]) end
        local side = lateral >= 0 and 1 or -1
        for pass=1,2 do
            local dest = openSpace(brain,pos,pos[1]-side*dz*5,pos[3]+side*dx*5,label)
            if dest and not brain:GetUnitsAroundPoint(categories.FACTORY,dest,6,'Ally')[1] then
                acu.NemesisStrafeAfter = now + 8
                return dest
            end
            side = -side
        end
    end

    -- The ordinary AA follow order targets the ACU's centre. Reserve
    -- that space for the ACU, even during a stop or a direction reversal.
    function M28Orders.NemesisEscortPoint(unit, pos)
        local acu = unit[M28Land.refoAssignedUnitToGuard]
        if not acu or not EntityCategoryContains(M28UnitInfo.refCategoryMAA, unit.UnitId) then return end
        local brain = unit:GetAIBrain()
        if not brain.NemesisAI or not available(unit,brain) or not available(acu,brain)
            or not EntityCategoryContains(categories.COMMAND,acu.UnitId)
            or not LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer) then return end
        local q = unit:GetPosition()
        local x,z = q[1]-pos[1], q[3]-pos[3]
        local d2 = x*x+z*z
        -- Keep the fast intercept until the guard is close enough to
        -- obstruct the next few seconds of commander movement.
        if d2 > 81 then return end
        local dx,dz = heading(acu,pos)
        if not dx then
            -- Do not wake a settled guard each time its follow order refreshes.
            if d2 >= 8 and d2 <= 16 and unit:IsIdleState() then return false end
            -- Keep a short stand-off while parked, on the side we came from.
            local distance = math.sqrt(d2)
            if distance < 0.1 then return end
            dx,dz = z/distance,-x/distance
        end
        local front = x*dx + z*dz
        local side = z*dx - x*dz
        -- Step across first when the ACU turns towards us. A diagonal
        -- move straight back to its shoulder can still block its path.
        local lead = math.min(4.5,math.max(0,front))
        local point = beside(brain,q,pos[1]+lead*dx,pos[3]+lead*dz,dx,dz,side)
        if point then return point, (front > 0 and math.abs(side) < 2) and 0.8 or 2.5 end
    end

    -- A lone routine AA transfer may take a short detour. Check both
    -- tracked and actual orders so that an intervening command wins.
    local function canYield(unit,dx,dz,lateral)
        local tracked = unit[M28Orders.reftiLastOrders]
        local order = tracked and tracked[1]
        if order and order.NemesisTransfer and not tracked[2] then
            local queue = unit:GetCommandQueue()
            local cmd = queue[1]
            local dest = order[M28Orders.subreftOrderPosition]
            if cmd and not queue[2] and cmd.commandType == moveCommand and not cmd.targetId
                and math.abs(cmd.x-dest[1])+math.abs(cmd.z-dest[3]) < 0.2 then
                local vx,_,vz = unit:GetVelocity()
                -- Velocity is per tick. Leave a unit alone if it is
                -- already pulling ahead or will clear the lane in 0.7 s.
                if vx*dx+vz*dz < 0.08 and math.abs(lateral + 7*(vz*dx-vx*dz)) < 1.8 then
                    return true,dest
                end
            end
        end
        return unit:IsIdleState() and not unit:GetCommandQueue()[1]
    end

    -- Move at most one blocker per decision. Preserve its destination,
    -- leaving queued orders, builders and fighting units alone.
    local blockers = (M28UnitInfo.refCategoryMAA + M28UnitInfo.refCategoryMobileDFLand)
        - categories.COMMAND - categories.SUBCOMMANDER - categories.EXPERIMENTAL
        - categories.ENGINEER - M28UnitInfo.refCategoryMobileBomb
    function NemesisClearPath(brain, acu)
        local now = GetGameTimeSeconds()
        if not brain.NemesisAI or not available(acu,brain) or now < (acu.NemesisLaneCheck or 0)
            or not EntityCategoryContains(categories.COMMAND,acu.UnitId) or acu:IsUnitState('Building')
            or acu:IsUnitState('Enhancing') then return end
        local pos = acu:GetPosition()
        local dx,dz,length = heading(acu,pos)
        if not dx or not LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer) then return end
        acu.NemesisLaneCheck = now + 0.8
        local nearest = math.min(length + 0.8, 5.8)
        local blocker, from, side, resume
        for _,u in brain:GetUnitsAroundPoint(blockers,pos,6,'Ally') do
            if not u[M28Land.refoAssignedUnitToGuard] and not u[M28Land.refiRaidingTargetZone]
                and available(u,brain) and now >= (u.NemesisYieldUntil or 0)
                and now - (u[M28UnitInfo.refiLastWeaponEvent] or -100) > 4
                and now - (u[M28UnitInfo.refiTimeLastTriedRetreating] or -100) > 8 then
                local q = u:GetPosition()
                local x,z = q[1]-pos[1], q[3]-pos[3]
                local front,lateral = x*dx + z*dz, z*dx - x*dz
                if front > 0 and front < nearest and math.abs(lateral) < 1.6 then
                    local ok,dest = canYield(u,dx,dz,lateral)
                    if ok then nearest,blocker,from,side,resume = front,u,q,lateral,dest end
                end
            end
        end
        if blocker then
            local point = beside(brain,from,pos[1]+nearest*dx,pos[3]+nearest*dz,dx,dz,side)
            if point then
                blocker.NemesisYieldUntil = now + 4
                M28Orders.IssueTrackedMove(blocker,point,0.5,false,'NemYield',false)
                if resume then M28Orders.IssueTrackedMove(blocker,resume,0.1,true,'NemResume',false) end
            end
        end
    end

    -- Track only strategic missiles the team has already detected. The
    -- long-lived strike history also contains intercepted launches, so it
    -- cannot tell us when a commander can safely go back to work.
    local function activeStrikes(acu, now)
        local plan = acu.NemesisEvacuation
        if not plan then return end
        for i = table.getn(plan.strikes), 1, -1 do
            local s = plan.strikes[i]
            if now >= s.expires or s.missile:BeenDestroyed() then
                table.remove(plan.strikes, i)
                plan.destination, plan.review = nil, nil
            end
        end
        if plan.strikes[1] then return plan end
        acu.NemesisEvacuation = nil
    end

    local function clearance(point, strikes)
        local least, nearest
        for _, s in strikes do
            local margin = distance(point,s.target) - s.radius
            if not least or margin < least then least, nearest = margin, s end
        end
        return least, nearest
    end

    -- Probe outward from the commander, never from ground zero. A full
    -- escape waypoint may be off the map or blocked by structures. Take a
    -- short reachable step on that bearing rather than crossing the impact.
    local escapeTurns = {0,30,-30,60,-60,90,-90}
    local function escapeRoute(acu, brain, pos, plan, nearest)
        local angle = M28Utilities.GetAngleFromAToB(nearest.target,pos)
        local start = distance(nearest.target,pos)
        local radius = math.max(start+6,nearest.radius+10)
        local edge, best
        for _, turn in escapeTurns do
            -- Intersect the ray from the ACU with the safe circle.
            local projection = start * math.cos(turn*math.pi/180)
            local leg = math.sqrt(radius*radius-start*start+projection*projection)-projection
            local p = M28Utilities.MoveInDirection(pos,angle+turn,leg,true,true,true)
            local margin = clearance(p,plan.strikes)
            if M28Conditions.IsLocationInPlayableArea(p) then
                if margin >= 5 then
                    if not brain:GetUnitsAroundPoint(categories.STRUCTURE,p,2,'Ally')[1]
                        and acu:CanPathTo(p) then return p end
                    if leg > 9 then
                        local step = M28Utilities.MoveInDirection(pos,angle+turn,9,true,true,true)
                        if clearance(step,plan.strikes) > start-nearest.radius+0.2
                            and not brain:GetUnitsAroundPoint(categories.STRUCTURE,step,2,'Ally')[1]
                            and acu:CanPathTo(step) then return step end
                    end
                elseif margin > (best or start-nearest.radius+1) and distance(pos,p) >= 4
                    and not brain:GetUnitsAroundPoint(categories.STRUCTURE,p,2,'Ally')[1]
                    and acu:CanPathTo(p) then
                    edge, best = p, margin
                end
            end
        end
        return edge
    end

    local function evacuating(brain, acu, now)
        if not M28UnitInfo.IsUnitValid(acu) or acu:GetAIBrain() ~= brain
            or not (M28Orders.bDontConsiderCombinedArmy or acu.M28Active)
            or not LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer) then
            acu.NemesisEvacuation = nil
            return
        end
        local plan = activeStrikes(acu,now)
        if not plan or acu:IsUnitState('Attached') then return end
        local pos = acu:GetPosition()
        local margin, nearest = clearance(pos,plan.strikes)
        if margin > 15 then
            -- An engineer may already be outside the danger zone while
            -- its work site is still inside it. Suppress the home recall
            -- and cancel only an actual move back into a live strike.
            if not acu.NemesisEngineering or clearance(M28Map.GetPlayerStartPosition(brain),plan.strikes) > 5 then return end
            if not acu[M28UnitInfo.refbSpecialMicroActive] and acu:IsUnitState('Moving') then
                local cmd = acu:GetCommandQueue()[1]
                if cmd and cmd.commandType == moveCommand and cmd.x and cmd.z
                    and clearance({cmd.x,0,cmd.z},plan.strikes) <= 5 then
                    M28Orders.IssueTrackedClearCommands(acu)
                end
            end
            return true
        end
        -- Keep the stock dodge, including tactical missiles. Also leave an
        -- existing outward move alone once temporary micro has elapsed.
        if acu[M28UnitInfo.refbSpecialMicroActive] then return true end
        local cmd = acu:GetCommandQueue()[1]
        if cmd and cmd.commandType == moveCommand and cmd.x and cmd.z then
            local goal = {cmd.x,0,cmd.z}
            local dx,dz = pos[1]-nearest.target[1],pos[3]-nearest.target[3]
            if clearance(goal,plan.strikes) >= 5 and dx*(cmd.x-pos[1])+dz*(cmd.z-pos[3]) >= 0
                and acu:IsUnitState('Moving') then return true end
        end
        if margin >= 5 and not cmd then return true end
        if now < (plan.review or 0) then return true end
        plan.review = now + 2
        plan.destination = escapeRoute(acu,brain,pos,plan,nearest)
        if plan.destination then
            M28Orders.IssueTrackedMove(acu,plan.destination,2,false,'NemEvacuate',false)
            return true
        end
    end

    function NemesisEvacuate(brain, missile, point, radius)
        if not brain.NemesisAI or brain.Human or brain.M28Easy or not missile or missile:BeenDestroyed()
            or not point or not radius or radius <= 0
            or not LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer) then return end
        local now = GetGameTimeSeconds()
        for _, acu in brain:GetListOfUnits(categories.COMMAND,false,true) do
            if M28UnitInfo.IsUnitValid(acu) and (M28Orders.bDontConsiderCombinedArmy or acu.M28Active) then
                local plan = activeStrikes(acu,now) or {strikes={}}
                local known
                for _, s in plan.strikes do
                    if s.missile == missile then known = true break end
                end
                if not known then
                    table.insert(plan.strikes,{missile=missile, target={point[1],point[2],point[3]},
                        radius=radius, expires=now+120})
                    plan.destination, plan.review = nil, nil
                    acu.NemesisEvacuation = plan
                    evacuating(brain,acu,now)
                end
            end
        end
    end

    -- Only repair a clamped radial order which would strand the ACU on
    -- the map boundary inside a confirmed blast. Keep normal dodges intact.
    function M28Orders.NemesisEdgeExit(acu,point)
        local plan = activeStrikes(acu,GetGameTimeSeconds())
        if not plan or not plan.destination then return end
        local edge = M28Map.rMapPlayableArea
        if math.min(point[1]-edge[1],point[3]-edge[2],edge[3]-point[1],edge[4]-point[3]) < 2
            and clearance(point,plan.strikes) < 0 then return plan.destination end
    end

    -- A factory's centre may be several units from its nearest wall.
    local function clearPad(brain, point)
        for _, unit in brain:GetUnitsAroundPoint(categories.STRUCTURE,point,10,'Ally') do
            if M28UnitInfo.IsUnitValid(unit) then
                local p,bp = unit:GetPosition(),unit:GetBlueprint()
                local physics = bp.Physics or {}
                if math.abs(point[1]-p[1]) < (physics.SkirtSizeX or bp.SizeX or 2)*0.5+1
                    and math.abs(point[3]-p[3]) < (physics.SkirtSizeZ or bp.SizeZ or 2)*0.5+1 then return false end
            end
        end
        return true
    end

    -- Distant batteries need not count as local combat threats. Once the
    -- normal evasion and retreat checks have run, keep an engineer ACU
    -- working under cover rather than beginning an exposed enhancement.
    local coverTurns = {0,45,-45,90,-90,180}
    seekCover = function(brain,acu,now)
        if not available(acu,brain) or not LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer)
            or acu:IsUnitState('Building') or acu:IsUnitState('Repairing') or acu:IsUnitState('Reclaiming')
            or acu:IsUnitState('Moving') or acu:IsUnitState('Enhancing') or acu:IsUnitState('Upgrading')
            or now < (acu.NemesisCoverReview or 0) then return end
        acu.NemesisCoverReview = now + 2
        if M28Logic.IsTargetUnderShield(brain,acu,300,false,false,false,false,false) then return end
        local pos = acu:GetPosition()
        local label = NavUtils.GetLabel('Land',pos)
        if not label or label <= 0 then return end
        local nearest, centre, reach
        for _, shield in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryFixedShield,pos,36,'Ally') do
            if M28UnitInfo.IsUnitValid(shield) and shield:GetFractionComplete() == 1
                and shield.MyShield and shield.MyShield.GetHealth and M28UnitInfo.GetCurrentAndMaximumShield(shield) >= 500 then
                local site = shield:GetPosition()
                local defense = shield:GetBlueprint().Defense
                local radius = defense and defense.Shield and (defense.Shield.ShieldSize or 0)*0.4-2
                local gap = distance(pos,site)
                if radius and radius >= 4 and (not nearest or gap-radius < nearest)
                    and NavUtils.GetLabel('Land',site) == label then
                    nearest, centre, reach = gap-radius,site,radius
                end
            end
        end
        if not centre then return end
        local bearing = M28Utilities.GetAngleFromAToB(centre,pos)
        for _, turn in coverTurns do
            local site = M28Utilities.MoveInDirection(centre,bearing+turn,reach,true,true,true)
            if distance(site,acu.NemesisShellPoint or pos) > (acu.NemesisShellRadius or 5)+2
                and (not acu.NemesisEvacuation or clearance(site,acu.NemesisEvacuation.strikes) >= 5) then
                local dest = openSpace(brain,pos,site[1],site[3],label)
                if dest and clearPad(brain,dest) and acu:CanPathTo(dest) then
                    M28Orders.IssueTrackedMove(acu,dest,2,false,'NemCover',false)
                    return
                end
            end
        end
    end

    -- The hydro crew is already crossing. Cover the approach before
    -- contact instead of waiting for a sighting and then walking there.
    -- IssueBuildMobile alone parks the ACU at the near edge of its
    -- build radius. Walk past the pad first, screening the foundation.
    local function screenGun(brain,acu,spot,goal,queue,tag,shared)
        local radius=(acu:GetBlueprint().Economy.MaxBuildDistance or 10)-1
        local length=distance(spot,goal)
        local function ahead(p)
            return p and distance(p,spot)<=radius and distance(p,goal)+3<length
        end
        local pos=acu:GetPosition()
        if ahead(queue and shared or pos) then
            M28Orders.IssueTrackedBuild(acu,spot,'uab2104',queue,tag,false)
            return queue and shared or pos
        end
        local angle=M28Utilities.GetAngleFromAToB(spot,goal)
        for _,offset in {0,32,-32} do
            local pad=shared and offset==0 and shared or M28Utilities.MoveInDirection(spot,angle+offset,math.min(7,radius),true,true,false)
            if ahead(pad) and M28Conditions.IsLocationInPlayableArea(pad)
                and not M28Conditions.IsTargetNearActiveNukeTarget(pad,brain.M28Team,65)
                and NavUtils.CanPathTo('Land',pos,pad) and acu:CanPathTo(pad)
                and not brain:GetUnitsAroundPoint(categories.STRUCTURE,pad,2.4,'Ally')[1] then
                M28Orders.IssueTrackedMoveAndBuild(acu,spot,'uab2104',pad,1,queue,tag,false)
                return pad
            end
        end
    end

    local function coverPass(brain, acu, now)
        if not brain.NemesisCloseFront or not brain.NemesisAI or brain.Human or brain.M28Easy
            or acu.UnitId ~= 'ual0001' or now < 103 or now >= 228 or acu.NemesisEvacuation or acu.NemesisEngineering
            or brain.NemesisFallback or brain.NemesisSeaUntil or M28Map.bIsCampaignMap
            or not ScenarioInfo.Options or ScenarioInfo.Options.Victory ~= 'eradication'
            or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive or brain[M28Overseer.refbCloseToUnitCap]
            or acu[M28UnitInfo.refbSpecialMicroActive] or not (M28Orders.bDontConsiderCombinedArmy or acu.M28Active)
            or acu:IsPaused() or acu:IsUnitState('Attached') or acu:IsUnitState('Enhancing')
            or M28UnitInfo.GetUnitHealthPercent(acu) < 0.77 then return end
        local line = brain.NemesisPass
        if line then
            if M28Conditions.IsTargetNearActiveNukeTarget(line.node,brain.M28Team,65) then return end
            local orders = acu[M28Orders.reftiLastOrders]
            local last = orders and orders[acu[M28Orders.refiOrderCount]]
            return last and last.NemesisPass and not acu:IsIdleState() and now < line.stop
        end
        if now >= 132 or now < (acu.NemesisPassCheck or 0) or acu:IsUnitState('Building') then return end
        acu.NemesisPassCheck = now + 2
        local enemies = M28Team.tTeamData[brain.M28Team][M28Team.subreftoEnemyBrains]
        if not enemies or table.getn(enemies)<3 or not M28Factory.NemesisDualRole('uab2104')
            or not acu:CanBuild('uab2104') or M28UnitInfo.IsUnitRestricted('uab2104',brain:GetArmyIndex())
            or brain:GetEconomyStored('MASS') < 100 or brain:GetEconomyStored('ENERGY') < 550
            or LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer) ~= brain then return end
        local step, site = M28Engineer.NemesisOpeningStep(brain)
        if step ~= M28Engineer.refActionBuildHydro or not M28UnitInfo.IsUnitValid(site) or site:GetAIBrain() ~= brain then return end
        local first = acu[M28Orders.reftiLastOrders] and acu[M28Orders.reftiLastOrders][1]
        if not acu:IsIdleState() and not (first and first.NemesisOpeningAssist) then return end
        local home,node = M28Map.GetPlayerStartPosition(brain),site:GetPosition()
        local _,state = M28Map.GetLandOrWaterZoneData(node,true,brain.M28Team)
        local enemy = state and state[M28Map.reftClosestEnemyBase]
        if not enemy or distance(node,home)<30 or distance(node,home)>65 or distance(node,enemy)+15>distance(home,enemy)
            or M28Conditions.IsTargetNearActiveNukeTarget(node,brain.M28Team,65) then return end
        local angle = M28Utilities.GetAngleFromAToB(node,enemy)
        local pad = M28Utilities.MoveInDirection(node,angle,14,true,true,false)
        local lateral = angle+90
        local standing=M28Utilities.MoveInDirection(pad,angle,6,true,true,false)
        local count = 0
        for _,side in {-1,1,-0.55,0.55} do
            local row=pad
            if math.abs(side)<1 then row=M28Utilities.MoveInDirection(pad,angle,11,true,true,false) end
            local p = M28Utilities.MoveInDirection(row,lateral,5*side,true,true,false)
            local x,z = math.floor(p[1])+0.5,math.floor(p[3])+0.5
            local spot = M28Engineer.GetBestBuildLocationForTarget(acu,'uab2104',{x,GetTerrainHeight(x,z),z},{},3,false,true,true)
            if spot and brain:CanBuildStructureAt('uab2104',spot) and M28Conditions.IsLocationInPlayableArea(spot)
                and M28Engineer.NemesisFiringLane(brain,spot,enemy)
                and NavUtils.CanPathTo('Land',acu:GetPosition(),spot) and not M28Engineer.NemesisBuilderExposed(brain,spot,39,20,3) then
                local lead=screenGun(brain,acu,spot,enemy,count>0,'NemPass',standing)
                local orders = acu[M28Orders.reftiLastOrders]
                local last = orders and orders[acu[M28Orders.refiOrderCount]]
                if lead and last and last[M28Orders.subrefsOrderBlueprint] == 'uab2104' then
                    standing=lead
                    last.NemesisPass = true
                    count=count+1
                end
            end
        end
        if count>0 then
            brain.NemesisSeeker = true
            brain.NemesisPass={node=node,angle=angle,stop=now+120,goal=enemy}
            return true
        end
    end

    -- A shot dodge replaces the whole build queue. Remember just the
    -- gun actually under construction, never a queued site or another crew.
    local function resumeSeeker(brain,acu,now)
        local line=brain.NemesisPass
        if not line or not brain.NemesisAI or not brain.NemesisSeeker or not brain.NemesisCloseFront or now>700
            or acu.UnitId~='ual0001' or brain.Human or brain.M28Easy or brain.NemesisFallback or brain.NemesisSeaUntil
            or acu.NemesisEvacuation or acu.NemesisEngineering or M28Overseer.bNoRushActive or brain[M28Overseer.refbCloseToUnitCap]
            or M28Overseer.bPacifistModeActive or M28Map.bIsCampaignMap or not (M28Orders.bDontConsiderCombinedArmy or acu.M28Active)
            or acu:IsUnitState('Attached') or acu:IsPaused() then return end
        local orders=acu[M28Orders.reftiLastOrders]
        local last=orders and orders[acu[M28Orders.refiOrderCount]]
        local job=line.seekerWork
        if last and (last.NemesisCreep or last.NemesisPass)
            and (acu:IsUnitState('Building') or acu:IsUnitState('Repairing')) then
            local gun=acu:GetFocusUnit()
            if M28UnitInfo.IsUnitValid(gun) and gun.UnitId=='uab2104' and gun:GetAIBrain()==brain and gun:GetFractionComplete()<1 then
                if not job or job.gun~=gun then
                    job={gun=gun,tries=0}
                    line.seekerWork=job
                end
                job.seen,job.hp=now,acu:GetHealth()
            end
            return
        end
        if not job then return end
        local gun=job.gun
        if now-job.seen>5 or job.tries>=2 or not M28UnitInfo.IsUnitValid(gun)
            or gun:GetAIBrain()~=brain or gun:GetFractionComplete()>=1 or job.hp-acu:GetHealth()>250
            or M28UnitInfo.GetUnitHealthPercent(acu)<0.80 or now-(acu[refiTimeLastWantedToRun] or -100)<5 then
            line.seekerWork=nil
            return
        end
        -- Wait out the dodge. Never replace another assignment or walk
        -- forward after the dodge to chase an unfinished foundation.
        if acu[M28UnitInfo.refbSpecialMicroActive] or not acu:IsIdleState() or now<(acu.NemesisShellUntil or 0)
            or (line.bombard and line.bombard.finish and now<(line.bombard.stop or 0))
            or LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer)~=brain then return end
        local pos,site=acu:GetPosition(),gun:GetPosition()
        if distance(pos,site)>(acu:GetBlueprint().Economy.MaxBuildDistance or 10)-0.25
            or M28Conditions.IsTargetNearActiveNukeTarget(pos,brain.M28Team,65)
            or M28Conditions.IsTargetNearActiveNukeTarget(site,brain.M28Team,65) then return end
        job.tries=job.tries+1
        M28Orders.IssueTrackedRepair(acu,gun,false,'NemFinishCreep',false)
        orders=acu[M28Orders.reftiLastOrders]
        if orders and orders[1] and not orders[2] and orders[1][M28Orders.subrefoOrderUnitTarget]==gun then
            orders[1].NemesisCreep=true
            if now<155 then orders[1].NemesisPass=true end
            line.buildUntil=now+22
            return true
        end
    end

    -- Leave the kill zone after closing on a gun. A damaged ACU can
    -- otherwise be killed by the enemy commander's death blast on retreat.
    local function returnFromBreach(brain,acu,now)
        local line=brain.NemesisPass
        if not line or not line.goal or not brain.NemesisSeeker or not brain.NemesisCloseFront
            or acu.UnitId~='ual0001' or brain.Human or brain.M28Easy or brain.NemesisFallback or brain.NemesisSeaUntil
            or M28Map.bIsCampaignMap or acu.NemesisEvacuation or acu[M28UnitInfo.refbSpecialMicroActive]
            or not (M28Orders.bDontConsiderCombinedArmy or acu.M28Active) or acu:IsPaused() or acu:IsUnitState('Attached')
            or acu:IsUnitState('Enhancing') or acu:IsUnitState('Building') or acu:IsUnitState('Repairing')
            or acu:IsUnitState('Reclaiming') or not acu:HasEnhancement('HeatSink')
            or LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer)~=brain then return end
        local pos=acu:GetPosition()
        local hp=M28UnitInfo.GetUnitHealthPercent(acu)
        local retreat=now<(line.withdrawToCover or 0)
        if not retreat and (hp<0.46 or (now<(line.breachUntil or 0) and hp<0.67)) then
            line.withdrawToCover=now+26
            retreat=true
        end
        if not retreat and not acu.NemesisEngineering then return end
        local home=M28Map.GetPlayerStartPosition(brain)
        if distance(pos,home)<34 or M28Conditions.IsTargetNearActiveNukeTarget(home,brain.M28Team,65)
            or M28Conditions.IsTargetNearActiveNukeTarget(pos,brain.M28Team,65) then return end
        local q=acu[M28Orders.reftiLastOrders]
        if q and q[2] then return end
        if q and q[1] and q[1].NemesisReturn and acu:IsUnitState('Moving') then return true end
        if now<(line.returnCheck or 0) then return end
        line.returnCheck=now+1
        if not NavUtils.CanPathTo('Land',pos,home) then return end
        M28Orders.IssueTrackedMove(acu,home,4,false,'NemRecover',false)
        q=acu[M28Orders.reftiLastOrders]
        local first=q and q[1]
        if first and first[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueMove and distance(first[M28Orders.subreftOrderPosition],home)<4 then
            first.NemesisReturn=true
            return true
        end
    end

    -- A single Triad outranges the Aeon gun, but the commander can
    -- survive the approach. Enter range, fire OC and finish with the gun.
    local function breakPointDefense(brain,acu,now)
        local line=brain.NemesisPass
        if not line or not line.goal or not brain.NemesisGunReady or not brain.NemesisSeeker or not brain.NemesisCloseFront
            or now>710 or brain.Human or brain.M28Easy or brain.NemesisFallback or brain.NemesisWithdraw or brain.NemesisSeaUntil
            or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive or M28Map.bIsCampaignMap
            or acu.UnitId~='ual0001' or acu.NemesisEvacuation or acu.NemesisEngineering or acu.NemesisWithdrawUntil
            or acu[M28UnitInfo.refbSpecialMicroActive] or not (M28Orders.bDontConsiderCombinedArmy or acu.M28Active)
            or acu:IsPaused() or acu:IsUnitState('Attached') or acu:IsUnitState('Enhancing') or acu:IsUnitState('Building')
            or acu:IsUnitState('Repairing') or acu:IsUnitState('Reclaiming') or not acu:HasEnhancement('HeatSink')
            or LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer)~=brain then return end
        local q=acu[M28Orders.reftiLastOrders]
        if q and q[2] then return end
        local first=q and q[1]
        local p,army=acu:GetPosition(),brain:GetArmyIndex()
        local hp=M28UnitInfo.GetUnitHealthPercent(acu)
        local function abort()
            if first and first.NemesisBreach and not acu:IsIdleState() then M28Orders.IssueTrackedClearCommands(acu) end
            line.triad=nil
        end
        if hp<0.54 or now<(line.withdrawToCover or 0) or M28Conditions.IsTargetNearActiveNukeTarget(p,brain.M28Team,65) then return abort() end
        if now<(line.triadCheck or 0) then return first and first.NemesisBreach and not acu:IsIdleState() end
        line.triadCheck=now+0.6
        local target,d,count=nil,55,0
        for _,v in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryT2PlusPD,p,55,'Enemy') do
            if seen(v,army) and IsEnemy(army,v:GetAIBrain():GetArmyIndex()) then
                local site=v:GetPosition()
                local range=distance(p,site)
                if v:GetFractionComplete()==1 then count=count+1 end
                if range<d and distance(site,line.goal)<distance(line.node,line.goal)
                    and (range<=22 or v:GetFractionComplete()>=0.8 or distance(site,line.node)<96)
                    and EntityCategoryContains(categories.TECH2,v.UnitId) then target,d=v,range end
            end
        end
        if not target then return abort() end
        local goal=target:GetPosition()
        if M28Conditions.IsTargetNearActiveNukeTarget(goal,brain.M28Team,65) then return abort() end
        local same=first and first[M28Orders.subrefoOrderUnitTarget]==target and not acu:IsIdleState()
        if same and first[M28Orders.subrefiOrderType]==M28Orders.refiOrderOvercharge and now<(line.ocUntil or 0) then return true end
        local clear=d<=22 and not M28Logic.IsShotBlocked(acu,target)
        local oc=acu:GetWeaponByLabel('OverCharge')
        local charged=oc and (not oc.CanOvercharge or oc:CanOvercharge()) and M28Conditions.CanUnitUseOvercharge(brain,acu)
        if clear and charged and target:GetHealth()>250 and now>=(line.ocUntil or 0) then
            M28Orders.IssueTrackedOvercharge(acu,target,false,'NemBreakPD',true)
            line.ocUntil=now+2.5
        else
            if count>1 or (not clear and (hp<(line.triad==target and 0.65 or 0.76)
                or (not charged and d>30 and line.triad~=target))) then return abort() end
            if not clear then
                local pad=M28Utilities.MoveInDirection(goal,M28Utilities.GetAngleFromAToB(goal,p),18,true,true,false)
                if not M28Conditions.IsLocationInPlayableArea(pad) or not NavUtils.CanPathTo('Land',p,pad)
                    or M28Conditions.IsTargetNearActiveNukeTarget(pad,brain.M28Team,65)
                    or M28Logic.IsShotBlocked(acu,target,false,pad) then return abort() end
                if distance(p,pad)<2 then return abort() end
                -- A rear emplacement with no line on the attack belongs
                -- to the artillery unless the escort has already caught up.
                if distance(line.node,pad)>79 then
                    local support=0
                    for _,ally in brain:GetUnitsAroundPoint(categories.ual0103+categories.ual0201+categories.ual0202,pad,32,'Ally') do
                        if M28UnitInfo.IsUnitValid(ally) and ally:GetAIBrain()==brain and ally:GetFractionComplete()==1
                            and not ally:IsUnitState('Attached') then support=support+1 end
                    end
                    if support<2 then return abort() end
                end
                M28Orders.IssueTrackedMove(acu,pad,2,false,'NemClosePD',false)
            elseif not same or first[M28Orders.subrefiOrderType]~=M28Orders.refiOrderIssueAttack then
                M28Orders.IssueTrackedAttack(acu,target,false,'NemFinishPD',false)
            end
        end
        q=acu[M28Orders.reftiLastOrders]
        first=q and q[1]
        if first and (first[M28Orders.subrefoOrderUnitTarget]==target or first[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueMove) then
            first.NemesisBreach=true
            line.triad=target
            line.breachUntil=now+15
            return true
        end
    end

    -- Let the upgraded commander engage factories from the edge of the
    -- enemy base. Use only current vision and keep a route back to the line.
    local function factoryRaid(brain,acu,line,now)
        if not line.goal or not line.node or now>710 or brain.NemesisWithdraw or acu.NemesisWithdrawUntil
            or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive or M28Map.bIsCampaignMap
            or now-(acu[M28UnitInfo.refiTimeLastTriedRetreating] or -100)<6 then return end
        if M28UnitInfo.GetUnitHealthPercent(acu)<0.82 then
            line.raidAfter=now+12
            line.raid=nil
            return
        end
        if now<(line.raidAfter or 0) then return line.raid end
        line.raidAfter=now+1
        local previous=line.raid
        line.raid=nil
        local army,p=brain:GetArmyIndex(),acu:GetPosition()
        local target,best
        for _,v in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryLandFactory+M28UnitInfo.refCategoryAirFactory,line.goal,60,'Enemy') do
            if seen(v,army) and IsEnemy(army,v:GetAIBrain():GetArmyIndex()) then
                local q=v:GetPosition()
                local d=distance(p,q)
                local score=d+0.00075*v:GetHealth()-(previous and previous.target==v and 9 or 0)
                if d<=71 and (not best or score<best) and not M28Conditions.IsTargetNearActiveNukeTarget(q,brain.M28Team,65) then
                    target,best=v,score
                end
            end
        end
        if not target then return end
        local goal=target:GetPosition()
        local reach=76
        for _,g in brain:GetUnitsAroundPoint(categories.uab2104+categories.uab2301,line.node,48,'Ally') do
            if M28UnitInfo.IsUnitValid(g) and g:GetAIBrain()==brain and g:GetFractionComplete()==1 then
                local d=distance(goal,g:GetPosition())
                if d<reach then
                    reach=d
                    line.raid={gun=g,target=target,stop=now+2,raid=true}
                end
            end
        end
        return line.raid
    end

    -- Leapfrog from a completed Seeker. A pending foundation never
    -- extends the line. One order at a time leaves room to disengage.
    -- Lead a supported battery into firing range. Keep the ACU between
    -- factory fire and the Fervors, within range of its own Seekers.
    local function leadBattery(brain,acu,now)
        local line=brain.NemesisPass
        local shot=line and line.bombard
        if not line or now<242 or not brain.NemesisSeeker or not brain.NemesisCloseFront
            or acu.UnitId~='ual0001' or brain.Human or brain.M28Easy or brain.NemesisFallback or brain.NemesisSeaUntil
            or acu.NemesisEvacuation or acu.NemesisEngineering or acu[M28UnitInfo.refbSpecialMicroActive]
            or not (M28Orders.bDontConsiderCombinedArmy or acu.M28Active) or acu:IsPaused() or acu:IsUnitState('Attached')
            or acu:IsUnitState('Enhancing') or acu:IsUnitState('Building') or acu:IsUnitState('Repairing')
            or acu:IsUnitState('Reclaiming') or LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer)~=brain then return end
        -- A queued upgrade or a previous commander's cached flag is
        -- insufficient. Block both the old artillery lead and the raid.
        if line.goal and not acu:HasEnhancement('HeatSink') then
            line.raid=nil
            shot=nil
        elseif brain.NemesisGunReady and not (shot and shot.finish and now<shot.stop) then
            shot=factoryRaid(brain,acu,line,now) or shot
        end
        local orders=acu[M28Orders.reftiLastOrders]
        if orders and orders[2] then return end
        local first=orders and orders[1]
        local active=first and first.NemesisLead and not acu:IsIdleState()
        -- Only release our own single assault order. Keep build queues,
        -- retreat micro and any unrelated movement under their owner's control.
        local function release()
            if active then M28Orders.IssueTrackedClearCommands(acu) end
        end
        if not shot or now>=shot.stop or not M28UnitInfo.IsUnitValid(shot.gun) or shot.gun:GetAIBrain()~=brain
            or not M28UnitInfo.IsUnitValid(shot.target) or not IsEnemy(brain:GetArmyIndex(),shot.target:GetAIBrain():GetArmyIndex()) then return release() end
        local blip=shot.target:GetBlip(brain:GetArmyIndex())
        if not blip or not blip:IsSeenNow(brain:GetArmyIndex()) or blip:IsKnownFake(brain:GetArmyIndex()) then return release() end
        if first and first.NemesisCreep and not acu:IsIdleState() and now<(line.buildUntil or 0) then return end
        local health=M28UnitInfo.GetUnitHealthPercent(acu)
        local p=acu:GetPosition()
        local goal=shot.target:GetPosition()
        local gun=shot.gun:GetPosition()
        -- With a four-gun screen the last turret stays well outside
        -- the enemy base. Only the escorted gun raid may leave cover.
        if line.finished and line.finished>=4 and (health<0.81 or (not shot.raid and distance(goal,gun)>39)) then return release() end
        if health<(active and 0.68 or 0.80) or distance(p,goal)>(shot.raid and 71 or 48) or distance(p,gun)>(shot.raid and 60 or 33)
            or M28Conditions.IsTargetNearActiveNukeTarget(p,brain.M28Team,65)
            or M28Conditions.IsTargetNearActiveNukeTarget(goal,brain.M28Team,65) then
            return release()
        end
        if now<(line.leadCheck or 0) then return active end
        line.leadCheck=now+1
        local count=0
        for _,u in brain:GetUnitsAroundPoint(shot.raid and (categories.ual0103+categories.ual0201+categories.ual0202) or categories.ual0103,p,34,'Ally') do
            if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain()==brain and u:GetFractionComplete()==1
                and not u:IsUnitState('Attached') then
                count=count+1
                if count==2 then break end
            end
        end
        if count<2 then return release() end
        local pad
        -- A retreating commander can outrun a moving staging point.
        -- Order a direct attack for the last few steps under Seeker
        -- cover. Recheck health, visibility and escorts each cycle.
        if shot.raid then
            local step=M28Utilities.MoveInDirection(goal,M28Utilities.GetAngleFromAToB(goal,gun),17,true,true,false)
            for _,v in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryT2PlusPD,step,55,'Enemy') do
                if seen(v,brain:GetArmyIndex()) then return release() end
            end
            if not NavUtils.CanPathTo('Land',p,gun) then return release() end
        end
        local close=shot.finish and health>=0.80 and distance(p,goal)<=30
            and NavUtils.CanPathTo('Land',p,goal)
        if not close and distance(p,goal)>20 then
            pad=M28Utilities.MoveInDirection(goal,M28Utilities.GetAngleFromAToB(goal,gun),17,true,true,false)
            if distance(gun,pad)>(shot.raid and 60 or 25) or not M28Conditions.IsLocationInPlayableArea(pad)
                or M28Conditions.IsTargetNearActiveNukeTarget(pad,brain.M28Team,65) then return release() end
            if active and first[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueMove
                and distance(first[M28Orders.subreftOrderPosition],pad)<3 and acu:IsUnitState('Moving') then return true end
            if not NavUtils.CanPathTo('Land',p,pad) then return release() end
            M28Orders.IssueTrackedMove(acu,pad,3,false,'NemLeadBattery',false)
        else
            if not active or first[M28Orders.subrefoOrderUnitTarget]~=shot.target then
                M28Orders.IssueTrackedAttack(acu,shot.target,false,shot.finish and 'NemFinish' or 'NemBreakFactory',false)
            end
        end
        orders=acu[M28Orders.reftiLastOrders]
        first=orders and orders[1]
        if first and not orders[2] and ((not pad and first[M28Orders.subrefoOrderUnitTarget]==shot.target)
            or (pad and first[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueMove
                and distance(first[M28Orders.subreftOrderPosition],pad)<3)) then
            first.NemesisLead=true
            return true
        end
    end

    local function advancePass(brain,acu,now)
        local line=brain.NemesisPass
        if not line or not line.goal or (line.finished or 0)>=4 or now<155 or now>700 or not brain.NemesisCloseFront or not brain.NemesisSeeker
            or acu.UnitId~='ual0001' or brain.Human or brain.M28Easy or brain.NemesisFallback or brain.NemesisSeaUntil
            or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive or M28Map.bIsCampaignMap
            or acu.NemesisEvacuation or acu.NemesisEngineering or brain[M28Overseer.refbCloseToUnitCap]
            or acu[M28UnitInfo.refbSpecialMicroActive] or not (M28Orders.bDontConsiderCombinedArmy or acu.M28Active)
            or acu:IsPaused() or acu:IsUnitState('Attached') or acu:IsUnitState('Enhancing')
            or LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer)~=brain then return end
        local pos=acu:GetPosition()
        local hp=M28UnitInfo.GetUnitHealthPercent(acu)
        local orders=acu[M28Orders.reftiLastOrders]
        local last=orders and orders[acu[M28Orders.refiOrderCount]]
        local busy=last and last.NemesisCreep and not acu:IsIdleState() and now<(line.buildUntil or 0)
        if hp<0.62 or M28Conditions.IsTargetNearActiveNukeTarget(pos,brain.M28Team,65) then
            if busy then M28Orders.IssueTrackedClearCommands(acu) end
            return
        end
        if busy then return true end
        -- Count live foundations against the remaining opening budget.
        if now<(line.next or 0) or hp<0.72 or acu:IsUnitState('Building')
            or acu:IsUnitState('Repairing') or acu:IsUnitState('Reclaiming') then return end
        line.next=now+3
        if not acu:CanBuild('uab2104') or M28UnitInfo.IsUnitRestricted('uab2104',brain:GetArmyIndex())
            or brain:GetEconomyStored('ENERGY')<280 or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex)<4 then return end
        local origin,goal=line.node,line.goal
        local length=distance(origin,goal)
        local front,depth=nil,0
        local total,unfinished=0,nil
        local foundations=0
        local live={}
        for _,u in brain:GetUnitsAroundPoint(categories.uab2104,origin,length,'Ally') do
            if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain()==brain then
                local p=u:GetPosition()
                local progress=length-distance(p,goal)
                if progress>5 and distance(p,origin)<progress+10 then
                    if u:GetFractionComplete()<1 then foundations=foundations+1 end
                    total=total+1
                    if u:GetFractionComplete()==1 then
                        table.insert(live,p)
                        if progress>depth and distance(pos,p)<39 then front,depth=p,progress end
                    elseif distance(pos,p)<=(acu:GetBlueprint().Economy.MaxBuildDistance or 10)
                        and u:GetFractionComplete()>=0.20 and (not unfinished or u:GetFractionComplete()>unfinished:GetFractionComplete()) then
                        unfinished=u
                    end
                end
            end
        end
        if not front or depth<8 then return end
        -- A dodge can interrupt construction without losing the gun.
        -- Finish one viable foundation in build range before spending again.
        if unfinished and now>=(line.retryFoundation or 0) then
            local p=unfinished:GetPosition()
            if not M28Conditions.IsTargetNearActiveNukeTarget(p,brain.M28Team,65)
                and not M28Engineer.NemesisBuilderExposed(brain,p,32,18,-2) then
                M28Orders.IssueTrackedRepair(acu,unfinished,false,'NemFinishCreep',false)
                local queue=acu[M28Orders.reftiLastOrders]
                local order=queue and queue[acu[M28Orders.refiOrderCount]]
                if order and order[M28Orders.subrefoOrderUnitTarget]==unfinished then
                    order.NemesisCreep=true
                    line.buildUntil=now+22
                    line.retryFoundation=now+18
                    return true
                end
            end
        end
        if total>=4 or (line.finished or 0)+foundations>=4 then return end
        local extended=now>440 or total>=7
        if extended and (hp<0.8 or brain:GetEconomyStored('MASS')<65 or brain:GetEconomyStored('ENERGY')<500
            or brain:GetEconomyRequested('MASS')>brain:GetEconomyIncome('MASS')+2) then return end
        -- Rebuild the exposed wing before advancing another step. Once the
        -- enemy base is in range, widen the arc instead of walking into it.
        local support=0
        for _,p in live do
            if distance(p,front)<=18 and distance(p,goal)<=length-depth+6 then support=support+1 end
        end
        local terminal=depth>=length-36
        if terminal and support>=3 then return end
        local wing=terminal or (depth>20 and support<2)
        local side=line.side or 1
        local recent=line.recent or {}
        for i=table.getn(recent),1,-1 do
            if now>=recent[i].retry then table.remove(recent,i) end
        end
        local function fresh(spot)
            for _,attempt in recent do
                if distance(spot,attempt.point)<5 then return false end
            end
            return true
        end
        for _,step in (wing and {2,-3} or {17,11}) do
            local reach=math.min(depth+step,length-26)
            local pad=M28Utilities.MoveInDirection(origin,line.angle,reach,true,true,false)
            for _,offset in {side*5,-side*5,side*12,-side*12,0} do
                local p=M28Utilities.MoveInDirection(pad,line.angle+90,offset,true,true,false)
                local x,z=math.floor(p[1])+0.5,math.floor(p[3])+0.5
                local target={x,GetTerrainHeight(x,z),z}
                if fresh(target) and distance(pos,target)<36 and distance(front,target)>5 then
                    local spot=M28Engineer.GetBestBuildLocationForTarget(acu,'uab2104',target,{},3,false,true,true)
                    if spot and M28Conditions.IsLocationInPlayableArea(spot) and distance(front,spot)<=23
                        and distance(spot,goal)<length-depth+(wing and 6 or -6)
                        and distance(front,spot)>7 and distance(pos,spot)<33 and fresh(spot)
                        and not brain:GetUnitsAroundPoint(categories.uab2104,spot,7,'Ally')[1]
                        and brain:CanBuildStructureAt('uab2104',spot) and acu:CanPathTo(spot)
                        and not M28Conditions.IsTargetNearActiveNukeTarget(spot,brain.M28Team,65)
                        and M28Engineer.NemesisFiringLane(brain,spot,goal)
                        and not M28Engineer.NemesisBuilderExposed(brain,spot,32,18,-2)
                        and screenGun(brain,acu,spot,goal,false,'NemAdvancePass') then
                        local queue=acu[M28Orders.reftiLastOrders]
                        local order=queue and queue[acu[M28Orders.refiOrderCount]]
                        if order and order[M28Orders.subrefsOrderBlueprint]=='uab2104' then
                            order.NemesisCreep=true
                            table.insert(recent,{point=spot,retry=now+61})
                            line.recent=recent
                            line.buildUntil=now+47
                            line.side=-side
                            line.next=now+(extended and 28 or 17)
                            return true
                        end
                    end
                end
            end
        end
    end

    -- Count completed guns on the push toward the nearest base. The distant
    -- outpost uses its own engineers and its own perimeter budget.
    -- The economy controller may have paused the order before there was
    -- enough in reserve. Resume only our own, still-current enhancement.
    local function monitorGun(brain, acu, line)
        local deadline = GetGameTimeSeconds() + 150
        while GetGameTimeSeconds() < deadline do
            WaitTicks(5)
            if not M28UnitInfo.IsUnitValid(acu) or acu:GetAIBrain() ~= brain
                or brain.NemesisPass ~= line or not line.boost or not brain.NemesisAI
                or not brain.NemesisSeeker or not brain.NemesisCloseFront or brain.Human
                or brain.M28Easy or brain.NemesisWithdraw or brain.NemesisFallback or brain.NemesisSeaUntil
                or not (M28Orders.bDontConsiderCombinedArmy or acu.M28Active)
                or acu.NemesisEvacuation or not acu:IsUnitState('Enhancing') then return end
            local queue = acu[M28Orders.reftiLastOrders]
            local current = queue and queue[1]
            if not current or current[M28Orders.subrefiOrderType] ~= M28Orders.refiOrderEnhancement
                or current[M28Orders.subrefsOrderBlueprint] ~= 'HeatSink' then return end
            if acu[M28UnitInfo.refbPaused] and acu:IsPaused()
                and brain:GetEconomyStored('ENERGY') >= 2100 and brain:GetEconomyStored('MASS') >= 35 then
                M28UnitInfo.PauseOrUnpauseMassUsage(acu, false, brain.M28Team)
            end
        end
    end

    local function passGun(brain,acu,now)
        local line=brain.NemesisPass
        if not line or not line.goal or not brain.NemesisSeeker or not brain.NemesisCloseFront
            or acu.UnitId~='ual0001' or brain.Human or brain.M28Easy or brain.NemesisFallback or brain.NemesisSeaUntil
            or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive or M28Map.bIsCampaignMap
            or not (M28Orders.bDontConsiderCombinedArmy or acu.M28Active) or LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer)~=brain then return end
        if brain.NemesisGunReady then
            if acu:HasEnhancement('HeatSink') then return end
            brain.NemesisGunReady=nil
        end
        if (line.finished or 0)<4 then
            if now<(line.countAt or 0) then return end
            line.countAt=now+1
            for _,u in brain:GetUnitsAroundPoint(categories.uab2104,line.node,distance(line.node,line.goal),'Ally') do
                if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain()==brain then M28Engineer.NemesisCountPassGun(line,u) end
            end
            if (line.finished or 0)<4 then return end
        end
        if acu:HasEnhancement('HeatSink') then
            brain.NemesisGunReady=true
            line.boost=nil
            return
        end
        if acu.NemesisEvacuation or acu.NemesisEngineering or acu[M28UnitInfo.refbSpecialMicroActive]
            or acu:IsUnitState('Attached') or acu:IsPaused() or now>700 then return end
        if acu:IsUnitState('Enhancing') and line.boost then
            line.boost=now+5
            return true
        end
        if acu:IsUnitState('Enhancing') then return end
        if not line.gunDue then line.gunDue=now+78 end
        if now<(line.gunRetry or 0) then return now<(line.gunMove or 0) end
        line.gunRetry=now+2
        if acu:IsUnitState('Building') or acu:IsUnitState('Repairing') or acu:IsUnitState('Reclaiming')
            or M28UnitInfo.GetUnitHealthPercent(acu)<0.75 then return end
        local e=acu:GetBlueprint().Enhancements.HeatSink
        local banned=equipment.GetRestricted()
        if not e or not e.Slot or (banned and banned.HeatSink)
            or (equipment.GetEnhancements(acu:GetEntityId()) or {})[e.Slot]~=e.Prerequisite then return end
        local pos=acu:GetPosition()
        if M28Conditions.IsTargetNearActiveNukeTarget(pos,brain.M28Team,65) then return end
        local funded=brain:GetEconomyStored('MASS')>=24 and brain:GetEconomyStored('ENERGY')>=1350
            and not M28Team.DoesBrainHaveActiveHQUpgradesOfCategory(brain,M28UnitInfo.refCategoryLandFactory*categories.TECH1)
        if not funded and now>=line.gunDue then return end
        -- Step behind the opening battery before immobilizing the ACU.
        -- Do not let the siege order take over while the outpost powers up.
        local back=M28Utilities.MoveInDirection(line.node,line.angle,7,true,true,false)
        if distance(pos,back)>7 then
            if distance(pos,back)>55 or not acu:CanPathTo(back) or M28Conditions.IsTargetNearActiveNukeTarget(back,brain.M28Team,65) then return end
            M28Orders.IssueTrackedMove(acu,back,3,false,'NemGunCover',false)
            line.gunRetry=now+4
            line.gunMove=now+4
            return true
        end
        if M28Engineer.NemesisBuilderExposed(brain,pos,32,22,0) then return end
        if not funded or (now<256 and not (brain.NemesisOutpost and brain.NemesisOutpost.online)) then
            line.gunMove=now+2
            return true
        end
        M28Orders.IssueTrackedEnhancement(acu,'HeatSink',false,'NemPassGun')
        line.boost=now+8
        ForkThread(monitorGun, brain, acu, line)
        line.gunRetry=now+8
        return true
    end

    -- Restore a paused last production line after the emergency spend.
    local production = GetACUOrder
    GetACUOrder = function(brain, acu)
        local now = GetGameTimeSeconds()
        holdCancelledTech3(acu)
        if brain.NemesisCloseFront and brain.NemesisAI and not brain.Human and not brain.M28Easy and now > 75 and now < 600 and now >= (brain.NemesisProductionCheck or 0) then
            -- A second foundation can exist before it can actually produce.
            -- Resume the first line as soon as its current item is funded.
            local opening=brain.NemesisPass and brain.NemesisSeeker and now>=145 and now<210
                and LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer)==brain
            brain.NemesisProductionCheck = now + (opening and 1 or 4)
            if opening or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) == 1 then
                for _, factory in brain:GetListOfUnits(M28UnitInfo.refCategoryLandFactory,false,true) do
                    if M28UnitInfo.IsUnitValid(factory) and factory:IsPaused()
                        and factory[M28UnitInfo.refbPaused] and factory[M28UnitInfo.refiPausedPriority]
                        and factory:IsUnitState('Building') and not factory:IsUnitState('Upgrading') then
                        local unit = factory:GetFocusUnit()
                        if M28UnitInfo.IsUnitValid(unit) and EntityCategoryContains(categories.MOBILE * categories.TECH1, unit.UnitId) then
                            local eco = unit:GetBlueprint().Economy
                            local left=1-unit:GetFractionComplete()
                            if opening and not brain.NemesisPass.resumed and brain:GetEconomyTrend('ENERGY')>0
                                and brain:GetEconomyStored('MASS')>=eco.BuildCostMass*left+20
                                and brain:GetEconomyStored('ENERGY')>=eco.BuildCostEnergy*left+70 then
                                M28UnitInfo.PauseOrUnpauseMassUsage(factory,false,brain.M28Team)
                                brain.NemesisPass.resumed=true
                            elseif brain:GetEconomyStored('MASS') >= eco.BuildCostMass + 60
                                and brain:GetEconomyStored('ENERGY') >= eco.BuildCostEnergy + 250 then
                                M28UnitInfo.PauseOrUnpauseMassUsage(factory, false, brain.M28Team)
                            end
                        end
                    end
                end
            end
        end
        if not brain.NemesisAI then return production(brain, acu) end
        if acu.NemesisEvacuation and evacuating(brain, acu, now) then return end
        -- Commit the handoff before any battery or build order can
        -- preempt the engineering controller. Leave the siege to the army.
        if brain.NemesisWithdraw and not acu.NemesisEngineering and acu.UnitId=='ual0001'
            and not brain.Human and not brain.M28Easy and not M28Map.bIsCampaignMap
            and (M28Orders.bDontConsiderCombinedArmy or acu.M28Active) and acu:GetAIBrain()==brain then
            acu.NemesisEngineering=true
            releaseDuel(acu,acu.NemesisDuel,now)
        end
        -- Do not interrupt the gun to chase a target. Emergency evacuation
        -- and the transition to engineering take precedence.
        local line=brain.NemesisPass
        if line and brain.NemesisSeeker and acu.UnitId=='ual0001' and not brain.Human and not acu.NemesisEngineering
            and line.boost and acu:IsUnitState('Enhancing') then return end
        if passGun(brain,acu,now) then return end
        if resumeSeeker(brain,acu,now) then return end
        if coverPass(brain,acu,now) then return end
        if returnFromBreach(brain,acu,now) then return end
        if breakPointDefense(brain,acu,now) then return end
        if leadBattery(brain,acu,now) then return end
        if advancePass(brain,acu,now) then return end
        -- During a break in funding hold the four-gun line. Do not
        -- fall through to the old counterattack planner on the retry tick.
        if line and line.goal and (line.finished or 0)>=4 and brain.NemesisSeeker and brain.NemesisCloseFront
            and acu.UnitId=='ual0001' and not brain.Human and not brain.M28Easy and not brain.NemesisFallback
            and not brain.NemesisWithdraw and not acu.NemesisEngineering and not acu.NemesisEvacuation
            and not acu[M28UnitInfo.refbSpecialMicroActive] and (M28Orders.bDontConsiderCombinedArmy or acu.M28Active)
            and now<=700 and not acu:HasEnhancement('HeatSink') and M28UnitInfo.GetUnitHealthPercent(acu)>=0.75
            and not M28Conditions.IsTargetNearActiveNukeTarget(acu:GetPosition(),brain.M28Team,65)
            and not M28Engineer.NemesisBuilderExposed(brain,acu:GetPosition(),32,22,0)
            and LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer)==brain then return end
        -- A factory guard can keep the ACU in Repairing across the end
        -- of the opener. Check ownership before the usual busy-state test.
        local orders = acu[M28Orders.reftiLastOrders]
        local first = orders and orders[1]
        if first and first.NemesisOpeningAssist and (brain.NemesisCloseFront ~= nil or first.NemesisSoloAssist)
            and not brain.Human and not acu[M28UnitInfo.refbSpecialMicroActive]
            and (M28Orders.bDontConsiderCombinedArmy or acu.M28Active) then
            local factory = first[M28Orders.subrefoOrderUnitTarget]
            local queue = acu:GetCommandQueue()
            if not factory or orders[2] or first[M28Orders.subrefiOrderType] ~= M28Orders.refiOrderIssueGuard
                or not queue[1] or queue[2] or queue[1].commandType ~= 15 or (queue[1].target ~= factory and (not queue[1].targetId or GetEntityById(queue[1].targetId) ~= factory)) then
                first.NemesisOpeningAssist = nil
            else
                local step, site = M28Engineer.NemesisOpeningStep(brain)
                -- Allow the normal gap between rolling out one unit and starting the next.
                local alive = M28UnitInfo.IsUnitValid(factory)
                if alive and not factory:IsPaused() and factory:IsUnitState('Building')
                    and M28UnitInfo.IsUnitValid(factory:GetFocusUnit()) then
                    first.NemesisStoppedAt = nil
                else
                    first.NemesisStoppedAt = first.NemesisStoppedAt or now
                end
                if not acu[refbDoingInitialBuildOrder] or step ~= M28Engineer.refActionBuildHydro
                    or (M28UnitInfo.IsUnitValid(site) and distance(acu:GetPosition(), site:GetPosition()) <= 26)
                    or not alive or factory:GetAIBrain() ~= brain or factory:IsUnitState('Upgrading')
                    or (first.NemesisStoppedAt and now - first.NemesisStoppedAt >= 4) then
                    M28Orders.IssueTrackedClearCommands(acu)
                end
            end
        end
        production(brain, acu)
        NemesisClearPath(brain, acu)
    end

    -- Prefer removable damage sources when a healthy commander is soaking
    -- fire. Only change the Aeon main gun, never orders or overcharge.
    local lightPriorities
    local function screenFire(brain,acu,gun,now)
        local line=brain.NemesisPass
        if not line or not brain.NemesisSeeker or not brain.NemesisCloseFront or now>775
            or brain.NemesisFallback or brain.NemesisSeaUntil or acu.NemesisEvacuation or acu.NemesisEngineering
            or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive or M28Map.bIsCampaignMap
            or acu[M28UnitInfo.refbSpecialMicroActive] or acu:IsUnitState('Attached') or acu:IsUnitState('Enhancing')
            or (line.bombard and line.bombard.finish and now<line.bombard.stop)
            or LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer)~=brain then return false end
        local orders=acu[M28Orders.reftiLastOrders]
        if orders and orders[1] and orders[1][M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueAttack then return false end
        if now<(acu.NemesisLightCheck or 0) then return acu.NemesisLightFire end
        acu.NemesisLightCheck=now+1
        local army=brain:GetArmyIndex()
        local p=acu:GetPosition()
        local r=acu[M28UnitInfo.refiDFRange] or 22
        local screen=false
        for _,enemy in brain:GetUnitsAroundPoint(categories.COMMAND,p,r,'Enemy') do
            local blip=M28UnitInfo.IsUnitValid(enemy) and enemy:GetBlip(army)
            if blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army)
                and IsEnemy(army,enemy:GetAIBrain():GetArmyIndex()) and distance(p,enemy:GetPosition())<=r then
                if enemy:GetHealth()<=3600 and not enemy.MyShield then return false end
                screen=true
            end
        end
        return screen
    end

    local selectOrders=GetACUOrder
    GetACUOrder=function(brain,acu)
        local result=selectOrders(brain,acu)
        if brain.NemesisAI and not brain.Human and not brain.M28Easy and M28UnitInfo.IsUnitValid(acu)
            and acu.UnitId=='ual0001' and acu:GetAIBrain()==brain and (M28Orders.bDontConsiderCombinedArmy or acu.M28Active)
            and (acu.NemesisLightFire or (brain.NemesisPass and brain.NemesisSeeker)) then
            local gun=acu:GetWeaponByLabel('RightDisruptor')
            if gun then
                local stock=acu[M28UnitInfo.refbUsingDefaultWeaponPriority]
                local light=screenFire(brain,acu,gun,GetGameTimeSeconds())
                if light and (not acu.NemesisLightFire or stock~=acu.NemesisLightStock) then
                    if not lightPriorities then
                        lightPriorities={'INDIRECTFIRE TECH1 MOBILE LAND','DIRECTFIRE TECH1 MOBILE LAND',
                            'TECH1 MOBILE LAND - SCOUT','TECH2 MOBILE LAND','COMMAND','MOBILE','ALLUNITS'}
                    end
                    gun:SetWeaponPriorities(lightPriorities)
                    acu.NemesisLightFire=true
                    acu.NemesisLightStock=stock
                elseif not light and acu.NemesisLightFire then
                    if stock==acu.NemesisLightStock then
                        gun:SetWeaponPriorities(stock==false and M28UnitInfo.refWeaponPriorityACUSnipe or M28UnitInfo.refWeaponPriorityACU)
                    end
                    acu.NemesisLightFire=nil
                    acu.NemesisLightStock=nil
                end
            end
        end
        return result
    end
end


-- Fund the first gun in a quiet outnumbered opening. Keep ownership,
-- enhancement slots, existing work and the accepted order explicit.
do
    local Strategy=import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua')
    local Intel=import('/mods/nemesis-ai/lua/AI/NemesisIntel.lua')
    local equipment=import('/lua/enhancementcommon.lua')
    local normal=HaveTelesnipeAction
    local guns={uel0001='HeavyAntiMatterCannon',ual0001='HeatSink',url0001='CoolingUpgrade',xsl0001='RateOfFire'}
    local threats=(M28UnitInfo.refCategoryLandCombat+M28UnitInfo.refCategoryIndirect+M28UnitInfo.refCategoryPD)*categories.LAND+categories.COMMAND
    local function private(brain)
        if Strategy.LandOwner(brain.M28Team,M28Team,M28Map,M28Overseer)~=brain then return false end
        local team=M28Team.tTeamData[brain.M28Team]
        local friends=team[M28Team.subreftoFriendlyHumanAndAIBrains]
        if not friends or friends[1]~=brain then return false end
        for key in friends do if key~=1 then return false end end
        local enemies=team[M28Team.subreftoEnemyBrains]
        if not enemies or not enemies[1] or not enemies[2] then return false end
        local seen,count={},0
        for key,enemy in enemies do
            if (key~=1 and key~=2 and key~=3) or not enemy or enemy.M28IsDefeated or enemy.NemesisRetired
                or (enemy.IsDefeated and enemy:IsDefeated()) or not enemy.GetArmyIndex then return false end
            local army=enemy:GetArmyIndex()
            if not army or seen[army] then return false end
            for other in seen do if not IsAlly(army,other) then return false end end
            seen[army],count=true,count+1
        end
        return count==2 or count==3
    end
    local function opening(acu,data,state,brain,team,plateau,now)
        if now<162 or now>420 or not brain or not brain.NemesisAI or brain.NemesisPersonality~='nemesisai'
            or brain.Human or brain.BrainType=='Human' or brain.M28Easy or brain.NemesisCloseFront==nil
            or brain.NemesisPass or brain.NemesisFallback or brain.NemesisSeaUntil or brain.NemesisWithdraw
            or team~=brain.M28Team or not plateau or plateau<=0 or not data or not state
            or data[M28Map.subrefbPacifistArea] or state[M28Map.subrefLZbSharedHumanBase]
            or not M28UnitInfo.IsUnitValid(acu) or not EntityCategoryContains(categories.COMMAND,acu.UnitId)
            or not guns[acu.UnitId] or now<(acu.NemesisGunCheck or 0)
            or (brain[M28Overseer.refiDistanceToNearestEnemyBase] or 9999)>=480
            or not brain[M28Map.refbCanPathToEnemyBaseWithLand] then return false end
        if acu:GetAIBrain()~=brain or not (M28Orders.bDontConsiderCombinedArmy or acu.M28Active)
            or acu.NemesisEngineering or acu.NemesisEvacuation or acu[M28UnitInfo.refbSpecialMicroActive]
            or (acu.NemesisCrossfire and now<acu.NemesisCrossfire.expires)
            or now<(brain.NemesisScreenUntil or 0) or state[M28Map.subrefbDangerousEnemiesInThisLZ]
            or acu:IsPaused() or acu[refbACUSnipeModeActive] then return false end
        for _,name in {'Enhancing','Attached','Building','Upgrading','Teleporting','Reclaiming','Capturing','Repairing'} do
            if acu:IsUnitState(name) then return false end
        end
        local orders=acu[M28Orders.reftiLastOrders]
        if orders and (orders[2] or (orders[1] and orders[1][M28Orders.subrefiOrderType]~=M28Orders.refiOrderIssueMove)) then return false end
        if now-(acu[refiTimeLastWantedToRun] or -100)<20 or M28UnitInfo.GetUnitHealthPercent(acu)<0.9
            or brain:GetCurrentUnits(M28UnitInfo.refCategoryMex)<5 or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory)<2
            or not private(brain) then return false end
        acu.NemesisGunCheck=now+3
        local id=guns[acu.UnitId]
        if acu:HasEnhancement(id) then acu.NemesisGunCheck=421 return false end
        local upgrades=acu:GetBlueprint().Enhancements
        local e=upgrades and upgrades[id]
        if not e or not e.Slot or type(e.BuildTime)~='number' or not (e.BuildTime>0) or e.Prerequisite
            or type(e.BuildCostMass)~='number' or not (e.BuildCostMass>0)
            or type(e.BuildCostEnergy)~='number' or not (e.BuildCostEnergy>0) then return false end
        local buildRate=acu:GetBuildRate()
        if type(buildRate)~='number' or not (buildRate>0) then return false end
        local rate=buildRate/e.BuildTime
        if rate<=0 or brain:GetEconomyIncome('ENERGY')*10<0.92*e.BuildCostEnergy*rate
            or brain:GetEconomyIncome('MASS')*10<1.4*e.BuildCostMass*rate
            or brain:GetEconomyStored('MASS')<e.BuildCostMass*0.20
            or brain:GetEconomyStored('ENERGY')<e.BuildCostEnergy*rate*7
            or brain:GetEconomyStoredRatio('ENERGY')<0.5 then return false end
        local installed=equipment.GetEnhancements(acu:GetEntityId())
        local disabled=equipment.GetRestricted()
        if (installed and installed[e.Slot]) or (disabled and disabled[id])
            or not M28Conditions.SafeToUpgradeUnit(acu) then return false end
        local radius=math.max(55,1/rate+20)
        for _,enemy in brain:GetUnitsAroundPoint(threats,acu:GetPosition(),radius,'Enemy') do
            if Intel.Visible(brain,enemy) then return false end
        end
        local previous=orders and orders[1]
        M28Orders.IssueTrackedEnhancement(acu,id,false,'NemOpeningGun')
        local nextOrders=acu[M28Orders.reftiLastOrders]
        local first=nextOrders and nextOrders[1]
        if first and first~=previous and not nextOrders[2]
            and first[M28Orders.subrefiOrderType]==M28Orders.refiOrderEnhancement
            and first[M28Orders.subrefsOrderBlueprint]==id then
            first.NemesisOpeningGun=true
            acu.NemesisGunCheck=now+30
            return true
        end
        return false
    end
    HaveTelesnipeAction=function(acu,data,state,brain,team,plateau,zone)
        if opening(acu,data,state,brain,team,plateau,GetGameTimeSeconds()) then return true end
        return normal(acu,data,state,brain,team,plateau,zone)
    end
end
-- End quiet opening gun policy.

-- Nemesis optional fighter shelter 410: native evasion retains priority.
do
    local cover = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').FighterCover
    local normal = HaveTelesnipeAction
    local function distance(a,b) return M28Utilities.GetDistanceBetweenPositions(a,b) end
    HaveTelesnipeAction = function(acu,data,state,brain,team,plateau,zone)
        if not brain.NemesisAI or brain.Human or brain.M28Easy or brain.NemesisFallback
            or acu:GetAIBrain() ~= brain or not (M28Orders.bDontConsiderCombinedArmy or acu.M28Active)
            or acu.NemesisEvacuation or acu[M28UnitInfo.refbSpecialMicroActive]
            or acu[refbACUSnipeModeActive] or acu:IsUnitState('Attached') or acu:IsPaused()
            or acu:IsUnitState('Enhancing') or acu:IsUnitState('Upgrading')
            or acu:IsUnitState('Teleporting') or plateau == 0 then
            return normal(acu,data,state,brain,team,plateau,zone)
        end
        local plan = cover(brain,M28Team,M28Map,M28Overseer,M28UnitInfo,M28Utilities)
        if not plan or plan.acu ~= acu or (plan.close or 0) < 3 then
            return normal(acu,data,state,brain,team,plateau,zone)
        end
        if DoesACUWantToRun(plateau,zone,data,state,acu)
            or DoesACUWantToReturnToCoreBase(plateau,zone,data,state,acu)
            or state[M28Map.subrefbDangerousEnemiesInThisLZ]
            or (state[M28Map.subrefTThreatEnemyCombatTotal] or 0) > 0
            or M28Conditions.IsTargetNearActiveNukeTarget(acu:GetPosition(),team,65) then
            return normal(acu,data,state,brain,team,plateau,zone)
        end
        local now = GetGameTimeSeconds()
        -- Reuse only our still-current move, never a navigator's stale target.
        local orders = acu[M28Orders.reftiLastOrders]
        local first = orders and orders[1]
        local queue = acu:GetCommandQueue()
        if first and (first[M28Orders.subrefiOrderType] == M28Orders.refiOrderEnhancement
            or first[M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueTeleport) then
            return normal(acu,data,state,brain,team,plateau,zone)
        end
        if now < (acu.NemesisShelterUntil or 0) and first and first.NemesisShelter
            and first[M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueMove
            and not orders[2] and queue[1] and queue[1].commandType == 2 and not queue[2]
            and queue[1].x and queue[1].z and not queue[1].targetId
            and distance({queue[1].x,0,queue[1].z},first[M28Orders.subreftOrderPosition]) < 1
            and distance(acu:GetPosition(),first[M28Orders.subreftOrderPosition]) > 3 then return true end
        if now < (acu.NemesisShelterCheck or 0) then return normal(acu,data,state,brain,team,plateau,zone) end
        acu.NemesisShelterCheck = now + 2
        local pos = acu:GetPosition()
        local guns = brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryStructureAA + M28UnitInfo.refCategoryMAA,pos,42,'Ally')
        local best, score
        for _, gun in guns do
            if M28UnitInfo.IsUnitValid(gun) and gun:GetFractionComplete() >= 1 and not gun:IsPaused()
                and not gun:IsUnitState('Attached') and not gun:IsUnitState('Upgrading')
                and not M28UnitInfo.IsUnitUnderwater(gun) then
                local q, range = gun:GetPosition(), gun[M28UnitInfo.refiAARange] or 0
                local gap = distance(pos,q)
                -- Already under useful AA? Do not run out to a different gun.
                if range >= 18 and gap <= math.min(12,range * 0.5) then
                    return normal(acu,data,state,brain,team,plateau,zone)
                end
                if range >= 18 and gap > 6 and gap <= 42 then
                    local step = math.min(18,gap-5)
                    local goal = M28Utilities.MoveInDirection(pos,M28Utilities.GetAngleFromAToB(pos,q),step,true,true,false)
                    if goal and M28Conditions.IsLocationInPlayableArea(goal) and acu:CanPathTo(goal)
                        and distance(goal,q) <= range * 0.65
                        and not M28Conditions.IsTargetNearActiveNukeTarget(q,team,65)
                        and not M28Conditions.IsTargetNearActiveNukeTarget(goal,team,65)
                        and not M28Engineer.NemesisBuilderExposed(brain,goal,32,22,0) then
                        local value = gap - (EntityCategoryContains(categories.STRUCTURE,gun.UnitId) and 8 or 0)
                        if not score or value < score then best,score = goal,value end
                    end
                end
            end
        end
        if best then
            M28Orders.IssueTrackedMove(acu,best,3,false,'NemShelter',false)
            local issued = acu[M28Orders.reftiLastOrders]
            if issued and issued[1] and issued[1][M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueMove
                and distance(issued[1][M28Orders.subreftOrderPosition],best) < 1 then issued[1].NemesisShelter = true end
            acu.NemesisShelterUntil = now + 3
            return true
        end
        return normal(acu,data,state,brain,team,plateau,zone)
    end
end

-- Keep existing orders while the ACU's map cell is unassigned. The
-- next normal commander tick retries after the land/water handoff.
do
    local order = GetACUOrder
    GetACUOrder = function(brain,acu)
        if brain.NemesisAI then
            if brain.M28IsDefeated or not M28UnitInfo.IsUnitValid(acu) or IsDestroyed(acu) then return end
            local plateau, zone = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(acu:GetPosition())
            if not M28Map.NemesisZoneTeam(acu:GetAIBrain().M28Team,plateau,zone) then return end
        end
        return order(brain,acu)
    end
end
