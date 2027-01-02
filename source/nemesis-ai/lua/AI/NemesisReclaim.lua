-- Nearby salvage for free engineers. The caller owns orders, danger checks
-- and reservations. Never spend a path query on every tree in a forest.
local function distance(a,b)
    local dx,dz = a[1]-b[1],a[3]-b[3]
    return dx*dx+dz*dz
end

function Nearby(brain, unit, radius, available, energyOnly)
    local mass = not energyOnly and brain:GetEconomyStoredRatio('MASS') < 0.97
    local power = brain:GetEconomyStoredRatio('ENERGY')
    if not mass and power >= 0.97 then return end
    local energyWeight = power >= 0.97 and 0 or power < 0.2 and 0.2 or 0.05
    local pos = unit:GetPosition()
    local x,z = pos[1],pos[3]
    local area = ScenarioInfo.MapData and ScenarioInfo.MapData.PlayableRect
    local props = GetReclaimablesInRect(Rect(x-radius,z-radius,x+radius,z+radius))
    local best, value, checks = nil, 0, 0
    local reach = unit:GetBlueprint().Economy.MaxBuildDistance or 5
    for _, prop in props or {} do
        local amount = ((mass and prop.MaxMassReclaim or 0) + energyWeight*(prop.MaxEnergyReclaim or 0))
            * (prop.ReclaimLeft or 1)
        if amount > 0 and not prop:BeenDestroyed() then
            local p = prop.CachePosition or prop:GetPosition()
            local d = distance(pos,p)
            local score = amount / (6 + math.max(0, math.sqrt(d)-reach))
            if score > value and d <= radius*radius
                and (not area or (p[1]>area[1] and p[1]<area[3] and p[3]>area[2] and p[3]<area[4]))
                and (d <= reach*reach or checks < 6)
                and available(prop,p) then
                if d <= reach*reach then
                    best,value = prop,score
                elseif checks < 6 then
                    checks = checks + 1
                    if unit:CanPathTo(p) then best,value = prop,score end
                end
            end
        end
    end
    return best,props
end
