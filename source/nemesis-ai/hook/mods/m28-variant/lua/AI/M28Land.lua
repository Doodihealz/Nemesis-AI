-- @NEMESIS PART ZoneCombat
-- @NEMESIS PART Recovery
-- @NEMESIS PART Battery
-- @NEMESIS PART Relief


-- Synchronize an immediate finishing shot. Units already outside actual
-- firing range keep the ordinary approach, retreat and target decisions.
do
    local Intel = import('/mods/nemesis-ai/lua/AI/NemesisIntel.lua')
    local Owner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    local tanks = M28UnitInfo.refCategoryMobileDFLand - M28UnitInfo.refCategorySkirmisher
        - categories.COMMAND - categories.EXPERIMENTAL - categories.ENGINEER
        - categories.SUBCOMMANDER - categories.ARTILLERY - categories.TECH3
    local function owned(u, brain)
        return M28UnitInfo.IsUnitValid(u) and u:GetAIBrain() == brain
            and (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
            and not u[M28UnitInfo.refbSpecialMicroActive] and not u:IsUnitState('Attached')
    end
    local function ready(u, brain, now)
        if not owned(u,brain) or not EntityCategoryContains(tanks,u.UnitId)
            or u.NemesisRecovery or u.NemesisBattery or u[refoAssignedUnitToGuard] or u[refiRaidingTargetZone]
            or u:GetFractionComplete() < 1 or u:GetHealth() < u:GetMaxHealth()*0.65
            or now-(u[M28UnitInfo.refiTimeLastTriedRetreating] or -100) < 8 then return false end
        local queue = u[M28Orders.reftiLastOrders]
        local first = queue and queue[1]
        if queue and queue[2] or (first and (first.iM28AdvanceUntil or 0)>now) then return false end
        local kind = first and first[M28Orders.subrefiOrderType]
        return not first or kind == M28Orders.refiOrderIssueMove
            or kind == M28Orders.refiOrderIssueAggressiveMove or kind == M28Orders.refiOrderIssueAttack
    end
    local function release(u,brain,now)
        local q = u[M28Orders.reftiLastOrders]
        -- The mark belongs to the exact accepted order, so replacements,
        -- appended player/delegated work and new micro are never cancelled.
        if q and q[1] and not q[2] and q[1].NemesisConverge == brain
            and (q[1].iM28AdvanceUntil or 0) <= now and owned(u,brain) then
            M28Orders.IssueTrackedClearCommands(u)
        end
    end
    -- A second commander can draw fire from the exposed one.
    local function competingTarget(brain, contacts, target, point)
        for _, other in contacts do
            if other ~= target and Intel.Visible(brain,other)
                and EntityCategoryContains(categories.COMMAND,other.UnitId)
                and not other:IsUnitState('Attached') and not M28UnitInfo.IsUnitUnderwater(other)
                and M28Utilities.GetDistanceBetweenPositions(other:GetPosition(),point) <= 65 then return true end
        end
        return false
    end
    -- Small T1 groups can keep shooting while moving across a lone ACU's
    -- escape line. Only commit a group that already has clear shots.
    local function intercept(brain,target,point,group,hp,now)
        if now > 900 or not group[3] or group[9] or hp > target:GetHealth() then return end
        local expires = brain.NemesisCutoffUntil and brain.NemesisCutoffUntil[target:GetEntityId()]
        if expires and now >= expires and now < expires+12 then return end
        local dps, continuing = 0, false
        for _,u in group do
            if not EntityCategoryContains(categories.TECH1,u.UnitId) then return end
            local q = u[M28Orders.reftiLastOrders]
            if q and q[1] and u.NemesisReliefOrder == q[1] then return end
            if q and q[1] and q[1].NemesisConverge == brain and q[1].NemesisCutoff == target then
                continuing = true
            end
            local gun = 0
            for _,w in u:GetBlueprint().Weapon or {} do
                if w.WeaponCategory == 'Direct Fire' then
                    gun = math.max(gun,(w.Damage or 0)*(w.RateOfFire or 0))
                end
            end
            if gun <= 0 then return end
            dps = dps + gun
        end
        -- Six to start. Recheck net firepower as tanks take damage or
        -- drop out of range. A smaller group can finish an existing run.
        if not group[6] and not (continuing and expires and now < expires) then return end
        if hp > 11*(dps-M28UnitInfo.GetUnitHealthRegenRate(target)) then return end
        local cover = M28UnitInfo.refCategoryDangerousToLand + categories.SHIELD + categories.COMMAND
        for _,other in brain:GetUnitsAroundPoint(cover,point,38,'Enemy') do
            if other ~= target and Intel.Visible(brain,other) then return end
        end
        local plans = {}
        local vx,_,vz = target:GetVelocity()
        -- Velocity is per tick. Lead by at most 3.2 seconds or six map units.
        local lead = math.min(32,6/math.max(0.01,math.sqrt(vx*vx+vz*vz)))
        for i,u in group do
            local p = u:GetPosition()
            local d = math.max(1,M28Utilities.GetDistanceBetweenPositions(p,point))
            local x,z = (point[1]-p[1])/d,(point[3]-p[3])/d
            local side = math.mod(i,2)==0 and 4 or -4
            local a,b = point[1]+x*4-z*side+vx*lead,point[3]+z*4+x*side+vz*lead
            local goal = {a,0,b}
            if not M28Conditions.IsLocationInPlayableArea(goal) then return end
            goal[2] = GetTerrainHeight(a,b)
            if GetSurfaceHeight(a,b) > goal[2]+0.1 or not u:CanPathTo(goal) then return end
            plans[u] = goal
        end
        return plans
    end

    local function commit(u,brain,target,goal,now)
        local old = u[M28Orders.reftiLastOrders]
        local before = old and old[1]
        if goal then
            -- The group has just passed all visibility, path and blast checks.
            -- Give an accepted move time to run before recomputing its heading.
            if before and before.NemesisConverge == brain and before.NemesisCutoff == target
                and before[M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueMove
                and (before.NemesisLeadUntil or 0) > now and not u:IsIdleState() then
                return true
            end
            M28Orders.IssueTrackedMove(u,goal,3,false,'NemInterceptACU',false)
        else
            M28Orders.IssueTrackedAttack(u,target,false,'NemConvergeACU',false)
        end
        local q = u[M28Orders.reftiLastOrders]
        local first = q and q[1]
        if not first or q[2] then return false end
        if goal then
            local pos = first[M28Orders.subreftOrderPosition]
            if first[M28Orders.subrefiOrderType] ~= M28Orders.refiOrderIssueMove or not pos
                or M28Utilities.GetDistanceBetweenPositions(goal,pos) >= 3
                or (first == before and (first.NemesisConverge ~= brain or first.NemesisCutoff ~= target)) then
                return false
            end
            first.NemesisCutoff = target
            if first ~= before then first.NemesisLeadUntil = now + 3 end
        elseif first[M28Orders.subrefiOrderType] ~= M28Orders.refiOrderIssueAttack
            or first[M28Orders.subrefoOrderUnitTarget] ~= target then
            return false
        end
        if first ~= before then first.NemesisConverge = brain end
        return true
    end

    function NemesisConvergeCommander(team, units, now)
        local brain = Owner(team,M28Team,M28Map,M28Overseer)
        if not brain or not brain.NemesisAI or not brain.M28AI or brain.BrainType ~= 'AI'
            or brain.NemesisPersonality ~= 'nemesisai' or brain.Human or brain.M28Easy
            or brain.NemesisFallback or brain.NemesisSeaUntil then return units end
        local best, shooters, goals
        local lowest = 2400.01
        local contacts = M28Team.tTeamData[team][M28Team.reftEnemyACUs] or {}
        for _, target in contacts do
            if units[2] and Intel.Visible(brain,target) and target:GetHealth() < lowest
                and EntityCategoryContains(categories.COMMAND,target.UnitId)
                and not target:IsUnitState('Attached') and not M28UnitInfo.IsUnitUnderwater(target) then
                local shield = M28UnitInfo.GetCurrentAndMaximumShield(target,true)
                local hp = target:GetHealth()+(shield or 0)
                if hp < lowest and hp <= target:GetMaxHealth()*0.20 then
                    local point = target:GetPosition()
                    if not M28Conditions.IsTargetNearActiveNukeTarget(point,team,65) then
                        local group, focusing = {},0
                        for _, u in units do
                            if ready(u,brain,now) and M28Utilities.GetDistanceBetweenPositions(u:GetPosition(),point)
                                <= (u[M28UnitInfo.refiDFRange] or 0)-1 and not M28Logic.IsShotBlocked(u,target) then
                                table.insert(group,u)
                                local q = u[M28Orders.reftiLastOrders]
                                local first = q and q[1]
                                if first and first[M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueAttack
                                    and first[M28Orders.subrefoOrderUnitTarget] == target then focusing=focusing+1 end
                            end
                        end
                        if group[2] and (hp <= 1800 or focusing >= 2) then
                            local split = competingTarget(brain,contacts,target,point)
                            local plan = not split and intercept(brain,target,point,group,hp,now)
                            if split or plan then
                                best,shooters,lowest,goals = target,group,hp,plan
                            end
                        end
                    end
                end
            end
        end
        if best then
            local _, radius, death = M28UnitInfo.GetDeathWeaponDamageAOEAndTable(best)
            if not radius or radius <= 0 or brain:GetUnitsAroundPoint(categories.COMMAND,best:GetPosition(),
                math.max(radius,(death and death.NukeOuterRingRadius) or 0)+2,'Ally')[1] then best=nil end
        end
        local accepted, count
        if best then
            accepted, count = {}, 0
            for _, u in shooters do
                if commit(u,brain,best,goals and goals[u],now) then
                    accepted[u],count = true,count+1
                end
            end
            -- A rejected move invalidates the damage estimate for the pack.
            if count < 2 or (goals and count < table.getn(shooters)) then
                accepted = nil
            elseif goals then
                -- Independent zones can be intercepting different commanders.
                local deadlines = brain.NemesisCutoffUntil or {}
                local id = best:GetEntityId()
                if now >= (deadlines[id] or 0) then deadlines[id] = now+16 end
                brain.NemesisCutoffUntil = deadlines
            end
        end
        local remaining
        for i,u in units do
            if accepted and accepted[u] then
                if not remaining then remaining={} for j=1,i-1 do remaining[j]=units[j] end end
            else
                release(u,brain,now)
                if remaining then table.insert(remaining,u) end
            end
        end
        return remaining or units
    end
end

-- Nemesis strategy, shared by standalone and mixed skirmishes.
do
    local Strategy = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua')
    local LandOwner = Strategy.LandOwner
    local standard = ConsiderAssigningRaider
    ConsiderAssigningRaider = function(factory, unit)
        if not M28UnitInfo.IsUnitValid(factory) or not M28UnitInfo.IsUnitValid(unit) then return end
        local brain = factory:GetAIBrain()
        local team = brain.M28Team
        if not brain.NemesisAI or not LandOwner(team, M28Team, M28Map, M28Overseer)
            or brain.NemesisPersonality == 'nemesisaiturtle' then return standard(factory, unit) end

        -- Divert only spare long-range units. Keep the initial production,
        -- the first two guns and any transport cargo with the main force.
        local now = GetGameTimeSeconds()
        local range = unit[M28UnitInfo.refiCombatRange] or 0
        if now < 150 or range < 28 or M28UnitInfo.GetUnitLifetimeCount(unit) < 3
            or ((factory[M28Factory.refiTotalBuildCount] or 0) < 4 and EntityCategoryContains(categories.TECH1, factory.UnitId)) then return end
        local loc = factory[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][team]
        if not loc or not loc[1] or loc[1] <= 0 or not loc[2] or loc[2] <= 0 then return end
        local plateau, zone = loc[1], loc[2]
        local zones = M28Map.tAllPlateaus[plateau][M28Map.subrefPlateauLandZones]
        local home = zones[zone][M28Map.subrefLZTeamData][team]
        if home[M28Map.subrefbDangerousEnemiesInThisLZ] or home[M28Map.subrefbLZWantsDFSupport]
            or not M28Utilities.IsTableEmpty(home[M28Map.subreftoAllNearbyEnemyT2ArtiUnits])
            or not M28Utilities.IsTableEmpty(home[M28Map.subreftEnemyFirebasesInRange]) then return end
        local raid = home[M28Map.reftRaiderSubtable]
        if not raid then
            raid = {}
            home[M28Map.reftRaiderSubtable] = raid
        end
        if (raid[M28Map.subrefiActiveRaidersCreatedByThisZone] or 0) >= 4 then return end
        local count = M28Map.subrefiPotentialRaiderUnitsSinceLastCreatedRaiderAssigned
        raid[count] = (raid[count] or 0) + 1
        local last = raid[M28Map.subrefiTimeSinceLastConstructedRaiderAssignment]
        if last and (raid[count] < 3 or now - last < 20) then return end
        for _, transport in (home[M28Map.reftoTransportsWaitingForUnits] or {}) do
            if transport[M28Air.refbCombatDrop] and (transport[M28Air.refiEngisWanted] or 0) == 0
                and (transport[M28Air.refiCombatUnitsWanted] or 0) > 0 then return end
        end
        GetRaidingZoneTarget(plateau, zone, team, range - 3)
        local target = raid[M28Map.subrefiCurRaidingZoneTarget]
        if target and not zones[target][M28Map.subrefbPacifistArea] then
            local dest = zones[target][M28Map.subrefLZTeamData][team]
            if (dest[M28Map.reftRaiderSubtable][M28Map.subrefiActiveRaidersTargetingThisZone] or 0) < 2 then
                AssignUnitAsRaiderForTargetZone(unit, target, plateau, zone)
            end
        end
    end
    -- Form up in friendly territory. The lead retains M28's choice of target
    -- and its combat micro. Guard follows the actual route, even if that changes.
    local heavy = categories.EXPERIMENTAL * categories.MOBILE * categories.LAND - M28UnitInfo.refCategoryScathis
    local screen = M28UnitInfo.refCategoryMobileDFLand - categories.EXPERIMENTAL - categories.ENGINEER
        - categories.COMMAND - categories.SUBCOMMANDER - categories.ARTILLERY - M28UnitInfo.refCategoryMobileBomb
    local function Ready(unit, now)
        if unit.Dead or unit[refoAssignedUnitToGuard] or unit[refiRaidingTargetZone]
            or unit[M28UnitInfo.refbSpecialMicroActive] or unit[M28UnitInfo.refbUnitStuckAlternating]
            or not (M28Orders.bDontConsiderCombinedArmy or unit.M28Active)
            or now - (unit[M28UnitInfo.refiTimeLastTriedRetreating] or -100) < 15
            or now - (unit[M28UnitInfo.refiLastWeaponEvent] or -100) < 5 then return false end
        local orders = unit[M28Orders.reftiLastOrders]
        local order = orders and orders[1]
        local kind = order and order[M28Orders.subrefiOrderType]
        return (not kind or ((kind == M28Orders.refiOrderIssueMove or kind == M28Orders.refiOrderIssueAggressiveMove)
            and (order.iM28AdvanceUntil or 0) <= now and not orders[2]))
            and unit:GetFractionComplete() >= 1 and unit:GetHealth() >= unit:GetMaxHealth() * 0.70
    end

    -- Hoplites fire beyond their own sight. Repeated contacts can ask for
    -- a scout every tick. A non-nil flag skips the normal membership test.
    local requestScout = ConsiderPriorityLandScoutFlag
    ConsiderPriorityLandScoutFlag = function(unit)
        if unit and unit.UnitId == 'drl0204' and unit[refbFlaggedForPriorityScout] ~= nil
            and not M28UnitInfo.IsUnitValid(unit[refoAssignedLandScout]) then
            local brain = unit:GetAIBrain()
            if brain.NemesisAI and LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) then
                unit[refbFlaggedForPriorityScout] = nil
            end
        end
        return requestScout(unit)
    end

    -- Request a spotter for the first pair moving out of radar coverage.
    -- Leave assignment and factory priorities to the regular scout planner.
    local function SpotForHoplites(state, team, plateau, zone, units, now)
        if not units[2] or now < (state.NemesisSpotterCheck or 0)
            or state[M28Map.subrefLZbCoreBase] or (state[M28Map.refiRadarCoverage] or 0) >= iIntelThresholdForPriorityScout
            or M28Team.tTeamData[team][M28Team.subrefbTeamHasOmniVision]
            or not LandOwner(team, M28Team, M28Map, M28Overseer) then return end
        state.NemesisSpotterCheck = now + 6
        local lead
        for _, unit in units do
            if unit.UnitId == 'drl0204' and not unit.Dead then
                local loc = unit[refiCurrentAssignmentPlateauAndLZ]
                if loc and loc[1] == plateau and loc[2] == zone and Ready(unit, now) and not unit:IsUnitState('Attached') then
                    local brain = unit:GetAIBrain()
                    if not brain.NemesisAI
                        or M28UnitInfo.IsUnitValid(unit[refoAssignedLandScout]) or unit[refbFlaggedForPriorityScout] then return end
                    if lead and lead:GetAIBrain() == brain
                        and M28Utilities.GetDistanceBetweenPositions(lead:GetPosition(), unit:GetPosition()) <= 25 then
                        state[M28Map.refbWantLandScout] = true
                        ConsiderPriorityLandScoutFlag(lead)
                        state.NemesisSpotterCheck = now + 25
                        return
                    end
                    lead = unit
                end
            end
        end
    end

    local function Follow(unit, lead, now)
        M28Orders.IssueTrackedGuard(unit, lead, false, 'Escort', false)
        local orders = unit[M28Orders.reftiLastOrders]
        local order = orders and orders[1]
        if order and order[M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueGuard
            and order[M28Orders.subrefoOrderUnitTarget] == lead then
            order.NemesisEscortUntil = now + 100
            return true
        end
    end

    local function FormColumn(state, team, plateau, zone, units)
        local shared = M28Team.tTeamData[team]
        if not shared[M28Team.reftoFriendlyLandExperimentals] or not CanAdvanceFromZone(state)
            or state[M28Map.subrefbDangerousEnemiesInThisLZ] or state[M28Map.subrefbLZWantsDFSupport]
            or (state[M28Map.subrefTThreatEnemyCombatTotal] or 0) > 0
            or not LandOwner(team, M28Team, M28Map, M28Overseer) then return units end
        local now = GetGameTimeSeconds()
        local lead, owner, taken, leadRank
        for _, unit in units do
            local orders = unit[M28Orders.reftiLastOrders]
            local order = orders and orders[1]
            if order and (order.NemesisEscortUntil or 0) > now and not unit.Dead
                and not unit[M28UnitInfo.refbUnitStuckAlternating]
                and M28UnitInfo.IsUnitValid(order[M28Orders.subrefoOrderUnitTarget]) then
                taken = taken or {}
                taken[unit] = true
            elseif EntityCategoryContains(heavy, unit.UnitId)
                and ((unit.NemesisMarchUntil or 0) <= now or (unit.NemesisReinforceUntil or 0) > now)
                and Ready(unit, now) then
                local brain = unit:GetAIBrain()
                local refs = unit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam]
                local loc = refs and refs[team]
                if brain.NemesisAI and not brain.Human and not brain.M28Easy and loc and loc[1] == plateau
                    and loc[2] == zone then
                    -- A column already on the march only collects reinforcements.
                    -- Among fresh leads give the strongest veteran first pick.
                    local rank = unit.BVStarted and Strategy.Veteran(unit) or 0
                    local expiry = unit.NemesisMarchUntil or 0
                    local previous = lead and (lead.NemesisMarchUntil or 0)
                    if not lead or (previous > now and expiry <= now)
                        or (previous <= now and expiry <= now and rank > leadRank)
                        or (previous == expiry and rank == leadRank and unit:GetEntityId() < lead:GetEntityId()) then
                        lead, owner, leadRank = unit, brain, rank
                    end
                end
            end
        end
        if lead then
            local pos = lead:GetPosition()
            if M28Conditions.IsTargetNearActiveNukeTarget(pos, team, 65) then return units end
            taken = taken or {}
            local party = lead.NemesisColumn
            if not party then
                party = {deadline=now + 22, members={}}
                lead.NemesisColumn = party
            end
            local count, paired, close = 0, false, 0
            for i = table.getn(party.members), 1, -1 do
                local u = party.members[i]
                local queue = u[M28Orders.reftiLastOrders]
                local first = queue and queue[1]
                if not M28UnitInfo.IsUnitValid(u) or not first or (first.NemesisEscortUntil or 0) <= now
                    or first[M28Orders.subrefoOrderUnitTarget] ~= lead then
                    table.remove(party.members, i)
                else
                    if EntityCategoryContains(heavy, u.UnitId) then paired = true else count = count+1 end
                    if M28Utilities.GetDistanceBetweenPositions(pos, u:GetPosition()) <= 30 then close = close+1 end
                end
            end
            -- Keep the other defenders free. Take at most one other experimental
            -- and six direct-fire units, never a raider, engineer or assigned guard.
            for _, unit in units do
                local buddy = not paired and EntityCategoryContains(heavy, unit.UnitId)
                if unit ~= lead and not taken[unit] and (buddy or (count < 6 and EntityCategoryContains(screen, unit.UnitId)))
                    and Ready(unit, now) and unit:GetAIBrain() == owner and (unit.NemesisMarchUntil or 0) <= now then
                    local p = unit:GetPosition()
                    local d = M28Utilities.GetDistanceBetweenPositions(pos, p)
                    if d <= 68 and NavUtils.CanPathTo(M28Map.refPathingTypeLand, p, pos) and Follow(unit, lead, now) then
                        taken[unit] = true
                        table.insert(party.members, unit)
                        if buddy then paired = true else count = count+1 end
                        if d <= 30 then close = close+1 end
                    end
                end
            end
            state.NemesisAARequest = {unit=lead, time=now}
            -- A second heavy or a conventional screen can launch immediately.
            -- Do not immobilise a lone survivor or strand a group on an island.
            if not lead.NemesisMarchUntil and now < party.deadline and close < 3 and not ((paired or leadRank > 0) and close >= 1)
                and (state[M28Map.subrefLZbCoreBase] or (state[M28Map.refiModDistancePercent] or 1) < 0.48) then
                if not party.stopped then
                    party.stopped = true
                    if lead:IsUnitState('Moving') then M28Orders.IssueTrackedClearCommands(lead) end
                end
                taken[lead] = true
            elseif (lead.NemesisMarchUntil or 0) <= now then
                -- Reinforcements leaving the factory just behind a pair can
                -- still join in the next sector. Never stop to wait twice.
                lead.NemesisMarchUntil = now + 100
                lead.NemesisReinforceUntil = now + 30
            end
        end
        if not taken then return units end
        local rest = {}
        for _, unit in units do if not taken[unit] then table.insert(rest, unit) end end
        return rest
    end

    -- Dual-role Thistles can screen the ACU against land as well as
    -- aircraft. Retain two local units for other defence requests.
    local function protectCommander(team, units)
        if not units[3] or not M28UnitInfo.IsUnitValid(units[1]) then return end
        local owner = units[1]:GetAIBrain()
        local now = GetGameTimeSeconds()
        local escort = owner.NemesisThistle and now < 850
        if not escort and (not owner.NemesisAirUntil or now >= owner.NemesisAirUntil + 300) then return end
        if now < (owner.NemesisFlakCheck or 0)
            or LandOwner(team, M28Team, M28Map, M28Overseer) ~= owner then return end
        local acu = owner[M28ACU.refoPrimaryACU]
        if not M28UnitInfo.IsUnitValid(acu) or owner:GetCurrentUnits(M28UnitInfo.refCategoryMAA) < (escort and 4 or 12)
            or owner:GetCurrentUnits(M28UnitInfo.refCategoryAirAA) >= 10 then return end
        local guards = acu[reftoAssignedMAAGuards] or {}
        local needed = escort and 10 or 5
        for _, g in guards do
            if M28UnitInfo.IsUnitValid(g) and g[refoAssignedUnitToGuard] == acu then needed = needed - 1 end
        end
        if needed <= 0 then
            owner.NemesisFlakCheck = now + 7
            return
        end
        local pos = acu:GetPosition()
        if M28Conditions.IsTargetNearActiveNukeTarget(pos, team, 65) then return end
        for i = table.getn(units), 3, -1 do
            if needed <= 0 then break end
            local u = units[i]
            if (not escort or u.UnitId == 'ual0104') and Ready(u, now) and u:GetAIBrain() == owner and not u:IsUnitState('Attached')
                and M28Utilities.GetDistanceBetweenPositions(u:GetPosition(), pos) < (escort and 100 or 65)
                and NavUtils.CanPathTo(M28Map.refPathingTypeLand, u:GetPosition(), pos) then
                acu[reftoAssignedMAAGuards] = guards
                u[refoAssignedUnitToGuard] = acu
                table.insert(guards, table.remove(units, i))
                needed = needed - 1
            end
        end
    end

    -- The AA planner normally waits for air contacts. Lend a mobile
    -- reserve to a fight on the home approach, without replacing escorts.
    local dualAA = M28UnitInfo.refCategoryMAA * (categories.TECH1 + categories.TECH2)
    local groundTargets = M28UnitInfo.refCategoryLandCombat + M28UnitInfo.refCategoryMML
        + M28UnitInfo.refCategoryMAA + categories.COMMAND
    -- Find a resource lane on either side of the expansion axis. A
    -- factory without two accessible flanks keeps its local garrison.
    local function flankNodes(post)
        local origin, mex = post.centre,post.mex
        local distance = M28Utilities.GetDistanceBetweenPositions
        local len=distance(origin,mex)
        if len<8 then return end
        local dx,dz=(mex[1]-origin[1])/len,(mex[3]-origin[3])/len
        local sides={}
        for _,p in M28Map.tMassPoints do
            local x,z=p[1]-mex[1],p[3]-mex[3]
            local advance, lateral=x*dx+z*dz,z*dx-x*dz
            local slot=lateral<0 and 1 or 2
            local score=math.abs(lateral)+math.abs(advance)
            if math.abs(lateral)>=46 and math.abs(lateral)<=99 and math.abs(advance)<32
                and (not sides[slot] or score<sides[slot].score) and M28Conditions.IsLocationInPlayableArea(p)
                and GetTerrainHeight(p[1],p[3])>=GetSurfaceHeight(p[1],p[3])
                and NavUtils.CanPathTo(M28Map.refPathingTypeLand,origin,p) then
                local angle=M28Utilities.GetAngleFromAToB(origin,mex)
                local aim=M28Utilities.MoveInDirection(p,angle,18,true,true,false)
                if not aim or not M28Conditions.IsLocationInPlayableArea(aim)
                    or not NavUtils.CanPathTo(M28Map.refPathingTypeLand,p,aim) then aim=p end
                sides[slot]={mex=p,aim=aim,score=score}
            end
        end
        if sides[1] and sides[2] then return sides end
    end

    -- Send pairs of spare Thistles down alternate lanes. Leave the
    -- commander escort, home reserve and active air defence alone.
    local function wings(brain, post, team, state, units, now)
        if not post.online or now<post.online+52 or now>post.online+495 or not M28Factory.NemesisDualRole('ual0104') then return end
        local distance=M28Utilities.GetDistanceBetweenPositions
        for i=table.getn(units),1,-1 do
            local u=units[i]
            if M28UnitInfo.IsUnitValid(u) and now<(u.NemesisWingUntil or 0) and u:GetAIBrain()==brain
                and not u[refoAssignedUnitToGuard] and not u[M28UnitInfo.refbSpecialMicroActive]
                and not u:IsIdleState() and u:GetHealth()>0.55*u:GetMaxHealth()
                and now-(u[M28UnitInfo.refiTimeLastTriedRetreating] or -100)>6 then
                table.remove(units,i)
            end
        end
        if not units[2] or now<(post.sendAfter or 0) or (state[M28Map.refiEnemyAirToGroundThreat] or 0)>0
            or not post.active or post.lanes==false then return end
        local pair={}
        for i=table.getn(units),1,-1 do
            local u=units[i]
            if M28UnitInfo.IsUnitValid(u) and u.UnitId=='ual0104' and u:GetAIBrain()==brain and not u[refoAssignedUnitToGuard]
                and not u[refiRaidingTargetZone] and not u[M28UnitInfo.refbSpecialMicroActive] and not u:IsUnitState('Attached')
                and (M28Orders.bDontConsiderCombinedArmy or u.M28Active) and u:GetFractionComplete()==1
                and u:GetHealth()>0.72*u:GetMaxHealth() and now>=(u.NemesisWingUntil or 0)
                and now-(u[M28UnitInfo.refiTimeLastTriedRetreating] or -100)>10 and distance(post.centre,u:GetPosition())<32 then
                table.insert(pair,i)
                if pair[2] then break end
            end
        end
        if not pair[2] then return end
        post.sendAfter=now+4
        local guns,screen=0,0
        for _,u in brain:GetUnitsAroundPoint(categories.uab2104+categories.ual0104,post.centre,32,'Ally') do
            if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain()==brain and u:GetFractionComplete()==1 then
                if u.UnitId=='uab2104' then guns=guns+1
                elseif now>=(u.NemesisWingUntil or 0) then screen=screen+1 end
            end
        end
        if guns<5 or screen<5 then return end
        local army=brain:GetArmyIndex()
        for _,u in brain:GetUnitsAroundPoint(categories.COMMAND+M28UnitInfo.refCategoryIndirect,post.centre,52,'Enemy') do
            local blip=M28UnitInfo.IsUnitValid(u) and u:GetBlip(army)
            if blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army) then return end
        end
        if post.lanes==nil then post.lanes=flankNodes(post) or false end
        if not post.lanes then return end
        local side=post.side or 1
        local lane=post.lanes[side]
        post.side=3-side
        if M28Conditions.IsTargetNearActiveNukeTarget(lane.aim,team,65) then return end
        for _,i in pair do
            if not NavUtils.CanPathTo(M28Map.refPathingTypeLand,units[i]:GetPosition(),lane.aim) then return end
        end
        for _,i in pair do
            local u=table.remove(units,i)
            M28Orders.IssueTrackedAggressiveMove(u,lane.aim,3,false,'NemWing',false)
            u.NemesisWingUntil=now+48
            u.NemesisReliefUntil=nil
        end
        post.sendAfter=now+20
    end

    -- Screen the exposed flank before handing the surplus to the other
    -- escort requests. Keep two at home, and count reinforcements in transit.
    local function reinforce(team, state, units)
        if not M28UnitInfo.IsUnitValid(units[1]) then return end
        local brain = units[1]:GetAIBrain()
        local post = brain.NemesisOutpost
        if not post or not brain.NemesisCloseFront or not brain.NemesisSeeker or not brain.NemesisAI
            or brain.Human or brain.NemesisFallback or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive
            or LandOwner(team,M28Team,M28Map,M28Overseer) ~= brain then return end
        local now = GetGameTimeSeconds()
        if now < post.start+20 or now > post.start+660 then return end
        local dist = M28Utilities.GetDistanceBetweenPositions
        if now >= (post.check or 0) then
            post.check = now+3
            local site = brain:GetUnitsAroundPoint(categories.uab2104,post.gun,3,'Ally')[1]
            if not site and post.centre then site = brain:GetUnitsAroundPoint(categories.uab2104,post.centre,20,'Ally')[1] end
            post.active = M28UnitInfo.IsUnitValid(site) and site:GetAIBrain()==brain
                and not M28Conditions.IsTargetNearActiveNukeTarget(post.gun,team,65)
        end
        wings(brain,post,team,state,units,now)
        if not units[1] then return end
        if not post.active then return end
        local home = M28Map.GetPlayerStartPosition(brain)
        local send = now >= (post.nextGroup or 0)
        local roster = post.relief or {}
        if send then
            for i=table.getn(roster),1,-1 do
                local u = roster[i]
                if not M28UnitInfo.IsUnitValid(u) or u:GetAIBrain() ~= brain or now >= (u.NemesisReliefUntil or 0)
                    or u[refoAssignedUnitToGuard] or u:GetHealth() < 0.5*u:GetMaxHealth() then table.remove(roster,i) end
            end
        end
        local sent = 0
        for i=table.getn(units),1,-1 do
            local u = units[i]
            if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain()==brain and not u[refoAssignedUnitToGuard] and not u[refiRaidingTargetZone]
                and not u[M28UnitInfo.refbSpecialMicroActive] and not u:IsUnitState('Attached')
                and now - (u[M28UnitInfo.refiTimeLastTriedRetreating] or -100) > 8
                and (M28Orders.bDontConsiderCombinedArmy or u.M28Active) and u:GetFractionComplete()==1
                and u:GetHealth() >= 0.65*u:GetMaxHealth() and EntityCategoryContains(dualAA,u.UnitId)
                and M28Factory.NemesisDualRole(u.UnitId) then
                local pos = u:GetPosition()
                local near = dist(pos,post.gun) < 28
                if now < (u.NemesisReliefUntil or 0) and (near or not u:IsIdleState()) then
                    table.remove(units,i)
                elseif send and sent<2 and table.getn(roster)<5 and now >= (u.NemesisReliefUntil or 0)
                    and (near or (i>2 and dist(pos,home)<86 and (state[M28Map.refiEnemyAirToGroundThreat] or 0)<=0)) then
                    local angle = M28Utilities.GetAngleFromAToB(post.gun,post.mex)
                    local aim = M28Utilities.MoveInDirection(post.gun,angle+72*table.getn(roster),8,true,true,false)
                    if aim and not M28Conditions.IsTargetNearActiveNukeTarget(aim,team,65)
                        and NavUtils.CanPathTo(M28Map.refPathingTypeLand,pos,aim) then
                        M28Orders.IssueTrackedMove(u,aim,3,false,'NemRelief',false)
                        u.NemesisReliefUntil=now+(near and 25 or 68)
                        table.insert(roster,u)
                        table.remove(units,i)
                        sent=sent+1
                    end
                end
            end
        end
        post.relief=roster
        if sent>0 then post.nextGroup=now+8 end
    end

    local function supportGround(team, state, units)
        if not units[3] or not M28UnitInfo.IsUnitValid(units[1]) then return end
        local owner = units[1]:GetAIBrain()
        if not owner.NemesisAI or owner.Human or owner.NemesisFallback
            or LandOwner(team, M28Team, M28Map, M28Overseer) ~= owner
            or (state[M28Map.refiEnemyAirToGroundThreat] or 0) > 0 then return end
        local now = GetGameTimeSeconds()
        -- Keep the order for a short time, then release the vehicles back
        -- to local control. The stock planner still sees the first two.
        for i = table.getn(units), 3, -1 do
            local u = units[i]
            if u.NemesisCoverUntil and now < u.NemesisCoverUntil and M28UnitInfo.IsUnitValid(u)
                and not u:IsIdleState() and not u[refoAssignedUnitToGuard] and not u[M28UnitInfo.refbSpecialMicroActive]
                and u:GetHealth() >= u:GetMaxHealth() * 0.5 then
                table.remove(units, i)
            end
        end
        if not units[3] or now < (state.NemesisCoverAfter or 0) then return end
        state.NemesisCoverAfter = now + 3
        local home = M28Map.GetPlayerStartPosition(owner)
        local vehicles = {}
        for i = table.getn(units), 3, -1 do
            local u = units[i]
            if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain() == owner and EntityCategoryContains(dualAA, u.UnitId)
                and not u[refoAssignedUnitToGuard] and not u[refiRaidingTargetZone]
                and not u[M28UnitInfo.refbSpecialMicroActive] and not u:IsUnitState('Attached')
                and (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
                and now - (u[M28UnitInfo.refiTimeLastTriedRetreating] or -100) > 8
                and u:GetFractionComplete() == 1 and u:GetHealth() >= u:GetMaxHealth() * 0.65
                and M28Utilities.GetDistanceBetweenPositions(home, u:GetPosition()) <= 85
                and M28Factory.NemesisDualRole(u.UnitId) then
                table.insert(vehicles, i)
                if table.getn(vehicles) >= 10 then break end
            end
        end
        if not vehicles[1] then return end
        local army, target, best = owner:GetArmyIndex(), nil, 999
        for _, enemy in owner:GetUnitsAroundPoint(groundTargets, home, 135, 'Enemy') do
            local blip = M28UnitInfo.IsUnitValid(enemy) and enemy:GetBlip(army)
            if blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army) then
                local p = enemy:GetPosition()
                local score = M28Utilities.GetDistanceBetweenPositions(home, p)
                if EntityCategoryContains(M28UnitInfo.refCategoryMML, enemy.UnitId) then score = score - 22
                elseif EntityCategoryContains(categories.COMMAND, enemy.UnitId) then score = score + 12 end
                if score < best then target, best = p, score end
            end
        end
        if not target or M28Conditions.IsTargetNearActiveNukeTarget(target, team, 65) then return end
        -- Push into firing range, short of the target. Never chase a
        -- retreating unit into its base or clump on the ACU's position.
        local angle = M28Utilities.GetAngleFromAToB(target, home)
        local distance = M28Utilities.GetDistanceBetweenPositions(home, target)
        for n, i in vehicles do
            local u = units[i]
            local pos = u:GetPosition()
            local reach = EntityCategoryContains(categories.TECH2, u.UnitId) and 32 or 27
            if M28Utilities.GetDistanceBetweenPositions(pos, target) > reach + 3 then
                local aim = M28Utilities.MoveInDirection(target, angle + (math.mod(n,3)-1)*14, math.min(reach, distance*0.55), true,true,false)
                if NavUtils.CanPathTo(M28Map.refPathingTypeLand, pos, aim) then
                    M28Orders.IssueTrackedAggressiveMove(u, aim, 3, false, 'NemGroundScreen', false)
                    u.NemesisCoverUntil = now + 12
                    table.remove(units, i)
                end
            end
        end
    end

    -- The zone snapshot can still contain a gun commander killed earlier
    -- this tick. Do not attach a new scout to a destroyed game object.
    local manageScouts = ManageLandZoneScouts
    ManageLandZoneScouts = function(data,state,team,plateau,zone,scouts,requests)
        if scouts and scouts[1] and LandOwner(team,M28Team,M28Map,M28Overseer) then
            local function prune(list)
                if not list then return end
                for i=table.getn(list),1,-1 do
                    local u=list[i]
                    if not M28UnitInfo.IsUnitValid(u) or u:BeenDestroyed() then table.remove(list,i) end
                end
            end
            prune(state[M28Map.subrefAlliedACU])
            prune(state[M28Map.reftoUnitsWantingPriorityScouts])
        end
        return manageScouts(data,state,team,plateau,zone,scouts,requests)
    end

    -- Keep the two fights separate. Thistles near the outpost can
    -- intercept launchers beyond Seeker range. A larger home group can
    -- finish a retreat through the pass without exposing our commander.
    local function intercept(team,state,units)
        if not M28UnitInfo.IsUnitValid(units[1]) then return end
        local brain=units[1]:GetAIBrain()
        local line,post=brain.NemesisPass,brain.NemesisOutpost
        if not line or not line.goal or not post or not post.online or not brain.NemesisAI
            or not brain.NemesisSeeker or not brain.NemesisCloseFront or brain.Human or brain.M28Easy then return end
        local now=GetGameTimeSeconds()
        if now<300 or now>960 then return end
        local army,dist=brain:GetArmyIndex(),M28Utilities.GetDistanceBetweenPositions
        local function seen(v)
            local blip=M28UnitInfo.IsUnitValid(v) and v:GetBlip(army)
            return blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army)
                and IsEnemy(army,v:GetAIBrain():GetArmyIndex())
        end
        local ready=not brain.NemesisFallback and not brain.NemesisSeaUntil and now<940
            and not M28Overseer.bNoRushActive and not M28Overseer.bPacifistModeActive
            and (state[M28Map.refiEnemyAirToGroundThreat] or 0)<=0
            and LandOwner(team,M28Team,M28Map,M28Overseer)==brain and M28Factory.NemesisDualRole('ual0104')
        if ready and now>=(line.checkTargets or 0) then
            line.checkTargets=now+3
            line.intercept,line.finish=nil,nil
            local best=76
            for _,v in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryMML,post.centre,76,'Enemy') do
                if seen(v) then
                    local p=v:GetPosition()
                    local d=dist(post.centre,p)
                    if d<best and not M28Conditions.IsTargetNearActiveNukeTarget(p,team,65) then
                        line.intercept,best=v,d
                    end
                end
            end
            -- Help the battery finish a retreating commander without
            -- pulling the ACU or the home screen away from the pass.
            local weak=5000
            for _,v in brain:GetUnitsAroundPoint(categories.COMMAND,post.centre,80,'Enemy') do
                if seen(v) and v:GetHealth()<weak and not v.MyShield
                    and not M28Conditions.IsTargetNearActiveNukeTarget(v:GetPosition(),team,65) then
                    line.intercept,weak=v,v:GetHealth()
                end
            end
            local hp=7400
            for _,v in brain:GetUnitsAroundPoint(categories.COMMAND,line.node,94,'Enemy') do
                if seen(v) and v:GetHealth()<hp and not v.MyShield and dist(v:GetPosition(),line.goal)<dist(line.node,line.goal)
                    and not M28Conditions.IsTargetNearActiveNukeTarget(v:GetPosition(),team,65) then
                    line.finish,hp=v,v:GetHealth()
                end
            end
        end
        if not line.finish and not line.intercept and now>=(line.committed or 0) then return end
        for i=table.getn(units),1,-1 do
            local u=units[i]
            if u.UnitId=='ual0104' and M28UnitInfo.IsUnitValid(u) and u:GetAIBrain()==brain
                and not u[M28UnitInfo.refbSpecialMicroActive] and (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
                and not u:IsUnitState('Attached') and u:GetFractionComplete()==1 then
                local pos=u:GetPosition()
                local near=dist(pos,post.centre)<54
                local target=near and line.intercept or line.finish
                local orders=u[M28Orders.reftiLastOrders]
                local order=orders and orders[1]
                local active=order and order.NemesisIntercept
                if ready and not u[refoAssignedUnitToGuard] and not u[refiRaidingTargetZone] and not (orders and orders[2])
                    and now>=(u.NemesisWingUntil or 0) and now-(u[M28UnitInfo.refiTimeLastTriedRetreating] or -100)>6
                    and u:GetHealth()>0.55*u:GetMaxHealth() and seen(target)
                    and ((near and target==line.intercept and dist(pos,target:GetPosition())<79)
                        or (not near and dist(pos,line.node)<75 and dist(pos,target:GetPosition())<62 and now>=(u.NemesisReliefUntil or 0)))
                    -- The two-unit reserve belongs at home. An isolated
                    -- pair already defending the outpost can finish a
                    -- badly damaged commander before it escapes the guns.
                    and (active or ((i>2 or (near and EntityCategoryContains(categories.COMMAND,target.UnitId)
                        and target:GetHealth()<=3200 and dist(pos,target:GetPosition())<=46))
                        and NavUtils.CanPathTo('Land',pos,target:GetPosition()))) then
                    if not active or order[M28Orders.subrefoOrderUnitTarget]~=target then
                        M28Orders.IssueTrackedAttack(u,target,false,'NemInterceptAA',false)
                        orders=u[M28Orders.reftiLastOrders]
                        order=orders and orders[1]
                        if order and order[M28Orders.subrefoOrderUnitTarget]==target then order.NemesisIntercept=true end
                    end
                    line.committed=now+18
                    table.remove(units,i)
                elseif active then M28Orders.IssueTrackedClearCommands(u) end
            end
        end
    end

    -- Use the normal land cycle. Seekers otherwise take unrelated air
    -- targets while a commander crosses several overlapping firing arcs.
    local function focusPost(brain,team,post)
        if not post.online or not post.centre or not brain.NemesisSeeker or not brain.NemesisCloseFront
            or not brain.NemesisAI or brain.Human or brain.M28Easy or brain.NemesisFallback or brain.NemesisSeaUntil
            or LandOwner(team,M28Team,M28Map,M28Overseer)~=brain or not M28Factory.NemesisDualRole('uab2104') then return end
        local army=brain:GetArmyIndex()
        local contacts={}
        local dist=M28Utilities.GetDistanceBetweenPositions
        for _,v in brain:GetUnitsAroundPoint(categories.COMMAND,post.centre,68,'Enemy') do
            local blip=M28UnitInfo.IsUnitValid(v) and v:GetBlip(army)
            if blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army) and IsEnemy(army,v:GetAIBrain():GetArmyIndex()) then
                local p=v:GetPosition()
                if not M28Conditions.IsTargetNearActiveNukeTarget(p,team,65) then
                    table.insert(contacts,{target=v,pos=p,hp=v:GetHealth(),count=0})
                end
            end
        end
        if not contacts[1] and not post.focus then return end
        local guns={}
        for _,u in brain:GetUnitsAroundPoint(categories.uab2104,post.centre,21,'Ally') do
            if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain()==brain and u:GetFractionComplete()==1
                and (M28Orders.bDontConsiderCombinedArmy or u.M28Active) and not u[M28UnitInfo.refbSpecialMicroActive] then
                local pos=u:GetPosition()
                local gun={unit=u,options={}}
                table.insert(guns,gun)
                for _,c in contacts do
                    if dist(pos,c.pos)<43.5 then
                        c.count=c.count+1
                        table.insert(gun.options,c)
                    end
                end
            end
        end
        post.focus=nil
        for _,gun in guns do
            local u=gun.unit
            local list=u[M28Orders.reftiLastOrders]
            local current=list and list[1]
            if not current or (current.NemesisPostFire and not list[2]) or (u:IsIdleState() and not list[2]) then
                local target,best=nil,nil
                for _,c in gun.options do
                    local score=c.hp/c.count
                    if not best or score<best then best,target=score,c.target end
                end
                if target then
                    if not current or not current.NemesisPostFire or current[M28Orders.subrefoOrderUnitTarget]~=target or u:IsIdleState() then
                        M28Orders.IssueTrackedAttack(u,target,false,'NemPostFire',false)
                        list=u[M28Orders.reftiLastOrders]
                        if list and list[1] and list[1][M28Orders.subrefoOrderUnitTarget]==target then list[1].NemesisPostFire=true end
                    end
                    post.focus=true
                elseif current and current.NemesisPostFire then
                    M28Orders.IssueTrackedClearCommands(u)
                end
            end
        end
    end

    -- A shield recharge and a lost strength comparison can both request a
    -- retreat past spawn. Fall back to the guns covering this pass instead.
    -- A zone-level retreat need not drag a healthy group away from
    -- its targets. Reassess locally, at most once per tank per two seconds.
    local function standGround(brain,line,u,pos,home,team,now)
        if now>1150 or brain.M28Easy or M28Map.bIsCampaignMap or M28Overseer.bNoRushActive
            or M28Overseer.bPacifistModeActive or u[refoAssignedUnitToGuard] or u[refiRaidingTargetZone]
            or u:GetHealth()<0.83*u:GetMaxHealth() or not u.MyShield then return end
        local current,maximum=M28UnitInfo.GetCurrentAndMaximumShield(u)
        if current<math.max(180,0.50*maximum) then return end
        local dist=M28Utilities.GetDistanceBetweenPositions
        if now<(u.NemesisCheckLine or 0) then
            local pad=u.NemesisPoint
            if pad and not M28Conditions.IsTargetNearActiveNukeTarget(pad,team,65) then return pad end
            return
        end
        u.NemesisCheckLine=now+2
        u.NemesisPoint=nil
        local near=dist(pos,home)
        local support=0
        for _,v in brain:GetUnitsAroundPoint(categories.ual0202+categories.uab2301+categories.uab2104,pos,23,'Ally') do
            if v~=u and M28UnitInfo.IsUnitValid(v) and v:GetFractionComplete()==1 and v:GetAIBrain()==brain
                and not v:IsUnitState('Attached') then
                support=support+1
                if support>=2 then break end
            end
        end
        if support<2 then return end
        -- Defend from firing range. A fallback request on its own
        -- is not evidence of an opening to drive deeper into the base.
        local pad
        if dist(pos,line.node)<55 then
            pad=M28Utilities.MoveInDirection(pos,line.angle,2,true,true,false)
        elseif near<=38 and dist(pos,line.node)>15 then
            pad=M28Utilities.MoveInDirection(pos,M28Utilities.GetAngleFromAToB(pos,line.node),10,true,true,false)
        end
        if pad and M28Conditions.IsLocationInPlayableArea(pad) and not M28Conditions.IsTargetNearActiveNukeTarget(pad,team,65)
            and NavUtils.CanPathTo('Land',pos,pad) then
            u.NemesisPoint=pad
            return pad
        end
    end

    local function tankRally(brain,line,u,dest)
        local team=brain.M28Team
        local now=GetGameTimeSeconds()
        if now<480 or not line.node or not line.goal or not brain.NemesisAI or brain.Human
            or not brain.NemesisCloseFront or not brain.NemesisSeeker or brain.NemesisFallback or brain.NemesisSeaUntil
            or LandOwner(team,M28Team,M28Map,M28Overseer)~=brain or not M28UnitInfo.IsUnitValid(u)
            or u:GetFractionComplete()~=1 or u:GetHealth()<u:GetMaxHealth()*0.55 or u:IsUnitState('Attached')
            or u[M28UnitInfo.refbSpecialMicroActive] or not (M28Orders.bDontConsiderCombinedArmy or u.M28Active) then return end
        local dist=M28Utilities.GetDistanceBetweenPositions
        local home=M28Map.GetPlayerStartPosition(brain)
        local pos=u:GetPosition()
        if dist(pos,line.node)>90 or dist(dest,home)>52 or M28Conditions.IsTargetNearActiveNukeTarget(pos,team,65) then return end
        local press=standGround(brain,line,u,pos,home,team,now)
        if press then return press,true end
        if now>=(line.coverCheck or 0) then
            line.coverCheck=now+2
            line.cover=brain:GetUnitsAroundPoint(categories.uab2301+categories.uab2104+categories.COMMAND,line.node,46,'Ally')
        end
        local anchor,best=nil,91
        for _,g in line.cover do
            if M28UnitInfo.IsUnitValid(g) and g:GetAIBrain()==brain and g:GetFractionComplete()==1 then
                local p=g:GetPosition()
                local score=dist(pos,p)+(g.UnitId=='uab2301' and 0 or g.UnitId=='uab2104' and 11 or 18)
                if score<best and dist(p,home)<dist(pos,home)+15 and dist(p,home)>18 then
                    anchor,best=p,score
                end
            end
        end
        -- If the line has been overrun, defend the approach to the factories.
        local bearing=anchor and M28Utilities.GetAngleFromAToB(anchor,home) or M28Utilities.GetAngleFromAToB(home,line.node)
        local pad=M28Utilities.MoveInDirection(anchor or home,bearing+16*(math.mod(u:GetEntityId(),7)-3),anchor and 7 or 17,true,true,false)
        if M28Conditions.IsLocationInPlayableArea(pad) and not M28Conditions.IsTargetNearActiveNukeTarget(pad,team,65)
            and NavUtils.CanPathTo('Land',pos,pad) then return pad end
    end

    -- Cover the builder's advance. Suppress exposed siege weapons, then
    -- dismantle production before spending another volley on a healthy ACU.
    local siegeTargets=categories.LAND*categories.MOBILE*categories.INDIRECTFIRE
    if categories.bel0109 then siegeTargets=siegeTargets+categories.bel0109 end
    local production=categories.FACTORY*categories.STRUCTURE
    local turrets=categories.STRUCTURE*(categories.DIRECTFIRE+categories.INDIRECTFIRE+categories.ANTIAIR)
    local baseEconomy=categories.STRUCTURE*(categories.MASSEXTRACTION+categories.ENERGYPRODUCTION)
    local function siegePass(brain,team,now)
        local line=brain.NemesisPass
        if not line or not line.node or not line.goal or not brain.NemesisAI or not brain.NemesisSeeker
            or not brain.NemesisCloseFront or brain.Human or brain.M28Easy or brain.NemesisFallback or brain.NemesisSeaUntil
            or now<260 or (now>770 and not line.salvo) or now<(line.scan or 0)
            or LandOwner(team,M28Team,M28Map,M28Overseer)~=brain then return end
        line.scan=now+1
        local army=brain:GetArmyIndex()
        local dist=M28Utilities.GetDistanceBetweenPositions
        local length=dist(line.node,line.goal)
        if length>160 then return end
        local contacts={}
        if now<=770 then
            for _,v in brain:GetUnitsAroundPoint(siegeTargets+turrets+production+baseEconomy+categories.COMMAND,line.goal,length,'Enemy') do
                local blip=M28UnitInfo.IsUnitValid(v) and v:GetBlip(army)
                if blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army) and IsEnemy(army,v:GetAIBrain():GetArmyIndex()) then
                    local p=v:GetPosition()
                    local hp=v:GetHealth()
                    local rank=EntityCategoryContains(siegeTargets,v.UnitId) and 1
                        or EntityCategoryContains(turrets,v.UnitId) and 1.5
                        or EntityCategoryContains(production,v.UnitId) and 2
                        or EntityCategoryContains(baseEconomy,v.UnitId) and 3
                        or (hp<=7400 and not v.MyShield) and 0
                    if rank and not M28Conditions.IsTargetNearActiveNukeTarget(p,team,65) then
                        table.insert(contacts,{target=v,pos=p,rank=rank,count=0,hp=hp})
                    end
                end
            end
        end
        local previous=line.bombard
        line.bombard,line.fireBase=nil,nil
        if not contacts[1] and not line.salvo then return end
        line.salvo=nil
        for _,u in brain:GetUnitsAroundPoint(categories.uab2104+categories.uab2301,line.node,math.min(100,length),'Ally') do
            if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain()==brain and u:GetFractionComplete()==1
                and (M28Orders.bDontConsiderCombinedArmy or u.M28Active) and not u[M28UnitInfo.refbSpecialMicroActive] then
                local pos=u:GetPosition()
                local orders=u[M28Orders.reftiLastOrders]
                local order=orders and orders[1]
                if (not order or (not orders[2] and (order.NemesisSiege or u:IsIdleState())))
                    and dist(pos,line.node)+dist(pos,line.goal)<length+15 then
                    local pick,best
                    for _,c in contacts do
                        local d=dist(pos,c.pos)
                        -- Do not steer the assault past a nearly defeated
                        -- commander to attack a factory behind it. Only
                        -- take this shot inside a covering gun's radius.
                        local finish=c.rank==0 and c.hp<=3600
                        local prev=line.bombard
                        -- A few more shots can finish a retreating ACU.
                        -- The short pursuit only continues a visible target
                        -- from the same battery. Never refresh it outside cover.
                        local follow=finish and c.hp<=1200 and d<53 and previous and previous.finish
                            and previous.target==c.target and previous.gun==u and now<previous.stop
                            and now<previous.untilTime
                        if (d<42 or follow) and (c.rank==2 or finish) and (not prev or (finish and not prev.finish)
                            or (finish==prev.finish and d<prev.distance)) then
                            line.bombard={target=c.target,gun=u,stop=now+2,distance=d,slots={},finish=finish,
                                untilTime=d<42 and now+7 or previous.untilTime,
                                angle=M28Utilities.GetAngleFromAToB(c.pos,pos)}
                        end
                        -- A Fervor can shell a hardpoint without sending the
                        -- commander and its escort into point-blank fire.
                        -- Share the gun commander's current hardpoint with
                        -- the artillery, even if it is beyond the Seeker ring.
                        if c.target==line.triad and now<(line.breachUntil or 0) and d<82
                            and (not line.fireBase or d<line.fireBase.priority) then
                            line.fireBase={target=c.target,gun=u,stop=now+2,distance=d,slots={},breach=true,
                                angle=M28Utilities.GetAngleFromAToB(c.pos,pos),priority=d}
                        end
                        if d<42 and c.rank>1 and (c.rank<3 or dist(c.pos,line.goal)<38) then
                            local priority=c.rank*100+d
                            if not line.fireBase or priority<line.fireBase.priority then
                                line.fireBase={target=c.target,gun=u,stop=now+2,distance=d,slots={},
                                    angle=M28Utilities.GetAngleFromAToB(c.pos,pos),priority=priority}
                            end
                        end
                        local score=c.rank*100+d+c.hp/500
                        if (not best or score<best) and d<(u.UnitId=='uab2301' and 49 or 43)
                            and (c.rank~=1 or c.count<2) and not brain:CheckBlockingTerrain(pos,c.pos,'None') then
                            pick,best=c,score
                        end
                    end
                    if pick then
                        pick.count=pick.count+1
                        if not order or order[M28Orders.subrefoOrderUnitTarget]~=pick.target or u:IsIdleState() then
                            M28Orders.IssueTrackedAttack(u,pick.target,false,'NemSiege',false)
                            orders=u[M28Orders.reftiLastOrders]
                            if orders and orders[1] and orders[1][M28Orders.subrefoOrderUnitTarget]==pick.target then orders[1].NemesisSiege=true end
                        end
                        line.salvo=true
                    elseif order and order.NemesisSiege then
                        M28Orders.IssueTrackedClearCommands(u)
                    end
                end
            end
        end
    end

    -- Fervors share the active Seeker battery's sightings. Fire from
    -- its umbrella and break off if the factory or the gun is lost.
    local function shellGroup(team,units,now,brain,line,shot,artillery)
        if now<260 or now>772 or not units[1] then return units end
        if not shot or now>=shot.stop or not M28UnitInfo.IsUnitValid(shot.gun) or shot.gun:GetAIBrain()~=brain
            or not M28UnitInfo.IsUnitValid(shot.target) or not IsEnemy(brain:GetArmyIndex(),shot.target:GetAIBrain():GetArmyIndex()) then return units end
        local blip=shot.target:GetBlip(brain:GetArmyIndex())
        if not blip or not blip:IsSeenNow(brain:GetArmyIndex()) or blip:IsKnownFake(brain:GetArmyIndex()) then return units end
        local target=shot.target:GetPosition()
        local anchor=shot.gun:GetPosition()
        local dist=M28Utilities.GetDistanceBetweenPositions
        local rest
        for i,u in units do
            local active=false
            local gun=artillery~=false and u.UnitId=='ual0103'
            local assault=artillery~=true and now>=420 and (u.UnitId=='ual0202' or u.UnitId=='ual0201' or (u.UnitId=='ual0104' and M28Factory.NemesisDualRole(u.UnitId)))
            if (gun or assault) and M28UnitInfo.IsUnitValid(u) and u:GetAIBrain()==brain and u:GetFractionComplete()==1
                and not u[M28UnitInfo.refbSpecialMicroActive] and (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
                and not u:IsUnitState('Attached') and not u[refiRaidingTargetZone] and not u[refoAssignedUnitToGuard]
                and u:GetHealth()>=0.70*u:GetMaxHealth() and now-(u[M28UnitInfo.refiTimeLastTriedRetreating] or -100)>5 then
                local p=u:GetPosition()
                local orders=u[M28Orders.reftiLastOrders]
                if (not orders or not orders[2]) and dist(p,line.node)<80 and dist(p,anchor)<95 then
                    local close=dist(p,target)
                    if (gun and (close<29.5 or (shot.breach and close<82 and NavUtils.CanPathTo('Land',p,target)))) or (assault and close<78 and dist(p,anchor)<57 and NavUtils.CanPathTo('Land',p,anchor)) then
                        local order=orders and orders[1]
                        if not order or order[M28Orders.subrefoOrderUnitTarget]~=shot.target or u:IsIdleState() then
                            M28Orders.IssueTrackedAttack(u,shot.target,false,gun and 'NemBombard' or 'NemBreach',false)
                        end
                        active=true
                    elseif gun and not shot.finish then
                        -- Five firing positions are shared by the battery.
                        -- A tracked move owns a slot only while it is still
                        -- the first order, with the same two endpoints.
                        local slot=math.mod(u:GetEntityId(),5)
                        local current=orders and orders[1]
                        if current and current.NemesisGunTarget==shot.target and current.NemesisGunAnchor==shot.gun
                            and current[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueMove
                            and not u:IsIdleState() and u:IsUnitState('Moving') then
                            active=true
                        else
                            local pos=shot.slots[slot]
                            if pos==nil then
                                -- The factory may be closer to the Seeker than
                                -- the artillery's range. Stay under its cover.
                                local reach=math.min(27,shot.distance+11)
                                pos=M28Utilities.MoveInDirection(target,shot.angle+8*(slot-2),reach,true,true,false)
                                if dist(pos,anchor)>18 or not M28Conditions.IsLocationInPlayableArea(pos)
                                    or M28Conditions.IsTargetNearActiveNukeTarget(pos,team,65) then pos=false end
                                shot.slots[slot]=pos
                            end
                            if pos and NavUtils.CanPathTo('Land',p,pos) then
                                M28Orders.IssueTrackedMove(u,pos,3,false,'NemGunLine',false)
                                orders=u[M28Orders.reftiLastOrders]
                                current=orders and orders[1]
                                if current and current[M28Orders.subrefiOrderType]==M28Orders.refiOrderIssueMove
                                    and dist(current[M28Orders.subreftOrderPosition],pos)<3 then
                                    current.NemesisGunTarget=shot.target
                                    current.NemesisGunAnchor=shot.gun
                                    active=true
                                end
                            end
                        end
                    end
                end
            end
            if active then
                if not rest then
                    rest={}
                    for j=1,i-1 do rest[j]=units[j] end
                end
            elseif rest then table.insert(rest,u) end
        end
        return rest or units
    end

    local function shellFactory(team,units,now)
        if now<260 or now>772 or not units[1] then return units end
        local brain=LandOwner(team,M28Team,M28Map,M28Overseer)
        local line=brain and brain.NemesisPass
        if not line then return units end
        local order,fire=line.bombard,line.fireBase
        if fire and (not order or (not order.finish and fire.target~=order.target)) then
            units=shellGroup(team,units,now,brain,line,fire,true)
            if not order or not units[1] then return units end
            return shellGroup(team,units,now,brain,line,order,false)
        end
        return shellGroup(team,units,now,brain,line,order,nil)
    end

    -- Keep most tanks on the main front. Send a single group through
    -- the pass when a battery of visible missile launchers sets up.
    local function counterBattery(brain,team,now)
        local line=brain.NemesisPass
        if not line or not line.node or now<575 or now<(line.huntCheck or 0) then return end
        line.huntCheck=now+2
        local prev=line.hunt
        line.hunt=nil
        if now>1150 or not brain.NemesisAI or brain.Human or brain.M28Easy or not brain.NemesisSeeker
            or brain.NemesisFallback or brain.NemesisSeaUntil or not brain.NemesisCloseFront
            or M28Map.bIsCampaignMap or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive
            or LandOwner(team,M28Team,M28Map,M28Overseer)~=brain or not M28UnitInfo.refCategoryMML then return end
        local army=brain:GetArmyIndex()
        local home=M28Map.GetPlayerStartPosition(brain)
        local dist=M28Utilities.GetDistanceBetweenPositions
        local target,best,count=nil,85,0
        for _,v in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryMML*categories.INDIRECTFIRE-categories.COMMAND,line.node,85,'Enemy') do
            local b=M28UnitInfo.IsUnitValid(v) and v:GetBlip(army)
            if b and b:IsSeenNow(army) and not b:IsKnownFake(army) and IsEnemy(army,v:GetArmy()) then
                local d=dist(line.node,v:GetPosition())
                if prev and prev.target==v then d=d-8 end
                if d<best then target,best=v,d end
                count=count+1
            end
        end
        if not target or (not prev and (count<2 or best>73 or now<(line.huntAfter or 0))) then return end
        local dest=target:GetPosition()
        if M28Conditions.IsTargetNearActiveNukeTarget(dest,team,65) or not NavUtils.CanPathTo('Land',line.node,dest) then return end
        local selected={}
        local total,chosen=0,0
        for _,u in brain:GetListOfUnits(categories.ual0202,false,true) do
            if M28UnitInfo.IsUnitValid(u) and u:GetFractionComplete()==1 and u:GetAIBrain()==brain
                and (M28Orders.bDontConsiderCombinedArmy or u.M28Active) and not u:IsUnitState('Attached') then
                total=total+1
                if not u[refoAssignedUnitToGuard] and not u[refiRaidingTargetZone] and u:GetHealth()>=0.70*u:GetMaxHealth()
                    and not u[M28UnitInfo.refbSpecialMicroActive] then
                    local p=u:GetPosition()
                    local d=dist(p,dest)
                    local keep=prev and prev.group[u]
                    if d<96 and (keep or (dist(p,home)<85 and d<dist(home,dest)+6))
                        and (not u.MyShield or M28UnitInfo.GetCurrentAndMaximumShield(u,true)>250)
                        and not M28Conditions.IsTargetNearActiveNukeTarget(p,team,65) then
                        table.insert(selected,{unit=u,score=d-(keep and 120 or 0)})
                    end
                end
            end
        end
        local n=math.min(7,math.floor(total*0.5),table.getn(selected))
        if n<(prev and 3 or 4) then
            if prev then line.huntAfter=now+12 end
            return
        end
        table.sort(selected,function(a,b) return a.score<b.score end)
        local group={}
        for i=1,n do group[selected[i].unit]=true end
        line.hunt={group=group,target=target,stop=now+4}
    end

    local function sendBatteryHunters(team,units,now)
        if now<575 or now>1154 or not units[1] then return units end
        local brain=LandOwner(team,M28Team,M28Map,M28Overseer)
        local hunt=brain and brain.NemesisPass and brain.NemesisPass.hunt
        if not hunt or now>=hunt.stop or not M28UnitInfo.IsUnitValid(hunt.target) then return units end
        local army=brain:GetArmyIndex()
        local blip=hunt.target:GetBlip(army)
        if not blip or not blip:IsSeenNow(army) or blip:IsKnownFake(army) or not IsEnemy(army,hunt.target:GetArmy()) then return units end
        local rest
        for i,u in units do
            if hunt.group[u] and M28UnitInfo.IsUnitValid(u) and u:GetAIBrain()==brain
                and not u[M28UnitInfo.refbSpecialMicroActive] and not u:IsUnitState('Attached')
                and (M28Orders.bDontConsiderCombinedArmy or u.M28Active) and not u[refoAssignedUnitToGuard] and not u[refiRaidingTargetZone] then
                local q=u[M28Orders.reftiLastOrders]
                if not q or not q[1] or q[1][M28Orders.subrefoOrderUnitTarget]~=hunt.target or u:IsIdleState() then
                    M28Orders.IssueTrackedAttack(u,hunt.target,false,'NemCounterBattery',false)
                end
                if not rest then
                    rest={}
                    for j=1,i-1 do rest[j]=units[j] end
                end
            elseif rest then table.insert(rest,u) end
        end
        return rest or units
    end

    local retreat=RetreatOtherUnits
    RetreatOtherUnits=function(data,state,team,plateau,zone,units)
        units=sendBatteryHunters(team,units,GetGameTimeSeconds())
        if units[1] then return retreat(data,state,team,plateau,zone,units) end
    end

    local seenContact = import('/mods/nemesis-ai/lua/AI/NemesisIntel.lua').Visible

    -- Recover recently lost extractors behind the existing front.
    local function exposed(brain, p)
        return M28Engineer.NemesisBuilderExposed(brain, p, 60, 28, 7)
            or M28Conditions.IsTargetNearActiveNukeTarget(p, brain.M28Team, 65)
    end

    -- Use the original midpoint check for short trips. For a distant
    -- response, sample the land route itself, including bends around cliffs.
    local function safeApproach(brain, origin, goal, span, localTrip)
        if localTrip or span <= 72 then
            local mid = {(origin[1]+goal[1])*0.5, (origin[2]+goal[2])*0.5, (origin[3]+goal[3])*0.5}
            if not exposed(brain, mid) then return span end
            return
        end
        local path, count, length = NavUtils.PathTo(M28Map.refPathingTypeLand, origin, goal)
        if not path or not count or count < 1 or count > 80 or not length or length > span * 1.35 then return end
        local previous, travel, nextCheck = origin, 0, 22
        for i = 1, count + 1 do
            local point = path[i] or goal
            local leg = M28Utilities.GetDistanceBetweenPositions(previous, point)
            if travel + leg > span * 1.35 then return end
            while nextCheck <= travel + leg do
                local fraction = (nextCheck - travel) / leg
                local x = previous[1] + (point[1] - previous[1]) * fraction
                local z = previous[3] + (point[3] - previous[3]) * fraction
                if exposed(brain, {x,GetTerrainHeight(x,z),z}) then return end
                nextCheck = nextCheck + 22
            end
            previous, travel = point, travel + leg
        end
        return math.max(span, travel, length)
    end

    local function freeBuilder(u, brain, now)
        local E = M28Engineer
        if not M28UnitInfo.IsUnitValid(u) or u:GetAIBrain() ~= brain or u:GetFractionComplete() < 1
            or not (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
            or u[E.refbPrimaryBuilder] or u[M28UnitInfo.refbSpecialMicroActive]
            or now - (u[M28UnitInfo.refiTimeLastTriedRetreating] or -100) < 10
            or u:GetHealth() < u:GetMaxHealth() * 0.8 or not M28Utilities.IsTableEmpty(u[E.reftQueuedBuildings])
            or u:IsPaused() or u:IsUnitState('Attached') or u:IsUnitState('Building')
            or u:IsUnitState('Reclaiming') or u:IsUnitState('Capturing') or u:IsUnitState('Repairing') then return false end
        local job = u[E.refiAssignedAction]
        return u:IsIdleState() or not job or job == E.refActionSpare or job == E.refActionMoveToLandZone
            or job == E.refActionReclaimArea or job == E.refActionAssistLandFactory
    end

    local function rebuild(brain, site, now, secured)
        local E, p, id = M28Engineer, site.p, site.id
        local pl, zone = M28Map.GetPlateauAndLandZoneReferenceFromPosition(p)
        if not pl or pl <= 0 or not zone or zone <= 0 then return end
        local area, state = M28Map.GetLandOrWaterZoneData(p, true, brain.M28Team)
        if not area or not state or area[M28Map.subrefbPacifistArea] or state[M28Map.subrefLZbSharedHumanBase]
            or state[M28Map.subrefbDangerousEnemiesInThisLZ] or (state[M28Map.refiEnemyAirToGroundThreat] or 0) > 0
            or E.NemesisMexUnsafe(brain, p) or M28UnitInfo.IsUnitRestricted(id, brain:GetArmyIndex())
            or not brain:CanBuildStructureAt(id, p) then return end
        local distance = M28Utilities.GetDistanceBetweenPositions
        local worker, nearby
        -- Once the reserve has actually held the site, allow a more
        -- distant builder to finish a single trip. Never extend recruitment.
        local held = site.rally and site.covered and now - site.covered >= 6
        local deadline = math.min(site.expires + (held and 30 or 0), 720)
        local best = 46
        if site.covered then
            best = held and 144 or (site.rally and 118 or 72)
        elseif secured then
            best = site.contested and 102 or 72
        end
        for _, u in brain:GetUnitsAroundPoint(categories.TECH1 * M28UnitInfo.refCategoryEngineer, p, best, 'Ally') do
            -- Avoid replacing a builder already at the marker with a
            -- long-distance trip. Local jobs keep their usual priority.
            if secured and site.contested and M28UnitInfo.IsUnitValid(u) and u:GetAIBrain() == brain
                and not u:IsUnitState('Attached') and distance(u:GetPosition(), p) <= 14 then nearby = true end
            if freeBuilder(u, brain, now) and u:CanBuild(id) then
                local start = u:GetPosition()
                local d = distance(p, start)
                if d < best and not exposed(brain, start) and u:CanPathTo(p) then
                    local travel = safeApproach(brain, start, p, d)
                    if travel and travel < best and (travel <= 72 or now + travel / 2 + 15 < deadline) then
                        worker, best = u, travel
                    end
                end
            end
        end
        if not worker or (nearby and best >= 46) then return end
        if not E.CanBuildAtLocation(brain, id, p, pl, zone, nil, false, true, false, false, true) then return end
        local move = E.GetLocationToMoveForConstruction(worker, p, id, 0, true)
        if not move then return end
        if worker[E.refiAssignedAction] then E.ClearEngineerTracking(worker) end
        M28Orders.IssueTrackedMoveAndBuild(worker, p, id, move, 1, false, 'NemesisRestoreMex', false)
        local orders = worker[M28Orders.reftiLastOrders]
        local order = orders and orders[worker[M28Orders.refiOrderCount]]
        local dest = order and order[M28Orders.subreftOrderPosition]
        if dest and order[M28Orders.subrefsOrderBlueprint] == id and distance(dest, p) < 1 then
            E.TrackEngineerAction(worker, E.refActionBuildMex, true, 1)
            site.builder, site.buildOrder = worker, order
            if secured and site.contested and best >= 46 then site.patrolCheck = now + 6 end
            site.approach = orders[1]
            if site.escort then site.stop = math.min(deadline, now + math.max(65, best / 2 + 22)) end
            site.retry = now + 25
        end
    end

    -- One spare tank per army. Keep it in its normal zone roster, withholding
    -- it only from routine movement while our one approach order is current.
    local function urgent(state)
        return not state or state[M28Map.subrefbDangerousEnemiesInThisLZ]
            or (state[M28Map.refiEnemyAirToGroundThreat] or 0) > 0
            or (state[M28Map.subrefLZbCoreBase] and state[M28Map.subrefbLZWantsDFSupport])
    end

    local function onSite(u, p)
        return M28Utilities.GetDistanceBetweenPositions(u:GetPosition(), p)
            <= math.min(19, (u:GetBlueprint().Intel or {}).VisionRadius or 0)
    end

    -- A worker may have been diverted by micro, assigned a different
    -- build or given more work. Only cancel the exact unmodified trip.
    local function restoring(brain, site)
        local u = site.builder
        if not M28UnitInfo.IsUnitValid(u) or u:GetAIBrain() ~= brain
            or u[M28Engineer.refiAssignedAction] ~= M28Engineer.refActionBuildMex
            or not (M28Orders.bDontConsiderCombinedArmy or u.M28Active) then return false end
        M28Orders.UpdateRecordedOrders(u)
        local q = u[M28Orders.reftiLastOrders]
        return q and ((q[1] == site.buildOrder and not q[2])
            or (q[1] == site.approach and q[2] == site.buildOrder and not q[3]))
    end

    local function releaseMex(brain, site, now)
        local u = site.escort
        if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain() == brain and not u[M28UnitInfo.refbSpecialMicroActive]
            and (M28Orders.bDontConsiderCombinedArmy or u.M28Active) then
            M28Orders.UpdateRecordedOrders(u)
            local q = u[M28Orders.reftiLastOrders]
            if q and q[1] and q[1] == site.order and not q[2] then M28Orders.IssueTrackedClearCommands(u) end
        end
        local worker = site.builder
        if worker and restoring(brain, site) and not worker[M28UnitInfo.refbSpecialMicroActive]
            and not worker:IsUnitState('Building') and not worker:IsUnitState('Attached')
            and not brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryMex, site.p, 1, 'Ally')[1] then
            M28Orders.IssueTrackedClearCommands(worker)
            M28Engineer.ClearEngineerTracking(worker)
        end
        if brain.NemesisMexDetail == site then brain.NemesisMexDetail = nil end
        site.escort, site.order, site.covered, site.request = nil, nil, nil, nil
        site.rally, site.recheck = nil, nil
        site.closest, site.relief, site.patrolCheck = nil, nil, nil
        site.recruit = now + 22
    end

    local function keepMex(brain, site, now)
        local u = site.escort
        if now >= site.stop or not M28UnitInfo.IsUnitValid(u) or u:GetAIBrain() ~= brain
            or u.NemesisRecovery or u.NemesisBattery or u[refoAssignedUnitToGuard] or u[refiRaidingTargetZone]
            or not (M28Orders.bDontConsiderCombinedArmy or u.M28Active) or u:IsUnitState('Attached')
            or u[M28UnitInfo.refbSpecialMicroActive] or u[M28UnitInfo.refbUnitStuckAlternating]
            or now - (u[M28UnitInfo.refiTimeLastTriedRetreating] or -100) < 10
            or u:GetHealth() < u:GetMaxHealth() * 0.65 then return false end
        local q = u[M28Orders.reftiLastOrders]
        if q and q[1] then return not q[2] and q[1] == site.order end
        return u:IsIdleState() and onSite(u, site.p)
    end

    local function coverMex(brain, site, now)
        local u, p = site.escort, site.p
        if not keepMex(brain, site, now) or exposed(brain, p) then return false end
        local _, state = M28Map.GetLandOrWaterZoneData(u:GetPosition(), true, brain.M28Team)
        if urgent(state) then return false end
        if site.builder and (not restoring(brain, site) or exposed(brain, site.builder:GetPosition())) then return false end
        if not onSite(u, p) then
            if site.covered or u:IsIdleState() then return false end
            if site.rally and now >= site.recheck then
                site.recheck = now + 6
                local start = u:GetPosition()
                local span = M28Utilities.GetDistanceBetweenPositions(start, site.rally)
                if exposed(brain, start) or not safeApproach(brain, start, site.rally, span) then return false end
            end
            return true
        end
        -- A blip can resolve just after the tank arrives. Let the existing
        -- attack-move clear it, then require two fresh, buildable observations.
        if site.target then
            site.covered = nil
            return not site.builder
        end
        if not site.builder and site.rally and (brain:CheckBlockingTerrain(u:GetPosition(), p, 'none')
            or not brain:CanBuildStructureAt(site.id, p)) then
            site.covered = nil
            return true
        end
        if not site.covered then
            site.covered = now
            site.stop = math.min(site.expires, now + (site.rally and 24 or 14))
        end
        return true
    end

    -- Check for work once per site review, not once per combat zone.
    -- Don't pull another tank into a fight already being handled locally.
    local function needsTank(brain, site, now, radius)
        if brain.NemesisMexDetail or now < (site.recruit or 0) or now + 12 >= site.expires
            or exposed(brain, site.p) then return false end
        local area, state = M28Map.GetLandOrWaterZoneData(site.p, true, brain.M28Team)
        if not area or not state or area[M28Map.subrefbPacifistArea] or state[M28Map.subrefLZbSharedHumanBase]
            or (state[M28Map.refiEnemyAirToGroundThreat] or 0) > 0 then return false end
        for _, u in brain:GetUnitsAroundPoint(screen, site.p, 26, 'Ally') do
            if M28UnitInfo.IsUnitValid(u) and not u:IsUnitState('Attached') then return false end
        end
        local support = false
        for _, u in brain:GetUnitsAroundPoint(categories.TECH1 * M28UnitInfo.refCategoryEngineer, site.p, radius, 'Ally') do
            if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain() == brain and not u:IsUnitState('Attached') then
                if M28Utilities.GetDistanceBetweenPositions(u:GetPosition(), site.p) <= 14 then return false end
                if u:GetFractionComplete() == 1 and u:CanBuild(site.id) then support = true end
            end
        end
        return support
    end

    local function approachMex(brain, site, u, now, reserve)
        local p, origin = site.p, u:GetPosition()
        local _, state = M28Map.GetLandOrWaterZoneData(origin, true, brain.M28Team)
        if urgent(state) or exposed(brain, origin) or exposed(brain, p) then return false end
        if not u:CanPathTo(p) then return false end
        -- Stop short of the build pad. Attack-move lets the tank clear
        -- nearby opposition without following a target through fog.
        local aim = M28Utilities.MoveInDirection(p, M28Utilities.GetAngleFromAToB(p, origin), 7, true, true, false)
        if not aim or not u:CanPathTo(aim) then return false end
        local goal = reserve and aim or p
        local span = M28Utilities.GetDistanceBetweenPositions(origin, goal)
        local travel = safeApproach(brain, origin, goal, span, not reserve)
        if not travel or (reserve and now + travel / 2 + 20 >= math.min(site.expires, 720)) then return false end
        M28Orders.UpdateRecordedOrders(u)
        local q = u[M28Orders.reftiLastOrders]
        local previous = q and q[1]
        if not Ready(u, now) then return false end
        -- The tracked navigator assumes a previous order when replacing
        -- a move. Append only for a genuinely empty, idle queue.
        if previous then
            local dest = previous[M28Orders.subreftOrderPosition]
            if not dest then return false end
            local distance = M28Utilities.GetDistanceBetweenPositions
            local remaining = distance(p, dest)
            if previous[M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueAggressiveMove then
                -- A committed attack can only screen its own objective.
                if remaining > 12 then return false end
            else
                -- Only a reserve with replacement cover may leave its transit
                -- route. Never replace an attack or an order aimed at the pad.
                if remaining <= 12 or (not reserve and distance(origin, p) + remaining > distance(origin, dest) + 6) then return false end
            end
        elseif not u:IsIdleState() then return false end
        M28Orders.IssueTrackedAggressiveMove(u, aim, 1, not previous, 'NemMexClear', false)
        q = u[M28Orders.reftiLastOrders]
        local order = q and q[1]
        if not order or order == previous or q[2] or order[M28Orders.subrefiOrderType] ~= M28Orders.refiOrderIssueAggressiveMove
            or not order[M28Orders.subreftOrderPosition]
            or M28Utilities.GetDistanceBetweenPositions(order[M28Orders.subreftOrderPosition], aim) >= 1 then return false end
        site.escort, site.order, site.stop = u, order, math.min(site.expires, now + (reserve and math.max(52, travel / 2 + 10) or 52))
        if reserve then site.rally, site.recheck = aim, now + 6 end
        brain.NemesisMexDetail = site
        return true
    end

    local function spareTank(brain, u, now)
        return M28UnitInfo.IsUnitValid(u) and u:GetAIBrain() == brain and EntityCategoryContains(screen * categories.TECH1, u.UnitId)
            and Ready(u, now) and not u.NemesisRecovery and not u.NemesisBattery and not u:IsUnitState('Attached')
            and now >= (u.NemesisWingUntil or 0)
    end

    -- Do not count departing units as home defenders. A reinforcement
    -- already marching out can split from a group on a quiet route.
    local function localCover(brain, origin, leaving, minimum)
        local orders = leaving[M28Orders.reftiLastOrders]
        local move = orders and orders[1]
        local goal = move and move[M28Orders.subreftOrderPosition]
        local distance = M28Utilities.GetDistanceBetweenPositions
        local departing = goal and move[M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueMove
            and distance(origin, goal) > 38
        for _, u in brain:GetUnitsAroundPoint(screen, origin, 38, 'Ally') do
            if u ~= leaving and M28UnitInfo.IsUnitValid(u) and u:GetAIBrain() == brain
                and (M28Orders.bDontConsiderCombinedArmy or u.M28Active) and not u:IsUnitState('Attached')
                and not u.NemesisRecovery and u:GetFractionComplete() >= 1 and u:GetHealth() >= u:GetMaxHealth() * 0.7 then
                local q = u[M28Orders.reftiLastOrders]
                local order = q and q[1]
                local dest = order and order[M28Orders.subreftOrderPosition]
                if (not order and u:IsIdleState()) or (dest and not q[2]
                    and order[M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueMove
                    and (departing or distance(origin, dest) <= 38)) then
                    minimum = minimum - 1
                    if minimum == 0 then return true end
                end
            end
        end
        return false
    end

    local localRange = 112

    -- A quiet rally group may never be passed to zone combat. Only borrow
    -- one of its reinforcements if others can stay behind to defend it.
    local function callReserve(brain, site, now)
        if now < (brain.NemesisReserveCheck or 0) or brain:GetCurrentUnits(screen) < 3 then return end
        -- Give local troops time to close, but a passing unit or a
        -- stalled column must not veto relief for the entire operation.
        local distance = M28Utilities.GetDistanceBetweenPositions
        local nearest
        for _, u in brain:GetUnitsAroundPoint(screen, site.p, localRange, 'Ally') do
            if M28UnitInfo.IsUnitValid(u) and not u:IsUnitState('Attached') then
                local d = distance(u:GetPosition(), site.p)
                if not nearest or d < nearest then nearest = d end
            end
        end
        if nearest then
            if not site.closest or nearest < site.closest - 4 then
                site.closest, site.relief = nearest, now + 8
            end
            if now < site.relief then return end
        end
        brain.NemesisReserveCheck = now + 5
        local choices = {}
        for _, u in brain:GetUnitsAroundPoint(screen * categories.TECH1, site.p, 188, 'Ally') do
            if spareTank(brain, u, now) then
                local d = distance(u:GetPosition(), site.p)
                if d > 26 and now + d / 2 + 20 < math.min(site.expires, 720) then
                    -- Bound the number of expensive route checks per review.
                    for i = 1, 4 do
                        if not choices[i] or choices[i].d > d then
                            choices[4] = nil
                            table.insert(choices, i, {u=u, d=d})
                            break
                        end
                    end
                end
            end
        end
        for _, pick in choices do
            local origin = pick.u:GetPosition()
            local _, state = M28Map.GetLandOrWaterZoneData(origin, true, brain.M28Team)
            if not urgent(state) and not state[M28Map.subrefbLZWantsDFSupport] then
                local minimum = state[M28Map.subrefLZbCoreBase] and 3 or 2
                if localCover(brain, origin, pick.u, minimum)
                    and approachMex(brain, site, pick.u, now, true) then return true end
            end
        end
    end

    local function screenMex(state, team, units, now)
        local brain = units[1]:GetAIBrain()
        local job = brain.NemesisMexDetail
        if not (job or brain.NemesisMexRequest) or not brain.NemesisLostMex or now >= 720
            or not brain.NemesisOutnumbered or brain.NemesisFallback or brain.NemesisSeaUntil
            or LandOwner(team, M28Team, M28Map, M28Overseer) ~= brain then return units end
        local index
        if job then
            for i, u in units do
                if u == job.escort then
                    if urgent(state) or not keepMex(brain, job, now) then
                        releaseMex(brain, job, now)
                        return units
                    end
                    index = i
                    break
                end
            end
        elseif not urgent(state) and (not state[M28Map.subrefLZbCoreBase] or units[4]) then
            local best, chosen = localRange
            for _, site in brain.NemesisLostMex do
                if site.request and seenContact(brain, site.target) then
                    for i, u in units do
                        if spareTank(brain, u, now) then
                            local d = M28Utilities.GetDistanceBetweenPositions(u:GetPosition(), site.p)
                            if d > 26 and d < best then best, index, chosen = d, i, site end
                        end
                    end
                end
            end
            if not chosen or not approachMex(brain, chosen, units[index], now) then return units end
            brain.NemesisMexRequest = nil
        end
        if not index then return units end
        local rest = {}
        for i, u in units do if i ~= index then table.insert(rest, u) end end
        return rest
    end

    local function observing(brain, u, p)
        return M28UnitInfo.IsUnitValid(u) and u:GetAIBrain() == brain and u:GetFractionComplete() == 1
            and not u.NemesisRecovery and not u:IsUnitState('Attached') and u:GetHealth() >= u:GetMaxHealth() * 0.6
            and M28Utilities.GetDistanceBetweenPositions(u:GetPosition(), p) <= ((u:GetBlueprint().Intel or {}).VisionRadius or 0)
    end

    -- Patrols keep their own orders. Reassess the trip even if they
    -- move on, until construction starts or the worker is reassigned.
    local function patrolSafe(brain, site, now)
        local p, start = site.p, site.builder:GetPosition()
        if exposed(brain, start) or exposed(brain, p) or M28Engineer.NemesisMexUnsafe(brain, p) then return false end
        for _, enemy in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryMex, p, 1, 'Enemy') do
            if seenContact(brain, enemy) then return false end
        end
        if now < site.patrolCheck then return true end
        site.patrolCheck = now + 6
        local span = M28Utilities.GetDistanceBetweenPositions(start, p)
        return span <= 14 or safeApproach(brain, start, p, span)
    end

    -- A local patrol can confirm a raid has passed without redirecting
    -- any tanks. Leave occupied sites to combat and normal expansion.
    local function clearRaidSite(brain, p)
        for _, u in brain:GetUnitsAroundPoint(categories.LAND * categories.MOBILE, p, 18, 'Ally') do
            if observing(brain, u, p) and not brain:CheckBlockingTerrain(u:GetPosition(), p, 'none') then
                if exposed(brain, p) then return false end
                for _, enemy in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryEngineer, p, 18, 'Enemy') do
                    if seenContact(brain, enemy) then return false end
                end
                return true
            end
        end
        return false
    end

    local function reviewRaidSites(brain, team, now)
        if now < (brain.NemesisRaidCheck or 0) then return end
        brain.NemesisRaidCheck = now + 2
        local sites = brain.NemesisRaidSites
        if brain.NemesisFallback or brain.NemesisSeaUntil or LandOwner(team, M28Team, M28Map, M28Overseer) ~= brain then
            brain.NemesisRaidSites = nil
            return
        end
        -- Longer trips are useful after an isolated loss. When several
        -- sites fall together, keep builders close to their own front.
        local limit, pending = 3, 0
        for _, site in sites do
            if now < site.expires then
                pending = pending + 1
                if pending > limit then break end
            end
        end
        local orders = 0
        for key, site in sites do
            if now >= site.expires then
                sites[key] = nil
            elseif now >= site.retry and orders < limit then
                site.retry = now + 3
                if brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryMex, site.p, 1, 'Ally')[1] then
                    sites[key] = nil
                elseif clearRaidSite(brain, site.p) then
                    rebuild(brain, site, now, pending <= limit)
                    if site.builder then
                        -- The engineer's tracked queue owns the job from here.
                        sites[key] = nil
                        orders = orders + 1
                    end
                end
            end
        end
        if M28Utilities.IsTableEmpty(sites) then brain.NemesisRaidSites = nil end
    end

    local function reviewLostMex(brain, team, now)
        local sites = brain and brain.NemesisLostMex
        if not sites or now < (brain.NemesisLostMexCheck or 0) then return end
        brain.NemesisLostMexCheck = now + 2
        brain.NemesisMexRequest = nil
        local job = brain.NemesisMexDetail
        if now >= 720 or not brain.NemesisOutnumbered or brain.NemesisFallback or brain.NemesisSeaUntil
            or LandOwner(team, M28Team, M28Map, M28Overseer) ~= brain then
            if job then releaseMex(brain, job, now) end
            for _, site in sites do
                if site.patrolCheck then releaseMex(brain, site, now) end
            end
            if now >= 720 then brain.NemesisLostMex = nil end
            return
        end
        if job and sites[job.key] ~= job then releaseMex(brain, job, now) end
        for key, site in sites do
            local p = site.p
            site.request = nil
            local own = brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryMex, p, 1, 'Ally')[1]
            local finishing = site.rally and site.builder and now < site.stop
            if (now >= site.expires and not finishing) or (own and (not site.escort or own:GetFractionComplete() >= 1)) then
                if site.escort or site.patrolCheck then releaseMex(brain, site, now) end
                sites[key] = nil
            elseif site.patrolCheck then
                if not restoring(brain, site) then
                    site.patrolCheck = nil
                elseif not patrolSafe(brain, site, now) then
                    releaseMex(brain, site, now)
                end
            elseif site.escort or now >= site.retry then
                site.target = nil
                for _, enemy in brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryMex, p, 1, 'Enemy') do
                    if seenContact(brain, enemy) then
                        site.contested, site.target = true, enemy
                        break
                    end
                end
                if site.escort then
                    if not coverMex(brain, site, now) then
                        releaseMex(brain, site, now)
                    elseif not own and not site.builder and not site.target and site.covered and now - site.covered >= 2 then
                        rebuild(brain, site, now)
                    end
                elseif site.target then
                    site.spotter = nil
                    if not (site.builder and restoring(brain, site)) and needsTank(brain, site, now, 85) then
                        site.builder = nil
                        site.request, site.key, brain.NemesisMexRequest = true, key, true
                    end
                -- Let a patrol exploit a fresh opening during one reserve
                -- cooldown. Leave older empty sites to normal expansion.
                elseif (site.contested or (not site.builder and now <= site.retry + 22))
                    and not (site.builder and restoring(brain, site)) then
                    -- A normal push can also provide cover. Require the same
                    -- healthy observer at the cleared marker on two reviews.
                    local spotter, support
                    for _, u in brain:GetUnitsAroundPoint(screen, p, 26, 'Ally') do
                        if observing(brain, u, p) then
                            -- Preserve the patrol's existing observer choice.
                            -- Count a second defender for longer trips only.
                            if spotter and spotter == site.spotter then
                                support = u
                                break
                            end
                            support, spotter = spotter, u
                            if u == site.spotter and (site.contested or support) then break end
                        end
                    end
                    -- Secure an empty pad before the enemy can claim it. A
                    -- confirmed takeover also allows a longer guarded trip.
                    if spotter and site.spotter == spotter and now - site.observed <= 3 and not exposed(brain, p) then
                        if site.contested then
                            -- Immediate local rebuilds still take two reviews.
                            -- Only extend the search after a patrol holds the
                            -- cleared site in vision range for six seconds.
                            local secured = now - (site.steady or now) >= 6
                                and not brain:CheckBlockingTerrain(spotter:GetPosition(), p, 'none')
                            rebuild(brain, site, now, secured)
                        elseif now - (site.steady or now) >= 4
                            and not brain:CheckBlockingTerrain(spotter:GetPosition(), p, 'none') then
                            local secured = support and not brain:CheckBlockingTerrain(support:GetPosition(), p, 'none')
                            rebuild(brain, site, now, secured)
                        end
                    else
                        site.steady = now
                    end
                    site.spotter, site.observed = spotter, now
                end
                -- A confirmed takeover can outlast the scout's vision.
                -- Revisit only its fixed marker, never the unseen enemy.
                if site.contested and not own and not brain.NemesisMexDetail and not site.spotter
                    and now >= (brain.NemesisReserveCheck or 0)
                    and (site.request or (not (site.builder and restoring(brain, site)) and needsTank(brain, site, now, 118)))
                    and callReserve(brain, site, now) then
                    site.key, site.builder, brain.NemesisMexRequest = key, nil, nil
                end
            end
        end
        if M28Utilities.IsTableEmpty(sites) then brain.NemesisLostMex = nil end
    end

    local manageFront=ManageAllLandZones
    ManageAllLandZones=function(brain,team,minor,cycle)
        if brain and brain.NemesisRaidSites then reviewRaidSites(brain, team, GetGameTimeSeconds()) end
        if brain and brain.NemesisLostMex then reviewLostMex(brain,team,GetGameTimeSeconds()) end
        if brain and brain.NemesisPass and brain.NemesisAI then brain.NemesisPass.tankRally=tankRally end
        if brain and brain.NemesisPass then counterBattery(brain,team,GetGameTimeSeconds()) end
        if brain and brain.NemesisPass then siegePass(brain,team,GetGameTimeSeconds()) end
        local post=brain and brain.NemesisOutpost
        if post and post.online then
            local now=GetGameTimeSeconds()
            if now<850 or post.focus then focusPost(brain,team,post) end
        end
        return manageFront(brain,team,minor,cycle)
    end

    local cover = ManageMAAInLandZone
    ManageMAAInLandZone = function(data, state, team, plateau, zone, units)
        units=shellFactory(team,units,GetGameTimeSeconds())
        if not units[1] then return end
        local request = state.NemesisAARequest
        state.NemesisAARequest = nil
        if request and request.time == GetGameTimeSeconds() and M28UnitInfo.IsUnitValid(request.unit)
            and units[2] and CanAdvanceFromZone(state) then
            local lead = request.unit
            local guards = lead[reftoAssignedMAAGuards] or {}
            local needed = 2
            for _, g in guards do
                if M28UnitInfo.IsUnitValid(g) and g[refoAssignedUnitToGuard] == lead then needed = needed - 1 end
            end
            for i = table.getn(units), 2, -1 do
                if needed <= 0 then break end
                local u = units[i]
                if Ready(u, request.time) and u:GetAIBrain() == lead:GetAIBrain()
                    and NavUtils.CanPathTo(M28Map.refPathingTypeLand, u:GetPosition(), lead:GetPosition()) then
                    lead[reftoAssignedMAAGuards] = guards
                    u[refoAssignedUnitToGuard] = lead
                    table.insert(guards, table.remove(units, i))
                    needed = needed - 1
                end
            end
        end
        intercept(team,state,units)
        reinforce(team, state, units)
        if not units[1] then return end
        protectCommander(team, units)
        supportGround(team, state, units)
        return cover(data, state, team, plateau, zone, units)
    end

    -- Score a pair of approach corridors using the same zone intelligence
    -- as the front line. A shared navigation label alone cannot rule out
    -- a route that doubles back through a hostile pass.
    -- Large land engagements need a resource objective off the base axis.
    -- Public mass markers are valid scouting/denial targets even without a
    -- contact. All risk and value estimates below come from our team's intel.
    local function ResourceRaidDuel(brain)
        if not brain or (M28Map.iMapSize or 0) < 1024 then return false end
        local distance = brain[M28Overseer.refiDistanceToNearestEnemyBase] or 0
        if distance < 600 or not Strategy.LandDuel(brain, M28Team, M28Map, M28Overseer, true) then return false end
        -- A wide pair can cover the direct approach to either main base.
        -- Divert only the wing that was already eligible to split off.
        return distance >= 740 or not Strategy.LandDuel(brain, M28Team, M28Map, M28Overseer)
    end

    local function PlanResourceRaid(team, plateau, start, goal, lastSide)
        local dx, dz = goal[1]-start[1], goal[3]-start[3]
        local length = math.sqrt(dx*dx+dz*dz)
        if length < 220 then return end
        local layer = M28Map.refPathingTypeLand
        local label = NavUtils.GetLabel(layer, start)
        if not label or label <= 0 then return end
        local zones = M28Map.tAllPlateaus[plateau][M28Map.subrefPlateauLandZones]
        local distance = M28Utilities.GetDistanceBetweenPositions
        local function Read(point)
            if not M28Conditions.IsLocationInPlayableArea(point)
                or NavUtils.GetLabel(layer,point) ~= label
                or M28Conditions.IsTargetNearActiveNukeTarget(point,team,65) then return end
            local pl, id = M28Map.GetPlateauAndLandZoneReferenceFromPosition(point)
            local zone = pl == plateau and zones[id]
            local state = zone and zone[M28Map.subrefLZTeamData][team]
            if not state or zone[M28Map.subrefbPacifistArea]
                or state[M28Map.subrefbDangerousEnemiesInThisLZ]
                or state[M28Map.subrefbDangerousEnemiesInAdjacentWZ]
                or (state[M28Map.subrefThreatEnemyDFStructures] or 0) > 0
                or (state[M28Map.subrefiNearbyEnemyLongRangeDFThreat] or 0) > 0
                or (state[M28Map.refiEnemyAirToGroundThreat] or 0) > 0
                or (state[M28Map.subrefTThreatEnemyCombatTotal] or 0) > 120 then return end
            return state
        end
        -- Score markers first. At most one candidate per side reaches the
        -- pathfinder, so the team makes no more than four path requests.
        local candidates = {}
        for _, point in M28Map.tMassPoints do
            local x,z = point[1]-start[1],point[3]-start[3]
            local advance = (x*dx+z*dz)/length
            local lateral = (z*dx-x*dz)/length
            local width = math.abs(lateral)
            local travel = distance(start,point)
            if advance >= length*0.25 and advance <= length*0.85
                and width >= 80 and width <= math.min(340,length*0.55)
                and travel >= 130 and travel <= 680 then
                local state = Read(point)
                if state and (state[M28Map.subrefLZThreatAllyMobileDFTotal] or 0) <= 100 then
                    local side = lateral < 0 and -1 or 1
                    local score = 150 - math.abs(advance-length*0.60)*0.3
                        + math.min(120,(state[M28Map.subrefThreatEnemyStructureTotalMass] or 0)*0.15)
                        - (state[M28Map.subrefTThreatEnemyCombatTotal] or 0) - travel*0.08
                    if side == lastSide then score = score-45 end
                    if not candidates[side] or score > candidates[side].score then
                        candidates[side] = {point=point,side=side,lateral=lateral,score=score}
                    end
                end
            end
        end
        local function Leg(a,b,side,away)
            local path,count,travel = NavUtils.PathTo(layer,a,b)
            if not path or not count or count < 1 or count > 160 or not travel or travel > 800 then return end
            local previous = a
            for i = 1,count+1 do
                local point = i <= count and path[i] or b
                local step = distance(previous,point)
                local pieces = math.max(1,math.ceil(step/28))
                for j = 1,pieces do
                    local ratio = j/pieces
                    local x,z = previous[1]+(point[1]-previous[1])*ratio,previous[3]+(point[3]-previous[3])*ratio
                    local sample = {x,GetTerrainHeight(x,z),z}
                    local lateral = ((z-start[3])*dx-(x-start[1])*dz)/length
                    if not Read(sample) or (away and side*lateral < 45) then return end
                end
                previous = point
            end
            return travel
        end
        local best,score
        for side = -1,1,2 do
            local candidate = candidates[side]
            if candidate then
                local advance = math.min(length*0.18,120)
                local lateral = candidate.lateral*0.80
                local x = start[1]+advance*dx/length-lateral*dz/length
                local z = start[3]+advance*dz/length+lateral*dx/length
                local bend = {x,GetTerrainHeight(x,z),z}
                if Read(bend) then
                    local first = Leg(start,bend,side,false)
                    local second = first and Leg(bend,candidate.point,side,true)
                    if second then
                        local total = first+second
                        local rank = candidate.score-total*0.08
                        if total <= 800 and total <= distance(start,candidate.point)*1.8
                            and (not score or rank > score) then
                            best = {bend,candidate.point,side=side,length=total,label=label,resource=true}
                            score = rank
                        end
                    end
                end
            end
        end
        return best
    end

    local function PlanApproach(team, plateau, start, goal, lastSide)
        local dx, dz = goal[1] - start[1], goal[3] - start[3]
        local length = math.sqrt(dx*dx + dz*dz)
        if length < 110 or (length > 740 and (GetGameTimeSeconds() < 900
            or (M28Map.iMapSize or 0) < 1024 or length > 2600)) then return end
        local layer = M28Map.refPathingTypeLand
        local component = NavUtils.GetLabel(layer, start)
        if not component or component <= 0 or NavUtils.GetLabel(layer, goal) ~= component then return end
        local zones = M28Map.tAllPlateaus[plateau][M28Map.subrefPlateauLandZones]
        local function Read(point)
            if not M28Conditions.IsLocationInPlayableArea(point) then return end
            local pl, ref = M28Map.GetPlateauAndLandZoneReferenceFromPosition(point)
            local zone = pl == plateau and zones[ref]
            if not zone or zone[M28Map.subrefbPacifistArea] then return end
            local intel = zone[M28Map.subrefLZTeamData][team]
            if not intel or (intel[M28Map.subrefThreatEnemyDFStructures] or 0) > 0
                or (intel[M28Map.subrefiNearbyEnemyLongRangeDFThreat] or 0) > 0
                or (intel[M28Map.refiEnemyAirToGroundThreat] or 0) > 0
                or (intel[M28Map.subrefTThreatEnemyCombatTotal] or 0) > 240 then return end
            local risk = (intel[M28Map.subrefTThreatEnemyCombatTotal] or 0)
            local value = math.min(200, intel[M28Map.subrefThreatEnemyStructureTotalMass] or 0)
            if value > 0 and (zone[M28Map.subrefLZOrWZMexCount] or 0) > 0 then value = value + 80 end
            return risk, value
        end
        local function Point(fraction, side)
            local x = start[1] + fraction*dx - side*dz/length
            local z = start[3] + fraction*dz + side*dx/length
            local p = {x, 0, z}
            if not M28Conditions.IsLocationInPlayableArea(p) then return end
            p[2] = GetTerrainHeight(x, z)
            if NavUtils.GetLabel(layer, p) ~= component or M28Conditions.IsTargetNearActiveNukeTarget(p, team, 55) then return end
            return p
        end
        local function CheckLeg(a, b)
            local path, count, dist = NavUtils.PathTo(layer, a, b)
            if not path or not count or not dist or count < 1 or count > 160 then return end
            local peak = 0
            for i = 1, count, math.max(1, math.floor(count / 12)) do
                local risk = Read(path[i])
                if not risk then return end
                peak = math.max(peak, risk)
            end
            return dist, peak
        end
        -- A direct offset on a large map can land in the middle of a lake.
        -- Follow the land path to a checked intermediate objective instead.
        if length > 740 then
            local path, count, dist = NavUtils.PathTo(layer, start, goal)
            if not path or not count or count < 1 or count > 400 or not dist or dist > 2.5 * length then return end
            local marks, last, travelled = {}, start, 0
            local function Step(point)
                local step = M28Utilities.GetDistanceBetweenPositions(last, point)
                local limit = math.min(600 - travelled, step)
                if limit <= 0 then return true end
                local parts = math.ceil(limit / 28)
                for i = 1, parts do
                    local ratio = limit * i / (parts * step)
                    local x, z = last[1] + (point[1]-last[1])*ratio, last[3] + (point[3]-last[3])*ratio
                    local here = {x, GetTerrainHeight(x,z), z}
                    if not Read(here) or NavUtils.GetLabel(layer,here) ~= component
                        or M28Conditions.IsTargetNearActiveNukeTarget(here,team,65) then return false end
                    if travelled + ratio * step >= (table.getn(marks)+1)*190 then table.insert(marks, here) end
                end
                travelled, last = travelled + limit, point
                return true
            end
            for i = 1, count do
                if not Step(path[i]) then return end
                if marks[3] then break end
            end
            if not marks[3] and not Step(goal) then return end
            if not marks[3] or M28Utilities.GetDistanceBetweenPositions(marks[3],goal) >= length - 60 then return end
            marks.label, marks.length, marks.side = component, travelled, 0
            return marks
        end
        local opening = M28Team.tTeamData[team].NemesisSalvo
        if opening and (opening.expires <= GetGameTimeSeconds()
            or M28Conditions.IsTargetNearActiveNukeTarget(opening.point, team, 65)
            or NavUtils.GetLabel(layer, opening.point) ~= component or not Read(opening.point)) then opening = nil end
        local width = math.min(155, length * 0.33)
        local best, bestScore
        for side = -1, 1, 2 do
            local bend, approach, score
            for _, scale in {1, 0.70, 1.30} do
                local offset = side * width * scale
                local a, b = Point(0.36, offset), Point(0.91, offset * 0.78)
                if a and b then
                    local ra = Read(a)
                    local rb, value = Read(b)
                    if ra and rb then
                        local current = value - ra - rb - math.abs(scale - 1) * 70
                        -- Bias the next vetted approach toward the sector
                        -- opened by artillery. Keep the live objective.
                        if opening then
                            local gap = M28Utilities.GetDistanceBetweenPositions(b, opening.point)
                            current = current + math.max(0, 180 - gap * 1.5)
                        end
                        if not score or current > score then bend, approach, score = a, b, current end
                    end
                end
            end
            if bend then
                local first, riskA = CheckLeg(start, bend)
                if first then
                    local second, riskB = CheckLeg(bend, approach)
                    if second then
                        local total = first + second + M28Utilities.GetDistanceBetweenPositions(approach, goal)
                        score = score - math.max(riskA, riskB) - total * 0.4
                        if side == lastSide then score = score - 45 end
                        if total <= length * 1.85 and (not bestScore or score > bestScore) then
                            bestScore = score
                            best = {bend, approach, goal, side=side, length=total, label=component}
                        end
                    end
                end
            end
        end
        return best
    end

    local function SplitWing(data, state, team, plateau, zone, units)
        -- Below normal strength, only consider groups with the survival mod.
        if (not units[8] and not (units[5] and units[1].BVStarted)) or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive
            or M28Map.bIsCampaignMap or state[M28Map.subrefbDangerousEnemiesInThisLZ]
            or state[M28Map.subrefbDangerousEnemiesInAdjacentWZ]
            or (state[M28Map.subrefTThreatEnemyCombatTotal] or 0) > 0
            or (state[M28Map.refiEnemyAirToGroundThreat] or 0) > 0
            or (state[M28Map.subrefLZDFThreatWanted] or 0) > 0
            or (state[M28Map.refiModDistancePercent] or 1) > 0.65
            or state[M28Map.subrefbLZWantsDFSupport] then return units end
        local now = GetGameTimeSeconds()
        local shared = M28Team.tTeamData[team]
        if now < 150 or now < (shared.NemesisNextWing or 0) or now < (state.NemesisNextRoute or 0) then return units end
        local owner = LandOwner(team, M28Team, M28Map, M28Overseer)
        if not owner then return units end
        local goal = state[M28Map.reftClosestEnemyBase]
        if not goal or not M28Conditions.IsLocationInPlayableArea(goal)
            or M28Conditions.IsTargetNearActiveNukeTarget(goal, team, 65) then return units end
        if units[8] then state.NemesisNextRoute = now + 8
        elseif now < (state.NemesisSmallWingCheck or 0) then return units
        else state.NemesisSmallWingCheck = now + 6 end
        local eligible = M28UnitInfo.refCategoryMobileDFLand - categories.EXPERIMENTAL - categories.ENGINEER
            - categories.COMMAND - categories.SUBCOMMANDER - categories.ARTILLERY
        local resourceRaid = ResourceRaidDuel(owner)
        local ready, veteran, rank = {}, nil, 0
        for _, unit in units do
            if not unit.Dead and EntityCategoryContains(eligible, unit.UnitId)
                and not unit[refoAssignedUnitToGuard] and not unit[refiRaidingTargetZone]
                and not unit[M28UnitInfo.refbSpecialMicroActive] and not unit[M28UnitInfo.refbUnitStuckAlternating]
                and (M28Orders.bDontConsiderCombinedArmy or unit.M28Active) then
                local brain = unit:GetAIBrain()
                local orders = unit[M28Orders.reftiLastOrders]
                local order = orders and orders[1]
                local assignments = unit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam]
                local loc = assignments and assignments[team]
                if brain==owner and brain.NemesisPersonality ~= 'nemesisaiturtle'
                    and not unit:IsUnitState('Attached') and not unit.NemesisRecovery and not unit.NemesisBattery
                    and not (orders and orders[2]) and loc and loc[1] == plateau and loc[2] == zone
                    and (not order or ((order.iM28AdvanceUntil or 0) <= now and (order[M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueMove
                        or order[M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueAggressiveMove)))
                    and unit:GetFractionComplete() >= 1 and unit:GetHealth() >= unit:GetMaxHealth() * 0.7 then
                    if (units[8] and not resourceRaid) or (Ready(unit, now) and not unit:IsUnitState('Attached')) then
                        table.insert(ready, unit)
                        if unit.BVStarted and EntityCategoryContains(screen, unit.UnitId)
                            and (not units[8] or (Ready(unit, now) and not unit:IsUnitState('Attached'))) then
                            local strength = Strategy.Veteran(unit)
                            if strength > rank and not M28Conditions.IsTargetNearActiveNukeTarget(unit:GetPosition(), team, 65) then
                                veteran, rank = unit, strength
                            end
                        end
                    end
                end
            end
        end
        local n = table.getn(ready)
        if n < 8 and not (veteran and n >= 5 and CanAdvanceFromZone(state)) then return units end
        state.NemesisNextRoute = now + 8
        shared.NemesisNextWing = now + 6
        local route
        if resourceRaid then
            -- A failed search keeps the army on its regular job. Do not
            -- disguise the direct route as a flank or retry in every zone.
            shared.NemesisNextWing = now+20
            route = PlanResourceRaid(team,plateau,(veteran or ready[1]):GetPosition(),goal,shared.NemesisLastSide)
        else
            route = PlanApproach(team,plateau,(veteran or ready[1]):GetPosition(),goal,shared.NemesisLastSide)
        end
        if not route then return units end
        local wing, sent = {}, {}
        -- The veteran must actually travel with the wing. Keep two defenders
        -- and require two escorts even when a three-unit flank is possible.
        local limit = n < 8 and 3 or math.min(16, math.ceil(n * 0.32), n - 5)
        if veteran then table.insert(wing, veteran) end
        for i = n, 1, -1 do
            local unit = ready[i]
            if unit ~= veteran and (n >= 8 or (Ready(unit, now) and not unit:IsUnitState('Attached')))
                and NavUtils.GetLabel(M28Map.refPathingTypeLand, unit:GetPosition()) == route.label then
                table.insert(wing, unit)
                if table.getn(wing) >= limit then break end
            end
        end
        if table.getn(wing) < 3 then return units end
        -- Keep the main force on M28's current task. Each leg can be
        -- superseded immediately by contact, retreat or a new defence need.
        local function matches(order, kind, point)
            local target = order and order[M28Orders.subreftOrderPosition]
            return target and order[M28Orders.subrefiOrderType] == kind
                and M28Utilities.GetDistanceBetweenPositions(target,point) < 1
        end
        local function unchanged(unit, queue, prefix)
            if unit[M28Orders.reftiLastOrders] ~= queue or queue[table.getn(prefix)+1] then return false end
            for i,order in prefix do
                if queue[i] ~= order or (order.iM28AdvanceUntil or 0) > now then return false end
            end
            return true
        end
        local function controlled(unit)
            return M28UnitInfo.IsUnitValid(unit) and unit:GetAIBrain() == owner
                and (M28Orders.bDontConsiderCombinedArmy or unit.M28Active)
                and not unit[M28UnitInfo.refbSpecialMicroActive] and not unit:IsUnitState('Attached')
        end
        local function clearRoute(unit, queue, prefix)
            -- Clear only this attempt's exact accepted prefix. A transfer,
            -- appended command, replacement or new micro keeps its own orders.
            if controlled(unit) and unchanged(unit,queue,prefix) then M28Orders.IssueTrackedClearCommands(unit) end
        end
        local acceptedRoutes, acceptedCount = {},0
        for _, unit in wing do
            local orders = unit[M28Orders.reftiLastOrders]
            local previous = orders and orders[1]
            M28Orders.IssueTrackedMove(unit, route[1], 1, false, 'Flank')
            orders = unit[M28Orders.reftiLastOrders]
            if orders and orders[1] ~= previous and not orders[2]
                and matches(orders[1],M28Orders.refiOrderIssueMove,route[1]) then
                local count = route[3] and 3 or 2
                local prefix = {orders[1]}
                local accepted = true
                for i = 2, count do
                    M28Orders.IssueTrackedAggressiveMove(unit, route[i], 1, true, 'Flank')
                    if orders ~= unit[M28Orders.reftiLastOrders] or orders[i+1]
                        or not matches(orders[i],M28Orders.refiOrderIssueAggressiveMove,route[i]) then
                        accepted = false
                        break
                    end
                    -- Appending must not replace an earlier accepted entry.
                    for j,order in prefix do if orders[j] ~= order then accepted = false break end end
                    if not accepted then break end
                    prefix[i] = orders[i]
                end
                if accepted and unchanged(unit,orders,prefix) then
                    acceptedRoutes[unit] = {queue=orders,prefix=prefix}
                    acceptedCount = acceptedCount+1
                else
                    clearRoute(unit,orders,prefix)
                end
            end
        end
        for _,unit in wing do
            local job = acceptedRoutes[unit]
            if job and (not controlled(unit) or not unchanged(unit,job.queue,job.prefix)) then
                acceptedRoutes[unit],acceptedCount = nil,acceptedCount-1
                clearRoute(unit,job.queue,job.prefix)
            end
        end
        if acceptedCount < 3 then
            for _,unit in wing do
                local job = acceptedRoutes[unit]
                if job then clearRoute(unit,job.queue,job.prefix) end
            end
            return units
        end
        -- Only a complete three-unit wing earns the established route lease.
        for _,unit in wing do
            local job = acceptedRoutes[unit]
            if job then
                local expiry = now + math.min(route.resource and 420 or 240, 20 + route.length / math.max(1, unit:GetBlueprint().Physics.MaxSpeed or 2))
                for _,order in job.prefix do order.iM28AdvanceUntil, order.NemesisWing = expiry,true end
                shared.NemesisWingUntil = math.max(expiry, shared.NemesisWingUntil or 0)
                sent[unit] = true
            end
        end
        shared.NemesisLastWing = now
        shared.NemesisSalvo = nil
        shared.NemesisNextWing = now + (resourceRaid and 55 or 32)
        shared.NemesisLastSide = route.side
        local main = {}
        for _, unit in units do
            if not sent[unit] then table.insert(main, unit) end
        end
        return main
    end

    local function KeepWing(unit, order, state, team, now)
        -- Adjacent zones also borrow these units. A guard will engage
        -- nearby attackers itself. Release it if it needs to retreat.
        if order and order.NemesisClaim and (order.NemesisEscortUntil or 0) > now and not unit.Dead then
            local worker = order[M28Orders.subrefoOrderUnitTarget]
            if not unit[M28UnitInfo.refbUnitStuckAlternating] and not unit[M28UnitInfo.refbSpecialMicroActive]
                and now - (unit[M28UnitInfo.refiTimeLastTriedRetreating] or -100) > 10
                and unit:GetHealth() >= unit:GetMaxHealth()*0.50 and M28UnitInfo.IsUnitValid(worker)
                and worker:GetAIBrain() == unit:GetAIBrain() and not worker:IsUnitState('Attached') then return true end
            order.NemesisEscortUntil = nil
        end
        if not order or not order.NemesisWing or (order.iM28AdvanceUntil or 0) <= now
            or unit.Dead or unit[M28UnitInfo.refbUnitStuckAlternating] or unit[M28UnitInfo.refbSpecialMicroActive]
            or now - (unit[M28UnitInfo.refiTimeLastTriedRetreating] or -100) < 10
            or (state[M28Map.subrefLZbCoreBase] and state[M28Map.subrefbDangerousEnemiesInThisLZ]) then return false end
        -- Adjacent zones borrow units before combat management runs. Judge
        -- contact at the wing's own position, not at the borrowing zone.
        local refs = unit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam]
        local loc = refs and refs[team]
        local region = loc and M28Map.tAllPlateaus[loc[1]]
        local zone = region and region[M28Map.subrefPlateauLandZones][loc[2]]
        local here = zone and zone[M28Map.subrefLZTeamData][team]
        if not here or here[M28Map.subrefbDangerousEnemiesInThisLZ] or here[M28Map.subrefbDangerousEnemiesInAdjacentWZ]
            or (here[M28Map.refiEnemyAirToGroundThreat] or 0) > 0 or (here[M28Map.subrefTThreatEnemyCombatTotal] or 0) > 0
            or (here[M28Map.subrefLZbCoreBase] and here[M28Map.subrefbLZWantsDFSupport]) then return false end
        if unit:IsUnitState('Moving') then order.NemesisStopped = nil return true end
        order.NemesisStopped = order.NemesisStopped or now
        return now - order.NemesisStopped < 3 and not unit:IsIdleState()
    end

    -- Give a few local tanks short firing opportunities against the units
    -- supporting a durable ACU. Never cross the ACU's gun to reach them.
    local skirmish = screen * (categories.TECH1 + categories.TECH2) - categories.SCOUT - categories.ANTIAIR
    local priorityTargets = categories.ENGINEER + categories.ARTILLERY
    local function visibleTarget(enemy, army)
        local blip = M28UnitInfo.IsUnitValid(enemy) and enemy:GetBlip(army)
        return blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army)
            and IsEnemy(army, enemy:GetAIBrain():GetArmyIndex())
    end
    local function pickOff(u, orders, now, team)
        if u.Dead or u[refoAssignedUnitToGuard] or u[refiRaidingTargetZone] or u[M28UnitInfo.refbSpecialMicroActive]
            or u[M28UnitInfo.refbUnitStuckAlternating] or not (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
            or (orders and orders[2]) or not EntityCategoryContains(skirmish, u.UnitId) then return false end
        local current = orders and orders[1]
        local kind = current and current[M28Orders.subrefiOrderType]
        if kind and kind ~= M28Orders.refiOrderIssueMove and kind ~= M28Orders.refiOrderIssueAggressiveMove
            and kind ~= M28Orders.refiOrderIssueAttack then return false end
        local brain = u:GetAIBrain()
        local pos = u:GetPosition()
        local rush = brain.NemesisIncursion
        local dist = M28Utilities.GetDistanceBetweenPositions
        local reach = u[M28UnitInfo.refiDFRange] or 0
        local eligible = rush and rush.untilTime > now and reach >= 12 and u:GetFractionComplete() == 1
            and u:GetHealth() >= u:GetMaxHealth() * 0.65 and not u:IsUnitState('Attached')
            and dist(pos, rush.home) < 40 and not M28Conditions.IsTargetNearActiveNukeTarget(pos, team, 65)
        local army = brain:GetArmyIndex()
        if eligible and current and current.NemesisPick == rush.untilTime
            and visibleTarget(current[M28Orders.subrefoOrderUnitTarget], army) then return true end
        local target, best
        if eligible and rush.available > 0 then
            for _, contact in rush.targets do
                local enemy = contact.unit
                if contact.assigned < 2 and visibleTarget(enemy, army) then
                    local dest = enemy:GetPosition()
                    local gap = dist(pos, dest)
                    local cost = gap + enemy:GetHealth() * 0.012 + contact.assigned * 6
                    if EntityCategoryContains(priorityTargets, enemy.UnitId) then cost = cost - 7 end
                    if gap <= reach + 7 and (not best or cost < best) then
                        local safe = true
                        for _, gun in rush.guards do
                            if dist(gun.pos, pos) < gun.radius + math.max(0, gap + 2 - reach) then safe = false break end
                        end
                        if safe and (gap <= reach or NavUtils.CanPathTo('Land', pos, dest)) then
                            target, best = contact, cost
                        end
                    end
                end
            end
        end
        if target then
            M28Orders.IssueTrackedAttack(u, target.unit, false, 'NemPick', false)
            local nextOrders = u[M28Orders.reftiLastOrders]
            local first = nextOrders and nextOrders[1]
            if first and first[M28Orders.subrefoOrderUnitTarget] == target.unit then
                first.NemesisPick = rush.untilTime
                rush.available = rush.available - 1
                target.assigned = target.assigned + 1
                return true
            end
        end
        if current and current.NemesisPick then
            M28Orders.IssueTrackedClearCommands(u)
        end
        return false
    end

    -- A reinforcement arriving ahead of its column can trade shots
    -- while giving ground. Leave escorts and committed attacks alone.
    local supportRadius = 90
    local enemyScreen = screen + categories.COMMAND + categories.DEFENSE * categories.DIRECTFIRE
    local function giveGround(brain, u, now)
        if not M28UnitInfo.IsUnitValid(u) or u:GetAIBrain() ~= brain or not EntityCategoryContains(screen * categories.TECH1, u.UnitId)
            or not (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
            or u[M28UnitInfo.refbSpecialMicroActive] or u[refoAssignedUnitToGuard] or u[refiRaidingTargetZone]
            or u.NemesisRecovery or u.NemesisBattery or now < (u.NemesisWingUntil or 0)
            or u:IsUnitState('Attached') or u:GetFractionComplete() < 1 then return end
        local q = u[M28Orders.reftiLastOrders]
        local first = q and q[1]
        if first then
            local kind = first[M28Orders.subrefiOrderType]
            if q[2] or (kind ~= M28Orders.refiOrderIssueMove and kind ~= M28Orders.refiOrderIssueAggressiveMove)
                or (first.iM28AdvanceUntil or 0) > now then return end
            if now < (first.NemesisBreakUntil or 0) then return true end
        end
        if now < (u.NemesisContactCheck or 0) then return end
        u.NemesisContactCheck = now + 2
        local p = u:GetPosition()
        local dist = M28Utilities.GetDistanceBetweenPositions
        local nearest, range, danger = nil, 34, 0
        for _, v in brain:GetUnitsAroundPoint(enemyScreen, p, 34, 'Enemy') do
            if seenContact(brain, v) and not v:IsUnitState('Attached') and v:GetFractionComplete() >= 1 then
                local d = dist(p, v:GetPosition())
                if d <= (v[M28UnitInfo.refiDFRange] or 20) + 6 then
                    -- Leave a siege or commander fight to its own controller.
                    if EntityCategoryContains(categories.COMMAND + categories.STRUCTURE, v.UnitId) then return end
                    danger = danger + 1
                    if d < range then nearest, range = v:GetPosition(), d end
                end
            end
        end
        if not nearest or danger < 2 or brain:GetUnitsAroundPoint(categories.COMMAND, p, 36, 'Ally')[1] then return end
        local partner
        for _, ally in brain:GetUnitsAroundPoint(screen, p, 28, 'Ally') do
            if M28UnitInfo.IsUnitValid(ally) and not ally:IsUnitState('Attached') then
                if ally ~= u then partner = true end
                danger = danger - 1
                if danger <= 0 then return end
            end
        end
        -- A damaged tank can fall back with its partner. Leave isolated
        -- emergencies to normal micro once the tank drops below half health.
        if not partner and u:GetHealth() < u:GetMaxHealth() * 0.5 then return end
        -- Protect the full support radius around a live recovery.
        -- A patrol can provide cover without being the designated escort.
        if brain.NemesisLostMex then
            for _, site in brain.NemesisLostMex do
                if now < site.expires and dist(p, site.p) <= supportRadius then return end
            end
        end
        local dest = M28Utilities.MoveInDirection(p, M28Utilities.GetAngleFromAToB(nearest, p), 14, true, true, false)
        if not dest or dist(dest, nearest) < range + 9 or not M28Conditions.IsLocationInPlayableArea(dest)
            or M28Conditions.IsTargetNearActiveNukeTarget(dest, brain.M28Team, 65) then return end
        -- Require a friendly line to fall back toward. Do not leave nearby builders.
        if brain:GetUnitsAroundPoint(categories.MOBILE * categories.ENGINEER, p, 28, 'Ally')[1] then return end
        local joins
        for _, ally in brain:GetUnitsAroundPoint(screen, p, supportRadius, 'Ally') do
            if ally ~= u and M28UnitInfo.IsUnitValid(ally) and not ally:IsUnitState('Attached') then
                local q = ally:GetPosition()
                local d = dist(p, q)
                if d > 28 and dist(dest, q) < d - 5 then joins = true break end
            end
        end
        if not joins or not u:CanPathTo(dest) then return end
        -- Do not back away from one group into another line of fire.
        for _, v in brain:GetUnitsAroundPoint(enemyScreen, dest, 34, 'Enemy') do
            if seenContact(brain, v) and not v:IsUnitState('Attached') and v:GetFractionComplete() >= 1 then
                local point = v:GetPosition()
                local d = dist(dest, point)
                if d < dist(p, point) and d <= (v[M28UnitInfo.refiDFRange] or 20) + 6 then return end
            end
        end
        M28Orders.UpdateRecordedOrders(u)
        q = u[M28Orders.reftiLastOrders]
        if (q and q[1]) ~= first or (q and q[2]) or (not first and not u:IsIdleState()) then return end
        M28Orders.IssueTrackedMove(u, dest, 2, not first, 'NemBreakContact', false)
        q = u[M28Orders.reftiLastOrders]
        local order = q and q[1]
        if order and order ~= first and not q[2] and order[M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueMove
            and order[M28Orders.subreftOrderPosition] and dist(order[M28Orders.subreftOrderPosition], dest) < 1 then
            order.NemesisBreakUntil = now + 4
            u.NemesisContactCheck = now + 10
            return true
        end
    end

    local function regroup(state, team, units, now)
        local brain = units[1]:GetAIBrain()
        -- Leave the larger midgame formations to normal zone control.
        if now > 300 or state[M28Map.subrefLZbCoreBase] or not brain.NemesisOutnumbered
            or brain.NemesisFallback or brain.NemesisSeaUntil or brain.Human
            or not state[M28Map.subrefbEnemiesInThisOrAdjacentLZ]
            or LandOwner(team, M28Team, M28Map, M28Overseer) ~= brain then return units end
        -- Keep wider fronts on the existing reinforcement policy.
        local enemies = M28Team.tTeamData[team][M28Team.subreftoEnemyBrains]
        if not enemies or not enemies[2] or enemies[3] then return units end
        local rest
        for i, u in units do
            if giveGround(brain, u, now) then
                if not rest then
                    rest = {}
                    for j = 1, i - 1 do rest[j] = units[j] end
                end
            elseif rest then table.insert(rest, u) end
        end
        return rest or units
    end

    local control = ManageCombatUnitsInLandZone or NemesisManageCombatUnitsInLandZone
    ManageCombatUnitsInLandZone = function(data, state, team, plateau, zone, units, direct, indirect, support, unavailable, hover, adjacent)
        local original = units
        local now = GetGameTimeSeconds()
        local shared = M28Team.tTeamData[team]
        units=NemesisConvergeCommander(team,units,now)
        if not units[1] then return end
        units=NemesisScreenRecovery(units)
        if not units[1] then return end
        units=NemesisScreenBattery(state,team,units,now)
        if not units[1] then return end
        units=NemesisScreenRelief(team,units,now)
        if not units[1] then return end
        units=sendBatteryHunters(team,units,now)
        units=shellFactory(team,units,now)
        if not units[1] then return end
        if (shared.NemesisWingUntil or 0) > now or (shared.NemesisWatchUntil or 0) > now then
            local remaining
            for i, unit in units do
                local orders = unit[M28Orders.reftiLastOrders]
                if KeepWing(unit, orders and orders[1], state, team, now)
                    or ((shared.NemesisWatchUntil or 0) > now and pickOff(unit, orders, now, team)) then
                    if not remaining then
                        remaining = {}
                        for j = 1, i-1 do remaining[j] = units[j] end
                    end
                elseif remaining then table.insert(remaining, unit) end
            end
            units = remaining or units
            if not units[1] then return end
        end
        if direct and direct >= 35 and direct < 50 then
            SpotForHoplites(state, team, plateau, zone, units, now)
        end
        units = screenMex(state, team, units, now)
        if not units[1] then return end
        units = regroup(state, team, units, now)
        if not units[1] then return end
        units = FormColumn(state, team, plateau, zone, units)
        if not units[1] then return end
        local main = SplitWing(data, state, team, plateau, zone, units)
        if main ~= original then
            direct, indirect = 0, 0
            for _, u in main do
                if not EntityCategoryContains(M28UnitInfo.refCategoryAbsolver, u.UnitId) then
                    direct = math.max(direct, u[M28UnitInfo.refiDFRange] or 0)
                end
                indirect = math.max(indirect, u[M28UnitInfo.refiIndirectRange] or 0)
            end
        end
        local run = LandOwner(team, M28Team, M28Map, M28Overseer) and NemesisManageCombatUnitsInLandZone or control
        return run(data, state, team, plateau, zone, main, direct, indirect, support, unavailable, hover, adjacent)
    end
    -- Paths store zone numbers. Threat flags live under the per-team table,
    -- not at the numeric index of the army on the zone itself.
    local originalSafe = IsLandZonePathSafe
    IsLandZonePathSafe = function(plateau, data, team, index, island)
        if not LandOwner(team, M28Team, M28Map, M28Overseer) then
            return originalSafe(plateau, data, team, index, island)
        end
        local paths = data[island and M28Map.subrefLZPathingToOtherIslands or M28Map.subrefLZPathingToOtherLandZones]
        local route = paths and paths[index]
        if not route then return false end
        local path = route[island and M28Map.subrefIslandLZPath or M28Map.subrefLZPath]
        if not path then return true end
        local zones = M28Map.tAllPlateaus[plateau][M28Map.subrefPlateauLandZones]
        for _, id in path do
            local zone = zones[id]
            local state = zone and zone[M28Map.subrefLZTeamData][team]
            if not state or state[M28Map.subrefbDangerousEnemiesInThisLZ] then return false end
        end
        return true
    end
    -- Factory production consults the reverse index of zones raiding a
    -- target. The index contains *source* zones, even after a retarget.
    local function RaidState(plateau, zone, team)
        local region = M28Map.tAllPlateaus[plateau]
        local area = region and region[M28Map.subrefPlateauLandZones][zone]
        local state = area and area[M28Map.subrefLZTeamData][team]
        return state and state[M28Map.reftRaiderSubtable]
    end

    -- The first undefended structure can be a radar. Compare a short
    -- stretch of the existing path list for exposed, scouted production.
    local income = M28UnitInfo.refCategoryMex + M28UnitInfo.refCategoryMassFab
    local function RaidIncome(state, index, siphon)
        local value, payout = 0, 0
        for _, u in (state[M28Map.subrefTEnemyUnits] or {}) do
            if M28UnitInfo.IsUnitValid(u) then
                local producer = EntityCategoryContains(income, u.UnitId)
                if producer or (siphon and EntityCategoryContains(M28UnitInfo.refCategoryStructure, u.UnitId)) then
                    local contact = u:GetBlip(index)
                    if contact and contact:IsSeenNow(index) and not contact:IsKnownFake(index) then
                        if producer then value = value + math.max(1, u:GetBlueprint().Economy.ProductionPerSecondMass or 0) end
                        -- A single exposed kill can repay a raid. Discount bulky
                        -- targets and never value a whole base as one easy kill.
                        if siphon and u:GetFractionComplete() == 1 and u:GetHealth() <= 2500 then
                            payout = math.max(payout, Strategy.Reward(u) / math.max(1, u:GetHealth() / 600))
                        end
                    end
                end
            end
        end
        return value + math.min(4, payout / 30)
    end

    local function PreferIncome(plateau, origin, team, range, ignore, owner, home)
        local key = M28Map.subrefiCurRaidingZoneTarget
        local target = home[key]
        local now = GetGameTimeSeconds()
        if not target or now < (home.NemesisNextRaidCheck or 0) then return end
        home.NemesisNextRaidCheck = now + 6
        local zones = M28Map.tAllPlateaus[plateau][M28Map.subrefPlateauLandZones]
        local data = zones[origin]
        local paths = data[M28Map.subrefLZPathingToOtherLandZones]
        local baseline = (data[M28Map.subrefLZPathingToOtherLZEntryRef] or {})[target]
        if not baseline or not paths or not paths[baseline] then return end
        local dist = paths[baseline][M28Map.subrefLZTravelDist]
        local index = owner:GetArmyIndex()
        local siphon = Strategy.Vampirism()
        local min = RaidIncome(zones[target][M28Map.subrefLZTeamData][team], index, siphon)
        local best, score = target, (min+1) / (dist+60)
        for i, route in paths do
            local id = route[M28Map.subrefLZNumber]
            local travel = route[M28Map.subrefLZTravelDist]
            if i > 18 or travel > dist + 120 then break end
            if id ~= target and id ~= origin and id ~= ignore and not zones[id][M28Map.subrefbPacifistArea] then
                local state = zones[id][M28Map.subrefLZTeamData][team]
                local raids = state[M28Map.reftRaiderSubtable]
                if raids and (state[M28Map.subrefThreatEnemyStructureTotalMass] or 0) > 0
                    and (raids[M28Map.subrefiActiveRaidersTargetingThisZone] or 0) == 0
                    and (state[M28Map.subrefLZThreatAllyMobileDFTotal] or 0) == 0
                    and not raids[M28Map.subrefoLastEnemyDFLastRunFromWhenTryingToReachThisZone]
                    and state[M28Map.subrefLZThreatEnemyBestMobileDFRange] < range
                    and state[M28Map.subrefLZThreatEnemyBestStructureDFRange] < range
                    and (state[M28Map.subrefiNearbyEnemyLongRangeDFThreat] or 0) == 0
                    and M28Utilities.IsTableEmpty(state[M28Map.subreftoAllNearbyEnemyT2ArtiUnits]) then
                    local value = RaidIncome(state, index, siphon)
                    local rank = (value+1) / (travel+60)
                    if value > min and rank > score and IsLandZonePathSafe(plateau, data, team, i, false)
                        and not M28Conditions.IsTargetNearActiveNukeTarget(zones[id][M28Map.subrefMidpoint],team,65) then
                        score, best = rank, id
                    end
                end
            end
        end
        if best ~= target then
            local sources = M28Map.subreftiZonesTargetingThisForRaids
            local previous = RaidState(plateau, target, team)[sources] or {}
            for i = table.getn(previous),1,-1 do
                if previous[i] == origin then table.remove(previous,i) end
            end
            local raids = RaidState(plateau,best,team)
            raids[sources] = raids[sources] or {}
            home[key] = best
            for _, source in raids[sources] do if source == origin then return end end
            table.insert(raids[sources],origin)
        end
    end

    local selectRaid = GetRaidingZoneTarget
    GetRaidingZoneTarget = function(plateau, origin, team, range, ignore)
        local owner = LandOwner(team, M28Team, M28Map, M28Overseer)
        if not owner then
            return selectRaid(plateau, origin, team, range, ignore)
        end
        local home = RaidState(plateau, origin, team)
        local old = home and home[M28Map.subrefiCurRaidingZoneTarget]
        selectRaid(plateau, origin, team, range, ignore)
        if old and old ~= home[M28Map.subrefiCurRaidingZoneTarget] then
            local previous = RaidState(plateau, old, team)
            local sources = previous and previous[M28Map.subreftiZonesTargetingThisForRaids]
            if sources then
                for i = table.getn(sources), 1, -1 do
                    if sources[i] == origin then table.remove(sources, i) end
                end
            end
        end
        if home then PreferIncome(plateau, origin, team, range, ignore, owner, home) end
    end

    -- Only AssignUnitAsRaiderForTargetZone immediately replaces a target.
    -- A retreat ends the raid, even when the caller requested a partial
    -- release. Otherwise later updates and death count the same loss again.
    local clearRaid = ClearUnitRaiderStatus
    ClearUnitRaiderStatus = function(unit, team, changing, enemy)
        if not LandOwner(team, M28Team, M28Map, M28Overseer) then
            return clearRaid(unit, team, changing, enemy)
        end
        local plateau, origin, target = unit[refiRaidingBasePlateau], unit[refiRaidingBaseZone], unit[refiRaidingTargetZone]
        if not plateau or not origin or not target then return end
        local home = RaidState(plateau, origin, team)
        local raid = RaidState(plateau, target, team)
        local replacing = changing and not enemy
        if raid then
            local active = M28Map.subrefiActiveRaidersTargetingThisZone
            raid[active] = math.max(0, (raid[active] or 0) - 1)
            -- The lifetime total includes previous raids and lost units.
            if M28UnitInfo.IsUnitValid(enemy) then
                local p = enemy:GetPosition()
                raid[M28Map.subrefiEnemyDFRangeLastRunFromWhenTryingToReachThisZone] = enemy[M28UnitInfo.refiDFRange]
                raid[M28Map.subrefoLastEnemyDFLastRunFromWhenTryingToReachThisZone] = enemy
                raid[M28Map.subreftLastEnemyDFLastRunFromWhenTryingToReachThisZonePosition] = {p[1], p[2], p[3]}
            end
        end
        unit[refiRaidingTargetZone] = nil
        if not replacing then
            if home then
                local active = M28Map.subrefiActiveRaidersCreatedByThisZone
                home[active] = math.max(0, (home[active] or 0) - 1)
                if enemy and home[M28Map.subrefiCurRaidingZoneTarget] == target then
                    GetRaidingZoneTarget(plateau, origin, team, (unit[M28UnitInfo.refiCombatRange] or 28) - 3, target)
                end
            end
            unit[refiRaidingBasePlateau] = nil
            unit[refiRaidingBaseZone] = nil
            unit[refbFlaggedForPriorityScout] = nil
        end
    end

    -- A plateau can contain separate islands. Check the actual movement
    -- layer before dispatch and when resuming a crossing after combat.
    function NemesisRaidDestination(unit, team, plateau, target)
        local region = M28Map.tAllPlateaus[plateau]
        local area = region and region[M28Map.subrefPlateauLandZones][target]
        local point = area and area[M28Map.subrefMidpoint]
        if not point or area[M28Map.subrefbPacifistArea] or not M28Conditions.IsLocationInPlayableArea(point)
            or M28Conditions.IsTargetNearActiveNukeTarget(point, team, 65) then return end
        local layer = M28UnitInfo.GetUnitPathingType(unit)
        if layer == M28Map.refPathingTypeHover and unit:GetBlueprint().Physics.MotionType == 'RULEUMT_Amphibious' then
            layer = M28Map.refPathingTypeAmphibious
        end
        if NavUtils.CanPathTo(layer, unit:GetPosition(), point) then return point end
    end

    local assignRaid = AssignUnitAsRaiderForTargetZone
    AssignUnitAsRaiderForTargetZone = function(unit, target, plateau, origin)
        local brain = unit:GetAIBrain()
        local team = brain.M28Team
        if brain.NemesisAI and LandOwner(team, M28Team, M28Map, M28Overseer) then
            if unit.Dead or not NemesisRaidDestination(unit, team, plateau or unit[refiRaidingBasePlateau], target) then
                ClearUnitRaiderStatus(unit, team)
                return
            end
        end
        return assignRaid(unit, target, plateau, origin)
    end

    -- Use our team's threat estimates and the public resource markers.
    -- The engineer's normal allocator decides what to build on arrival.
    local workers = M28UnitInfo.refCategoryEngineer * categories.TECH1 * categories.LAND
        - categories.COMMAND - categories.SUBCOMMANDER
    local function safePassage(zones, team, from, to)
        local origin = zones[from]
        local entries = origin and origin[M28Map.subrefLZPathingToOtherLZEntryRef]
        local routes = origin and origin[M28Map.subrefLZPathingToOtherLandZones]
        local route = entries and routes and routes[entries[to]]
        local path = route and route[M28Map.subrefLZPath]
        if not path or not path[1] or (route[M28Map.subrefLZTravelDist] or 0) > 185 then return false end
        for _, z in path do
            local area = zones[z]
            local info = area and area[M28Map.subrefLZTeamData][team]
            if not info or area[M28Map.subrefbPacifistArea] or info[M28Map.subrefbDangerousEnemiesInThisLZ]
                or (info[M28Map.refiEnemyAirToGroundThreat] or 0) > 0 then return false end
        end
        return true
    end

    function NemesisClaimStart(brain, start)
        local team, now = brain.M28Team, GetGameTimeSeconds()
        if not start or brain.M28IsDefeated or LandOwner(team, M28Team, M28Map, M28Overseer) ~= brain
            or now < (brain.NemesisNextClaim or 0) or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) < 1
            or brain:GetCurrentUnits(workers) < 3 then return end
        local home = M28Map.GetPlayerStartPosition(brain)
        local p, from = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(home)
        local plateau, to = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(start)
        if (p or 0) <= 0 or p ~= plateau or from == to then return end
        -- Keep the trip within the guard's 100-second escort window.
        if M28Utilities.GetDistanceBetweenPositions(home, start) > 155 then return end
        local zones = M28Map.tAllPlateaus[p][M28Map.subrefPlateauLandZones]
        local base = zones[from] and zones[from][M28Map.subrefLZTeamData][team]
        local target = zones[to]
        local state = target and target[M28Map.subrefLZTeamData][team]
        if not base or not state or target[M28Map.subrefbPacifistArea] or base[M28Map.subrefbLZWantsDFSupport]
            or base[M28Map.subrefbDangerousEnemiesInThisLZ] or (base[M28Map.refiEnemyAirToGroundThreat] or 0) > 0
            or state[M28Map.subrefbDangerousEnemiesInThisLZ] or (state[M28Map.subrefTThreatEnemyCombatTotal] or 0) > 0
            or (state[M28Map.refiEnemyAirToGroundThreat] or 0) > 0
            or not M28Utilities.IsTableEmpty(state[M28Map.subrefTEngineersTravelingHere])
            or not safePassage(zones, team, from, to) or M28Conditions.IsTargetNearActiveNukeTarget(start, team, 65) then return end

        local point
        for _, marker in target[M28Map.subrefLZOrWZMexLocations] or {} do
            if M28Utilities.GetDistanceBetweenPositions(start, marker) <= 35 and M28Conditions.IsLocationInPlayableArea(marker)
                and not brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryMex, marker, 2, 'Ally')[1] then
                point = marker
                break
            end
        end
        if not point or brain:GetUnitsAroundPoint(M28UnitInfo.refCategoryEngineer, start, 35, 'Ally')[1] then return end
        local engineer, count = nil, 0
        for _, u in brain:GetUnitsAroundPoint(workers, home, 40, 'Ally') do
            if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain() == brain and u:GetFractionComplete() == 1
                and not u:IsUnitState('Attached') then
                local a, z = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(u:GetPosition())
                if a == p and z == from then
                    count = count + 1
                    if not engineer and (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
                        and not u[M28UnitInfo.refbSpecialMicroActive] and not u[M28Engineer.refbPrimaryBuilder]
                        and M28Utilities.IsTableEmpty(u[M28Engineer.reftQueuedBuildings])
                        and (u:IsIdleState() or u[M28Engineer.refiAssignedAction] == M28Engineer.refActionSpare)
                        and not u:IsUnitState('Building') and not u:IsUnitState('Reclaiming')
                        and NavUtils.CanPathTo(M28Map.refPathingTypeLand, u:GetPosition(), point) then engineer = u end
                end
            end
        end
        if count < 2 or not engineer then return end
        local guard, defenders = nil, 0
        for _, u in brain:GetUnitsAroundPoint(screen, home, 45, 'Ally') do
            if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain() == brain and not u:IsUnitState('Attached') and Ready(u, now) then
                defenders = defenders + 1
                if not guard and NavUtils.CanPathTo(M28Map.refPathingTypeLand, u:GetPosition(), point) then guard = u end
                if defenders >= 3 and guard then break end
            end
        end
        if defenders < 3 or not guard then return end
        -- Clearing the builder's old job releases its assistants as well.
        -- Register the escort only after the new move has been recorded.
        M28Orders.IssueTrackedMove(engineer, point, 3, false, 'NemClaim')
        M28Engineer.TrackEngineerAction(engineer, M28Engineer.refActionMoveToLandZone, false, 1, {p, to})
        if Follow(guard, engineer, now) then
            -- A tank supplies no build power. Clearing the engineer's
            -- work queue at a zone boundary must not dismiss its escort.
            local helpers = engineer[M28UnitInfo.reftoUnitsAssistingThis]
            for i, u in helpers or {} do
                if u == guard then table.remove(helpers, i) break end
            end
            guard[M28Orders.reftiLastOrders][1].NemesisClaim = true
            local shared = M28Team.tTeamData[team]
            shared.NemesisWingUntil = math.max(shared.NemesisWingUntil or 0, now + 100)
        end
        brain.NemesisNextClaim = now + 55
        return true
    end
end


-- Nemesis optional fighter shelter 410: use the manager's available MAA.
do
    local cover = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').FighterCover
    local standard = ManageMAAInLandZone
    local function AssignGuards(brain, state, team, free)
        local plan = cover(brain,M28Team,M28Map,M28Overseer,M28UnitInfo,M28Utilities)
        if plan and plan.acu and (plan.close or 0) >= 3
            and not state[M28Map.subrefbDangerousEnemiesInThisLZ]
            and (state[M28Map.subrefTThreatEnemyCombatTotal] or 0) == 0
            and not M28Conditions.IsTargetNearActiveNukeTarget(plan.point,team,65)
            and not M28Engineer.NemesisBuilderExposed(brain,plan.point,32,22,0) then
            local guards = plan.acu[reftoAssignedMAAGuards] or {}
            local need = 6
            for _, guard in guards do
                if M28UnitInfo.IsUnitValid(guard) and guard:GetAIBrain() == brain
                    and guard[refoAssignedUnitToGuard] == plan.acu then need = need-1 end
            end
            for i=table.getn(free),1,-1 do
                if need <= 0 then break end
                local u = free[i]
                if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain() == brain
                    and (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
                    and not u[M28UnitInfo.refbSpecialMicroActive] and not u[refoAssignedUnitToGuard]
                    and u:GetFractionComplete() >= 1 and not u:IsPaused() and not u:IsUnitState('Attached')
                    and not u:IsUnitState('Enhancing') and not u:IsUnitState('Upgrading')
                    and M28Utilities.GetDistanceBetweenPositions(u:GetPosition(),plan.point) <= 65
                    and not M28Conditions.IsTargetNearActiveNukeTarget(u:GetPosition(),team,65)
                    and not M28Engineer.NemesisBuilderExposed(brain,u:GetPosition(),32,22,0)
                    and u:CanPathTo(plan.point) then
                    -- Native guards keep following the ACU on later manager turns.
                    plan.acu[reftoAssignedMAAGuards] = guards
                    u[refoAssignedUnitToGuard] = plan.acu
                    table.insert(guards,table.remove(free,i))
                    M28Orders.IssueTrackedMove(u,plan.point,3,false,'NemAirGuard',false)
                    need = need-1
                end
            end
        end
    end
    ManageMAAInLandZone = function(data,state,team,plateau,zone,free)
        local roster = M28Team.tTeamData[team]
        if free[1] and roster then
            for _, brain in roster[M28Team.subreftoFriendlyActiveM28Brains] or {} do
                if brain.NemesisAI then AssignGuards(brain,state,team,free) end
            end
        end
        return standard(data,state,team,plateau,zone,free)
    end
end

-- Reselect at batch entry and again for jobs dispatched after a yield.
do
    local batch, dispatch = ManageAllLandZones, ManageSpecificLandZone
    ManageAllLandZones = function(brain, team, minor, cycle)
        local owner = M28Team.NemesisZoneManager(brain,team)
        if owner then return batch(owner,team, minor, cycle) end
    end
    ManageSpecificLandZone = function(brain, team, region, zone)
        local owner = M28Team.NemesisZoneManager(brain,team)
        if owner then return dispatch(owner,team,region,zone) end
    end
end
