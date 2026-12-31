-- Combat targeting and hull eligibility. The land manager owns movement.
local Strategy = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua')
local Intel = import('/mods/nemesis-ai/lua/AI/NemesisIntel.lua')

function Allowed(brain, teams, map, overseer)
    return brain and brain.NemesisAI and brain.NemesisPersonality == 'nemesisai'
        and not brain.Human and not brain.M28Easy and not brain.NemesisRetired
        and not brain.NemesisFallback and not brain.M28IsDefeated
        and not (brain.IsDefeated and brain:IsDefeated())
        and Strategy.LandOwner(brain.M28Team, teams, map, overseer)
end

-- Keep the same current-contact contract as other Nemesis combat policies.
Seen = Intel.Visible

function MonkeyTarget(unit, teams, map, overseer, info, orders, utilities, logic)
    if unit.UnitId ~= 'url0402' or unit[info.refbSpecialMicroActive]
        or unit[info.refbLastShotBlocked] or unit:IsUnitState('Attached')
        or not (orders.bDontConsiderCombinedArmy or unit.M28Active) then return end
    local brain = unit:GetAIBrain()
    if not Allowed(brain, teams, map, overseer) then return end
    local range = unit[info.refiDFRange] or 0
    if range <= 4 then return end
    -- Stay inside the main laser's range. The longer ranged bolters must
    -- not invite a close assault while the zone manager has chosen retreat.
    local priority = categories.COMMAND + info.refCategoryLandExperimental
        + info.refCategoryFixedShield + info.refCategoryT3PD
        + info.refCategoryMobileDFLand * categories.TECH3
    local queue = unit[orders.reftiLastOrders]
    local first = queue and queue[1]
    local current = first and first[orders.subrefiOrderType] == orders.refiOrderIssueAttack
        and first[orders.subrefoOrderUnitTarget]
    local best, bestValue, currentValue
    local position = unit:GetPosition()
    for _, enemy in brain:GetUnitsAroundPoint(priority, position, range - 2, 'Enemy') do
        if Seen(brain, enemy) and enemy:GetFractionComplete() >= 1
            and not enemy:IsUnitState('Attached') and not info.IsUnitUnderwater(enemy)
            and utilities.GetDistanceBetweenPositions(position, enemy:GetPosition()) <= range - 2 then
            local weight
            if EntityCategoryContains(categories.COMMAND, enemy.UnitId) then weight = 12
            elseif EntityCategoryContains(info.refCategoryLandExperimental, enemy.UnitId) then weight = 8
            elseif EntityCategoryContains(info.refCategoryFixedShield, enemy.UnitId) then weight = 6
            elseif EntityCategoryContains(info.refCategoryT3PD, enemy.UnitId) then weight = 5
            else weight = 3 end
            local shield = info.GetCurrentAndMaximumShield(enemy, false)
            local value = weight / (3 + (enemy:GetHealth() + shield) / 4000)
            if not logic.IsShotBlocked(unit, enemy) then
                if enemy == current then currentValue = value end
                if not bestValue or value > bestValue
                    or (value == bestValue and enemy:GetEntityId() < best:GetEntityId()) then
                    best, bestValue = enemy, value
                end
            end
        end
    end
    -- Finishing a valuable target beats repeatedly traversing the laser.
    if currentValue and currentValue * 1.25 >= bestValue then return current end
    return best
end

-- Only mobile hulls with reviewed, conventional death scripts. Nuclear
-- walkers and the Ythotha's death orb stay on their normal combat policy.
RecoveryHull = {url0402=true,uel0401=true,xrl0403=true,ual0401=true,
    bal0401=true,bal0402=true,bsl0401=true}

function Conventional(unit)
    local bp = unit:GetBlueprint()
    local c = bp.CategoriesHash
    if not RecoveryHull[unit.UnitId] or not c or not c.EXPERIMENTAL or not c.LAND or not c.MOBILE
        or c.NUKE or c.AIR or c.STRUCTURE or not bp.Wreckage then return false end
    for _,weapon in bp.Weapon or {} do
        if weapon.NukeWeapon or weapon.DamageType == 'Nuke' or (weapon.NukeInnerRingRadius or 0)>0
            or (weapon.NukeOuterRingRadius or 0)>0 or weapon.Label == 'DeathNukeWeapon'
            or (weapon.WeaponCategory == 'Death' and (weapon.DamageRadius or 0)>10) then return false end
    end
    return true
end
