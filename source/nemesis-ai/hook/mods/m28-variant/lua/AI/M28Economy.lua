
do
    local LandOwner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner

    -- A team can forecast a shortage even after the last factory's
    -- inexpensive order is fully banked. Preserve its queue while the
    -- reserve covers both resources, including a margin for the ACU.
    local priorities = GetCategoryAndActionsToPauseWhenStalling
    GetCategoryAndActionsToPauseWhenStalling = function(team, mass, pause)
        local list, jobs = priorities(team, mass, pause)
        local data = M28Team.tTeamData[team]
        local players = data and data[M28Team.subreftoFriendlyActiveM28Brains]
        local brain = players and players[1]
        if not list or not brain or not brain.NemesisCloseFront or players[2] or pause == false
            or LandOwner(team, M28Team, M28Map, M28Overseer) ~= brain
            or GetGameTimeSeconds() > 600 or brain:GetCurrentUnits(M28UnitInfo.refCategoryLandFactory) ~= 1 then
            return list, jobs
        end
        for _, factory in brain:GetListOfUnits(M28UnitInfo.refCategoryLandFactory, false, true) do
            if M28UnitInfo.IsUnitValid(factory) and factory:GetFractionComplete() == 1
                and not factory:IsPaused() and not factory:IsUnitState('Upgrading') and factory:IsUnitState('Building') then
                local product = factory:GetFocusUnit()
                if M28UnitInfo.IsUnitValid(product) and EntityCategoryContains(categories.TECH1 * categories.MOBILE, product.UnitId) then
                    local eco = product:GetBlueprint().Economy
                    if brain:GetEconomyStored('MASS') >= eco.BuildCostMass + 60
                        and brain:GetEconomyStored('ENERGY') >= eco.BuildCostEnergy + 250 then
                        -- Preserve priority indices and the shared cache.
                        local copy = {}
                        for n, category in list do
                            if category == iSpecialHQCategory then
                                -- Other HQ upgrades need the engine's special handling.
                                if brain:GetCurrentUnits(M28UnitInfo.refCategoryAllHQFactories - M28UnitInfo.refCategoryLandFactory) > 0 then return list, jobs end
                                copy[n] = M28UnitInfo.refCategoryAllHQFactories - M28UnitInfo.refCategoryLandFactory
                            elseif type(category) ~= 'string' and EntityCategoryContains(category, factory.UnitId) then
                                copy[n] = category - M28UnitInfo.refCategoryLandFactory
                            else
                                copy[n] = category
                            end
                        end
                        return copy, jobs
                    end
                end
            end
        end
        return list, jobs
    end
end

do
    -- Refuse before a queue is cleared or the HQ tracker is incremented.
    local upgrade=UpgradeUnit
    UpgradeUnit=function(unit,track,wait)
        if M28Orders.NemesisHoldTech3(unit) then return end
        -- A Paragon can finish the last radar or shield tier while another
        -- upgrade is still pending. Never requeue the empty upgrade ID.
        if M28UnitInfo.IsUnitValid(unit) and unit:GetAIBrain().NemesisAI
            and not EntityCategoryContains(M28UnitInfo.refCategoryFactory,unit.UnitId)
            and unit:GetBlueprint().General.UpgradesTo == '' then return end
        return upgrade(unit,track,wait)
    end
end

-- The shared UnitInfo module stays intact. Only this economy controller
-- ignores automated pause requests for active Nemesis reclaim orders.
do
    local info=M28UnitInfo
    -- A storage building raises the percentage-based stall reserve while
    -- the ACU is already upgrading. Spend the buffer down to a fixed floor
    -- only for the opening gun. Leave genuine shortfalls to the economy AI.
    local function fundedGun(u)
        if not u or u.UnitId ~= 'ual0001' or not info.IsUnitValid(u)
            or not (M28Orders.bDontConsiderCombinedArmy or u.M28Active) then return false end
        local brain = u:GetAIBrain()
        local line = brain and brain.NemesisPass
        if not line or not line.boost or not brain.NemesisAI or not brain.NemesisSeeker
            or not brain.NemesisCloseFront or brain.Human or brain.M28Easy or brain.NemesisFallback
            or brain.NemesisSeaUntil or brain.NemesisWithdraw or u.NemesisEvacuation
            or GetGameTimeSeconds() > 700 or not u:IsUnitState('Enhancing') then return false end
        local queue = u[M28Orders.reftiLastOrders]
        local current = queue and queue[1]
        return current and current[M28Orders.subrefiOrderType] == M28Orders.refiOrderEnhancement
            and current[M28Orders.subrefsOrderBlueprint] == 'HeatSink'
            and brain:GetEconomyStored('ENERGY') >= 1400 and brain:GetEconomyStored('MASS') >= 20
    end
    M28UnitInfo=setmetatable({
        PauseOrUnpauseMassUsage=function(u,pause,team,priority)
            if pause and (fundedGun(u) or M28Engineer.NemesisHarvesting(u)) then return end
            return info.PauseOrUnpauseMassUsage(u,pause,team,priority)
        end,
        PauseOrUnpauseEnergyUsage=function(u,pause,exclude,team,priority)
            if pause and (fundedGun(u) or M28Engineer.NemesisHarvesting(u)) then return end
            return info.PauseOrUnpauseEnergyUsage(u,pause,exclude,team,priority)
        end,
    },{__index=info})
end

-- A late capture or death callback may refer to a retired zone.
-- Preserve the original wait argument, which also bounds recount retries.
do
    local recount = UpdateZoneM28AllMexByTech
    UpdateZoneM28AllMexByTech = function(brain,plateau,zone,dead,delay)
        if brain.NemesisAI and (brain.M28IsDefeated or not M28Map.NemesisZoneTeam(brain.M28Team,plateau,zone)) then return end
        return recount(brain,plateau,zone,dead,delay)
    end
end
