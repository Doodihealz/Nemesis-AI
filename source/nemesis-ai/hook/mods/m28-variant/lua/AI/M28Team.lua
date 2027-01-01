
do
    -- A scout can cross a silo between engineer reviews. Use the existing
    -- detection callback and require the observer's own live blip.
    local detected = ConsiderAssigningUnitToZoneForBrain
    ConsiderAssigningUnitToZoneForBrain = function(brain,u)
        if brain and brain.NemesisAI and not brain.Human and not brain.NemesisFallback
            and brain.NemesisPersonality=='nemesisai' and not brain.NemesisRetired and not brain.M28IsDefeated
            and not M28Map.bIsCampaignMap and u and not IsDestroyed(u)
            and EntityCategoryContains(M28UnitInfo.refCategorySMD + M28UnitInfo.refCategorySML,u.UnitId) then
            M28Conditions.NemesisSighting(brain,u,GetGameTimeSeconds())
        end
        return detected(brain,u)
    end
end

do
    -- Check the full roster once. A free-for-all or a shared army needs
    -- its usual opening even when two opposing starts are nearby.
    local function facingTeam(players, enemies)
        for index in players do
            if index ~= 1 then return false end
        end
        local first = enemies[1]
        if not first or not enemies[2] or enemies[3] == enemies[2] then return false end
        local army = first:GetArmyIndex()
        for index, enemy in enemies do
            if index ~= 1 then
                if index ~= 2 and index ~= 3 then return false end
                local other = enemy:GetArmyIndex()
                if army == other or not IsAlly(army, other) then return false end
                if index == 3 and not IsAlly(enemies[2]:GetArmyIndex(), other) then return false end
            end
        end
        return true
    end

    -- This is the existing start-of-game strategy thread. On a reachable
    -- land front a lone adaptive player cannot trade its only factory for
    -- one early bomber. Keep explicit Air, Navy and other styles intact.
    local choose = ConsiderSpecialStrategyAssignment
    ConsiderSpecialStrategyAssignment = function(team)
        choose(team)
        local data = tTeamData[team]
        if not data or M28Map.bIsCampaignMap or M28Overseer.bNoRushActive or M28Overseer.bPacifistModeActive then return end
        local players = data[subreftoFriendlyHumanAndAIBrains]
        if not players or not players[1] or players[2] or table.getn(data[subreftoEnemyBrains]) < 2 then return end
        local brain = players[1]
        if not brain.NemesisAI or brain.NemesisPersonality ~= 'nemesisai' or brain.Human
            or not brain[M28Map.refbCanPathToEnemyBaseWithLand]
            or M28UnitInfo.IsUnitRestricted('ueb0101', brain:GetArmyIndex()) then return end
        -- Measure both playable axes. On a long map even nearby rivals
        -- can have a large, open flank that needs the normal expansion plan.
        local area = M28Map.rMapPlayableArea
        local width = area and area[3] - area[1] or ScenarioInfo.size[1]
        local depth = area and area[4] - area[2] or ScenarioInfo.size[2]
        local compact = width > 0 and depth > 0 and math.max(width, depth) <= 512
        local nearest = brain[M28Overseer.refiDistanceToNearestEnemyBase]
        brain.NemesisCloseFront = compact and (nearest or 9999) < 180
        -- Check distance independently of map size. On open fronts
        -- builders can reach more deposits before the first attack.
        local enemies = data[subreftoEnemyBrains]
        -- With a third opponent, keep both escorts unless the nearest
        -- enemy also has a long approach. Unknown distances keep the screen.
        brain.NemesisOutnumbered = not brain.M28Easy and facingTeam(players, enemies)
        local clearance = enemies[3] and 300 or 180
        local room = math.min(width, depth) > 256 and (nearest or 0) >= clearance
        brain.NemesisExpansionQueue = room and brain.NemesisOutnumbered
        -- Aeon lost outer mex after dropping the second escort on
        -- water-dominated 1v3 fronts. Preserve the existing queue there.
        if brain.NemesisExpansionQueue and enemies[3] and brain:GetFactionIndex() == M28UnitInfo.refFactionAeon
            and brain:GetMapWaterRatio() > 0.5 then
            brain.NemesisExpansionQueue = false
        end
        brain.NemesisOpeningEscort = brain.NemesisExpansionQueue and enemies[3] and 3
        if not compact then return end
        brain[M28Overseer.refbFirstBomber] = false
        local land, rush = M28Overseer.refbPrioritiseLand, M28Overseer.refbPrioritiseLowTech
        local oldLand, oldRush = brain[land], brain[rush]
        brain[land], brain[rush] = true, true
        -- Release the opening bias once initial land production is established.
        WaitTicks(1500)
        if not brain:IsDefeated() then brain[land], brain[rush] = oldLand, oldRush end
    end
end

-- Defeat settlement is the sole caller. A living army keeps its entire reserve.
-- Debit first. Remastered credits the recipient on the next economy tick.
do
    local inherited=GiveAllResourcesToAllies
    local pending, atTick = {}, -1
    local function room(b,key,stat)
        local capacity=b:GetArmyStat(stat,0).Value
        local committed=pending[b]
        return math.max(0,capacity-b:GetEconomyStored(key)-(committed and committed[key] or 0))
    end
    local function distribute(donor, roster, key, stat)
        local available=donor:GetEconomyStored(key)
        for _,slot in roster do
            if available<=0 then return end
            local recipient,capacity=nil,0
            for _,ally in roster do
                if ally~=donor and not ally.M28IsDefeated and not (ally.IsDefeated and ally:IsDefeated())
                    and (ally.M28AI or ScenarioInfo.Options.M28Teammate==1) then
                    local space=room(ally,key,stat)
                    if space>capacity then recipient,capacity=ally,space end
                end
            end
            if not recipient then return end
            local take=math.min(available,capacity)
            local paid=donor:TakeResource(key,take)
            if not paid or paid<=0 then return end
            recipient:GiveResource(key,paid)
            pending[recipient]=pending[recipient] or {}
            pending[recipient][key]=(pending[recipient][key] or 0)+paid
            if paid<take or paid>=available then return end
            available=math.min(available-paid,donor:GetEconomyStored(key))
        end
    end
    GiveAllResourcesToAllies=function(donor)
        if not donor.NemesisAI or donor.Human then return inherited(donor) end
        if not donor.M28IsDefeated then return end
        local data=tTeamData[donor.M28Team]
        local allies=data and data[subreftoFriendlyHumanAndAIBrains]
        if not allies then return end
        local tick=GetGameTick()
        if tick~=atTick then atTick,pending=tick,{} end
        distribute(donor,allies,'MASS','Economy_MaxStorage_Mass')
        distribute(donor,allies,'ENERGY','Economy_MaxStorage_Energy')
    end
end

-- A shore crossing can combine a new plateau with an old zone for
-- a Nemesis engineer. Reconcile only an invalid pair, using the observing
-- team's recorded position so this cannot expose a hidden unit.
do
    local register = AddUnitToLandZoneForBrain
    AddUnitToLandZoneForBrain = function(brain, unit, plateau, zone, air)
        if not air and plateau and plateau > 0 then
            local lands = M28Map.tAllPlateaus[plateau][M28Map.subrefPlateauLandZones]
            local cell = lands[zone]
            if not (cell and cell[M28Map.subrefLZTeamData]) and M28UnitInfo.IsUnitValid(unit)
                and unit:GetAIBrain().NemesisAI then
                local known = unit[M28UnitInfo.reftLastKnownPositionByTeam]
                local pos = known and known[brain.M28Team]
                if pos then
                    local p,z = M28Map.GetClosestPlateauOrZeroAndZoneToPosition(pos)
                    if p == plateau and z and lands[z] and lands[z][M28Map.subrefLZTeamData] then
                        zone = z
                    end
                end
            end
        end
        return register(brain, unit, plateau, zone, air)
    end
end
