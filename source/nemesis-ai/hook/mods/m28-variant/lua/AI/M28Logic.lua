-- Keep inherited M28 results intact. The dedicated scorer uses the same
-- v326 arithmetic with explicit visibility boundaries for Nemesis enemies.
do
    local visible=import('/mods/nemesis-ai/lua/AI/NemesisIntel.lua').Visible
    local fair,shielded=import('/mods/nemesis-ai/lua/AI/NemesisBlast.lua').Bind(M28Utilities,M28UnitInfo,M28Map,
        M28Team,M28Building,M28Overseer,M28Profiler,visible)
    local inherited=GetDamageFromBomb
    GetDamageFromBomb=function(brain,point,radius,damage,allyCost,allyRadius,cumulative,size,multiple,
        mobile,artillery,shield,previous,specialFactor,special,reclaim,underwater,gunship)
        local fn=brain.NemesisAI and not brain.Human and not M28Map.bIsCampaignMap and fair or inherited
        return fn(brain,point,radius,damage,allyCost,allyRadius,cumulative,size,multiple,
            mobile,artillery,shield,previous,specialFactor,special,reclaim,underwater,gunship)
    end
    function NemesisShielded(brain,target,threshold)
        return brain.NemesisAI and not brain.Human and shielded(brain,target,threshold) or false
    end
end


do
    local LandOwner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    local production = M28UnitInfo.refCategoryT2Mex + M28UnitInfo.refCategoryT3Mex
        + M28UnitInfo.refCategoryMassFab * (categories.TECH2 + categories.TECH3)
    local targets = production + M28UnitInfo.refCategoryEngineer
    local function DenialValue(brain, point, radius, damage)
        if not M28Conditions.IsLocationInPlayableArea(point) then return 0 end
        local zone, state = M28Map.GetLandOrWaterZoneData(point, true, brain.M28Team)
        if not state or zone[M28Map.subrefbPacifistArea] or (state[M28Map.refiModDistancePercent] or 0) <= 0.6 then
            return 0
        end
        local industry, engineer = 0, false
        local index = brain:GetArmyIndex()
        for _, unit in brain:GetUnitsAroundPoint(targets, point, radius, 'Enemy') do
            local blip = unit:GetBlip(index)
            if blip and blip:IsSeenNow(index) and unit:GetFractionComplete() >= 1 then
                if EntityCategoryContains(production, unit.UnitId) then
                    if damage >= unit:GetMaxHealth() then
                        industry = industry + 0.15 * (unit:GetBlueprint().Economy.BuildCostMass or 0)
                    end
                else
                    engineer = true
                end
            end
        end
        local value, fresh = 0, 0
        local records = brain.NemesisObservedWrecks
        if records then
            local now = GetGameTimeSeconds()
            for i = table.getn(records), 1, -1 do
                local wreck = records[i]
                local age = now - wreck.time
                if age >= 60 then
                    table.remove(records, i)
                else
                    local dx, dz = wreck.x - point[1], wreck.z - point[3]
                    -- Check each wreck at scoring time. A land blast can cover
                    -- a shoreline, and a previous crater can flood a dry site.
                    if not wreck.collecting and not wreck.flight and dx*dx + dz*dz <= radius*radius
                        and GetTerrainHeight(wreck.x, wreck.z) >= GetSurfaceHeight(wreck.x, wreck.z) then
                        if age < 25 then fresh = fresh + 1 end
                        value = value + wreck.mass * (1 - age / 60)
                    end
                end
            end
        end
        -- Leave targeting, anti-nuke checks, salvo timing and launch thresholds
        -- with the launcher. Never let denial undo friendly-fire penalties.
        -- An exposed pile deep in enemy territory can pay for a strike
        -- on its own. A lone hulk needs workers or industry in the blast.
        local cluster = fresh >= 2 and value >= 30000 and state[M28Map.refiModDistancePercent] >= 0.75
        if not engineer and industry<=0 then return 0 end
        -- Count only a fraction of a recoverable hull. A wreck alone cannot
        -- justify a launch. Visible construction capacity makes recovery likelier.
        if not engineer then value=value*0.3 end
        local bonus = math.min(2000, industry) + math.min(cluster and 36000 or 14000,
            value * (cluster and 0.7 or engineer and 0.6 or 0.35))
        if bonus <= 0 or M28Conditions.IsTargetNearActiveNukeTarget(point, brain.M28Team, 65)
            or not M28Utilities.IsTableEmpty(brain:GetUnitsAroundPoint(categories.ALLUNITS, point, radius * 2.5, 'Ally')) then
            return 0
        end
        return bonus
    end

    local bomb = GetDamageFromBomb
    GetDamageFromBomb = function(brain, point, radius, damage, allyCost, allyRadius, cumulative, size, multiple,
        mobile, artillery, shield, previous, specialFactor, special, reclaim, underwater, gunship)
        -- The SML passes these ally factors in both its direct and refined
        -- scores. Replace its shared reclaim-grid term, never add it twice.
        local strategic = allyCost == 2 and allyRadius == 2.5 and radius >= 10 and damage >= 10000
            and brain.NemesisAI
        -- The shared grid cannot separate seabed mass from dry wrecks.
        -- Suppress it even on mixed teams, where custom bonuses are off.
        if strategic then reclaim = nil end
        -- The inherited 'previous' branch merges remembered entities into
        -- live damage scoring. Recollection is handled by point memory.
        if brain.NemesisAI then previous=false end
        local score = bomb(brain, point, radius, damage, allyCost, allyRadius, cumulative, size, multiple,
            mobile, artillery, shield, previous, specialFactor, special, reclaim, underwater, gunship)
        if strategic and (score > 0 or (score == 0 and brain.NemesisObservedWrecks))
            and LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) then
            score = score + DenialValue(brain, point, radius, damage)
        end
        return score
    end
    -- Only adjust the launcher's direct score for a confirmed kill. Its
    -- shields, cliff, in-flight damage and repeat-shot checks still apply.
    local economic = M28UnitInfo.refCategoryT2Mex + M28UnitInfo.refCategoryT3Mex
        + M28UnitInfo.refCategoryMassFab * (categories.TECH2 + categories.TECH3)
    local function TacticalValue(brain, point, radius, damage)
        local index = brain:GetArmyIndex()
        local offer = brain.NemesisTacticalOffer
        if offer and offer.time == GetGameTimeSeconds() and M28UnitInfo.IsUnitValid(offer.worker) then
            local pos = offer.worker:GetPosition()
            if pos[1] == point[1] and pos[3] == point[3] then
                return math.min(900, offer.wreck.mass * 0.06)
            end
        end
        for _, unit in brain:GetUnitsAroundPoint(economic, point, 0.5, 'Enemy') do
            local blip = unit:GetBlip(index)
            if blip and blip:IsSeenNow(index) and unit:GetFractionComplete() >= 1 and unit:GetHealth() <= damage
                and M28Utilities.IsTableEmpty(brain:GetUnitsAroundPoint(categories.ALLUNITS, point, radius + 4, 'Ally'))
                and not M28Conditions.IsTargetNearActiveNukeTarget(point, brain.M28Team, 65) then
                return math.min(500, (unit:GetBlueprint().Economy.BuildCostMass or 0) * 0.25)
            end
        end
        return 0
    end

    local Strategy = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua')
    -- Keep the original range, splash, repeated misses, shield and friendly
    -- damage calculations. Favour clean finishes among already worthwhile shots.
    local function FinishBonus(brain, point, radius, damage, score)
        if not Strategy.Active() or not LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer)
            or M28Conditions.IsTargetNearActiveNukeTarget(point, brain.M28Team, 65) then return 0 end
        local army, bonus = brain:GetArmyIndex(), 0
        local victims = brain:GetUnitsAroundPoint(categories.STRUCTURE - categories.WALL, point, math.min(radius, 6), 'Enemy')
        for i = 1, math.min(8, table.getn(victims)) do
            local target = victims[i]
            local contact = M28UnitInfo.IsUnitValid(target) and target:GetBlip(army)
            if contact and contact:IsSeenNow(army) and not contact:IsKnownFake(army)
                and target:GetFractionComplete() >= 1 and target:GetHealth() <= damage
                and not M28UnitInfo.IsUnitUnderwater(target) and not NemesisShielded(brain, target, 0) then
                local bp = target:GetBlueprint()
                local xp = bp.BetterVeterency and (bp.Economy.BuildCostMass or 0) * 0.16 or 0
                bonus = bonus + xp + Strategy.Reward(target)
            end
        end
        if bonus > 0 and M28Utilities.IsTableEmpty(brain:GetUnitsAroundPoint(categories.ALLUNITS, point, radius + 4, 'Ally')) then
            return math.min(score * 0.45, bonus)
        end
        return 0
    end

    local tacticalBomb = GetDamageFromBomb
    GetDamageFromBomb = function(brain, point, radius, damage, allyCost, allyRadius, cumulative, size, multiple,
        mobile, artillery, shield, previous, specialFactor, special, reclaim, underwater, gunship)
        local score = tacticalBomb(brain, point, radius, damage, allyCost, allyRadius, cumulative, size, multiple,
            mobile, artillery, shield, previous, specialFactor, special, reclaim, underwater, gunship)
        if artillery and previous and brain.NemesisAI and score > 0 and radius > 0 and damage > 0 then
            return score + FinishBonus(brain, point, radius, damage, score)
        end
        if cumulative and previous and artillery == false and not allyCost and not allyRadius
            and radius >= 1 and radius <= 4 and damage >= 2000 and damage < 10000 and score > 0
            and brain.NemesisAI and LandOwner(brain.M28Team, M28Team, M28Map, M28Overseer) then
            return score + TacticalValue(brain, point, radius, damage)
        end
        return score
    end
end
