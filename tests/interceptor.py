"""Exercise Nemesis fighter orders against simulated owner, intel and threat state."""
from pathlib import Path
import os
import subprocess
import sys

SETUP = r'''
local checks = 0
local function check(value, message)
    checks = checks + 1
    if not value then error(message) end
end
local now, world, threads, attacks, moves = 480, {}, {}, 0, 0
local db, mt = {}, {}
local function category(test) return setmetatable({test=test}, mt) end
mt.__add = function(a,b) return category(function(id) return a.test(id) or b.test(id) end) end
mt.__mul = function(a,b) return category(function(id) return a.test(id) and b.test(id) end) end
mt.__sub = function(a,b) return category(function(id) return a.test(id) and not b.test(id) end) end
categories = setmetatable({}, {__index=function(t,k)
    local c = category(function(id) return db[id] and (k=='ALLUNITS' or db[id][k]) end)
    rawset(t,k,c) return c
end})
function EntityCategoryContains(c,id) return c.test(id) end
function ParseEntityCategory(expression)
    if expression=='BROKEN(' then error('bad expression') end
    return category(function(id)
        for group in string.gfind(expression, '[^,]+') do
            local yes = true
            for token in string.gfind(group, '%S+') do
                if string.sub(token,1,1)=='-' then
                    if EntityCategoryContains(categories[string.sub(token,2)],id) then yes=false end
                elseif not EntityCategoryContains(categories[token],id) then yes=false end
            end
            if yes then return true end
        end
        return false
    end)
end
local function dist(a,b)
    local x,z=a[1]-b[1],a[3]-b[3]
    return math.sqrt(x*x+z*z)
end
function IsDestroyed(u) return not u or u.Dead end
function GetGameTimeSeconds() return now end
function import() return {} end
function ForkThread(fn,arg) table.insert(threads,coroutine.create(function()return fn(arg)end)) end
function WaitSeconds() coroutine.yield() end
local function tick()
    now=now+1
    for _,thread in threads do
        if coroutine.status(thread)~='dead' then
            local ok, err=coroutine.resume(thread) if not ok then error(err) end
        end
    end
end
local function weapon(damage)
    return {WeaponCategory='Anti Air',Damage=damage or 50,DamageType='Normal',RateOfFire=1,
        CannotAttackGround=false,FireTargetLayerCapsTable={Air='Air|Land'},
        TargetRestrictOnlyAllow='AIR,LAND,STRUCTURE',TargetRestrictDisallow='UNTARGETABLE,NAVAL'}
end
local brain, enemyBrain
local function unit(id, owner, flags, health, pos)
    db[id]=flags
    local u={UnitId=id,owner=owner,hp=health or 250,max=health or 250,pos=pos or {100,0,100},
        seen={[1]=true,[2]=true},fuel=1,layer=flags.AIR and 'Air' or 'Land',M28Active=true,
        bp={Weapon={weapon()},Air={MaxAirspeed=15}},queue={}}
    function u:GetAIBrain() return self.owner end
    function u:GetBlip(army)
        local obj=self
        return {IsSeenNow=function() return obj.seen[army]==true end,
            IsKnownFake=function() return obj.fake end,
            IsOnRadar=function() return obj.radar end, IsOnOmni=function() return false end}
    end
    local function current(self)
        if self.owner==enemyBrain and self.seen[1]~=true and self.seen[2]~=true then error('hidden hull read') end
    end
    function u:GetPosition() current(self) return self.pos end
    function u:GetCurrentLayer() current(self) return self.layer end
    function u:GetHealth() current(self) return self.hp end
    function u:GetMaxHealth() current(self) return self.max end
    function u:GetStat(key) current(self) assert(key=='HitpointsRegeneration') return {Value=self.regen or 0} end
    function u:GetBlueprint() current(self) return self.bp end
    function u:GetFractionComplete() return 1 end
    function u:GetFuelRatio() return self.fuel end
    function u:IsUnitState(s) current(self) return s=='Attached' and self.attached end
    function u:HasEnhancement() return self.enhanced end
    table.insert(world,u)
    return u
end
local function makeBrain(index)
    local b={M28AI=true,NemesisAI=true,BrainType='AI',M28Team=1,army=index,home={100,0,100}}
    function b:GetArmyIndex() return self.army end
    function b:GetUnitsAroundPoint(cat,point,radius,kind)
        local result={}
        for _,u in world do
            if not u.Dead and (kind=='Enemy' and u.owner==enemyBrain or kind=='Ally' and u.owner~=enemyBrain)
                and EntityCategoryContains(cat,u.UnitId) and dist(point,u.pos)<=radius then table.insert(result,u) end
        end
        return result
    end
    return b
end
local info={refCategoryAirAA=categories.AIR*categories.ANTIAIR,
    refCategoryAirNonScout=categories.AIR-categories.SCOUT,
    refbSpecialMicroActive='micro',refbProjectilesMeanShouldRefuel='refuel',
    IsUnitValid=function(u)return u and not u.Dead end,
    GetUnitHealthPercent=function(u)return u.hp/u.max end,
    GetAirThreatLevel=function(wing)return table.getn(wing)*100 end}
local team={tAirSubteamData={{}},tTeamData={{}},refbFarBehindOnAir='behind',refbHaveAirControl='control'}
local map={subrefbPacifistArea='pacifist',
    GetPlayerStartPosition=function(b)return b.home end,
    GetClosestPlateauOrZeroAndZoneToPosition=function()return 1,1 end,
    GetLandOrWaterZoneData=function()return {},{} end}
local orders={bDontConsiderCombinedArmy=true,reftiLastOrders='queue',subrefiOrderType='kind',
    subrefoOrderUnitTarget='target',subreftOrderPosition='point',refiOrderIssueAttack='attack',
    refiOrderIssueMove='move',refiOrderIssueAggressiveMove='aggressive',refiOrderIssueGroundAttack='ground'}
function orders.IssueTrackedAttack(u,t)
    if not u.micro then attacks=attacks+1 u.queue={{kind='attack',target=t}} end
end
function orders.IssueTrackedMove(u,p)
    if not u.micro then moves=moves+1 u.queue={{kind='move',point=p}} end
end
local logic={IsTargetUnderShield=function(_,u)return u.cover or 0 end}
local conditions={IsLocationInPlayableArea=function()return true end,
    IsTargetNearActiveNukeTarget=function()return false end}
local overseer={}
local hazard, zoneAA, pathAA, airTargets, plannerCalls
local function airTarget(b,u,role)
    if not info.IsUnitValid(u) or u.owner~=enemyBrain then return false end
    local blip=u:GetBlip(b.army)
    if u.fake or not (blip:IsSeenNow() or u.radar) then return false end
    if role=='fighter' then return EntityCategoryContains(info.refCategoryAirNonScout,u.UnitId) end
    return not EntityCategoryContains(categories.AIR,u.UnitId)
end
local function hazards(_,_,b)
    local result={}
    for _,u in world do
        if u.owner==enemyBrain and u.seen[b.army] and EntityCategoryContains(categories.COMMAND,u.UnitId) then
            table.insert(result,{u.pos,62*62})
        end
    end
    if hazard then table.insert(result,{hazard,85*85}) end
    return result
end
local function clear(a,b,risks)
    for _,risk in risks do if dist(b,risk[1])<math.sqrt(risk[2]) then return false end end
    return true
end
local function binding()
    return Bind({GetDistanceBetweenPositions=dist},info,team,map,orders,logic,conditions,overseer,{},
        function()end,function()end,function()plannerCalls=plannerCalls+1 end,airTarget,'assigned',
        function()return zoneAA end,function()return pathAA end,hazards,clear)
end
local strike, release, safe, commit
local function reset(count, hp)
    now,world,threads,attacks,moves=480,{},{},0,0
    hazard,zoneAA,pathAA,airTargets,plannerCalls=nil,false,false,{},0
    brain,enemyBrain=makeBrain(1),{army=3}
    function enemyBrain:GetArmyIndex()return 3 end
    team.tAirSubteamData[1]={}
    __active_mods={{uid='6b59d216-57bd-4332-ab08-323a0e459e04'}}
    local fighters={}
    for i=1,count or 30 do fighters[i]=unit('fighter'..i,brain,{AIR=true,ANTIAIR=true,TECH1=true},250) end
    local target=unit('commander',enemyBrain,{LAND=true,MOBILE=true,COMMAND=true},hp or 5000,{250,0,100})
    target.bp.Weapon={{Damage=20,RateOfFire=1,FireTargetLayerCapsTable={Land='Land|Air'}}}
    local _,_,c,_,_,s,r,f=binding()
    commit,strike,release,safe=c,s,r,f
    return fighters,target
end
local function attempt(fighters)return strike(1,1,team.tAirSubteamData[1],fighters)end
'''

CASES = r'''
local wing,target=reset()
local rest=attempt(wing)
check(brain.NemesisACUFlight and attacks==8 and table.getn(rest)==22,'concentrated legal finish and substantial reserve')
check(threads[1] and not wing[1].micro,'one watchdog without claiming special micro or intercept slots')
check(rest[1]==wing[9],'manager reserve order preserved')
local flight=brain.NemesisACUFlight
rest=attempt(wing)
check(attacks==8 and table.getn(rest)==22 and brain.NemesisACUFlight==flight,'active flight ownership suppresses reorders')
brain.NemesisScreenUntil=now+10
rest=attempt(wing)
check(not brain.NemesisACUFlight and moves==8 and table.getn(rest)==30,'incoming swarm recalls and holds the whole pool')

local function reject(change,message,count)
    local w,t=reset(count)
    change(w,t)
    local r=attempt(w)
    check(attacks==0 and table.getn(r)==table.getn(w),message)
end
reject(function(w,t)t.seen={}end,'hidden ACU never exposes hull data')
reject(function(w,t)t.seen={} t.radar=true end,'radar ACU does not authorize a strike')
reject(function(w,t)t.fake=true end,'known fake ACU rejected')
reject(function(w,t)t.cover=50 end,'external shield veto')
reject(function(w,t)t.MyShield={GetMaxHealth=function()return 10 end,GetHealth=function()return 10 end}end,'personal shield veto')
reject(function(w,t)t.layer='Water'end,'submerged or floating commander rejected')
reject(function(w,t)t.attached=true end,'transported commander rejected')
reject(function(w,t)t.assigned=100 end,'do not overlap a recorded bomber strike')
reject(function(w,t)hazard=t.pos end,'active bomber or other blast hazard retained')
reject(function(w,t)
    local other=unit('otherACU',enemyBrain,{LAND=true,MOBILE=true,COMMAND=true},5000,t.pos)
    other.bp.Weapon={}
end,'a coincident second commander retains its independent blast exclusion')
reject(function()zoneAA=true end,'destination AA veto')
reject(function()pathAA=true end,'approach AA veto')
reject(function()brain.NemesisScreenUntil=now+1 end,'immediate swarm defense veto')
reject(function()brain.NemesisAirUntil=now+1 end,'existing bomber-defense reserve veto')
reject(function()brain.M28IsDefeated=true end,'defeated owner cannot launch a new flight')
reject(function()team.tAirSubteamData[1].behind=true end,'air deficit veto')
reject(function(w)for _,u in w do u.fuel=0.4 end end,'fuel readiness veto')
reject(function(w)for _,u in w do u.micro=true end end,'special micro untouched')
reject(function(w)for _,u in w do u.refuel=true end end,'projectile refuel veto')
reject(function(w)for _,u in w do u.M28Active=false end orders.bDontConsiderCombinedArmy=false end,'inactive shared-army control veto')
orders.bDontConsiderCombinedArmy=true
reject(function(w)for _,u in w do u.bp.Weapon[1].CannotAttackGround=true end end,'stock air caps do not imply ground eligibility')
reject(function(w)for _,u in w do u.bp.Weapon[1].TargetRestrictOnlyAllow='AIR LAND' end end,'native category intersection is not comma union')
reject(function(w)for _,u in w do u.bp.Weapon[1].TargetRestrictDisallow='UNTARGETABLE,LAND' end end,'native exclusion blocks land even with layer caps')
reject(function(w)for _,u in w do u.bp.Weapon[1].TargetRestrictDisallow='BROKEN(' end end,'unknown restrictions fail closed')
reject(function(w)for _,u in w do u.bp.Weapon[1].EnabledByEnhancement='missing' end end,'unowned enhancement weapon veto')
reject(function(w)for _,u in w do u.bp.Weapon[1].ManualFire=true end end,'manual fire never counted')
reject(function(w,t)t.hp=30000 t.max=30000 end,'inadequate concentrated damage never trickles fighters')
reject(function()end,'small pool retained',11)
reject(function(w,t)unit('allyACU',brain,{LAND=true,COMMAND=true},10000,t.pos)end,'friendly commander death-blast veto')
reject(function(w,t)
    for i=1,2 do local d=unit('escort'..i,enemyBrain,{LAND=true,MOBILE=true},100,t.pos)
        d.bp.Weapon={{Damage=1,FireTargetLayerCapsTable={Land='Air'}}} end
end,'healthy commander with multiple armed escorts rejected')
reject(function(w,t)t.bp.Weapon[1].Damage=1000 end,'live legal commander counterfire budget veto')
reject(function(w)
    local air=unit('bomber',enemyBrain,{AIR=true},100,{110,0,100})
    team.tAirSubteamData[1].FARemAirSorties={fighter={targets={air},recheck=999}}
end,'current air plan outranks ground strike despite future throttle')

wing,target=reset()
__active_mods={}
local _,_,_,_,_,s=binding() strike=s
check(table.getn(attempt(wing))==30 and attacks==0,'ordinary non-HitEverything game untouched')

wing,target=reset()
attempt(wing) flight=brain.NemesisACUFlight
wing[1].queue={{kind='attack',target={air=true}}}
wing[2].micro=true
wing[3].owner=makeBrain(2)
target.seen={}
tick() tick()
check(not brain.NemesisACUFlight and moves==5,'lost sight releases only orders still owned by flight')
check(wing[1].queue[1].target.air and wing[2].queue[1].kind=='attack' and wing[3].queue[1].kind=='attack','recall, micro and transfer orders never overwritten')
check(not wing[2].NemesisACUFlight and not wing[3].NemesisACUFlight,'ownership markers cleared after external takeover')

wing,target=reset(40,2000)
attempt(wing) flight=brain.NemesisACUFlight
wing[1].fuel=0.2
-- A low-fuel member leaves the attack.
tick() tick()
check(not wing[1].NemesisACUFlight and wing[1].queue[1].kind=='move','individual low-fuel aircraft released by watchdog')

wing,target=reset()
attempt(wing) flight=brain.NemesisACUFlight
target.cover=100
tick() tick()
check(not brain.NemesisACUFlight and moves==8,'new shield releases flight without waiting for idle manager')

wing,target=reset()
attempt(wing) flight=brain.NemesisACUFlight
now=flight.expires
tick() tick()
check(not brain.NemesisACUFlight and moves==8,'bounded flight does not chase indefinitely')

wing,target=reset()
brain.NemesisScreenUntil=now+10
local output=commit(1,1,'fighter',wing)
check(output==wing and plannerCalls==0 and attacks==0,'screen gate also bypasses patrol, Strafe and stale sweep plans')

wing,target=reset(60,5000)
local second=makeBrain(2)
for i=31,60 do wing[i].owner=second end
target.seen[2]=false
local output=attempt(wing)
check(brain.NemesisACUFlight and not second.NemesisACUFlight and attacks==8 and table.getn(output)==52,'multiplayer wings use own intel and own reserves')
target.seen[2]=true
second.NemesisACUCheck=0
output=attempt(output)
check(second.NemesisACUFlight and attacks==16,'allied Nemesis armies may independently commit legal local flights')
check(second.NemesisACUFlight.owner==second and second.NemesisACUFlight.units[1].owner==second,'multiplayer ownership never crosses army boundaries')

wing,target=reset(22,11000)
target.regen=15
attempt(wing)
check(attacks==0,'conservative minimum regen makes a 22-plane pool insufficient')
wing,target=reset(24,11000)
target.regen=33
attempt(wing)
check(brain.NemesisACUFlight and attacks==18,'full commander needs a massed wing with a home reserve')
wing,target=reset(24,11000)
target.regen=200
attempt(wing)
check(not brain.NemesisACUFlight and attacks==0,'regen defeats this strike')
wing,target=reset(24,11000)
target.bp.Defense={RegenRate=200}
target.GetStat=nil
attempt(wing)
check(not brain.NemesisACUFlight and attacks==0,'absent stat uses native blueprint')
print('Passed',checks,'emitted interceptor ACU strike checks')
'''


mod=Path(sys.argv[1])
emitted=(mod/'lua/AI/NemesisAir.lua').read_text()
marker="return AssignAirAATargets, AssignTorpOrBomberTargets, CommitIdleAirSortie, VeteranFlight, OpeningRaid"
assert emitted.count(marker)==1
executable=emitted.replace(marker,marker+", InterceptorACUStrike, ReleaseACUFlight, ACUFlightSafe")
subprocess.run([os.environ['VM'],'/dev/stdin'],input=SETUP+executable+CASES,text=True,check=True)
