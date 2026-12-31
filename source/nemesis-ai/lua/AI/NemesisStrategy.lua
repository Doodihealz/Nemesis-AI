-- Only change decisions owned exclusively by regular Nemesis armies.
-- Shared M28 teams, player AUTO control and scripted scenarios stay on stock policy.
local function living(b)
    return b and not b.NemesisRetired and not b.M28IsDefeated and not (b.IsDefeated and b:IsDefeated())
end

function LandOwner(team, teams, map, overseer)
    if not team or not teams or not teams.tTeamData or not map or not overseer
        or map.bIsCampaignMap or overseer.bNoRushActive or overseer.bPacifistModeActive then return end
    local data = teams.tTeamData[team]
    local armies = data and data[teams.subreftoFriendlyActiveM28Brains]
    if not armies then return end
    local owner
    for _, brain in armies do
        if living(brain) then
            if not brain.NemesisAI or brain.Human or brain.M28Easy then return end
            owner = owner or brain
        end
    end
    if not owner then return end
    -- The active M28 roster excludes ordinary humans and other AI mods.
    local all = data[teams.subreftoFriendlyHumanAndAIBrains]
    if all then
        for _, ally in all do
            if (ally.Human or not ally.NemesisAI or ally.M28Easy) and living(ally) then return end
        end
    end
    return owner
end

-- Default to an ordinary connected land duel. Callers may opt into wide 1v2 starts.
-- A sparse roster can hide another player beyond an empty second slot.
local function sole(roster, member)
    if not member or not roster or roster[1] ~= member then return false end
    for index in roster do if index ~= 1 then return false end end
    return true
end

function LandDuel(brain, teams, map, overseer, allowPair)
    if not brain or not brain.NemesisAI or brain.NemesisPersonality ~= 'nemesisai'
        or brain.Human or brain.M28Easy or brain.NemesisFallback or brain.NemesisSeaUntil
        or not map or not brain[map.refbCanPathToEnemyBaseWithLand]
        or LandOwner(brain.M28Team, teams, map, overseer) ~= brain then return false end
    local team = teams.tTeamData[brain.M28Team]
    local enemies = team[teams.subreftoEnemyBrains]
    if not sole(team[teams.subreftoFriendlyHumanAndAIBrains],brain) then return false end
    if sole(enemies,enemies and enemies[1]) then return true end
    -- Only selected opening and logistics decisions opt into 1v2. A second
    -- opponent in a free-for-all or a sparse roster must not enable them.
    if not allowPair or not enemies or not enemies[1] or not enemies[2]
        or (map.iMapSize or 0)<768
        or (brain[overseer.refiDistanceToNearestEnemyBase] or 0)<450 then return false end
    for k in enemies do if k~=1 and k~=2 then return false end end
    local first,second=enemies[1],enemies[2]
    if first==second or not first.GetArmyIndex or not second.GetArmyIndex then return false end
    local a,b=first:GetArmyIndex(),second:GetArmyIndex()
    if not a or not b or a==b or not IsAlly(a,b) then return false end
    -- In the paired starts only Cybran reliably converted the early
    -- engineer sequence into a larger army. Preserve the other openings,
    -- then enable the same expansion and reinforcement rules for everyone.
    return GetGameTimeSeconds() >= 360 or brain:GetFactionIndex() == 3
end

-- FA Remastered build.cpp checks both the builder footprint and the
-- target skirt. Keep construction range and exit clearance in agreement.
function BuildReach(unit, id)
    local target = __blueprints[id]
    local skirt = target and target.Physics
    if not skirt or not skirt.SkirtSizeX or not skirt.SkirtSizeZ then return end
    local bp = unit:GetBlueprint()
    local fp = bp.Footprint
    local own = type(fp)=='table' and math.max(fp.SizeX or 0,fp.SizeZ or 0) or 1
    return bp.Economy.MaxBuildDistance + own + math.max(skirt.SkirtSizeX,skirt.SkirtSizeZ)
end

-- A team-wide Paragon flag can survive an ally's transfer. Check ownership
-- and completion at each decision, including after capture or destruction.
function ParagonOnline(brain, teams, map, overseer, info)
    if not brain or not brain.NemesisAI or brain:GetFactionIndex() ~= info.refFactionAeon
        or brain[overseer.refbCloseToUnitCap] or brain:GetCurrentUnits(info.refCategoryParagon) <= 0
        or not LandOwner(brain.M28Team, teams, map, overseer) then return false end
    for _, unit in brain:GetListOfUnits(info.refCategoryParagon, false, true) do
        if info.IsUnitValid(unit) and unit:GetAIBrain() == brain and unit:GetFractionComplete() >= 1
            and unit:GetHealth() >= unit:GetMaxHealth() * 0.8 and not unit:IsPaused()
            and not unit:IsUnitState('Upgrading') then return true end
    end
    return false
end

-- Mod metadata only identifies the optional configuration. Actual capabilities
-- come from processed hulls. The match has one immutable blueprint set.
local function fraction(x)
    return type(x) == 'number' and x >= 0 and x <= 1 and x
end
local features
local function capabilities()
    if features then return features end
    local result = {energy=0, vamp=false, vet=false}
    local samples = {'uel0101','ual0101','url0101','xsl0101','ueb1103','ueb0101','uel0201','ual0201'}
    for _,id in samples do
        local bp = __blueprints[id]
        if bp then
            if bp.BetterVeterency then result.vet=true end
            if bp.Wreckage and fraction(bp.Wreckage.ResourceVampirismMass) then result.vamp=true end
        end
    end
    if result.vamp then
        for _,mod in (__active_mods or {}) do
            if mod.uid == 'c6f2b87e-9421-4f75-a691-3e90c82f1715' and mod.enabled ~= false
                and tonumber(mod.version)==2 and type(mod.location)=='string' then
                local path = string.gsub(mod.location,'/+$','')..'/lua/config.lua'
                if string.find(path,'^/mods/[^/]+/lua/config%.lua$') and not string.find(path,'%.%.')
                    and DiskGetFileInfo(path) then
                    local ok,config=pcall(import,path)
                    if ok and type(config)=='table' then result.energy=fraction(config.EnergyShare) or 0 end
                end
                break
            end
        end
    end
    features=result
    return result
end
function Active()
    local c=capabilities()
    return c.vet or c.vamp
end

-- Compare against this hull's starting health. A large stock hull is not
-- evidence of experience, nor is an almost-dead high-rank unit ready.
function Veteran(unit)
    if not unit.BVStarted or unit.Dead then return 0 end
    local bp = unit:GetBlueprint()
    local base = bp.BetterVeterency and bp.Defense and bp.Defense.MaxHealth
    if not base or base <= 0 then return 0 end
    local health, limit = unit:GetHealth(), unit:GetMaxHealth()
    if limit <= 0 or health < 0.7 * limit then return 0 end
    local level = unit.VetLevel or 0
    if level < 10 and health < 2 * base then return 0 end
    return math.min(3, math.max(1, level / 12, health / base - 1))
end

-- Call only after a real sighting. Estimate the mod's kill payout, not
-- the reclaim value left on the map. Never book it as available income.
function Reward(target)
    if not target or not target.GetBlueprint or not target.GetTotalResourceCosts then return 0 end
    local bp = target:GetBlueprint()
    local share = bp and bp.Wreckage and fraction(bp.Wreckage.ResourceVampirismMass)
    if not share then return 0 end
    local built = fraction(target:GetFractionComplete())
    local cats = bp.CategoriesHash or {}
    if not built or built < 0.5 or (built < 1 and (cats.STRUCTURE or bp.TechCategory == 'EXPERIMENTAL')) then return 0 end
    local mass, energy = target:GetTotalResourceCosts()
    if type(mass)~='number' or type(energy)~='number' or mass<=0 then return 0 end
    local layer = target.Layer
    if layer == 'Water' or layer == 'Sub' or layer == 'Seabed' then share = share * 0.6 end
    return built * (mass * share + math.min(mass * 0.25, math.max(0,energy) * capabilities().energy / 100))
end

function Vampirism()
    return capabilities().vamp
end

-- Live contacts always require current sight. RememberedBattery is the
-- separate ground-point policy and cannot grant access to a hidden unit.
BatteryContact = import('/mods/nemesis-ai/lua/AI/NemesisIntel.lua').Visible

-- Stable ties avoid alternating targets on every shell. Hidden mobile
-- contacts have no fire solution. Static memory is a ground point only.
function RankBatteries(list, now)
    for i=1,table.getn(list) do
        local entry,slot=list[i],i
        local age=math.max(0,now-(entry.time or now))
        entry.confidence=math.max(0,1-age/math.max(1,entry.expires-(entry.time or now)))
        entry.priority=(entry.weight+(entry.critical>now and 3 or 0))*(0.5+0.5*entry.confidence)
        while slot>1 and list[slot-1].priority<entry.priority do
            list[slot]=list[slot-1]
            slot=slot-1
        end
        list[slot]=entry
    end
end

function BatteryTarget(brain, accept)
    local list=brain.NemesisBatteries
    if not list then return end
    local now=GetGameTimeSeconds()
    for i=table.getn(list),1,-1 do
        if now>=list[i].expires then table.remove(list,i) end
    end
    if not list[1] then brain.NemesisBatteries=nil return end
    RankBatteries(list,now)
    for _,entry in list do
        if BatteryContact(brain,entry.unit,entry.blip) and accept(entry.unit,entry) then
            return entry.unit,entry
        end
    end
end

function RememberedBattery(brain,now,accept)
    for _,entry in (brain.NemesisBatteries or {}) do
        if entry.point and entry.blip and not IsDestroyed(entry.blip) and not entry.probed and now>=entry.time and now-entry.time<16
            and now<entry.expires and (entry.confidence or 0)>0.65
            and not entry.blip:IsSeenNow(brain:GetArmyIndex())
            and not (entry.blip.IsMaybeDead and entry.blip:IsMaybeDead(brain:GetArmyIndex()))
            and not (entry.blip.IsKnownFake and entry.blip:IsKnownFake(brain:GetArmyIndex()))
            and accept(entry.point,entry) then return entry end
    end
end

-- With HitEverything, a fighter wing can be an immediate ground threat.
-- Keep one short-lived assessment per owner. Never read the composition of
-- an unseen army or treat a radar return as an identified interceptor.
local groundFire
function FighterCover(brain, teams, map, overseer, info, utilities)
    if not brain or not brain.NemesisAI or brain.Human or brain.M28Easy or brain.NemesisFallback
        or not brain.M28Team or not living(brain) then return end
    local now = GetGameTimeSeconds()
    if now < 85 or now > 1080 or not LandOwner(brain.M28Team,teams,map,overseer) then return end
    -- LandOwner validates the whole team. Each active AI on that team
    -- protects its own commander, even when the land manager is shared.
    local team = teams.tTeamData[brain.M28Team]
    local member = false
    for _, own in team[teams.subreftoFriendlyActiveM28Brains] do
        if own == brain then member = true break end
    end
    if not member then return end
    if groundFire == nil then
        groundFire = false
        for _, mod in __active_mods or {} do
            if mod.uid == '6b59d216-57bd-4332-ab08-323a0e459e04' and mod.enabled ~= false then groundFire = true break end
        end
    end
    if not groundFire then return end
    local plan = brain.NemesisFighterCover or {}
    if now < (plan.next or 0) then
        if info.IsUnitValid(plan.acu) and plan.acu:GetAIBrain() == brain then return plan end
        return
    end
    brain.NemesisFighterCover = plan
    plan.next = now + 2
    plan.acu, plan.target, plan.point = nil, nil, nil
    local army = brain:GetArmyIndex()
    local acu = brain:GetListOfUnits(categories.COMMAND,false,true)[1]
    if not info.IsUnitValid(acu) or acu:GetAIBrain() ~= brain then return end
    local enemies = team[teams.subreftoEnemyBrains]
    local solo = sole(team[teams.subreftoFriendlyHumanAndAIBrains],brain)
    local enemyCount, unique = 0, {}
    for _, enemy in enemies or {} do
        if living(enemy) and not unique[enemy] then enemyCount=enemyCount+1 unique[enemy]=true end
    end
    local outnumbered = solo and enemyCount >= 3 and now < 660
    local point = acu:GetPosition()
    local count, nearest, target, contacts = 0, 170, nil, 0
    local close = 0
    local aircraft = categories.AIR * categories.MOBILE - categories.TRANSPORTATION
    for _, u in brain:GetUnitsAroundPoint(aircraft,point,170,'Enemy') do
        local blip = u and not IsDestroyed(u) and u:GetBlip(army)
        if blip and not IsDestroyed(blip) and not blip:IsKnownFake(army) then
            if blip:IsSeenNow(army) and info.IsUnitValid(u) then
                if EntityCategoryContains(info.refCategoryAirAA * categories.TECH1 - categories.SCOUT,u.UnitId)
                    and u:GetCurrentLayer() == 'Air' then
                    count = count + 1
                    local d = utilities.GetDistanceBetweenPositions(point,u:GetPosition())
                    if d <= 95 then close=close+1 end
                    if d < nearest then nearest,target = d,u end
                end
            elseif blip:IsOnRadar(army) or blip:IsOnOmni(army) then
                contacts = contacts + 1
            end
        end
    end
    if count >= 3 or (count >= 2 and nearest < 48) or contacts + count >= 7 then
        brain.NemesisScreenUntil = now + 28
        plan.last = count + math.min(contacts, 12)
    end
    plan.alert = now < (brain.NemesisScreenUntil or 0)
    plan.outnumbered = outnumbered
    plan.risk = outnumbered or plan.alert
    plan.acu,plan.point,plan.count,plan.distance = acu,point,count,nearest
    plan.close = close
    if plan.alert and nearest < 80 then plan.target = target end
    if plan.alert then
        plan.goal = math.min(20,math.max(8,(plan.last or 0)+3))
    elseif outnumbered then
        plan.goal = 8
    else
        plan.goal = 0
    end
    return plan
end

-- Check optional starts against existing orders. Income, requests and trend
-- are per tick, but blueprint work and build rate give a duration in seconds.
-- Require a reserve through the next decision window or completion, whichever
-- comes first. A positive surplus can fund work as it runs.
function CanFundOptionalBuild(brain, builder, id, seconds, massReserve, energyReserve)
    local bp = __blueprints[id]
    local cost = bp and bp.Economy
    local rate = builder:GetBuildRate()
    if not cost or (cost.BuildTime or 0) <= 0 or (rate or 0) <= 0 then return false end
    local duration = cost.BuildTime / rate
    local window = math.min(seconds, duration)
    local function funded(resource, price, reserve)
        if not price or price < 0 then return false end
        local net = math.min(brain:GetEconomyTrend(resource),
            brain:GetEconomyIncome(resource) - brain:GetEconomyRequested(resource))
        local drain = price / duration - 10 * net
        return brain:GetEconomyStored(resource) >= reserve + math.max(0, drain) * window
    end
    return funded('MASS', cost.BuildCostMass, massReserve) and funded('ENERGY', cost.BuildCostEnergy, energyReserve)
end
