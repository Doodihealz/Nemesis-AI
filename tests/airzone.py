"""Exercise air availability, zone safety and coordinated Czar attacks."""
import os,subprocess,sys
from pathlib import Path
root=Path(sys.argv[1])
name='M28Air.lua'
setup=r"""
local n=0
local function test(b,what)n=n+1 if not b then error(what) end end
local brain={NemesisAI=true,GetCurrentUnits=function()return 0 end}
local other={M28AI=true}
M28Team={tAirSubteamData={{M28Brains={brain}}},subreftoFriendlyM28Brains='M28Brains'}
categories={EXPERIMENTAL=1}
M28UnitInfo={refCategoryBomber=2,IsUnitValid=function(u)return not u.Dead end}
function EntityCategoryContains(c,id)
 if c==1 then return id~='small' end
 if c==2 then return id~='ship' end
 return c=='bombers'
end
function import(x)return {}end
local calls=0
M28Conditions={IsLocationInPlayableArea=function(p)return p.inside end}
M28Map={GetClosestPlateauOrZeroAndZoneToPosition=function(p)calls=calls+1 if not p.inside then error('invalid lookup') end return p.land,p.zone end}
local function aircraft(id,x,z,inside,owner)
 local u={UnitId=id,pos={inside=inside,land=x,zone=z}}
 function u:GetAIBrain()return owner or brain end
 function u:GetPosition()return self.pos end
 return u
end
local land=aircraft('xsa0402',1,5,true)
local water=aircraft('modded',0,4,true)
local gone=aircraft('xsa0402',nil,nil,false)
local broken=aircraft('xsa0402',nil,3,true)
local empty=aircraft('modded',2,nil,true)
local illegal=aircraft('modded',2,0,true)
local small=aircraft('small',nil,nil,false)
local otherwing=aircraft('xsa0402',nil,nil,false,other)
local lows={small}
local special={land}
local all={land,gone,water,broken,empty,illegal,small,otherwing}
GetAvailableLowFuelAndInUseAirUnits=function(team,sub,category,torps,snipe)
 test(team==1 and sub==1 and torps==42 and snipe==true,'original argument contract')
 local copy={} for _,u in all do table.insert(copy,u) end
 return copy,lows,{},special
end
"""
check=r"""
local function inspect(c)return GetAvailableLowFuelAndInUseAirUnits(1,1,c or 'bombers',42,true)end
local free,low,busy,extra=inspect()
test(low==lows and extra==special,'retreat and specialty lists unchanged')
test(table.getn(free)==4 and free[1]==land and free[2]==water and free[3]==small and free[4]==otherwing,'preserve land, water, conventional and non-owner')
test(table.getn(busy)==4 and calls==5,'missing zones temporarily unavailable without off-map queries')
gone.pos={inside=true,land=3,zone=2}
free=inspect() test(free[2]==gone,'rejoin without leaked state')
calls=0
test(table.getn(inspect('fighters'))==8 and calls==0,'other categories stay native')
M28Team.tAirSubteamData[1].M28Brains={brain,other}
test(table.getn(inspect())==8 and calls==0,'mixed wings stay native')
M28Team.tAirSubteamData[1].M28Brains={other}
test(table.getn(inspect())==8 and calls==0,'opposing wing untouched')
print('Passed',n,'air zone checks')
"""
czar_setup=r"""
-- Exercise the emitted dispatcher with tracked orders, same keys as the
-- engine. Any attempt to use a hidden unit's live position fails the test.
local now,owner,nuke,aa,blocked=10,true,false,false,false
function GetGameTimeSeconds() return now end
function VDist2(x,z,a,b) return math.sqrt((x-a)*(x-a)+(z-b)*(z-b)) end
function IsEnemy(a,b) return a==1 and b==2 end
categories=setmetatable({TECH3=2,UNTARGETABLE=3},{__index=function()return 1 end})
function EntityCategoryContains(c,id)
    return c=='gunships' and id=='uaa0310' or c==2 and id=='uaa0303'
end
local function plane(id,x)
    local u=aircraft(id,1,1,true)
    u.pos={x,0,200}
    u.hp,u.fuel,u.M28Active=1,1,true
    function u:GetFractionComplete() return 1 end
    function u:GetFuelRatio() return self.fuel end
    function u:IsUnitState() return false end
    function u:IsIdleState() return false end
    return u
end
local victim={UnitId='ueb1301',seen=true}
function victim:GetPosition() assert(self.seen) return {700,0,600} end
function victim:GetBlueprint()
    assert(self.seen)
    return {Economy={BuildCostMass=3200},CategoriesHash={ENERGYPRODUCTION=true,TECH3=true}}
end
function victim:GetFractionComplete() assert(self.seen) return 1 end
function import(path)
    return {Visible=function(b,u)return u.seen end,LandOwner=function()return owner end}
end
brain.NemesisPersonality,brain.M28Team='nemesisai',1
function brain:GetArmyIndex() return 1 end
function brain:GetCurrentUnits() return 9 end
function brain:GetListOfUnits() return {} end
function brain:GetUnitsAroundPoint() return {victim} end
M28UnitInfo={refCategoryAirAA='fighters',refbSpecialMicroActive='M28UnitSpecialMicroActive',
    refbProjectilesMeanShouldRefuel='M28UnPrjRf',IsUnitValid=function(u)return u and not u.Dead end,
    IsUnitUnderwater=function(u)assert(u.seen) return false end,GetUnitHealthPercent=function(u)return u.hp end}
M28Map={PlayerStartPoints={[2]={700,0,600}},GetClosestPlateauOrZeroAndZoneToPosition=function()return 1,1 end,
    GetLandOrWaterZoneData=function()return {},{} end}
M28Conditions={IsLocationInPlayableArea=function()return true end,
    IsTargetNearActiveNukeTarget=function(p)return nuke and p[1]>600 end}
function IsThereAAInZone() return aa end
function DoesEnemyHaveAAThreatAlongPath() return blocked end
local attacks,guards,moves=0,0,0
M28Orders={reftiLastOrders='M28OrdersLastOrders',subrefiOrderType=1,subreftOrderPosition=2,subrefoOrderUnitTarget=3,
    refiOrderIssueAttack=3,refiOrderIssueGuard=7,refiOrderIssueMove=1}
function M28Orders.IssueTrackedAttack(u,t)
    assert(t==victim and t.seen)
    attacks=attacks+1
    u.M28OrdersLastOrders={{3,false,t}}
end
function M28Orders.IssueTrackedGuard(u,t)
    assert(t.UnitId=='uaa0310')
    guards=guards+1
    u.M28OrdersLastOrders={{7,false,t}}
end
function M28Orders.IssueTrackedMove(u,p)
    moves=moves+1
    u.M28OrdersLastOrders={{1,p}}
end
"""
czar_check=r"""
local hulls,fighters={},{}
for i=1,9 do hulls[i]=plane('uaa0310',100+i) end
for i=1,30 do fighters[i]=plane('uaa0303',100+i) end
local function dispatch(pool,count)
    local free,busy={},{}
    for i=1,count do free[i]=pool[i] end
    CzarDispatch(1,1,pool==fighters and 'fighters' or 'gunships',free,busy)
    return table.getn(busy),free
end
local function attempt(n,f)
    now=now+6
    dispatch(fighters,f or 24)
    return dispatch(hulls,n)
end
test(attempt(3)==0 and attempt(4,9)==0,'enforce minimum hulls and reserve')
owner=false
test(attempt(9)==0,'campaign and mixed team stay native')
owner=true
brain.NemesisScreenUntil=now+10
test(attempt(9)==0,'commander defense first')
aa=true
test(attempt(9)==0,'overwhelming base air defense')
aa,blocked=false,true
test(attempt(9)==0,'unsafe approach')
blocked,nuke=false,true
test(attempt(9)==0,'active friendly nuke')
nuke,victim.seen=false,false
test(attempt(9)==0,'no blind strike at a spawn marker')
victim.seen=true
hulls[1].pos[1]=950
hulls[2].hp,hulls[3].fuel,hulls[4].M28UnitSpecialMicroActive=0.4,0.3,true
test(attempt(7)==0,'outlier, damaged, low fuel and micro excluded')
local sent,left=attempt(8)
test(sent==4 and left[1]==hulls[1] and attacks==4,'four unranked hulls despite outlier')
test(dispatch(fighters,24)==15 and guards==15,'keep 35 percent of spare fighters home')
test(dispatch(hulls,8)==4 and attacks==4 and dispatch(fighters,24)==15 and guards==15,'stable orders')
victim.seen=false
test(dispatch(hulls,8)==4 and moves==4,'use last coordinates when sight lost')
now=now+26
test(dispatch(hulls,8)==0 and not brain.NemesisCzarWing,'release stalled flight')
-- Model the normal fighter manager retasking released escorts.
for _,u in fighters do u.M28OrdersLastOrders=nil end
brain.NemesisIntel={rows={{tag={role='industry',static=true,tech=3,value=3200},
    army=2,progress=1,when=now-91,x=700,y=0,z=600}}}
now=now+13
test(attempt(8)==0,'reject stale report')
brain.NemesisIntel.rows[1].when=now
test(attempt(8)==4 and attacks==4,'recent static intel grants movement only')
nuke=true
test(dispatch(hulls,8)==0 and not brain.NemesisCzarWing,'release unsafe objective')
for _,u in fighters do u.M28OrdersLastOrders=nil end
nuke,victim.seen=false,true
hulls[1].pos[1]=101
hulls[2].hp,hulls[3].fuel,hulls[4].M28UnitSpecialMicroActive=1,1,false
now=now+13
test(attempt(9)==9 and dispatch(fighters,30)==19,'nine together with proportional reserve')
test(dispatch(hulls,4)==0 and not brain.NemesisCzarWing,'break off after heavy losses')
print('Passed',n,'Czar checks')
"""
# The lean standalone copy inlines team keys. Execute both bindings with
# the same real keys so a fault in either implementation fails the suite.
for layout in ('lua/AI', 'hook/mods/m28-variant/lua/AI'):
    source = (root / layout / name).read_text()
    start = source.index('    local function DedicatedWing')
    helper = source[start:source.index('    local policy =', start)]
    code = source[source.index('    local availability =', start):source.index('    local standardIntercept =', start)]
    print(layout, flush=True)
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=setup+helper+code+check,
                   text=True, check=True)
    dispatch = code[code.index('    local Strategy ='):code.index('    GetAvailableLowFuelAndInUseAirUnits = function')]
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=setup+helper+czar_setup+dispatch+czar_check,
                   text=True, check=True)
