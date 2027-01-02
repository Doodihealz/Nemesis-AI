"""Exercise emitted persistent-idle outpost selection and stored monitors in the FA VM."""
from pathlib import Path
import os
import subprocess
import sys

mod = Path(sys.argv[1])
setup = r"""
local meta={}
local function cat(f)return setmetatable({test=f},meta)end
meta.__mul=function(a,b)return cat(function(v)return a.test(v) and b.test(v)end)end
meta.__add=function(a,b)return cat(function(v)return a.test(v) or b.test(v)end)end
meta.__sub=function(a,b)return cat(function(v)return a.test(v) and not b.test(v)end)end
local tags={engineer={engineer=true,land=true,t1=true},engineer2={engineer=true,land=true},command={engineer=true,land=true,command=true},
    subcommander={engineer=true,land=true,subcommander=true},pod={engineer=true,land=true,pod=true},
    experimental={engineer=true,land=true,experimental=true},airengineer={engineer=true,mobile=true,air=true},
    factory={factory=true},fighter={mobile=true,air=true},scout={mobile=true,air=true,scout=true},
    tank={mobile=true},structure={air=true}}
local function tag(n)return cat(function(id)return tags[id] and tags[id][n]end)end
categories={TECH1=tag('t1'),LAND=tag('land'),COMMAND=tag('command'),SUBCOMMANDER=tag('subcommander'),
    POD=tag('pod'),EXPERIMENTAL=tag('experimental'),MOBILE=tag('mobile'),AIR=tag('air'),
    SCOUT=tag('scout'),ENGINEER=tag('engineer')}
function EntityCategoryContains(c,id)return not not c.test(id)end
M28UnitInfo={refFactionAeon=2,refCategoryEngineer=tag('engineer'),refCategoryAirFactory=tag('factory'),
    refbSpecialMicroActive='M28UnitSpecialMicroActive',refiTimeLastTriedRetreating='M28UnitTimeLstRetr',
    IsUnitValid=function(u)return u and not u.Dead end,GetUnitPathingType=function()return 'Land'end}
M28Map={subrefLZbCoreBase='ZCore',subrefLZIslandRef='Island',subrefPlateauIslandMexCount='M28IslandMexCount',
    subrefPlateauLandZones='M28PlateauLandZones',subrefMexUnbuiltLocations='MexAvailLoc',
    subrefbDangerousEnemiesInThisLZ='HasDangEnemy',refiEnemyAirToGroundThreat='EnA2GT'}
M28Overseer={refbCloseToUnitCap='M28OCloseToUnitCap'} M28Team={}
M28Utilities={IsTableEmpty=function(t)return not t or next(t)==nil end,
    GetDistanceBetweenPositions=function(a,b)
        local x,z=a[1]-b[1],a[3]-b[3]return math.sqrt(x*x+z*z)
    end}
refiAssignedAction='M28EngAssignedAction' refbPrimaryBuilder='M28EngPrimaryBuilder'
reftQueuedBuildings='M28EngQueuedBuildings' refiPlateauAndZoneTravelingBeforeTempReclaimOrder='M28EngTrZT'
refActionAssistAirFactory=19
M28Orders={reftiLastOrders='M28OrdersLastOrders',subrefoOrderUnitTarget=3,subrefiOrderType=1,refiOrderIssueGuard=7}
local brain,data,state,region,spares,factory,plane,owner,funded,path,mode,threads
local issued,tracked,cleared,ticks,atTick,funds,serial
function M28Map.GetPlayerStartPosition(b)return b.start end
function M28Map.GetClosestPlateauOrZeroAndZoneToPosition(p)return p.pl or 2,1 end
function LandOwner()return owner end
function NemesisBuilderExposed(b,p)return p.exposed end
M28Conditions={IsTargetNearActiveNukeTarget=function(p)return p.nuke end}
NavUtils={CanPathTo=function()return path end}
function import(name)
    assert(name=='/mods/nemesis-ai/lua/AI/NemesisStrategy.lua','strategy import')
    return {CanFundOptionalBuild=function(b,u,id,a,m,e)
        assert(b==brain and id==plane.UnitId and a==4 and m==50 and e==400,'funding thresholds')
        funds=funds+1 return funded
    end}
end
function LOG()end
function ForkThread(fn,...)table.insert(threads,{fn=fn,args=arg})end
function WaitTicks(n)assert(n==10)ticks=ticks+1 if atTick then atTick(ticks)end end
function M28Orders.IssueTrackedGuard(u,t)
    issued=issued+1
    if mode=='refused' then return end
    u.M28OrdersLastOrders={{mode=='wrongtype' and 1 or 7,nil,mode=='wrongtarget' and {} or t}}
    u.commands=mode=='noqueue' and {} or {{}}
end
function M28Orders.IssueTrackedClearCommands(u)
    cleared=cleared+1 u.commands={} u.M28OrdersLastOrders=nil
end
function TrackEngineerAction(u,action,a,priority,b,c,keepSpare)
    assert(action==19 and priority==100 and keepSpare==true,'assist keeps native spare eligibility')
    tracked=tracked+1 u.M28EngAssignedAction=action
end
local function unit(id)
    serial=serial+1
    local u={entity=serial,UnitId=id,owner=brain,fraction=1,pos={0,0,0},idle=true,M28Active=true,commands={},guards={}}
    function u:GetAIBrain()return self.owner end
    function u:GetFractionComplete()return self.fraction end
    function u:GetPosition()return self.pos end
    function u:IsPaused()return self.paused end
    function u:IsIdleState()return self.idle end
    function u:IsUnitState(s)return self[s]end
    function u:GetFocusUnit()return self.focus end
    function u:GetCommandQueue()return self.commands end
    function u:GetGuards()return self.guards end
    function u:GetEntityId()return self.entity end
    return u
end
local function reset()
    serial=0
    brain={NemesisPersonality='nemesisai',start={pl=1},mass=100,energy=1000}
    function brain:GetFactionIndex()return self.faction or 2 end
    function brain:GetEconomyStored(r)return r=='MASS' and self.mass or self.energy end
    function brain:GetUnitsAroundPoint(c,p,r,a)
        assert(EntityCategoryContains(c,'factory') and r==32 and a=='Ally','factory query')
        if M28Utilities.GetDistanceBetweenPositions(p,factory.pos)<=r then return {factory}end
        return {}
    end
    plane=unit('fighter') plane.fraction=0.5
    factory=unit('factory') factory.focus=plane
    spares={{unit('engineer'),unit('engineer'),unit('engineer')},{},{}}
    data={Island=1,MexAvailLoc={}} state={}
    region={M28IslandMexCount={2},M28PlateauLandZones={data}}
    M28Map.tAllPlateaus={[2]=region}
    owner,funded,path,mode,threads=brain,true,true,nil,{}
    issued,tracked,cleared,ticks,funds=0,0,0,0,0 atTick=nil
    M28Orders.bDontConsiderCombinedArmy=false
end
local function all(fn)for _,u in spares[1]do fn(u)end end
"""
cases = r"""
local checks=0
local function check(ok,name)assert(ok,name)checks=checks+1 end
local function pass(t)return outpost(brain,1,2,data,state,spares,t)end
local function wait(first,last,step)
    for t=first or 100,last or 120,step or 4 do assert(not pass(t),'must remain spare at '..t)end
end
local function accepted()
    wait()
    assert(pass(124)==true and issued==1 and tracked==1 and table.getn(threads)==1,'one delayed assignment')
    local u=threads[1].args[1]
    assert(u.M28OrdersLastOrders[1][3]==factory and u.commands[1] and u.M28EngAssignedAction==19,'guard and tracking')
    assert(state.NemesisPadAfter==129 and cleared==0 and not state.NemesisPadIdle[u:GetEntityId()],'cooldown and consumed history')
    return u
end
local function runMonitor()local t=threads[1]t.fn(unpack(t.args))end
local function reject(name,change)
    reset() change() local before=state.NemesisPadAfter
    wait(100,140)
    check(tracked==0 and table.getn(threads)==0 and cleared==0 and state.NemesisPadAfter==before,name)
end
for _,faction in {1,3,4} do
    reset() brain.faction=faction
    wait(100,128)
    check(pass(132) and issued==1,'original delay for other factions')
    runMonitor()
    check(cleared==1 and ticks==10,'original duration for other factions')
    reject('original crew radius for other factions',function()brain.faction=faction factory.pos[1]=17 end)
end
reset() wait()
check(issued==0,'20 seconds is too early for a nearby worker')
check(pass(124) and issued==1,'24 seconds of repeated eligibility engages')
reset() wait(100,121,3)
check(pass(124),'exact 24 second age and 3 second gaps')
reset() wait(100,118,9)
check(pass(127),'9 second observation gaps accepted')
reset() wait() check(not pass(130),'10 second gap resets age')
wait(134,150) check(pass(154),'new full streak after gap')
reset() wait() check(not pass(122),'2 second gap resets age')
reset() wait() all(function(u)u.pos[1]=2 end)
check(not pass(124),'movement resets age')wait(128,144)check(pass(148),'new stationary streak matures')
reset() wait() all(function(u)u.paused=true end)pass(124)
check(state.NemesisPadIdle==nil,'ineligible workers leave no history')
all(function(u)u.paused=false end)wait(128,148)check(pass(152),'eligibility interruption requires new full streak')
reset() funded=false wait()
local departed=spares[1][3]spares[1][3]=nil pass(124)
check(not state.NemesisPadIdle[departed:GetEntityId()],'departed worker removed from rebuilt history')
local numeric=true
for id,record in state.NemesisPadIdle do
    if type(id)~='number' or record.worker then numeric=false end
end
check(numeric and getmetatable(state.NemesisPadIdle)==nil,'history has numeric keys and no unit or weak references')
reset() local a,b,c=spares[1][1],spares[1][2],spares[1][3]
a.M28EngAssignedAction=1 pass(100)a.M28EngAssignedAction=nil wait(104,120)
check(pass(124) and threads[1].args[1]==b,'longest idle outranks lower entity id')
reset() a,b,c=spares[1][1],spares[1][2],spares[1][3]spares[1]={c,b,a}
check(accepted()==a,'equal idle ages use entity id, independent of pool order')
reset() spares[1][3]=nil check(accepted()==spares[1][1],'two eligible spares suffice')
reset() spares[1][3]=nil spares[1][2].pos[1]=48
check(accepted()==spares[1][1],'48 radius boundary counts both on-site spares')
reset() factory.pos[1]=16
check(accepted()==spares[1][1],'short walk boundary')
reject('whole crew too far to help',function()factory.pos[1]=29 end)
reject('fractional distance beyond crew radius',function()factory.pos[1]=28.01 end)
local function remote()
    reset()factory.pos[1]=28
    wait(100,110,5)
    check(pass(114) and issued==1,'exact 14 seconds starts a longer approach for a fresh plane')
    return threads[1].args[1]
end
remote()runMonitor()
check(cleared==1 and ticks==20,'distant approach has a bounded travel allowance')
remote()plane.fraction=1 runMonitor()
check(cleared==1 and ticks==1,'completion during approach stops the guard')
remote()data.MexAvailLoc={{}}runMonitor()
check(cleared==1 and ticks==1,'new deposit preempts a distant assist')
local walking=remote()
atTick=function(n)if n==18 then walking.M28OrdersLastOrders={{1}} end end
runMonitor()check(cleared==0 and ticks==18,'respect native work during longer approach')
walking=remote()
atTick=function(n)
    if n==18 then walking.M28UnitSpecialMicroActive=true end
    if n==24 then walking.M28UnitSpecialMicroActive=false end
end
runMonitor()check(cleared==1 and ticks==24,'release after a late dodge during longer approach')
remote()brain.mass=19 runMonitor()
check(cleared==1 and ticks==1,'falling reserves interrupt a distant assist')
reset()factory.pos[1]=17 wait(100,110,5)
check(not pass(113),'a distant worker never starts before 14 seconds')
reject('late aircraft cannot justify a long walk',function()factory.pos[1]=17 plane.fraction=.51 end)
reset()plane.fraction=.51 spares[1][1].pos[1]=32
check(accepted()==spares[1][2],'a late aircraft can still use a closer worker')
reset()spares[1][1].pos[1]=32 wait(100,112)
check(pass(116) and threads[1].args[1]==spares[1][1],'outer boundary with another local worker')
reset() spares[1][1].pos[1]=33
check(accepted()==spares[1][2],'out-of-range worker stays spare')
reset() accepted() funded=false pass(128)
check(state.NemesisPadIdle[spares[1][2]:GetEntityId()].since==100,'cooldown still samples remaining idle crew')
reject('missing T1 pool',function()spares[1]=nil end)
reject('only one spare',function()spares[1][2]=nil spares[1][3]=nil end)
reject('only one eligible spare',function()spares[1][2].idle=false spares[1][3].idle=false end)
reject('only one nearby spare',function()spares[1][2].pos[1]=49 spares[1][3].pos[1]=49 end)
reject('higher-tier spares',function()all(function(u)u.UnitId='engineer2'end)end)
reject('foreign plateau spares',function()all(function(u)u.pos.pl=3 end)end)
reject('foreign plateau factory',function()factory.pos.pl=3 end)
reject('core base',function()state.ZCore=true end)
reject('missing island',function()data.Island=nil end)
reject('cooldown',function()state.NemesisPadAfter=200 end)
reject('other personality',function()brain.NemesisPersonality='m28'end)
reject('missing plateau',function()M28Map.tAllPlateaus={}end)
reject('large island',function()region.M28IslandMexCount[1]=3 end)
reject('zero deposits',function()region.M28IslandMexCount[1]=0 end)
reject('multiple zones',function()region.M28PlateauLandZones[2]={}end)
reject('starting plateau',function()brain.start.pl=2 end)
reject('unit cap',function()brain.M28OCloseToUnitCap=true end)
reject('foreign land owner',function()owner={}end)
reject('unclaimed mex',function()data.MexAvailLoc={{}}end)
local workerGuards={
    {'dead',function(u)u.Dead=true end},{'foreign',function(u)u.owner={}end},
    {'assigned',function(u)u.M28EngAssignedAction=1 end},{'primary',function(u)u.M28EngPrimaryBuilder=true end},
    {'micro',function(u)u.M28UnitSpecialMicroActive=true end},{'travel',function(u)u.M28EngTrZT={}end},
    {'inactive',function(u)u.M28Active=false end},{'unfinished',function(u)u.fraction=0.9 end},
    {'busy',function(u)u.idle=false end},{'attached',function(u)u.Attached=true end},
    {'capturing',function(u)u.Capturing=true end},{'focus',function(u)u.focus={}end},
    {'queued order',function(u)u.commands={{}}end},{'queued building',function(u)u.M28EngQueuedBuildings={{}}end},
    {'exposed',function(u)u.pos.exposed=true end},{'nuke',function(u)u.pos.nuke=true end},
}
for _,c in workerGuards do reject('worker '..c[1],function()all(c[2])end)end
local factoryGuards={
    {'dead',function()factory.Dead=true end},{'foreign',function()factory.owner={}end},
    {'paused',function()factory.paused=true end},{'unfinished',function()factory.fraction=0.9 end},
    {'saturated',function()factory.guards={{},{}}end},{'upgrading',function()factory.Upgrading=true end},
    {'no product',function()factory.focus=nil end},{'dead product',function()plane.Dead=true end},
    {'finished product',function()plane.fraction=1 end},{'scout',function()plane.UnitId='scout'end},
    {'engineer',function()plane.UnitId='airengineer'end},{'exposed',function()factory.pos.exposed=true end},
    {'nuke',function()factory.pos.nuke=true end},{'no path',function()path=false end},{'unfunded',function()funded=false end},
}
for _,c in factoryGuards do reject('factory '..c[1],c[2])end
for _,m in {'refused','wrongtype','wrongtarget','noqueue'}do reject('guard '..m,function()mode=m end)end
local preemptions={
    {'dead',function(u)u.Dead=true end},{'foreign',function(u)u.owner={}end},
    {'missing orders',function(u)u.M28OrdersLastOrders=nil end},
    {'replacement identity',function(u)u.M28OrdersLastOrders={{7,nil,factory}}u.commands={{native=true}}end},
    {'queued successor',function(u)u.M28OrdersLastOrders[2]={1}u.commands[2]={native=true}end},
    {'primary',function(u)u.M28EngPrimaryBuilder=true end},
    {'new action',function(u)u.M28EngAssignedAction=1 end},{'inactive',function(u)u.M28Active=false end},
}
for _,c in preemptions do
    reset()local u=accepted()c[2](u)local commands,orders=u.commands,u.M28OrdersLastOrders
    runMonitor()
    check(cleared==0 and ticks==1 and u.commands==commands and u.M28OrdersLastOrders==orders,'preemption preserves '..c[1])
end
reset()local guarded=accepted()guarded.M28UnitSpecialMicroActive=true
runMonitor()
check(cleared==0 and ticks==20 and guarded.commands[1],'respect ongoing micro and stop polling')
reset()guarded=accepted()
atTick=function(n)
    if n==2 then guarded.M28UnitSpecialMicroActive=true guarded.M28EngAssignedAction=nil end
    if n==13 then guarded.M28UnitSpecialMicroActive=false end
end
runMonitor()
check(cleared==1 and ticks==13,'release unchanged guard when temporary micro ends')
reset()guarded=accepted()guarded.M28UnitSpecialMicroActive=true
atTick=function(n)
    if n==11 then guarded.M28OrdersLastOrders={{1}} guarded.commands={{native=true}} end
end
runMonitor()
check(cleared==0 and ticks==11 and guarded.commands[1].native,'respect successor during micro')
local terminations={
    {'dead factory',function()factory.Dead=true end},{'foreign factory',function()factory.owner={}end},
    {'paused factory',function()factory.paused=true end},{'new product',function()factory.focus={}end},
    {'dead plane',function()plane.Dead=true end},{'finished plane',function()plane.fraction=1 end},
    {'mass',function()brain.mass=19 end},{'energy',function()brain.energy=249 end},
    {'mex job',function()data.MexAvailLoc={{}}end},{'enemies',function()state.HasDangEnemy=true end},
    {'air threat',function()state.EnA2GT=1 end},
}
for _,c in terminations do
    reset()local u=accepted()c[2]()runMonitor()
    check(cleared==1 and ticks==1 and not u.commands[1],'termination clears owned guard: '..c[1])
end
reset()accepted()runMonitor()check(cleared==1 and ticks==10,'bounded ten second expiry')
reset()local u=accepted()u.M28EngAssignedAction=nil runMonitor()
check(cleared==1 and ticks==10,'lost spare action still releases original engine guard')
reset()u=accepted()
atTick=function(n)if n==3 then u.M28OrdersLastOrders={{1}}u.commands={{native=true}}end end
runMonitor()check(cleared==0 and ticks==3 and u.commands[1].native,'mid-monitor native reassignment wins')
reset()brain.mass=20 brain.energy=250 accepted()runMonitor()
check(cleared==1 and ticks==10,'resource boundary values retain helper until expiry')
print('PASS '..checks..' persistent-idle outpost selection, history, ordering, preemption and termination cases')
"""

for layout in (mod / 'hook/mods/m28-variant/lua/AI', mod / 'lua/AI'):
    source = (layout / 'M28Engineer.lua').read_text()
    start = source.index('    local function outpost(')
    end = source.index('    local report=UpdateSpareEngineerNumber', start)
    eligible_start = source.rindex('    local function eligible(', 0, start)
    eligible_end = source.index('    local LandOwner = ', eligible_start)
    workers_start = source.rindex('    local workers = ', 0, eligible_start)
    workers_end = source.index('    local factories = ', workers_start)
    subprocess.run(
        [os.environ['VM'], '/dev/stdin'],
        input=setup + source[workers_start:workers_end]
        + source[eligible_start:eligible_end] + source[start:end] + cases,
        text=True,
        check=True,
        timeout=20,
    )
