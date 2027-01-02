-- Commit a local tank force against a commander only using the attacking
-- army's own contacts. A damage callback alone does not grant sight.
do
    local previous = ConsiderAllInLandPushOnACU
    local function visible(target, army)
        if not M28UnitInfo.IsUnitValid(target) or not target.GetBlip then return false end
        local blip = target:GetBlip(army)
        return blip and blip:IsSeenNow(army) and not blip:IsKnownFake(army)
            and IsEnemy(army, target:GetArmy())
    end

    local function available(u, brain, now)
        if not M28UnitInfo.IsUnitValid(u) or u:GetAIBrain() ~= brain
            or not (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
            or u[M28UnitInfo.refbSpecialMicroActive] or u:IsUnitState('Attached')
            or u:GetFractionComplete() < 1 or u:GetHealth() < 0.65 * u:GetMaxHealth()
            or now - (u[M28UnitInfo.refiTimeLastTriedRetreating] or -100) < 8 then return false end
        local q = u[M28Orders.reftiLastOrders]
        local first = q and q[1]
        return not first or (not q[2] and (first[M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueMove
            or first[M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueAggressiveMove))
    end

    local function release(group, brain)
        for u, accepted in group do
            if M28UnitInfo.IsUnitValid(u) and u:GetAIBrain() == brain
                and (M28Orders.bDontConsiderCombinedArmy or u.M28Active)
                and not u[M28UnitInfo.refbSpecialMicroActive] then
                local q = u[M28Orders.reftiLastOrders]
                if q and q[1] == accepted and not q[2] then M28Orders.IssueTrackedClearCommands(u) end
            end
        end
    end

    ConsiderAllInLandPushOnACU = function(brain, target)
        if not brain.NemesisAI then return previous(brain, target) end
        local now = GetGameTimeSeconds()
        if brain.Human or brain.M28Easy or brain.M28IsDefeated or M28Map.bIsCampaignMap
            or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive
            or now < (brain.NemesisPushReview or 0) then return end
        local army = brain:GetArmyIndex()
        if not visible(target, army) then return end
        brain.NemesisPushReview = now + 1
        local point = target:GetPosition()
        if M28Conditions.IsTargetNearActiveNukeTarget(point, brain.M28Team, 65) then return end
        local command = M28UnitInfo.GetCombatThreatRating({target}, true)
        if command > 3000 then return end
        local line = M28UnitInfo.refCategoryMobileDFLand - M28UnitInfo.refCategorySkirmisher
        local tanks = {}
        for _, u in brain:GetUnitsAroundPoint(line - categories.COMMAND - categories.EXPERIMENTAL
                - categories.ENGINEER - categories.SUBCOMMANDER, point, 52, 'Ally') do
            if available(u, brain, now) then table.insert(tanks, u) end
        end
        if not tanks[2] then return end
        local force = M28UnitInfo.GetCombatThreatRating(tanks, false)
        if force <= math.max(800, command + math.max(400, command * 0.4)) then return end
        local defenders = {target}
        for _, v in brain:GetUnitsAroundPoint(line + M28UnitInfo.refCategoryPD + categories.COMMAND, point, 90, 'Enemy') do
            if v ~= target and visible(v, army) then table.insert(defenders, v) end
        end
        if force <= 1.15 * M28UnitInfo.GetCombatThreatRating(defenders, true) then return end
        -- This callback already runs in its own thread. Record each exact
        -- accepted order so withdrawal never cancels a replacement command.
        local group = {}
        for _, u in tanks do
            M28Orders.IssueTrackedAttack(u, target, false, 'NemVisiblePush', false)
            local q = u[M28Orders.reftiLastOrders]
            if q and q[1] and not q[2] and q[1][M28Orders.subrefoOrderUnitTarget] == target
                and q[1][M28Orders.subrefiOrderType] == M28Orders.refiOrderIssueAttack then
                group[u] = q[1]
            end
        end
        if not next(group) then return end
        brain.NemesisPushReview = now + 9
        for _=1,16 do
            WaitTicks(5)
            if brain.M28IsDefeated or not brain.NemesisAI or not visible(target, army)
                or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive
                or M28Conditions.IsTargetNearActiveNukeTarget(target:GetPosition(), brain.M28Team, 65) then break end
        end
        release(group, brain)
    end
end

do
    local Strategy = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua')
    local assets = (categories.STRUCTURE - categories.WALL) + categories.COMMAND + categories.EXPERIMENTAL
    -- Called for a visible launch, or when normal missile tracking first
    -- acquires an incoming nuke. The latter may have an unseen launcher.
    function NemesisIncoming(brain, projectile, source, point, radius, nuclear)
        if brain.M28IsDefeated or not point or not M28Conditions.IsLocationInPlayableArea(point)
            or not Strategy.LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) then return end
        local army = brain:GetArmyIndex()
        if nuclear and projectile.NemesisWarned and projectile.NemesisWarned[army] then return end
        local threatened, commander
        for _, unit in brain:GetUnitsAroundPoint(assets, point, radius+4, 'Ally') do
            if unit:GetAIBrain() == brain then
                threatened = true
                if EntityCategoryContains(categories.COMMAND, unit.UnitId) then
                    commander = true
                    if not nuclear then
                        unit.NemesisShellUntil = GetGameTimeSeconds()+12
                        unit.NemesisShellPoint = {point[1],point[2],point[3]}
                        unit.NemesisShellRadius = radius
                    end
                    break
                end
            end
        end
        if not threatened then return end
        if nuclear then
            projectile.NemesisWarned = projectile.NemesisWarned or {}
            projectile.NemesisWarned[army] = true
            if M28ACU.NemesisEvacuate then M28ACU.NemesisEvacuate(brain, projectile, point, radius) end
        end
        M28Building.NemesisReportBattery(brain, source, nuclear, commander, point)
    end

    local avoid = KeepUnitsAwayFromNukeOrTMLTarget
    KeepUnitsAwayFromNukeOrTMLTarget = function(missile, launcher, team, hostile)
        if hostile and missile.InnerRing and missile.OuterRing and not missile:BeenDestroyed()
            and missile.GetCurrentTargetPosition and launcher and launcher.UnitId
            and EntityCategoryContains(M28UnitInfo.refCategorySML,launcher.UnitId)
            and Strategy.LandOwner(team,M28Team,M28Map,M28Overseer) then
            local radius = type(missile.OuterRing)=='table' and missile.OuterRing.Radius or missile.OuterRing
            for _, brain in M28Team.tTeamData[team][M28Team.subreftoFriendlyActiveM28Brains] do
                NemesisIncoming(brain,missile,launcher,missile:GetCurrentTargetPosition(),tonumber(radius) or 50,true)
            end
        end
        return avoid(missile,launcher,team,hostile)
    end
end
