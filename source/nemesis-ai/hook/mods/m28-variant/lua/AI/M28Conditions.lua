
-- Nemesis strategy, shared by standalone and mixed skirmishes.
do
    local LandOwner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    local attack = HaveEnoughThreatToAttack
    HaveEnoughThreatToAttack = function(plateau, zone, data, state, ours, theirs, firebase, close, team, override, openFight)
        -- The caller rules out enemy commanders. Check the numeric PD threat here.
        -- Count the troops already present before committing to a contested deposit.
        if openFight and not override and firebase == 0 and theirs > 0 and ours > theirs * 1.10
            and (state[M28Map.subrefThreatEnemyDFStructures] or 0) == 0
            and ours <= theirs * 1.25 and (data[M28Map.subrefLZOrWZMexCount] or 0) > 0
            and (state[M28Map.subrefLZThreatAllyMobileDFTotal] or 0) > theirs * 1.10
            and state[M28Map.refiEnemyAirToGroundThreat] == 0
            and LandOwner(team, M28Team, M28Map, M28Overseer) then
            override = 1.10
        end
        return attack(plateau, zone, data, state, ours, theirs, firebase, close, team, override, openFight)
    end
end

do
    -- Leave delayed extractor decisions on their normal retry schedule.
    local allowed=SafeToUpgradeUnit
    SafeToUpgradeUnit=function(unit)
        if M28Orders.NemesisHoldTech3(unit) then return false end
        return allowed(unit)
    end
end

do
    local owner = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua').LandOwner
    local intel = import('/mods/nemesis-ai/lua/AI/NemesisIntel.lua')

    -- Count launch capacity we actually saw. Track a static silo across gaps
    -- between flyovers, without refreshing from its hidden unit or ammo count.
    function NemesisSighting(brain,u,now)
        if not intel.Visible(brain,u) then return end
        local c = u:GetBlueprint().CategoriesHash or {}
        if c.SILO and c.NUKE then
            local memory = brain.NemesisLaunchSites or {}
            brain.NemesisLaunchSites = memory
            local id = u:GetEntityId()
            local army = u:GetArmy()
            local site = memory[id]
            local weight = c.EXPERIMENTAL and 2 or 1
            if not site or site.army ~= army or site.weight ~= weight or now >= site.expires then
                brain.NemesisSMDPlan=nil
                site = {army=army,weight=weight}
                memory[id] = site
                if c.STRUCTURE then
                    local last = brain.NemesisSiloContact
                    if last and now-last.when<=60 and army~=last.army and IsAlly(army,last.army) then
                        brain.NemesisSalvoUntil=now+360
                    end
                    brain.NemesisSiloContact={army=army,when=now}
                end
            end
            site.blip = u:GetBlip(brain:GetArmyIndex())
            site.expires = now+(c.STRUCTURE and 600 or 90)
        end
        if c.STRUCTURE then intel.Observe(brain,u,now) end
    end

    local function capacity(brain,data,now)
        local index = brain:GetArmyIndex()
        for _,u in data[M28Team.reftEnemyNukeLaunchers] or {} do
            NemesisSighting(brain,u,now)
        end
        local memory = brain.NemesisLaunchSites or {}
        local total = 0
        for id,site in memory do
            if now >= site.expires or not IsEnemy(index,site.army) or IsDestroyed(site.blip)
                or not site.blip:IsSeenEver(index) then
                memory[id] = nil
            else
                total = total + site.weight
            end
        end
        return total
    end

    local maxMain = 14  -- two silos per opponent in a 1v7
    local function near(a,b,radius)
        return VDist2Sq(a[1],a[3],b[1],b[3]) <= radius*radius
    end

    -- Give each firing position a first round before buying second rounds.
    -- Redistribute on losses. Excess launchers, including inherited ones,
    -- may fire existing stock but have no standing ammunition order.
    local function allocate(p,b)
        local main,remote = {},{}
        -- Read each engine ID once. Foundations reserve space, but should
        -- never consume an ammunition slot ahead of a working launcher.
        local ids,complete = {},{}
        local function productionOrder(a,b)
            if complete[a] ~= complete[b] then return complete[a] end
            return ids[a] < ids[b]
        end
        p.sites = {}
        for _,u in b:GetListOfUnits(M28UnitInfo.refCategorySMD,false,true) do
            if M28UnitInfo.IsUnitValid(u) then
                local pos = u:GetPosition()
                ids[u],complete[u] = u:GetEntityId(),u:GetFractionComplete() >= 1
                table.insert(p.sites,pos)
                if near(pos,p.home,68) then
                    table.insert(main,u)
                    if complete[u] then
                        p.complete = p.complete+1
                        p.ready = p.ready+M28UnitInfo.GetMissileCount(u)
                    end
                else
                    table.insert(remote,u)
                end
            end
        end
        p.built,p.outposts = table.getn(main),table.getn(remote)
        p.stock = math.max(p.stock,math.min(p.standby,p.built))
        table.sort(main,productionOrder)
        if p.complete < p.count then p.finish = main[p.complete+1] end
        local active = math.min(p.built,math.max(p.standby,p.count,p.threat),maxMain)
        p.stock = math.max(active,p.stock)
        for i,u in main do
            local q = i<=active and math.floor((p.stock+active-i)/active) or 0
            p.quota[ids[u]] = math.min(7,q)
            if q>0 and complete[u] and not u:IsPaused()
                and M28UnitInfo.GetMissileCount(u)==0
                and (not p.behind or u:GetWorkProgress()<p.behind:GetWorkProgress()) then
                p.behind=u
            end
        end
        table.sort(remote,productionOrder)
        local cells = {}
        for _,u in remote do
            local pos = u:GetPosition()
            local covered = table.getn(cells)>=3
            for _,site in cells do
                if near(site,pos,60) then covered=true break end
            end
            if not covered then table.insert(cells,pos) end
            p.quota[ids[u]] = covered and 0 or (p.threat>=2 and 2 or 1)
        end
        if p.built>active or p.outposts>table.getn(cells) then
            p.excess = {}
            for _,units in {main,remote} do
                for _,u in units do
                    if p.quota[ids[u]]==0 then table.insert(p.excess,u) end
                end
            end
        end
    end

    -- One pool covers the main base. Keep room inside the intercept radius
    -- for attacks aimed at a factory or generator off the centre of the base.
    function NemesisDefense(team)
        local b = owner(team,M28Team,M28Map,M28Overseer)
        if not b or b.NemesisFallback or b.NemesisPersonality ~= 'nemesisai' then return end
        local data = M28Team.tTeamData[team]
        for _,ally in data[M28Team.subreftoFriendlyActiveM28Brains] do
            if ally ~= b then return end
        end
        local now = GetGameTimeSeconds()
        local p = b.NemesisSMDPlan
        if p and now < p.refresh then return p end
        local home = M28Map.GetPlayerStartPosition(b)
        local _,state = M28Map.GetLandOrWaterZoneData(home,true,team)
        if not state then return end
        local threat = capacity(b,data,now)
        local income = 10*b:GetEconomyIncome('MASS')
        local enemies = table.getn(data[M28Team.subreftoEnemyBrains] or {})
        local precaution = enemies >= 3 and now >= 900 and income >= 90
        -- One interceptor takes about 4/5 of a standard enemy reload.
        -- Provide a spare production lane for a large simultaneous wave.
        local count = math.min(maxMain,threat,math.ceil(0.8*threat)+1)
        count = math.min(count,math.max(1,math.floor(income/23)))
        if precaution then count = math.max(1,count) end
        -- During a large-team blind approach let a solvent economy
        -- arm existing sites. Only a sighting authorizes extra construction.
        local standby = enemies>=5 and income>=200 and 4 or 1
        if standby>1 and threat>=2 and threat<enemies then
            -- Two allied armies revealing silos in the same minute can
            -- field a coordinated wave. Budget one round per rival for
            -- one reload cycle, only when the economy can support it.
            if income>=400 and now<(b.NemesisSalvoUntil or 0) then
                count = math.max(count,math.min(7,enemies))
            else
                count = math.max(count,math.min(7,threat+2,enemies))
            end
        end
        local stock = math.max(1,count,math.min(7*count,math.ceil(1.5*threat)))
        p = {refresh=now+1, standby=standby, state=state, count=count, stock=stock, threat=threat,
            income=income, home=home, complete=0, ready=0, outposts=0, quota={}}
        allocate(p,b)
        if p.complete >= count then p.refresh=now+4 end
        b.NemesisSMDPlan = p
        return p
    end

    local pause = WantToPauseSMD
    WantToPauseSMD = function(u,built)
        local b = u:GetAIBrain()
        local p = b and NemesisDefense(b.M28Team)
        local limit = p and p.quota[u:GetEntityId()]
        if not limit then return pause(u,built) end
        -- OnMissileBuilt fires before the engine increments the magazine.
        return M28UnitInfo.GetMissileCount(u)+(built and 1 or 0) >= limit
    end
end
