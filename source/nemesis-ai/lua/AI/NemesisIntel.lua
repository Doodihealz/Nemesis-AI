-- Bounded evidence per observer. No ArmyBrains lookup, opponent economy,
-- current command queues or visibility-independent casualty notifications.
-- Unit and blip handles are retained only for visibility-gated refresh.
local regularSlots, strategicSlots = 128, 16
local totalSlots = regularSlots + strategicSlots
local mobileMemory, structureMemory = 42, 180  -- game seconds
local catalog={}
local function classify(u)
    local id=u.UnitId
    if catalog[id]~=nil then return catalog[id] end
    local bp=u:GetBlueprint()
    local c=bp.CategoriesHash or {}
    local role
    if c.INSIGNIFICANTUNIT or c.WALL or c.POD or c.BENIGN then role=nil
    elseif c.COMMAND then role='commander'
    elseif c.STRUCTURE and c.ANTIMISSILE and c.SILO and c.TECH3 then role='smd'
    elseif c.STRUCTURE and (c.NUKE or c.ARTILLERY and (c.TECH3 or c.EXPERIMENTAL)) then role='strategic'
    elseif c.MASSEXTRACTION or c.MASSFABRICATION or c.ENERGYPRODUCTION or c.FACTORY then role='industry'
    elseif c.ENGINEER then role='worker'
    elseif c.SCOUT or c.TRANSPORTATION then role=nil
    elseif c.STRUCTURE and (c.DEFENSE or c.SHIELD or c.DIRECTFIRE) then role='fort'
    elseif c.MOBILE and c.AIR then role=(c.BOMBER or c.GROUNDATTACK or c.ANTINAVY) and 'strike' or 'air'
    elseif c.MOBILE and c.NAVAL then role='navy'
    elseif c.MOBILE and c.LAND and (c.DIRECTFIRE or c.INDIRECTFIRE or c.EXPERIMENTAL) then role='land' end
    if not role then catalog[id]=false return false end
    local range=0
    if role=='smd' then
        for _,weapon in (bp.Weapon or {}) do
            if weapon.WeaponCategory~='Death' then range=math.max(range,weapon.MaxRadius or 0) end
        end
    end
    local value=math.max(20,(bp.Economy or {}).BuildCostMass or 0)
    local tag={role=role,static=c.STRUCTURE,production=c.FACTORY,value=math.min(value,6000),range=range,exp=c.EXPERIMENTAL,
        tech=c.EXPERIMENTAL and 4 or c.TECH3 and 3 or c.TECH2 and 2 or 1}
    catalog[id]=tag
    return tag
end

local function seen(blip,index)
    return blip and not IsDestroyed(blip) and blip.IsSeenNow and blip:IsSeenNow(index)
        and not (blip.IsKnownFake and blip:IsKnownFake(index))
        and not (blip.IsMaybeDead and blip:IsMaybeDead(index))
end
-- A stored artillery blip allows a sight check before touching the unit.
-- A remembered position alone must never authorize a live target.
function Visible(brain, unit, storedBlip)
    if not brain or not unit then return false end
    local index = brain:GetArmyIndex()
    if storedBlip then
        if not seen(storedBlip, index) or IsDestroyed(unit) then return false end
    elseif IsDestroyed(unit) or not unit.GetBlip or not seen(unit:GetBlip(index), index) then
        return false
    end
    return not unit.Dead and not unit:BeenDestroyed() and IsEnemy(index, unit:GetArmy())
end

function Confirmed(brain,units)
    local live={}
    for _,u in (units or {}) do
        if Visible(brain,u) then table.insert(live,u) end
    end
    return live
end
local function snapshot(r,u,now)
    local pos=u:GetPosition()
    r.x,r.y,r.z=pos[1],pos[2],pos[3]
    r.when,r.army=now,u:GetArmy()
    r.progress=u:GetFractionComplete()
end

function Observe(b,u,now)
    if not b or not b.NemesisAI or b.NemesisRetired or b.Human or b.M28IsDefeated or not Visible(b,u) then return end
    local tag=classify(u)
    if not tag then return end
    local book=b.NemesisIntel
    if not book then
        book = {rows={}, index={}, cursor=0, special=regularSlots}
        b.NemesisIntel = book
    end
    local id = u.EntityId or u:GetEntityId()
    local slot = book.index[id]
    local r = slot and book.rows[slot]
    local blip = u:GetBlip(b:GetArmyIndex())
    if r and r.unit == u and r.tag == tag then
        r.blip = blip
        if r.when ~= now then snapshot(r, u, now) end
        return
    end

    -- Entity IDs can be recycled. Never let a replacement inherit a slot
    -- from the other ring, since missile defense only reads strategic slots.
    local strategic = tag.role == 'smd' or tag.role == 'strategic'
    if slot and (slot > regularSlots) ~= strategic then
        book.rows[slot] = nil
        slot = nil
    end
    if not slot then
        if strategic then
            book.special = regularSlots + 1 + math.mod(book.special - regularSlots, strategicSlots)
            slot = book.special
        else
            book.cursor = 1 + math.mod(book.cursor, regularSlots)
            slot = book.cursor
        end
    end
    local previous=book.rows[slot]
    if previous then book.index[previous.id]=nil end
    r={id=id,unit=u,blip=blip,tag=tag}
    snapshot(r,u,now)
    book.rows[slot],book.index[id]=r,slot
end

-- Each scoring pass checks at most 144 saved blips. A contact that stays
-- visible must never age out merely because it was behind the home scan cap.
-- No new search here. Access the entity only after the blip confirms sight.
local function refresh(book,i,index,now)
    local r=book.rows[i]
    if not r then return end
    if seen(r.blip,index) then
        local u=r.unit
        if not IsDestroyed(u) and not u.Dead and not u:BeenDestroyed() and IsEnemy(index,u:GetArmy()) then
            if r.when~=now then snapshot(r,u,now) end
            return
        end
    elseif IsEnemy(index,r.army) then
        -- A fixed anti-nuke may outlive the economy profile's time window.
        -- Remastered retains the observer's seen-ever bit through lost vision,
        -- including an unconfirmed loss. Clear it on recon removal. Do not
        -- consult the hidden source or use MaybeDead as a death notification.
        local blip=r.blip
        if r.tag.role=='smd' and blip and not IsDestroyed(blip) and blip.IsSeenEver then
            if blip:IsSeenEver(index) then return end
        elseif now-r.when<(r.tag.static and structureMemory or mobileMemory) then
            return
        end
    end
    book.index[r.id],book.rows[i]=nil,nil
end
function Profiles(b,home,now)
    local result={land=0,air=0,strike=0,navy=0,fort=0,strategic=0,industry=0,worker=0,
        commander=0,smd=0,near=0,close=0,exp=0,tech=0,opponents={}}
    local book=b.NemesisIntel
    if not book then return result end
    local index=b:GetArmyIndex()
    for i=1,totalSlots do
        if book.rows[i] and book.rows[i].when~=now then refresh(book,i,index,now) end
        local r=book.rows[i]
        if r then
            local t=r.tag
            local age=now-r.when
            local confidence=1-age/(t.static and structureMemory or mobileMemory)
            if confidence>0 and IsEnemy(index,r.army) then
                local p=result.opponents[r.army]
                if not p then
                    p={near=0,army=0,land=0,navy=0,air=0,strike=0,fort=0,industry=0,worker=0,
                        commander=0,strategic=0,smd=0,tech=0,observed=0,newest=0}
                    result.opponents[r.army]=p
                end
                local k=t.role
                local mass=t.value*confidence*math.max(0.15,r.progress)
                if k=='commander' then mass=400*confidence end
                p[k],result[k]=p[k]+mass,result[k]+mass
                p.observed,p.newest=p.observed+confidence,math.max(p.newest,r.when)
                if confidence>0.45 then p.tech=math.max(p.tech,t.tech) result.tech=math.max(result.tech,t.tech) end
                if t.exp then result.exp=result.exp+mass end
                if k=='land' or k=='navy' or k=='strike' or k=='commander' or k=='air' then
                    p.army=p.army+mass
                    local x,z=r.x-home[1],r.z-home[3]
                    if age<14 and x*x+z*z<105*105 and k~='air' then
                        result.near=result.near+mass
                        p.near=p.near+mass
                        if x*x+z*z<58*58 then result.close=result.close+mass end
                    end
                end
            end
        end
    end
    local high,weak,strong=0,0,0
    -- Stable tie-break across arbitrary numbers of armies.
    for army,p in result.opponents do
        local threat=p.near*3+p.army+0.6*p.strategic
        local exposure=(p.industry+2*p.worker)/(150+p.fort+0.4*p.army)
        local siege=p.fort+p.strategic
        if threat>high or (threat==high and high>0 and army<result.threat) then high,result.threat=threat,army end
        if p.observed>=1.4 and (exposure>weak or (exposure==weak and weak>0 and army<result.vulnerable)) then
            weak,result.vulnerable=exposure,army
        end
        if siege>strong or (siege==strong and strong>0 and army<result.contain) then strong,result.contain=siege,army end
    end
    result.exposure=weak
    return result
end

-- Public spawn markers are hypotheses, never evidence of a living base.
-- Return copied positions only; no caller needs access to a hidden unit.
function ReconTargets(brain,starts,now)
    local result,focus={},{}
    local book=brain.NemesisIntel
    local index=brain:GetArmyIndex()
    for i=1,totalSlots do
        if book and book.rows[i] and book.rows[i].when~=now then refresh(book,i,index,now) end
        local r=book and book.rows[i]
        if r and r.tag.static and IsEnemy(index,r.army) then
            local t=r.tag
            if t.production or t.role=='strategic' or t.role=='smd' or (t.role=='industry' and t.tech>=2) then
                local weight=(t.role=='strategic' and 6 or t.production and 3 or 1)+t.tech
                local previous=focus[r.army]
                if not previous or weight>previous.weight or (weight==previous.weight and r.when>previous.when) then
                    focus[r.army]={point={r.x,r.y,r.z},when=r.when,weight=weight}
                end
            end
        end
    end
    for army,point in starts or {} do
        if IsEnemy(index,army) then
            local last=brain.NemesisReconAttempts and brain.NemesisReconAttempts[army] or -180
            local known=focus[army]
            local age=now-(known and known.when or 0)
            if (not known or age>=45) and now-last>=90 then
                table.insert(result,{army=army,point=known and known.point or {point[1],point[2],point[3]},
                    age=age,weight=math.min(600,now-last)+(known and known.weight or 0)})
            end
        end
    end
    table.sort(result,function(a,b) return a.weight>b.weight or (a.weight==b.weight and a.army<b.army) end)
    return result
end

function ReconAssigned(brain,army,now,age)
    brain.NemesisReconAttempts=brain.NemesisReconAttempts or {}
    brain.NemesisReconAttempts[army]=now
    local stats=brain.NemesisRecon or {assigned=0}
    stats.assigned,stats.last,stats.army,stats.age=stats.assigned+1,now,army,age
    brain.NemesisRecon=stats
end

-- Evaluate the launch segment against last confirmed fixed SMD footprints.
-- Do not query enemy ammunition, enemy build multipliers or hidden progress.
function Blocking(brain,target,origin,ignore,adjust,returnUnits,requestScout)
    local book=brain.NemesisIntel
    if not book or not target or not origin then return end
    local now=GetGameTimeSeconds()
    local dx,dz=target[1]-origin[1],target[3]-origin[3]
    local norm=math.max(1,dx*dx+dz*dz)
    local units,blocked
    local index=brain:GetArmyIndex()
    for i=regularSlots+1,totalSlots do
        -- A launcher can run before Profiles. Refresh only behind the saved
        -- blip's sight gate so completion, capture and death stay fair.
        if book.rows[i] and book.rows[i].when~=now then refresh(book,i,index,now) end
        local r=book.rows[i]
        if r and r.tag.role=='smd' and IsEnemy(index,r.army) then
            local x,z=r.x-origin[1],r.z-origin[3]
            local a=math.max(0,math.min(1,(x*dx+z*dz)/norm))
            local rx,rz=x-a*dx,z-a*dz
            local radius=(r.tag.range>0 and r.tag.range or 90)+1+(adjust or 0)
            if rx*rx+rz*rz<=radius*radius and (r.progress>=0.6 or now-r.when>35) then
                blocked=true
                if requestScout and now-r.when>=30 and now-(r.scout or -1000)>=60 then
                    -- Give the scout scheduler a copied remembered position,
                    -- never an unseen entity whose current position could leak.
                    r.scout=now
                    requestScout(brain,{r.x,r.y,r.z})
                end
                if returnUnits and seen(r.blip,index) and Visible(brain,r.unit,r.blip) then
                    units=units or {}
                    table.insert(units,r.unit)
                end
            end
        end
    end
    if returnUnits then return units end
    return blocked
end
