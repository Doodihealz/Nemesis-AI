"""Check emitted reclaim reservation, safety and spare retry behavior in the FA VM."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

mod = Path(sys.argv[1])
engineer = (mod / 'hook/mods/m28-variant/lua/AI/M28Engineer.lua').read_text()


def section(start, end):
    index = engineer.index(start)
    return engineer[index:engineer.index(end, index)]


setup = r'''
local function refs(t)return setmetatable(t or {},{__index=function(_,k)return k end})end
local function distance(a,b)
    local x,z=a[1]-b[1],a[3]-b[3]
    return math.sqrt(x*x+z*z)
end
local M28UnitInfo=refs({IsUnitValid=function(u)return u and not u.dead end})
local M28Map=refs({bReclaimManagerActive=true,bIsCampaignMap=false,
    GetReclaimSegmentsFromLocation=function()return 1,2 end})
local M28Utilities={GetDistanceBetweenPositions=distance,IsTableEmpty=function(t)return not t or not next(t)end}
local M28Team,M28Overseer=refs(),refs()
local categories={TECH2=1}
local groundEngineers,workers=1,1
local refbPrimaryBuilder,refiAssignedAction,refiLastReclaimTargetValue='primary','action','value'
local reftUnitsReclaimingUs,reftUnitsWeAreReclaiming='claim','targets'
local refiPlateauAndZoneTravelingBeforeTempReclaimOrder='travel'
local refActionReclaimArea,refActionBuildMex='reclaim','mex'
local now,brain,state,props,issued,tracked,spares,owner,exposed,nuked,reports,allocated,attempts,threatQueries,pathQueries
function GetGameTimeSeconds()return now end
function EntityCategoryContains(cat,id)return cat==groundEngineers and id=='engineer' end
function Rect(a,b,c,d)return {a,b,c,d}end
function GetReclaimablesInRect()return props end
local ScenarioInfo={}
local function LandOwner()return owner and brain end
local function LandDuel()return false end
local function NemesisBuilderExposed(_,p)threatQueries=threatQueries+1 return exposed[p[1]] end
local M28Conditions={IsLocationInPlayableArea=function(p)return not p.outside end,
    IsTargetNearActiveNukeTarget=function(p)return nuked[p[1]] end}
local function unit(x)
    local u={p={x or 0,0,0},UnitId='engineer',M28Active=true,path=true}
    function u:GetAIBrain()return self.brain or brain end
    function u:GetPosition()return self.p end
    function u:GetBlueprint()return {Economy={MaxBuildDistance=5}}end
    function u:GetFractionComplete()return self.incomplete and 0.5 or 1 end
    function u:IsPaused()return self.paused end
    function u:IsIdleState()return not self.busy end
    function u:IsUnitState(key)return self[key] end
    function u:GetCommandQueue()return self.commands or {}end
    function u:GetFocusUnit()return self.focus end
    function u:CanPathTo(p)pathQueries=pathQueries+1 return self.path and not p.isolated end
    return u
end
local function prop(x,mass,energy)
    local p={CachePosition={x,0,0},MaxMassReclaim=mass or 20,MaxEnergyReclaim=energy or 0}
    function p:BeenDestroyed()return self.dead end
    return p
end
local M28Orders=refs({bDontConsiderCombinedArmy=false,reftiLastOrders='orders',subrefoOrderUnitTarget='target'})
function M28Orders.IssueTrackedReclaim(u,p,append)
    if u.reject then return end
    issued[table.getn(issued)+1]={u,p}
    if not append then u.orders={};u.targets={} end
    u.orders[table.getn(u.orders)+1]={target=p}
    u.targets[table.getn(u.targets)+1]=p
    p.claim=p.claim or {};p.claim[table.getn(p.claim)+1]=u
    u.commands={true}
end
local function TrackEngineerAction(u,action,primary,priority,_,segments)
    if action==refActionBuildMex then assert(primary);u.action=action;return end
    assert(action==refActionReclaimArea and not primary and segments[1]==1 and segments[2]==2)
    tracked=tracked+1;u.action=action;u.priority=priority
end
function UpdateSpareEngineerNumber()reports=reports+1 end
function ConsiderLandOrWaterZoneEngineerAssignment(_,s)
    allocated=allocated+1
    UpdateSpareEngineerNumber(s,spares)
end
local function reset()
    now=300;state={};props={};issued={};tracked=0;spares={};owner=true;exposed={};nuked={}
    reports=0;allocated=0;attempts=0;threatQueries=0;pathQueries=0
    brain={NemesisAI=true,M28Team=1,mass=0.4,energy=0.4}
    function brain:GetEconomyStoredRatio(key)return key=='MASS' and self.mass or self.energy end
    function brain:GetArmyStat()return {Value=self.harvest or 0} end
    function brain:GetCurrentUnits()return 0 end
    M28Map.bReclaimManagerActive=true
end
local near,edge,outer={18,0,0},{36,0,0},{90,0,0}
local area={subrefMexUnbuiltLocations={outer,edge,near}}
local intel={}
M28Map.tMassPoints=area.subrefMexUnbuiltLocations
M28Map.GetPlayerStartPosition=function()return {0,0,0} end
M28Map.GetLandOrWaterZoneData=function()return area,intel end
M28Map.GetPlateauAndLandZoneReferenceFromPosition=function()return 1,2 end
M28UnitInfo.IsUnitRestricted=function()return false end
M28Team.tTeamData={{}}
local M28Factory={GetBlueprintThatCanBuildOfCategory=function()return 'mex' end}
local function NemesisMexUnsafe(_,p)return p.unsafe end
local function CanBuildAtLocation(_,id,p,pl,z,_,_,queued)
    assert(id=='mex' and pl==1 and z==2 and queued)
    return not p.queued
end
function M28Orders.IssueTrackedBuild(u,p,id)
    if u.reject then return end
    u.orders={{subrefiOrderType=M28Orders.refiOrderIssueBuild,subrefsOrderBlueprint=id,subreftOrderPosition=p}}
    u.refiOrderCount=1
end
local function working(u)return u.busy end
local function homeWorker(x)
    local u=unit(x)
    function u:CanBuild()return true end
    return u
end
local function start()
    reset()
    brain.NemesisPersonality='nemesisai'
    function brain:GetArmyIndex()return 1 end
    function brain:CanBuildStructureAt(_,p)return not p.occupied end
    function brain:GetEconomyStored()return self.power or 300 end
    function brain:GetCurrentUnits()return 8 end
    return homeWorker(25)
end
'''

tests = r'''
local count=0
local function test(ok,label)assert(ok,label);count=count+1 end
reset()
local p,u=prop(20),unit()
test(not reserved(brain,p),'unclaimed prop')
p.claim={u};test(not reserved(brain,p),'own one-sided stale claim')
u.targets={p};test(reserved(brain,p),'own reciprocal claim retained')
u.dead=true;test(not reserved(brain,p),'dead claimant ignored');u.dead=nil
u.brain={};u.targets=nil;test(reserved(brain,p),'foreign valid claim retained')

local function attempt(list,energy,radius,priority)
    props=list
    return patchWorker(u,state,1,energy or false,radius or 30,priority)
end
reset();u=unit();p=prop(20)
test(attempt({p},false,30,7) and table.getn(issued)==1 and tracked==1,'reclaim issued and tracked')
test(u.value==20 and u.priority==7 and u.orders[1].target==p,'target value and priority retained')
reset();u=unit();p=prop(20);p.claim={unit()}
test(attempt({p}),'cancelled own reservation recovered')
reset();u=unit();p=prop(20);local claimant=unit();claimant.targets={p};p.claim={claimant}
test(not attempt({p}) and table.getn(issued)==0,'active reservation respected')
reset();u=unit();p=prop(20);u.reject=true
test(not attempt({p}) and tracked==0,'rejected order never tracked')
reset();u=unit();exposed[0]=true
test(not attempt({prop(20)}) and table.getn(issued)==0,'exposed origin blocked')
reset();u=unit();local unsafe,safe=prop(22,1000),prop(18,10);exposed[22]=true
test(attempt({unsafe,safe}) and issued[1][2]==safe,'unsafe best does not mask safe wreck')
reset();u=unit();nuked[20]=true
test(not attempt({prop(20)}),'nuclear target blocked')
reset();u=unit();exposed[10]=true
test(not attempt({prop(20)}),'exposed midpoint blocked on longer walk')
reset();u=unit();nuked[10]=true
test(not attempt({prop(20)}),'nuclear midpoint blocked on longer walk')
reset();u=unit();u.path=false
test(not attempt({prop(20)}),'unreachable travel rejected')
test(attempt({prop(3)}),'in-reach prop needs no path')
reset();u=unit();p=prop(18,100);unsafe=prop(20,10);exposed[20]=true
local outside=prop(19,10);outside.CachePosition.outside=true
test(attempt({p,unsafe,outside,prop(17,10)}) and table.getn(issued)==2,'unsafe queued neighbors excluded')
test(issued[2][2].CachePosition[1]==17,'safe neighbor queued')
reset();u=unit();local cluster={prop(18,100)}
for i=1,8 do table.insert(cluster,prop(18+i*0.1,1))end
test(attempt(cluster) and table.getn(issued)==5,'cluster queue bounded to five props')
reset();u=unit();brain.mass=0.97;brain.energy=0.97
test(not attempt({prop(20)}),'full storage leaves worker free')
reset();u=unit();local mass,power=prop(20,1000,0),prop(18,0,100)
test(attempt({mass,power},true) and issued[1][2]==power,'energy job chooses energy reclaim')
reset();u=unit();p=prop(20);p[M28Map.refbUnreachableReclaim]=true
test(not attempt({p}),'shared unreachable prop respected')
reset();u=unit();u.path=false
local blocked={}
for i=1,100 do table.insert(blocked,prop(20+i*0.01,i))end
local result=attempt(blocked)
test(not result and table.getn(issued)==0,'unreachable stress leaves worker free')
test(pathQueries==6 and threatQueries==13,'unreachable stress bounds paths and avoids unused threat queries')
local inReach=prop(3,1)
table.insert(blocked,inReach)
result=attempt(blocked)
test(result and issued[1][2]==inReach,'in-reach reclaim survives exhausted walk budget')
reset();u=unit();u.path=false;blocked={}
for i=1,100 do table.insert(blocked,prop(20+i*0.01,i))end
inReach=prop(3,1);exposed[3]=true;table.insert(blocked,inReach)
result=attempt(blocked)
test(not result and table.getn(issued)==0,'unsafe in-reach reclaim rejected after exhausted walk budget')

for _,field in {'Human','M28Easy','NemesisFallback'} do
    reset();u=unit();brain[field]=true
    test(not attempt({prop(20)}),'brain guard '..field)
end
for _,field in {'primary','paused','busy','Attached',M28UnitInfo.refbSpecialMicroActive} do
    reset();u=unit();u[field]=true
    test(not attempt({prop(20)}),'worker guard '..field)
end
for _,field in {M28Map.subrefLZbSharedHumanBase,M28Map.subrefbDangerousEnemiesInThisLZ} do
    reset();u=unit();state[field]=true
    test(not attempt({prop(20)}),'zone guard '..field)
end

local sweep=NemesisSweepSpare
NemesisSweepSpare=function(worker,s,team,time)
    attempts=attempts+1
    return sweep(worker,s,team,time)
end
local function allocate(list)
    ConsiderLandOrWaterZoneEngineerAssignment({},state,1,1,1,list or spares[1],false)
end
reset();local first,second=unit(100),unit(0);spares={{first,second}};props={prop(20)}
allocate()
test(allocated==1 and reports==1 and state.NemesisReviewSpare==nil,'native allocation and spare capture run')
test(attempts==2 and issued[1][1]==second,'second spare tried after first has no local job')
test(brain.NemesisPatchDue==302 and tracked==1,'successful sweep sets cooldown')
reset();spares={{unit(100)},{unit(0)}};props={prop(20)};allocate()
test(attempts==2 and issued[1][1]==spares[2][1],'retry crosses engineer tech buckets')
reset();spares={{unit(100),unit(100),unit(100),unit(0)}};props={prop(20)};allocate()
test(attempts==3 and table.getn(issued)==0 and not brain.NemesisPatchDue,'three failed searches leave cooldown free')
reset();brain.harvest=3000;spares={{unit(100),unit(0)}};props={prop(20)};allocate()
test(attempts==1 and brain.NemesisPatchDue==302,'normal cadence when reclaim is abundant')
reset();local busy=unit();busy.busy=true;spares={{busy,unit(0)}};props={prop(20)};allocate()
test(attempts==1 and issued[1][1]==spares[1][2],'ineligible worker does not spend search budget')
reset();spares={{unit(0)}};props={prop(20)};brain.NemesisPatchDue=301;allocate()
test(attempts==0 and table.getn(issued)==0,'brain cooldown suppresses sweep')
for _,field in {M28Map.subrefbDangerousEnemiesInThisLZ,M28Map.refiEnemyAirToGroundThreat} do
    reset();spares={{unit(0)}};props={prop(20)};state[field]=1;allocate()
    test(attempts==0 and table.getn(issued)==0,'allocator danger guard '..field)
end
reset();spares={{unit(0)}};props={prop(20)};M28Map.bReclaimManagerActive=false;allocate()
test(attempts==0 and table.getn(issued)==0,'disabled reclaim manager suppresses sweep')
for _,sample in {{89,12},{90,30},{240,48}} do
    reset();now=sample[1];u=unit()
    test(not attempt({prop(sample[2]+1)},false,sample[2]),'outside explicit radius')
    props={prop(sample[2]-1)}
    test(sweep(u,state,1,now),'sweep radius boundary '..now)
end
local function assign(u,extra)
    return localEconomy({u,extra},state,{},1,extra)
end
u=start()
test(assign(u,homeWorker(0))==1 and u.orders[1].subreftOrderPosition==near and u.action=='mex','nearby mex first')
now=now+4
test(not assign(homeWorker(25)),'avoid dispatch bursts')
for _,flag in {'occupied','queued','isolated','unsafe'} do
    u=start();near[flag]=true
    test(assign(u,homeWorker(0))==1 and u.orders[1].subreftOrderPosition==edge,'skip '..flag..' mex')
    near[flag]=nil
end
u=start();near.occupied=true;edge.occupied=true
test(not assign(homeWorker(80),u),'leave distant territory to expansion planner')
near.occupied=nil;edge.occupied=nil
u=start();u.reject=true
test(not assign(u) and not brain.NemesisClaimAfter and not u.action,'no phantom build')
u=start();u.focus=true
test(not assign(u),'respect existing work')
u=start();brain.power=80
test(not assign(u,homeWorker(20)),'preserve power recovery')
u=start();owner=false
test(not assign(u),'respect shared ownership')
u=start();intel.subrefbDangerousEnemiesInThisLZ=true
test(not assign(u),'unsafe target zone')
intel.subrefbDangerousEnemiesInThisLZ=nil
u=start();u.busy=true
local waiting=homeWorker(20)
test(not assign(u,waiting),'busy worker skipped')
now=now+4
test(assign(u,waiting)==2 and waiting.action=='mex','rotate to idle builder')
u=start();now=185;props={prop(27,1,10)};brain.NemesisClaimAfter=190
test(not assign(u,homeWorker(0)),'unbuilt points across the zone boundary block early discretionary reclaim')
u=start();props={prop(27)};area.subrefMexUnbuiltLocations={}
function brain:GetCurrentUnits()return 7 end
test(not assign(u,homeWorker(0)),'keep scarce early builders available')
u=start();area.subrefMexUnbuiltLocations={};props={prop(27,1,10)}
test(not assign(u),'sole builder remains available for expansion')
now=now+4
test(assign(homeWorker(0),u)==2 and u.action=='reclaim','short reclaim with spare builder')
u=start();brain.harvest=5000;props={prop(27)}
test(not assign(u,homeWorker(0)),'preserve strong native reclaim')
print('PASS home expansion, reclaim safety and allocator retry',count)
'''

code = setup + (mod / 'lua/AI/NemesisReclaim.lua').read_text()
code += '\nlocal nearby=Nearby\n'
code += section('    local function reserved(brain,prop)', '    -- Keep the existing pass opening.')
code += section('    function NemesisSweepSpare(', '    -- Keep collecting between mass stalls.')
code += section('    local function eligible(u,brain,now)', '    local LandOwner = ')
code += section('    local function surplus(', '    local function project(')
code += section('    local function outpost(', '\nend\n\n-- Only idle workers')
with tempfile.TemporaryDirectory() as tmp:
    script = Path(tmp) / 'check.lua'
    script.write_text(code + tests)
    subprocess.run([os.environ['VM'], script], check=True, timeout=20)
