"""Exercise emitted mex-defense selection and tracked construction in the FA VM."""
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
local tags={engineer={engineer=true,land=true,t1=true},engineer2={engineer=true,land=true},
    command={engineer=true,land=true,command=true},pod={engineer=true,land=true,pod=true},
    mex1={mex=true,t1=true},mex2={mex=true},pd={pd=true,t1=true},power={}}
local function tag(k)return cat(function(id)return tags[id] and tags[id][k]end)end
categories={TECH1=tag('t1'),LAND=tag('land'),COMMAND=tag('command'),SUBCOMMANDER=tag('sacu'),
    POD=tag('pod'),EXPERIMENTAL=tag('experimental')}
function EntityCategoryContains(c,id)return not not c.test(id)end
M28UnitInfo={refCategoryEngineer=tag('engineer'),refCategoryMex=tag('mex'),refCategoryPD=tag('pd'),
    refbSpecialMicroActive='M28UnitSpecialMicroActive',refiTimeLastTriedRetreating='M28UnitTimeLstRetr',
    IsUnitValid=function(u)return u and not u.Dead end}
M28Map={subrefLZbSharedHumanBase='SHmCr',subrefbPacifistArea='PacAre',subrefHydroUnbuiltLocations='HydroAvailLoc',
    subreftoPartBuiltMexes='PBMex',subrefbDangerousEnemiesInThisLZ='HasDangEnemy',refiEnemyAirToGroundThreat='EnA2GT',
    subrefLZbCoreBase='ZCore',subrefMexUnbuiltLocations='MexAvailLoc',
    subrefLZThreatEnemyMobileIndirectTotal='EMIFTo',subrefLZThreatEnemyStructureIndirect='ESITotal',
    subrefThreatEnemyDFStructures='ESDFTo',subrefQueuedBuildings='QBByBP',subrefBuildingID=2,subrefBuildingLocation=3}
M28Overseer={refbCloseToUnitCap='M28OCloseToUnitCap'} M28Team={}
local function distance(a,b)local x,z=a[1]-b[1],a[3]-b[3]return math.sqrt(x*x+z*z)end
M28Utilities={GetDistanceBetweenPositions=distance,IsTableEmpty=function(t)return not t or not next(t)end}
refiAssignedAction='M28EngAssignedAction' refbPrimaryBuilder='M28EngPrimaryBuilder'
refiPlateauAndZoneTravelingBeforeTempReclaimOrder='M28EngTrZT' reftQueuedBuildings='M28EngQueuedBuildings'
refActionBuildEmergencyPD=33
M28Orders={bDontConsiderCombinedArmy=false,reftiLastOrders='M28OrdersLastOrders',refiOrderCount='M28OrdersCount',
    subrefiOrderType=1,subreftOrderPosition=2,subrefsOrderBlueprint=4,refiOrderIssueBuild=9}
local brain,data,state,spares,mex,units,owner,funded,restricted,available,mode,issued,tracked,queries,serial
local playable,water,placement,blocking,legal,exposed,nuked,last,now
function M28Map.GetPlayerStartPosition(b)return b.home end
function M28Map.GetPlateauAndLandZoneReferenceFromPosition(p)return p.pl or 2,p.zone or 1 end
function LandOwner()return owner end
function NemesisBuilderExposed(b,p)return exposed(p)end
M28Conditions={IsLocationInPlayableArea=function(p)return playable(p)end,
    IsTargetNearActiveNukeTarget=function(p)return nuked(p)end}
function GetTerrainHeight()return 0 end
function GetSurfaceHeight()return water and 1 or 0 end
function CanBuildAtLocation(b,id,p,pl,z)
    assert(b==brain and id=='pd' and pl==2 and z==1,'legal native build query')
    return legal(p)
end
function M28UnitInfo.IsUnitRestricted(id,army)assert(id=='pd' and army==7)return restricted end
M28Factory={GetBlueprintThatCanBuildOfCategory=function(b,c,u)
    assert(b==brain and EntityCategoryContains(c,'pd'),'T1 defense query')return available
end}
function import(name)
    assert(name=='/mods/nemesis-ai/lua/AI/NemesisStrategy.lua')
    return {CanFundOptionalBuild=function(b,u,id)assert(b==brain and id=='pd')return funded end}
end
function M28Orders.IssueTrackedBuild(u,p,id,q,reason,override)
    assert(not q and reason=='NemMexGuard' and not override,'tracked native build arguments')
    issued=issued+1 last={worker=u,site=p,id=id}
    if mode=='refused' then return end
    local point=mode=='wrongposition' and {p[1]+10,0,p[3]} or p
    u.M28OrdersLastOrders={{mode=='wrongtype' and 1 or 9,point,nil,mode=='wrongid' and 'power' or id}}
    u.M28OrdersCount=1 u.commands={{id=id,position=p}}
    u.M28EngQueuedBuildings={{nil,id,p}}
    table.insert(state.QBByBP,{nil,id,p})
end
function TrackEngineerAction(u,action,primary,priority)
    assert(action==33 and primary==true,'primary defense tracking')
    tracked=tracked+1 u.M28EngAssignedAction=action u.M28EngPrimaryBuilder=primary
end
local function unit(id,x,z)
    serial=serial+1
    local u={UnitId=id,id=serial,pos={x or 100,0,z or 100},owner=brain,fraction=1,
        M28Active=true,idle=true,commands={},path=true,buildable=true}
    function u:GetAIBrain()return self.owner end
    function u:GetPosition()return self.pos end
    function u:GetFractionComplete()return self.fraction end
    function u:IsPaused()return self.paused end
    function u:IsIdleState()return self.idle end
    function u:IsUnitState(s)return self[s]end
    function u:GetFocusUnit()return self.focus end
    function u:GetCommandQueue()return self.commands end
    function u:CanBuild()return self.buildable end
    function u:CanPathTo()return self.path end
    function u:GetEntityId()return self.id end
    return u
end
local function reset()
    serial=0 now=600
    brain={M28Team=1,NemesisAI=true,NemesisPersonality='nemesisai',mass=600,energy=5000,ratio=0.5,home={0,0,0}}
    function brain:GetArmyIndex()return 7 end
    function brain:GetEconomyStored(r)return r=='MASS' and self.mass or self.energy end
    function brain:GetEconomyStoredRatio()return self.ratio end
    function brain:GetUnitsAroundPoint(c,p,r,side)
        assert(side=='Ally')queries=queries+1 local result={}
        for _,u in units do
            if EntityCategoryContains(c,u.UnitId) and distance(p,u.pos)<=r then table.insert(result,u)end
        end
        return result
    end
    function brain:CanBuildStructureAt(id,p)return placement(p)end
    function brain:CheckBlockingTerrain(a,b)return blocking(a,b)end
    data={MexAvailLoc={}}state={QBByBP={}}
    spares={{unit('engineer')},{},{}}mex=unit('mex2',110,100)units={mex}
    owner,funded,restricted,available=brain,true,false,'pd'
    mode,issued,tracked,queries,last=nil,0,0,0,nil
    playable,placement,legal=function()return true end,function()return true end,function()return true end
    blocking,exposed,nuked=function()return false end,function()return false end,function()return false end
    water=false
    __blueprints={pd={Economy={BuildCostMass=250,BuildCostEnergy=1800}}}
end
function GetGameTimeSeconds()return now end
function FilterToAvailableEngineersByTech()return spares,{}end
local function all(fn)for _,u in spares[1]or{}do fn(u)end end
"""
cases = r"""
local checks=0
local function check(ok,name)assert(ok,name)checks=checks+1 end
local function run()return guardMex(brain,1,2,1,data,state,spares,now)end
local function reject(name,change)
    reset()change()local before=brain.NemesisMexGuardAfter
    check(not run() and tracked==0 and brain.NemesisMexGuardAfter==before,name)
end
reset()
check(run() and issued==1 and tracked==1,'successful tracked native defense order')
check(brain.NemesisMexGuardAfter==now+60,'army waits a minute between optional gun orders')
local worker=spares[1][1]
check(worker.commands[1].id=='pd' and worker.M28EngAssignedAction==33 and worker.M28EngPrimaryBuilder,'native queue and primary job established')
check(distance(last.site,mex.pos)>=5 and distance(last.site,mex.pos)<8,'legal footprint leaves adjacent storage pads open')
check(last.id=='pd' and last.worker==worker and table.getn(state.QBByBP)==1,'correct worker, defense and reservation')
now=now+1 check(not run() and issued==1,'successful order cannot double on next pass')
brain.NemesisMexGuardAfter=nil state.NemesisGunCheck=nil now=now+100
worker.M28EngAssignedAction=nil worker.M28EngPrimaryBuilder=nil worker.commands={}worker.M28EngQueuedBuildings={}
check(not run() and issued==1,'queued defense prevents duplicate even after cooldown')
reject('before opening completes',function()now=1 end)
reject('core base',function()state.ZCore=true end)
reject('dangerous zone',function()state.HasDangEnemy=true end)
reject('pacifist area',function()data.PacAre=true end)
reject('air threat',function()state.EnA2GT=1 end)
reject('shared base',function()state.SHmCr=true end)
reject('unclaimed hydro',function()data.HydroAvailLoc={{}}end)
reject('unfinished extractor',function()state.PBMex={{}}end)
reject('empty spare pool',function()spares[1]={}end)
reject('missing T1 pool',function()spares[1]=nil end)
reject('unclaimed mex exists',function()data.MexAvailLoc={{}}end)
reject('no owned mex',function()units={}end)
reject('foreign mex',function()mex.owner={}end)
reject('dead mex',function()mex.Dead=true end)
reject('unfinished mex',function()mex.fraction=0.5 end)
reject('different plateau mex',function()mex.pos.pl=3 end)
reject('different zone mex',function()mex.pos.zone=2 end)
reject('home mex',function()brain.home=mex.pos end)
reject('distant mex',function()mex.pos[1]=500 end)
reject('other personality',function()brain.NemesisPersonality='m28'end)
reject('other land owner',function()owner={}end)
reject('unit cap',function()brain.M28OCloseToUnitCap=true end)
reject('brain cooldown',function()brain.NemesisMexGuardAfter=now+100 end)
reject('zone cooldown',function()state.NemesisGunCheck=now+100 end)
for _,field in {'EMIFTo','ESITotal','ESDFTo'}do reject('danger '..field,function()state[field]=1 end)end
reject('mass reserve',function()brain.mass=1 end)
reject('energy reserve',function()brain.energy=1 end)
reject('optional funding declined',function()funded=false end)
reject('unavailable blueprint',function()available=nil end)
reject('restricted blueprint',function()restricted=true end)
reject('unbuildable blueprint',function()all(function(u)u.buildable=false end)end)
reject('missing blueprint economy',function()__blueprints.pd.Economy=nil end)
reject('blueprint cost exceeds funds',function()__blueprints.pd.Economy.BuildCostMass=brain.mass*2 end)
reject('unfunded isolated T1 mex',function()mex.UnitId='mex1'end)
reset()mex.UnitId='mex1'brain.mass=2000 brain.ratio=0.95
check(run(),'isolated T1 permitted with large surplus')
reset()mex.UnitId='mex1'table.insert(units,unit('mex1',118,100))
check(run(),'owned T1 cluster qualifies')
reject('foreign neighbor adds no cluster value',function()mex.UnitId='mex1'local u=unit('mex1',118,100)u.owner={}table.insert(units,u)end)
reject('existing defense',function()table.insert(units,unit('pd',112,100))end)
reject('queued defense',function()state.QBByBP={{nil,'pd',{112,0,100}}}end)
reset()state.QBByBP={{nil,'power',{112,0,100}}}
check(run(),'unrelated queued building does not count as defense')
local guards={
    {'paused',function(u)u.paused=true end},{'assigned',function(u)u.M28EngAssignedAction=1 end},
    {'primary',function(u)u.M28EngPrimaryBuilder=true end},{'micro',function(u)u.M28UnitSpecialMicroActive=true end},
    {'foreign',function(u)u.owner={}end},{'dead',function(u)u.Dead=true end},
    {'busy',function(u)u.idle=false end},{'focus',function(u)u.focus={}end},
    {'queued order',function(u)u.commands={{native=true}}end},{'queued building',function(u)u.M28EngQueuedBuildings={{}}end},
    {'travel',function(u)u.M28EngTrZT={}end},{'retreat',function(u)u.M28UnitTimeLstRetr=now end},
    {'inactive',function(u)u.M28Active=false end},{'attached',function(u)u.Attached=true end},
    {'capturing',function(u)u.Capturing=true end},{'incomplete',function(u)u.fraction=0.5 end},
    {'higher tier',function(u)u.UnitId='engineer2'end},{'commander',function(u)u.UnitId='command'end},
}
for _,c in guards do reject('worker '..c[1],function()all(c[2])end)end
reject('water positions',function()water=true end)
reject('outside playable area',function()playable=function()return false end end)
reject('native build placement refused',function()placement=function()return false end end)
reject('allocator placement refused',function()legal=function()return false end end)
reject('blocked firing line',function()blocking=function()return true end end)
reject('worker cannot path',function()all(function(u)u.path=false end)end)
reject('danger at origin',function()exposed=function(p)return distance(p,spares[1][1].pos)<0.1 end end)
reject('danger at target',function()exposed=function(p)return distance(p,mex.pos)<0.1 end end)
reject('nuclear target',function()nuked=function()return true end end)
reset()placement=function(p)return p[1]>mex.pos[1]end
check(run() and last.site[1]>mex.pos[1],'finds legal alternative when nearest footprint blocked')
reset()local foreign=unit('mex2',105,100)foreign.owner={}table.insert(units,1,foreign)
check(run() and distance(last.site,mex.pos)<8,'foreign nearer mex does not replace owned target')
for _,m in {'refused','wrongtype','wrongid','wrongposition'}do reject('unconfirmed order '..m,function()mode=m end)end
reset()spares[1][1].M28EngAssignedAction=1 table.insert(spares[1],unit('engineer'))
check(run() and last.worker==spares[1][2],'reassigned worker preserved while next spare considered')
local function filter(core,water)
    return FilterToAvailableEngineersByTech(spares[1],core,data,state,1,2,1,water)
end
reset()worker=spares[1][1]
local free,busy=filter(false,false)
check(not free and busy[1]==worker and not busy[2] and tracked==1,'last builder leaves available roster')
reset()worker=spares[1][1]worker.commands={{native=true}}
local spare=unit('engineer')table.insert(spares[1],spare)
free,busy=filter(false,false)
check(busy[1]==spare and free[1][1]==worker and not free[1][2] and worker.commands[1].native,'preserve a busy worker')
for _,flag in {'Human','M28Easy','NemesisFallback'}do
    reset()brain[flag]=true
    check(filter(false,false)==spares and tracked==0,'leave control alone '..flag)
end
reset()brain.M28Team=2 check(filter(false,false)==spares and tracked==0,'other team')
reset()brain.NemesisAI=false check(filter(false,false)==spares and tracked==0,'other AI')
reset()M28Map.bIsCampaignMap=true check(filter(false,false)==spares and tracked==0,'scripted campaign')
M28Map.bIsCampaignMap=nil
reset()check(filter(true,false)==spares and tracked==0,'core allocator')
reset()check(filter(false,true)==spares and tracked==0,'water allocator')
print('PASS '..checks..' mex-defense eligibility, ownership, placement, duplicate and tracked-order cases')
"""

for layout in (mod / 'hook/mods/m28-variant/lua/AI', mod / 'lua/AI'):
    source = (layout / 'M28Engineer.lua').read_text()
    start = source.index('    local function guardMex(')
    end = source.index('    local report=UpdateSpareEngineerNumber', start)
    eligible_start = source.rindex('    local function eligible(', 0, start)
    eligible_end = source.index('    local LandOwner = ', eligible_start)
    workers_start = source.rindex('    local workers = ', 0, eligible_start)
    workers_end = source.index('    local factories = ', workers_start)
    subprocess.run(
        [os.environ['VM'], '/dev/stdin'],
        input=setup + source[workers_start:workers_end]
        + source[eligible_start:eligible_end] + source[start:end] + cases,
        text=True, check=True, timeout=20,
    )
