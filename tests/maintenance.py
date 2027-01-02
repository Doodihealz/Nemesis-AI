"""Regression fixtures against actual emitted callbacks under FA Lua, including lean output."""
import os
from pathlib import Path
import subprocess
import sys

mod = Path(sys.argv[1])
ai = mod / 'lua/AI'
hook = mod / 'hook/mods/m28-variant/lua/AI'
failed = []


def section(path, start, stop):
    source = path.read_text()
    begin = source.index(start)
    return source[begin:source.index(stop, begin)]


def exercise(name, source):
    program = """
local checks=0
local function check(ok, reason)
    assert(ok, reason)
    checks=checks+1
end
""" + source + "\nprint('PASS', '" + name + "', checks)\n"
    result = subprocess.run([os.environ['VM'], '/dev/stdin'], input=program,
                            text=True, capture_output=True, timeout=20)
    if result.returncode:
        failed.append(name)
        print('FAIL', name, result.stderr, result.stdout)
    else:
        print(result.stdout, end='')


cadence = section(ai / 'M28Overseer.lua', 'function ConsiderSlowdownForHighUnitCount()', 'function DebugCheckProfiling(')
exercise('standalone-order-interval', """
local ScenarioInfo={Options={}}
local M28Land,M28Air,M28Navy={},{},{}
local refiRoughTotalUnitsInGame=4500
local function GetArmyUnitCostTotal() error('unnecessary population scan') end
local ArmyBrains={{GetArmyIndex=function() return 1 end}}
""" + cadence + """
for _,test in {{'1.0',11},{'1.1',12},{'2.0',21},{'5.0',51},{'bad',11}} do
    ScenarioInfo.Options.M28TimeBetweenOrders=test[1]
    GlobalOverseer()
    ConsiderSlowdownForHighUnitCount()
    check(M28Land.iTicksPerLandCycle==test[2], 'land interval at high unit count')
    check(M28Air.iExtraTicksToWaitBetweenAirCycles==test[2]-11, 'extra air delay')
    check(M28Navy.iTicksPerNavyCycle==math.min(40,test[2]), 'navy interval capped for bombardment')
end
""")

for layout in (ai, hook):
    prefix = 'standalone ' if layout == ai else 'mixed '
    ranges = section(layout / 'M28Land.lua', 'local outranged = false', 'if outranged then')
    exercise(prefix + 'long-range screening', """
local M28Map={subrefoNearbyEnemyLongRangeDFThreats='NrEnLRU',subrefiNearbyEnemyLongRangeDFThreat='NrEnLRT'}
local M28UnitInfo={refiCombatRange='M28UCRN'}
local function outranges(units)
    local tLZTeamData={NrEnLRU=units,NrEnLRT=500}
    local iFriendlyBestMobileDFRange=30
""" + ranges + """
    return outranged
end
check(outranges({{M28UCRN=25},{M28UCRN=52}}),'long-range cover behind a picket')
check(not outranges({{},{M28UCRN=30}}),'equal or missing range')
check(not outranges(nil) and not outranges({}),'threat score alone cannot identify range')
""")
    engineer = (layout / 'M28Engineer.lua').read_text()
    population = section(layout / 'M28Engineer.lua', 'function ConsiderDestroyingLowTechEngineers(',
                         '\nfunction RecordUnitAsCaptureTarget(') if layout == ai else section(
                         layout / 'M28Engineer.lua', '-- Generated shared engineer population correction.',
                         '\n-- Nemesis strategy, shared by standalone and mixed skirmishes.')
    exercise(prefix + 'engineer population limits', """
local function refs(t)return setmetatable(t or {},{__index=function(_,k)return k end})end
local M28UnitInfo=refs({refCategoryEngineer=1,refbCampaignTriggerAdded='M28Trg'})
local categories={TECH1=2,TECH2=3,TECH3=4}
local M28Map=refs({subrefPlateauLandZones='M28PlateauLandZones',subrefPondWaterZones='PondWZ',
    subrefLZTeamData='Subteam',subrefWZTeamData='PWZTeam',subreftoLZOrWZAlliedUnits='Allies'})
local M28Overseer={refbCloseToUnitCap='M28OCloseToUnitCap'}
local M28Profiler={FunctionProfiler=function()end}
local M28Utilities={IsTableEmpty=function(t)return not t or not next(t)end}
local low,high,firstTier,secondTier,brain,killed
function EntityCategoryFilterDown(c,list)
    if c==5 then return low elseif c==4 then return high elseif c==2 then return firstTier elseif c==3 then return secondTier end
    error('unexpected category')
end
local M28Orders={IssueTrackedKillUnit=function(u)killed=killed+1 end}
local refbPrimaryBuilder='M28EngPrimaryBuilder'
local function unit()
    local u={}
    function u:GetAIBrain()return brain end
    function u:GetPosition()return {0,0,0}end
    function u:IsUnitState(s)return self[s]end
    return u
end
local function reset(total,nlow,nhigh,cap,water)
    killed=0 low={} high={} firstTier={} secondTier={}
    brain={NemesisAI=true,M28Team=2,M28OCloseToUnitCap=cap,GetCurrentUnits=function()return total end}
    for i=1,nlow do low[i]=unit() firstTier[i]=low[i]end
    for i=1,nhigh do high[i]=unit()end
    local team={Allies={unit()}}
    M28Map.GetClosestPlateauOrZeroAndZoneToPosition=function()return water and 0 or 7,11 end
    M28Map.tiPondByWaterZone={[11]=9}
    M28Map.tAllPlateaus={[7]={M28PlateauLandZones={[11]={Subteam={[2]=team}}}}}
    M28Map.tPondDetails={[9]={PondWZ={[11]={PWZTeam={[2]=team}}}}}
end
local stockCalls=0
local function ConsiderDestroyingLowTechEngineers(u,limit,list,silent)
    stockCalls=stockCalls+1 return 'stock',limit,list,silent
end
""" + population + """
local function run(limit,list,silent)
    local result=ConsiderDestroyingLowTechEngineers(unit(),limit,list,silent)
    assert(silent and result==nil or not silent and result==killed,'return count')
    return killed
end
for _,water in {false,true} do
    reset(200,60,0,true,water) check(run()==3,'200 engineers and sixty low-tech at cap')
    reset(199,60,0,true,water) check(run()==0,'199 engineers do not meet population trigger')
    reset(200,59,0,true,water) check(run()==0,'59 low-tech engineers do not meet population trigger')
    reset(200,60,0,false,water) check(run()==0,'population trigger requires unit cap pressure')
    reset(200,60,0,true,water) check(run(1)==1,'one-unit request')
    reset(150,4,40,false,water) check(run()==3,'forty T3 unlock low-tech cleanup')
    reset(150,4,39,false,water) check(run()==0,'39 T3 engineers leave low-tech crew intact')
    reset(100,10,0,false,water) check(run()==0,'empty T3 roster is zero')
    reset(99,60,40,true,water) check(run()==0,'army population gate')
    reset(200,60,40,true,water) check(run(nil,nil,true)==3,'silent return')
    for _,state in {'M28EngPrimaryBuilder','Building','Reclaiming','Capturing','Repairing'} do
        reset(200,60,0,true,water)
        for _,u in low do u[state]=true end
        check(run()==0,'preserve busy worker '..state)
    end
    reset(200,60,0,true,water) M28Map.bIsCampaignMap=true
    for _,u in low do u[M28UnitInfo.refbCampaignTriggerAdded]=true end
    check(run()==0,'preserve campaign triggers') M28Map.bIsCampaignMap=false
    reset(200,60,0,true,water) firstTier={} secondTier=low
    check(run()==3,'T2 fallback')
end
""" + ("""
reset(200,60,0,true,false) brain.NemesisAI=false
local supplied={unit()}
local answer,limit,list,silent=ConsiderDestroyingLowTechEngineers(unit(),7,supplied,true)
check(answer=='stock' and limit==7 and list==supplied and silent and stockCalls==1 and killed==0,'M28 cleanup delegates unchanged')
""" if layout == hook else ""))
    shoreline = section(layout / 'M28Engineer.lua', '    local function resourceZone(position)',
                        '    -- Keep ordinary production behind the pass.')
    exercise(prefix + 'shoreline resource map indexing', """
local function refs(t)return setmetatable(t or {},{__index=function(_,k)return k end})end
local M28Map=refs({subrefPlateauLandZones='M28PlateauLandZones',subrefPondWaterZones='PondWZ',
    subrefMexUnbuiltLocations='MexAvailLoc',subrefHydroUnbuiltLocations='HydroAvailLoc',
    subrefLZOrWZMassStorageLocationsAvailable='MassStorageLocations'})
local M28Team,M28Overseer={},{}
local M28Utilities={GetDistanceBetweenPositions=function(a,b)return math.abs(a[1]-b[1])end}
local categories={}
local refActionBuildMex,refActionBuildHydro,refActionBuildMassStorage=1,2,14
local refActionBuildSecondMassStorage,refActionBuildShield=63,29
local brain={NemesisAI=true,M28Team=2}
local owner=brain
local function LandOwner()return owner end
local refActionBuildPower,refActionBuildSecondPower,refActionBuildThirdPower=4,10,20
local function EntityCategoryGetUnitList(cat)return cat end
local pos={0,0,0}
local unit={GetPosition=function()return pos end,GetAIBrain=function()return brain end,CanPathTo=function()return true end}
local land={10,0,0,pl=7,z=11}
local sea={20,0,0,wz=13}
local data={MexAvailLoc={land,sea}}
local calls=0
local function GetBlueprintAndLocationToBuild(b,u,action,category,radius,adjacency,origin)
    calls=calls+1 return 'mex',origin
end
function M28Map.GetPlateauAndLandZoneReferenceFromPosition(p)return p.pl or 0,p.z or 0 end
function M28Map.GetWaterZoneFromPosition(p)return p.wz or 0 end
M28Map.tiPondByWaterZone={[13]=9}
M28Map.tAllPlateaus={[7]={M28PlateauLandZones={[11]=data}}}
M28Map.tPondDetails={[9]={PondWZ={[13]=data}}}
""" + shoreline + """
local function find(origin)
    return GetBlueprintAndLocationToBuild(brain,unit,1,nil,50,nil,origin,nil,nil,nil,nil,data,{})
end
local id,p=find()
check(id=='mex' and p==land and calls==1,'land plateau and zone are distinct keys')
data.MexAvailLoc={sea}
id,p=find()
check(id=='mex' and p==sea and calls==2,'water pond and zone are distinct keys')
M28Map.tPondDetails[9].PondWZ[13]={}
id,p=find()
check(not id and not p and calls==2,'foreign water zone never supplies an origin')
data.MexAvailLoc={land}
M28Map.tAllPlateaus[7].M28PlateauLandZones[11]={}
id,p=find()
check(not id and not p and calls==2,'foreign land zone never supplies an origin')
pos.pl=7 pos.z=11
id,p=find()
check(id=='mex' and not p and calls==3,'existing navigation cell keeps native search')
pos.pl=nil pos.z=nil
id,p=find(land)
check(id=='mex' and p==land and calls==4,'explicit origin keeps native search')
local pod={UnitId='xea3204'}
function pod:GetAIBrain()return brain end
function pod:CanBuild(id)return self.allowed==id end
local function power(cat,act,override)
    return GetBlueprintAndLocationToBuild(brain,pod,act,cat,50,nil,land,nil,nil,nil,nil,nil,nil,nil,override)
end
local options={'ueb1201','ueb1301'}
check(not power(options,4) and not power(options,10) and not power(options,20) and calls==4,'pod cannot initiate these generators')
pod.allowed='ueb1301'
check(power(options,10)=='mex' and calls==5,'one capable option keeps the native search')
pod.allowed=nil
check(power(options,4,'ueb1101')=='mex' and power({},4)=='mex','explicit override and empty category keep native handling')
owner=nil
check(power(options,4)=='mex','preserve external army control')
owner=brain
pod.UnitId='uel0208'
check(power(options,4)=='mex','ordinary engineer selection unchanged')
""")
    order = engineer.index('    function NemesisTakeWreck(')
    helper = engineer.rfind('    local function lastOrder(worker)', 0, order)
    take = engineer[helper if helper >= 0 else order:engineer.index('\n    end\n', order) + 9]
    exercise(prefix + 'reclaim commitment', """
local refiLastReclaimTargetValue='M28ERecV'
local refActionReclaimArea=3
local actions=0
local requested
M28Map={GetReclaimSegmentsFromLocation=function(p) return p[1],p[3] end}
M28Orders={reftiLastOrders='M28OrdersLastOrders',refiOrderCount='M28OrdersCount',
           subrefiOrderType=1,subrefoOrderUnitTarget=3,refiOrderIssueReclaim=6}
local prop={CachePosition={7,0,9}}
local list={{[1]=2,[3]={}}}
local worker={M28OrdersLastOrders=list,M28OrdersCount=1}
local record={mass=8500}
function M28Orders.IssueTrackedReclaim(u,p,append,desc,micro,force)
    assert(u==worker and p==prop and append and force and not micro)
    if requested then table.insert(list,requested) u.M28OrdersCount=table.getn(list) end
end
function TrackEngineerAction(u,kind,flag,count,unused,segment)
    assert(u==worker and kind==3 and segment[1]==7 and segment[2]==9)
    actions=actions+1
end
""" + take + """
local function refused(order,message)
    requested=order
    NemesisTakeWreck(worker,prop,record)
    check(not record.collecting and not worker.M28ERecV and actions==0,message)
end
refused(nil,'rejected with unrelated queue')
refused({[1]=6,[3]={}},'other reclaim target')
refused({[1]=2,[3]=prop},'wrong order kind')
list[3]={[1]=6,[3]=prop}
refused(nil,'stale reclaim of same target')
requested={[1]=6,[3]=prop}
NemesisTakeWreck(worker,prop,record)
check(record.collecting and worker.M28ERecV==8500 and actions==1,'accepted reclaim')
""")

    snap = section(layout / 'M28Events.lua', '    local function Snapshot(pos, mass, prop, settled)',
                   '\n    local created = OnCreateWreck')
    exercise(prefix + 'wreck identity', """
local a,b={},{}
local pending={{x=20,z=20,time=10,id='old',witnesses={a}},
               {x=21,z=21,time=11,id='new',witnesses={b}}}
local now=12
local deferred
function GetGameTimeSeconds()return now end
function ForkThread(f) deferred=f end
function WaitTicks(n) assert(n==1 or n==2) end
M28Engineer={}
""" + snap + """
local pos={20,0,20}
Snapshot(pos,9000,{IsWreckage=false})
check(table.getn(pending)==2 and not a.NemesisObservedWrecks,'ignore unrelated props')
local first={IsWreckage=true,AssociatedBP='old',MaxMassReclaim=9250}
Snapshot(pos,0,first)
check(table.getn(pending)==1 and pending[1].id=='new','newer mismatch must not hide earlier death')
check(a.NemesisObservedWrecks[1].mass==9250 and not b.NemesisObservedWrecks,'wrong witness')
Snapshot(pos,0,first)
check(table.getn(a.NemesisObservedWrecks)==1 and table.getn(pending)==1,'duplicate')
local last={IsWreckage=true,AssociatedBP='new',BeenDestroyed=function()return false end}
Snapshot(pos,0,last)
check(deferred and not b.NemesisObservedWrecks,'wait for initialized mass')
last.MaxMassReclaim=8750
deferred()
check(b.NemesisObservedWrecks[1].mass==8750 and table.getn(pending)==0,'second wreck')
pending[1]={x=20,z=20,time=now-16,id='old',witnesses={b}}
Snapshot(pos,0,first)
check(table.getn(pending)==0 and table.getn(b.NemesisObservedWrecks)==1,'expired event')
""")

callbacks = (mod / 'hook/lua/SimCallbacks.lua').read_text()
exercise('delegated campaign targets', """
local tick, queue, clears = 0, {}, 0
categories=setmetatable({},{__index=function() return 1 end})
ScenarioInfo={type='campaign',size={512,512}}
function import(name)
    return {Visible=function(brain,u) return u.seen end}
end
function GetGameTick() return tick end
function IssueClearCommands() clears=clears+1 queue={} end
function IssueAttack(units,u) queue={{commandType=10,targetId=u.id}} end
function IssueAggressiveMove(units,p) queue={{commandType=3,x=p[1],z=p[3]}} end
local function actor(id,x)
    local u={id=id,x=x,seen=true,CanTakeDamage=true}
    function u:GetPosition() return {self.x,0,50} end
    function u:GetCurrentLayer() return 'Land' end
    function u:GetBlueprint()
        return {CategoriesHash={MOBILE=true},Weapon={{MaxRadius=25,FireTargetLayerCapsTable={Land='Land'}}}}
    end
    function u:IsUnitState(key)
        assert(self.seen,'consulted a hidden target')
        return self[key]
    end
    function u:GetHealth() return 100 end
    function u:GetEntityId() return self.id end
    return u
end
local tank,gate,enemy=actor(1,10),actor(2,18),actor(3,31)
function tank:GetCommandQueue()return queue end
function tank:IsIdleState()return not queue[1] end
function tank:IsPaused()return false end
function tank:CanPathTo()return true end
local b={close={gate},distant={gate}}
function b:GetUnitsAroundPoint(cat,pos,radius)
    if radius>95 then return self.distant end
    return self.close
end
""" + (ai/'NemesisPlayerOrders.lua').read_text() + """
local state={}
local function step()
    tick=tick+35
    Review(b,tank,state)
end
gate.DoNotTarget=true
step()
check(not queue[1] and not state.contacts[1],'excluded from local fire and destination cache')
gate.DoNotTarget=false gate.CanTakeDamage=false
b.close={gate,enemy}
step()
check(queue[1].targetId==enemy.id,'choose vulnerable alternative')
enemy.DoNotTarget=true
step()
check(clears==1 and not queue[1],'retire own attack when protection changes')
gate.CanTakeDamage=true gate.CanBeKilled=false
step()
check(queue[1].targetId==gate.id,'damage threshold objectives remain legal')
queue[2]={commandType=2,x=90,z=75}
gate.DoNotTarget=true
step()
check(clears==1 and queue[2],'keep player queue')
queue={} b.close={} gate.x=140 gate.DoNotTarget=false
step()
check(queue[1].x==140,'advance on a visible legal contact')
gate.DoNotTarget=true
step()
check(clears==2 and not queue[1],'abort advance and recheck cached targets')
gate.seen=false
step()
check(not queue[1],'fog before target state')
""")

exercise('reclaim priorities and boundaries', (ai / 'NemesisReclaim.lua').read_text() + """
ScenarioInfo={MapData={PlayableRect={0,0,100,100}}}
local b={MASS=0,ENERGY=0}
function b:GetEconomyStoredRatio(r)return self[r] end
local u={paths=0}
function u:GetPosition()return {50,0,50} end
function u:GetBlueprint()return {Economy={MaxBuildDistance=5}} end
function u:CanPathTo(pos)self.paths=self.paths+1 return pos[1]~=70 end
local function prop(x,m,e)
    return {CachePosition={x,0,50},MaxMassReclaim=m,MaxEnergyReclaim=e,
        BeenDestroyed=function(p)return p.dead end}
end
local tree,rock,wreck=prop(56,0.4,1.5),prop(61,75,0),prop(58,160,0)
local props={tree,rock,wreck,prop(70,500,0),prop(100,500,0)}
function Rect(...)return {}end
function GetReclaimablesInRect()return props end
local function pick(energy,radius)
    return Nearby(b,u,radius or 50,function(p)return not p.reserved end,energy)
end
check(pick()==wreck,'reachable wreck over small props and off-map targets')
check(pick(true)==tree,'energy jobs can select a tree')
wreck.ReclaimLeft=0.03
check(pick()==rock,'score remaining resources')
rock.reserved=true wreck.dead=true
check(pick()==tree,'skip reserved and destroyed props')
check(not pick(false,5),'respect build reach when requested')
tree.MaxMassReclaim=0 b.MASS=1
check(pick()==tree,'energy-only tree even at mass cap')
b.ENERGY=1
check(not pick(),'no reclaim at both storage caps')
b.MASS=0 rock.reserved=false
check(pick()==rock and not pick(true),'mass only if power is full')
u.paths=0 props={}
for i=1,100 do table.insert(props,prop(70,i,0)) end
check(not pick() and u.paths<=6,'bounded path checks')
local safety=0
u.paths=0
local chosen=Nearby(b,u,50,function()safety=safety+1 return true end)
check(not chosen and u.paths==6 and safety==6,'exhausted path budget skips unused safety queries')
local close=prop(52,1,0)
table.insert(props,close)
chosen=Nearby(b,u,50,function()safety=safety+1 return true end)
check(chosen==close,'in-reach reclaim still considered after path budget')
chosen=Nearby(b,u,50,function(p)return p~=close end)
check(not chosen,'unsafe in-reach reclaim rejected after path budget')
u.paths=0 props={prop(60,5,0),prop(61,10,0),prop(62,15,0)}
chosen=Nearby(b,u,50,function(p)return p.CachePosition[1]~=62 end)
check(chosen==props[2] and u.paths==2,'score and safety order preserved for reachable candidates')
""")

controller = (ai / 'NemesisControl.lua').read_text()
exercise('human delegation and campaign reinforcements', """
local tick, source, allowed, workers, orders = 0, 1, true, {}, 0
local b = {BrainType='Human', Human=true, roster={}}
function b:IsDefeated() return false end
function b:GetArmyIndex() return 1 end
function b:GetListOfUnits() return self.roster end
ArmyBrains={b}
Sync={}
ScenarioInfo={type='campaign',Options={M28CombinedArmy=1,RemasterCampaignAssist=true}}
categories=setmetatable({},{__index=function()return 1 end})
function GetCurrentCommandSourceArmy()return source end
function OkayToMessWithArmy(a)return allowed and a==1 end
function IsDestroyed(u)return u.gone end
function EntityCategoryContains(c,u)return u.factory or u.combat end
function SecureUnits(units)
    local out={}
    for _,u in units or {} do if not u.blocked then table.insert(out,u) end end
    return out
end
function GetGameTick()return tick end
function ForkThread(fn,brain,state,gen)table.insert(workers,function()fn(brain,state,gen)end)end
function WaitTicks(n)tick=tick+n end
local function add(army)
    local u={Army=army or 1,stats={},progress=1}
    function u:GetAIBrain()return b end
    function u:UpdateStat(k,v)self.stats[k]=v end
    function u:GetFractionComplete()return self.progress end
    function u:GetBlueprint()return {CategoriesHash={SELECTABLE=true}}end
    function u:IsUnitState(k)return self.locked end
    table.insert(b.roster,u)
    return u
end
local control={}
local warnings=0
function WARN(text)warnings=warnings+1 end
local function review(brain,u)
    if u.fail then error('fixture failure') end
    assert(brain==b and u.NemesisActive and not u.M28Active and u.Army==1)
    orders=orders+1
end
function import(name)
    if string.find(name,'NemesisPlayerOrders') then return {Release=function()end,Review=review} end
    return control
end
""" + controller + """
control.Campaign=Campaign control.SetUnit=SetUnit control.SetAuto=SetAuto
control.FullArmy=FullArmy control.Report=Report
Callbacks={M28SharedArmiesCallback='parent',M28AutoCombat='original'}
local forwarded=false
function DoCallback(name,data,units)
    if name=='unrelated' then forwarded=true return end
    Callbacks[name](data,units)
end
""" + callbacks + """
Callbacks.RemasterCampaignControl=function()error('legacy menu path')end
local function menu(action,selection)DoCallback('RemasterCampaignControl',{Action=action},selection)end
local own,foreign,dead,blocked=add(),add(2),add(),add()
dead.Dead=true blocked.blocked=true
local all={own,foreign,dead,blocked}
local toggle=Callbacks.NemesisControl
toggle({Enable='false'},all) toggle(nil,all)
source=nil toggle({Enable=true},all) source=1
allowed=false toggle({Enable=true},all) allowed=true
ScenarioInfo.Options.M28CombinedArmy=2 toggle({Enable=true},all) ScenarioInfo.Options.M28CombinedArmy=1
check(own.NemesisActive==nil and not workers[1],'reject invalid source, payload or mode')
toggle({Enable=true},all)
check(own.NemesisActive and own.stats.NemesisActive==1 and not own.M28Active,'Nemesis only')
check(not foreign.NemesisActive and not dead.NemesisActive and not blocked.NemesisActive,'secure selection')
toggle({Enable=false},{own})
check(own.NemesisActive==false and own.stats.NemesisActive==0,'explicit off')
local factory=add() factory.factory=true
Callbacks.NemesisAutoCombat({Enable=true},{factory})
local tank,scout=add(),add() tank.combat=true own.combat=true
RolledOff(factory,tank) RolledOff(factory,scout) RolledOff(factory,own)
check(factory.NemesisAutoArmy==1 and tank.NemesisActive and not factory.NemesisActive,'combat output only')
check(not scout.NemesisActive and not own.NemesisActive,'AUTO excludes scouts and manual holds')
menu('all')
check(own.NemesisActive and scout.NemesisActive and not foreign.NemesisActive and not dead.NemesisActive,'all available')
check(not b.NemesisAI and table.getn(workers)==1 and Sync.RemasterCampaignControl.Mode=='Full army','single worker, human stays human')
menu('take',{own})
local later,locked,built,captured=add(),add(),add(),add(2)
scout.fail=true locked.locked=true built.progress=0.5
function WaitTicks(n)
    tick=tick+n
    if tick==15 then
        check(later.NemesisActive and not own.NemesisActive,'reinforcement and held unit')
        check(not locked.NemesisActive and not built.NemesisActive and not captured.NemesisActive,'unavailable units')
        locked.locked=false built.progress=1 captured.Army=1
    elseif tick==25 then
        check(locked.NemesisActive and built.NemesisActive and captured.NemesisActive,'newly eligible units')
        check(not own.NemesisActive and orders>0 and warnings==1,'one failed unit cannot stop the worker')
        menu('manual')
    elseif tick>35 then error('worker did not exit') end
end
workers[1]()
check(not later.NemesisActive and not captured.NemesisActive and not factory.NemesisAutoArmy and
    Sync.RemasterCampaignControl.Mode=='Manual','manual clears full, AUTO and individual orders')
menu('all')
check(own.NemesisActive and table.getn(workers)==2,'fresh handoff releases holds')
menu('status')
workers[2]()
check(table.getn(workers)==3 and b.NemesisDelegation.running,'old worker retires after status restore')
DoCallback('unrelated',{})
check(forwarded and Callbacks.M28SharedArmiesCallback=='parent' and Callbacks.M28AutoCombat=='original','preserve unrelated handlers')
""")
exercise('mixed hook isolation', """
__active_mods={{uid='0d29f3a8-74a8-4458-ad1e-a1609bca6973'}}
MakeListFromTarget='unchanged'
""" + (mod/'hook/lua/SimObjectives.lua').read_text() + """
check(MakeListFromTarget=='unchanged','objectives')
""")
exercise('objective roster', """
__active_mods={}
ScenarioInfo={ArmySetup={Human={Human=true},Player2={},Enemy={}}}
local brains={{},{},{M28AI=true}}
function ListArmies()return {'Human','Player2','Enemy'} end
function GetArmyBrain(i)return brains[i] end
function MakeListFromTarget()error('unexpected call')end
""" + (mod / 'hook/lua/SimObjectives.lua').read_text() + """
local function targets()return MakeListFromTarget({Armies={'HumanPlayers'}})end
local r=targets()
check(r[brains[1]] and not r[brains[2]] and not r[brains[3]],'skirmish')
ScenarioInfo.type='campaign_coop' r=targets()
check(r[brains[1]] and r[brains[2]] and not r[brains[3]],'coop')
r=MakeListFromTarget({Army=1,Armies={'Enemy'}})
check(r[brains[1]] and not r[brains[2]] and r[brains[3]],'explicit target')
""")
exercise('missing contact method', section(ai / 'M28UnitInfo.lua', 'function CanSeeUnit(',
         '\nfunction DisableUnitWeapon(') + """
local b={GetArmyIndex=function()return 1 end}
local unit={GetAIBrain=function()return b end}
check(CanSeeUnit(b,unit,true),'own')
unit.GetAIBrain=function()return {} end
check(not CanSeeUnit(b,unit,true) and not CanSeeUnit(b,unit,false),'no blip API')
unit.GetBlip=function()return nil end
check(not CanSeeUnit(b,unit,true),'no blip')
local blip={IsSeenEver=function()return false end}
unit.GetBlip=function()return blip end
check(CanSeeUnit(b,unit,false) and not CanSeeUnit(b,unit,true),'radar')
blip.IsSeenEver=function()return true end
check(CanSeeUnit(b,unit,true),'historical sight')
unit.Dead=true
check(not CanSeeUnit(b,unit,false),'dead')
""")

intel = (ai / 'NemesisIntel.lua').read_text()
strategy = (ai / 'NemesisStrategy.lua').read_text()
exercise('battery sight and expiry', intel + """
local now=10
function GetGameTimeSeconds()return now end
function import(path)
    assert(path=='/mods/nemesis-ai/lua/AI/NemesisIntel.lua')
    return {Visible=Visible}
end
function IsEnemy(a,b)return a~=b end
function IsDestroyed(u)return u.destroyed end
local brain={NemesisAI=true,GetArmyIndex=function()return 1 end}
local blip={shown=true}
function blip:IsSeenNow(index) assert(index==1) return self.shown end
function blip:IsKnownFake() return self.fake end
function blip:IsMaybeDead() return self.maybe end
local unit={army=2,GetBlip=function()return blip end}
function unit:GetArmy() assert(blip.shown) return self.army end
function unit:BeenDestroyed()assert(blip.shown) return self.destroyed end
local entry={unit=unit,blip=blip,point={1,0,3},time=10,expires=40,weight=1,critical=0}
local function reject()error('hidden object passed to live target callback')end
local function accept(u,r)return u==unit and r==entry end
""" + strategy + """
brain.NemesisBatteries={entry}
check(BatteryTarget(brain,accept)==unit,'live enemy')
unit.army=1
check(not BatteryTarget(brain,reject),'ally')
unit.army=2
blip.shown=false
check(not BatteryTarget(brain,reject),'hidden contact')
check(RememberedBattery(brain,now,function(point)return point[1]==1 end)==entry,'ground memory')
now=26
check(not RememberedBattery(brain,now,reject),'ground memory expires')
blip.shown=true
for _,key in {'fake','maybe','destroyed'} do
    blip[key]=true
    check(not BatteryTarget(brain,reject),key)
    blip[key]=false
end
unit.destroyed=true
check(not BatteryTarget(brain,reject),'stale unit handle')
now=40
check(not BatteryTarget(brain,reject) and not brain.NemesisBatteries,'prune empty list')
""")

exercise('bounded sight records', intel + """
local now=100
function GetGameTimeSeconds()return now end
function IsEnemy(a,b)return a~=b end
function IsDestroyed(u)return u.destroyed end
local b={NemesisAI=true,GetArmyIndex=function()return 1 end}
local function contact(id,special)
    local c=special and {STRUCTURE=true,ANTIMISSILE=true,SILO=true,TECH3=true} or {ENGINEER=true}
    local u={UnitId=special and 'smd' or 'eng',EntityId=id}
    local bp={CategoriesHash=c,Economy={BuildCostMass=100},Weapon={{MaxRadius=60}}}
    u.blip={IsSeenNow=function()return true end}
    function u:GetBlip()return self.blip end
    function u:GetArmy()return 2 end
    function u:BeenDestroyed()return false end
    function u:GetPosition()return {20,0,20} end
    function u:GetFractionComplete()return 1 end
    function u:GetBlueprint()return bp end
    return u
end
local function blocked(list)return Blocking(b,{50,0,50},{0,0,0},nil,0,list)end
local function count(t)local n=0 for _,v in t do n=n+1 end return n end
Observe(b,contact(1),now)
local anti=contact(1,true)
Observe(b,anti,now)
local book=b.NemesisIntel
check(blocked(false) and book.index[1]>128,'reused ordinary slot becomes strategic')
local old=anti.blip
old.destroyed=true
anti.blip={IsSeenNow=function()return true end}
Observe(b,anti,now)
local units=blocked(true)
check(units and units[1]==anti,'refreshed same-tick blip')
anti.blip.IsSeenNow=function()return false end
check(blocked(false) and not blocked(true),'memory cannot disclose current unit')
now=280
check(not blocked(false),'fallback expiry without engine history')
Observe(b,contact(1),now)
check(book.index[1]<=128 and count(book.rows)==1,'reused strategic slot becomes ordinary')
for i=2,300 do Observe(b,contact(i,i>200),now) end
check(count(book.rows)==144 and count(book.index)==144,'bounded slots and reverse index')
for id,slot in book.index do assert(book.rows[slot].id==id) end
local profile=Profiles(b,{0,0,0},now)
check(profile.smd==1600 and profile.worker==12800,'intact profile interface')
for _,row in book.rows do row.blip.destroyed=true end
profile=Profiles(b,{0,0,0},now+42)
check(profile.worker==0 and profile.smd>0 and count(book.index)==16,'mobile memory expires')
profile=Profiles(b,{0,0,0},now+180)
check(profile.smd==0 and count(book.rows)==0 and count(book.index)==0,'reverse index cleanup')
""")

# The actual bounded intel implementation is shared by both emitted layouts.
exercise('strategic coverage refresh and fair memory', intel + """
local now=100
function GetGameTimeSeconds()return now end
function IsEnemy(a,b)return a~=b end
function IsDestroyed(u)return u.destroyed end
local brain={NemesisAI=true,GetArmyIndex=function()return 1 end}
local function defense(id,x,z,progress)
 local blip={shown=true}
 function blip:IsSeenNow()return self.shown end
 function blip:IsKnownFake()return self.fake end
 function blip:IsMaybeDead()return self.maybe end
 local u={UnitId='refreshSMD',EntityId=id,x=x,z=z,progress=progress or 1,blip=blip,army=2}
 local function legal()assert(blip.shown,'hidden live defense accessed')end
 function u:GetBlip()return blip end
 function u:GetArmy()legal()return self.army end
 function u:BeenDestroyed()legal()return false end
 function u:GetPosition()legal()return {self.x,0,self.z} end
 function u:GetFractionComplete()legal()return self.progress end
 function u:GetBlueprint()legal()return {CategoriesHash={STRUCTURE=true,ANTIMISSILE=true,SILO=true,TECH3=true},
  Economy={BuildCostMass=3000},Weapon={{MaxRadius=10}}} end
 return u
end
local a=defense(1,50,0,0.1)
Observe(brain,a,now)
local function blocked(target,origin,adjust,list,scout)
 return Blocking(brain,target or {100,0,0},origin or {0,0,0},9999,adjust,list,scout)
end
check(not blocked(),'unfinished visible defense')
now=101 a.progress=1
check(blocked(),'launcher refresh sees completed defense before Profiles')
check(blocked(nil,nil,nil,true)[1]==a,'visible blocker list')
a.blip.shown=false a.x=1000 a.progress=0
now=131
local requests=0
local function scout(b,p)
 requests=requests+1
 check(b==brain and p[1]==50 and p[3]==0,'scout uses copied last sight only')
 p[1]=-1000
end
check(blocked(nil,nil,nil,false,scout) and requests==1,'remembered coverage requests re-scout')
check(not blocked(nil,nil,nil,true,scout) and requests==1,'hidden handle excluded and scout throttled')
now=191 check(blocked(nil,nil,nil,false,scout) and requests==2,'bounded request retry')
check(blocked({50,0,0},{50,0,0}),'zero length segment inside defense')
check(not blocked({0,0,0},{0,0,0}),'zero length segment outside defense')
check(blocked({100,0,11},{0,0,11}),'coverage tangent includes one-unit safety margin')
check(not blocked({100,0,12},{0,0,12}),'outside coverage')
check(blocked({100,0,12},{0,0,12},1),'range adjustment')
now=281 check(not blocked(),'no history method uses bounded fallback')
check(not next(brain.NemesisIntel.index),'expired reverse index cleanup')
now=300 a.x=50 a.progress=1 a.blip.shown=true Observe(brain,a,now)
now=301 a.army=1
check(not blocked(),'visible capture clears footprint')
a.army=2 Observe(brain,a,now)
now=302 a.destroyed=true
check(not blocked(),'visible destruction clears footprint')
a.destroyed=nil Observe(brain,a,now)
now=303 a.blip.fake=true
check(blocked() and not blocked(nil,nil,nil,true),'fake blip cannot refresh/disclose entity')
now=1000 a.blip.fake=nil a.blip.shown=true
check(blocked(),'visible record refreshes rather than expiring before Profiles')
-- When available, trust the observer's fixed radar memory after the
-- strategic mass profile has decayed. Re-scouting removes the old footprint.
function a.blip:IsSeenEver(index)assert(index==1)return not self.cleared end
a.blip.shown=false
now=1400
local profile=Profiles(brain,{0,0,0},now)
check(profile.smd==0 and blocked(),'old defense still remembered without inflating current threats')
a.blip.maybe=true
check(blocked() and not blocked(nil,nil,nil,true),'unconfirmed loss never clears a missile corridor')
now=1461
check(blocked(nil,nil,nil,false,scout) and requests==3,'old defense still requests a new look')
now=1462 a.blip.cleared=true
check(not blocked() and not next(brain.NemesisIntel.index),'observer recon entry cleared after re-scout')
""")

for layout in (ai,hook):
    missile_source=(layout/'M28Building.lua').read_text()
    begin=missile_source.index('-- Generated from the Nemesis fork of M28AI v326')
    end=missile_source.index('-- Filter only the launcher',begin)
    missile=missile_source[begin:end]
    guard=missile_source[missile_source.index('-- The inherited area-refinement path'):]
    exercise(('standalone ' if layout==ai else 'mixed ')+'SMD policy isolation',r"""
local ordinary,intelCalls=0,0
function IsSMDBlockingTarget(...) ordinary=ordinary+1 return 'original' end
local NemesisIntel={Blocking=function(...)intelCalls=intelCalls+1 return 'intel' end}
"""+guard+r"""
local function call(b)return IsSMDBlockingTarget(b,{1,0,1},{0,0,0},10,2,true)end
check(call({})=='original','ordinary M28 retains original coverage helper')
check(call({NemesisAI=true,Human=true})=='original','human AUTO retains original coverage helper')
check(call({NemesisAI=true})=='intel' and ordinary==2 and intelCalls==1,'only Nemesis dispatches to fair memory')
""")
    exercise(('standalone ' if layout==ai else 'mixed ')+'strategic launch contract',r"""
local now=500
function GetGameTimeSeconds()return now end
local unknown=setmetatable({},{__index=function(t,k)t[k]=1 return 1 end})
categories=setmetatable({ALLUNITS=1000,WALL=1,COMMAND=300,EXPERIMENTAL=400,AEON=500,MOBILE=10000,LAND=20000,NAVAL=40000},getmetatable(unknown))
function EntityCategoryContains(c,id)
 return c==20 and (id=='silo' or id=='yolona') or c==400 and id=='yolona'
end
local point={100,0,100}
local brain={NemesisAI=true,M28Team=1,NemesisIntel={}}
function brain:GetArmyIndex()return 1 end
function brain:GetCurrentUnits()error('launcher count is not saturation evidence')end
local target={UnitId='industry',visible=true}
function target:GetBlueprint()return {Economy={BuildCostMass=50000}}end
local allies={}
local frontArmy,frontAllyHook={},nil
local frontQueries,frontAllies,frontReads=0,0,0
local sea=false
function GetSurfaceHeight()return 0 end
function GetTerrainHeight()return sea and -10 or 0 end
local candidates={target}
function target:GetPosition()return point end
function brain:GetUnitsAroundPoint(c,p,r,side)
 if side=='Ally' then
  if c==categories.ALLUNITS then
   frontAllies=frontAllies+1
   if frontAllyHook then frontAllyHook(frontAllies) end
   return allies
  end
  local found={}
  for k,u in allies do
   if not u.GetPosition then found[k]=u
   elseif u.hash.COMMAND then
    local dx,dz=u.x-p[1],u.z-p[3]
    if dx*dx+dz*dz<=r*r then found[k]=u end
   end
  end
  return found
 end
 if c==categories.MOBILE*(categories.LAND+categories.NAVAL) then
  frontQueries=frontQueries+1
  local found={}
  for k,u in frontArmy do
   local dx,dz=u.x-p[1],u.z-p[3]
   if dx*dx+dz*dz<=r*r then found[k]=u end
  end
  return found
 end
 return candidates
end
local data=setmetatable({M28TeamEnemyBrains={},M28TeamELandE={},M28TeamEBS={},M28TeamESMD={},M28TeamGrossMass=1000,M28TeamAvMassPercent=1,ActiveM28Count=1},
 {__index=function()return nil end})
M28Team=setmetatable({tTeamData={data},reftEnemySMD='M28TeamESMD',subreftoEnemyBrains='M28TeamEnemyBrains',
 reftEnemyLandExperimentals='M28TeamELandE',reftEnemyBattleships='M28TeamEBS',subrefiTeamGrossMass='M28TeamGrossMass',
 subrefiTeamAverageMassPercentStored='M28TeamAvMassPercent',subrefiActiveM28BrainCount='ActiveM28Count',subrefNukeLaunchLocations='M28NukeLocations',
 refbSMDBlockingLastNukeTarget='SMDBlNuk'}, {__index=function(t,k)t[k]=k return k end})
local state={ClosestEB=point,ESTM=1000000,LstVis=450}
M28Map=setmetatable({iMapSize=1024,bIsCampaignMap=false,tiVeryHighValueReclaimSegments={},GetPrimaryEnemyBaseLocation=function()return point end,
 GetLandOrWaterZoneData=function()return {},state end,reftClosestEnemyBase='ClosestEB',reftClosestFriendlyBase='ClosestFB',
 subrefThreatEnemyStructureTotalMass='ESTM',refiScoutingPriority='SctPrio',subrefiScoutingHighPriority=1},
 {__index=function(t,k)t[k]=k return k end})
local blocked=false
local confirmedCalls,observed,coverageCalls=0,0,0
local Intel={Visible=function(b,u)return u.visible end}
function Intel.Confirmed(b,units)confirmedCalls=confirmedCalls+1 return units or {} end
function Intel.Observe(b,u,t)observed=observed+1 end
function Intel.Blocking(b,t,o,delay,adjust,units,request)
 coverageCalls=coverageCalls+1
 if not t then return end
 local covered=blocked
 if type(blocked)=='function' then covered=blocked(t) end
 if covered and request then request(b,{40,0,40}) end
 if units then return end
 return covered
end
function import(path)assert(string.find(path,'NemesisIntel',1,true)) return Intel end
M28Profiler={FunctionProfiler=function()end}
local finalValue=90000
local initialValue=90000
local checkSMD,selectionHook
M28Logic={GetDamageFromBomb=function(b,p,r,d,ac,ar,cum,size,multiple,mobile)if type(finalValue)=='function' then return finalValue(p,mobile) end return finalValue end,
 GetBestAOETarget=function(b,p,r,d,check)
  checkSMD=check
  if selectionHook then selectionHook() end
  return p,initialValue
 end}
M28UnitInfo=setmetatable({IsUnitValid=function(u)return not u.Dead end,GetMissileCount=function(u)return u.ammo end,
 GetUnitSpeed=function(u)return u.speed or 0 end,
 refCategoryTML=10,refCategorySML=20,GetLauncherAOEStrikeDamageMinAndMaxRange=function()return 30,30000,0,10000 end},
 {__index=function(t,k)t[k]=1 return 1 end})
M28Utilities={IsTableEmpty=function(t)return not t or not next(t)end,
 GetDistanceBetweenPositions=function(a,b)local x,z=a[1]-b[1],a[3]-b[3] return math.sqrt(x*x+z*z)end}
M28Conditions={HaveLowPower=function()return false end,IsLocationInPlayableArea=function()return true end}
local launches,clears,taunts,retries=0,0,0,0
local reject,append=false,false
M28Orders={bDontConsiderCombinedArmy=true,reftiLastOrders='M28OrdersLastOrders',subreftOrderPosition=2,
 subrefiOrderType=1,refiOrderIssueNukeMissile=24}
function M28Orders.IssueTrackedNukeMissileLaunch(u,p)
 if reject then return end
 local order={24,{p[1],p[2],p[3]}}
 if append then table.insert(u.M28OrdersLastOrders,order) else u.M28OrdersLastOrders={order} end
 launches=launches+1
end
function M28Orders.IssueTrackedClearCommands(u)clears=clears+1 u.M28OrdersLastOrders={} end
M28Chat={iNukeGloatingMessagesSent=0,SendGloatingMessage=function()end}
function ForkThread(fn,...)
 if fn==M28Chat.SendGloatingMessage then taunts=taunts+1 else retries=retries+1 end
end
local onDwell,dwellTime=nil,0
function WaitSeconds(delay)
 if delay==3 then
  dwellTime=dwellTime+delay
  if onDwell then onDwell(dwellTime) end
 end
end
function WaitTicks()end
DelayedConsiderLaunchingMissile=function()end
ConsiderLaunchingMissile=function()end
ScenarioInfo={Options={}}
local refbActiveMissileChecker='M28BuildMissileTargetChecker'
local refbSpecialLauncherTargeting='M28BuildSpLnchTr'
local refiTimeLastFiredMissile='M28BuildTMLTmLstFir'
local refbPausedAsNoTargets='M28BuildPausNoT'
local iTimeForSMDToBeConstructed=100
local launcher={UnitId='silo',ammo=1,M28BuildSpLnchTr=false}
function launcher:GetAIBrain()return brain end
function launcher:GetPosition()return {0,0,0}end
function launcher:IsUnitState()return false end
local launch=(function()
"""+missile+r"""
return NemesisConsiderLaunchingMissile
end)()
local function reset()
 launches,clears,taunts,retries=0,0,0,0
 reject,append,blocked=false,false,false allies={}
 launcher.UnitId='silo' launcher.M28OrdersLastOrders={} launcher.M28BuildMissileTargetChecker=nil launcher.ammo=1 launcher.M28Active=nil
 M28Orders.bDontConsiderCombinedArmy=true
 M28Chat.iNukeGloatingMessagesSent=0 data.SMDBlNuk=nil
 data.M28TeamESMD={} selectionHook=nil finalValue=90000 initialValue=90000 target.visible=true candidates={target}
 state.SctPrio=nil state.ClosestFB=nil
 onDwell=nil dwellTime=0 frontArmy={} frontAllyHook=nil frontQueries=0 frontAllies=0 frontReads=0 sea=false
 launcher.M28BuildTMLTmLstFir=nil
end
-- Two silos can overlap whenever candidate scoring yields a tick. Resume
-- the first after the second finishes so leaked helpers would still refer
-- to the second launcher's target, visited cells and scoring budget.
reset() initialValue=0
local savedWaitTicks=WaitTicks
local cooperate=true
WaitTicks=function()if cooperate then coroutine.yield('scoring')end end
local function industry(x)
 return {UnitId='industry',visible=true,GetPosition=function()return {x,0,0}end,
  GetBlueprint=target.GetBlueprint}
end
local firstCandidates={}
for i=1,12 do firstCandidates[i]=industry(200+i*30)end
firstCandidates[13]=industry(800)
candidates=firstCandidates
finalValue=function(p)return p[1]==800 and 45000 or p[1]==900 and 35000 or 1000 end
local first=coroutine.create(function()launch(launcher)end)
local ok,why=coroutine.resume(first)
check(ok and why=='scoring' and launcher.M28BuildMissileTargetChecker,'first silo suspends while holding its own evaluation')
local second={UnitId='silo',ammo=1,M28BuildSpLnchTr=false,GetAIBrain=launcher.GetAIBrain,
 GetPosition=launcher.GetPosition,IsUnitState=launcher.IsUnitState}
cooperate=false candidates={industry(900)}
launch(second)
check(launches==1 and second.M28OrdersLastOrders[1][2][1]==900,'second silo independently completes during first scoring wait')
while coroutine.status(first)~='dead' do
 ok,why=coroutine.resume(first)
 check(ok,'first silo resumes without error: '..tostring(why))
end
check(launches==2 and launcher.M28OrdersLastOrders[1][2][1]==800 and not launcher.M28BuildMissileTargetChecker,
 'resumed silo retains its own candidate scorer and segment cache')
WaitTicks=savedWaitTicks

-- The selected plateau / zone differs from array slots 1 / 2. Zero is
-- a legal water plateau, so exercise both land and naval formations.
local oldFacing=M28UnitInfo.GetUnitFacingAngle
local oldMass=M28UnitInfo.GetMassCostOfUnits
local oldZone=M28Map.GetClosestPlateauOrZeroAndZoneToPosition
M28UnitInfo.GetUnitFacingAngle=function()return 0 end
M28UnitInfo.GetMassCostOfUnits=function(units)return 25000*table.getn(units)end
for _,cell in {{4,7},{0,9}} do
 reset() initialValue=0 finalValue=35000
 local far,near=industry(100),industry(80)
 function far:IsUnitState()return false end
 near.IsUnitState=far.IsUnitState
 M28Map.GetClosestPlateauOrZeroAndZoneToPosition=function()return cell[1],cell[2] end
 state.ClosestFB={0,0,0} candidates={far,near}
 if cell[1]==0 then data.M28TeamEBS=candidates else data.M28TeamELandE=candidates end
 launch(launcher)
 check(launches==1 and launcher.M28OrdersLastOrders[1][2][1]==80,
  'defensive nuke refines selected plateau and zone to nearest formation unit')
 check(not launcher.M28BuildMissileTargetChecker,'defensive selection releases launcher checker')
 data.M28TeamELandE={} data.M28TeamEBS={}
end
M28UnitInfo.GetUnitFacingAngle=oldFacing M28UnitInfo.GetMassCostOfUnits=oldMass
M28Map.GetClosestPlateauOrZeroAndZoneToPosition=oldZone
reset() launch(launcher)
check(launches==1 and checkSMD and taunts==1 and not launcher.M28BuildMissileTargetChecker,'valuable uncovered conventional shot')
reset() blocked=true launch(launcher)
check(launches==0 and checkSMD and not data.SMDBlNuk and not launcher.M28BuildMissileTargetChecker,'coverage blocks ordinary silo')
check(state.SctPrio==1 and state.LstVis==450,'re-scout raises zone priority without fabricating visual time')
reset() blocked=true launcher.UnitId='yolona' launch(launcher)
check(launches==1 and checkSMD==false and data.SMDBlNuk and taunts==0,'experimental forced saturation preserved')
reset() selectionHook=function()blocked=true data.M28TeamESMD={{visible=true}}end launch(launcher)
check(launches==0 and observed>0,'new visible coverage after scoring is reseeded before final check')
reset() finalValue=-100 launch(launcher)
check(launches==0,'negative final score invalidates stale valuable target')
reset() finalValue=function()return nil end launch(launcher)
check(launches==0,'missing final score fails conservatively')
reset() initialValue=0
local protected={UnitId='protectedIndustry',visible=true,GetPosition=function()return {200,0,100}end,
 GetBlueprint=target.GetBlueprint}
local open={UnitId='openIndustry',visible=true,GetPosition=function()return {300,0,100}end,
 GetBlueprint=target.GetBlueprint}
candidates={protected,open}
blocked=function(p)return p[1]==200 end
finalValue=function(p)return p[1]==200 and 200000 or p[1]==300 and 45000 or 0 end
launch(launcher)
check(launches==1 and launcher.M28OrdersLastOrders[1][2][1]==300,
 'protected high value never crowds out worthwhile open target across sparse x segments')
reset() target.visible=false launch(launcher)
check(launches==0,'no currently visible worthwhile target')
reset() allies={{}} launch(launcher)
check(launches==0,'allied commander veto')
reset() reject=true launcher.M28OrdersLastOrders={{24,{100,0,100}}} launch(launcher)
check(launches==0 and taunts==0 and retries==1 and not data.SMDBlNuk and not launcher.M28BuildMissileTargetChecker,
 'stale matching order cannot count as new acceptance and rejected order gets bounded retry')
reset() append=true launcher.M28OrdersLastOrders={{1,{0,0,0}}} launch(launcher)
check(launches==1 and taunts==1 and table.getn(launcher.M28OrdersLastOrders)==2,'Busy appended launch accepted')
reset() launcher.ammo=0 launch(launcher)
check(launches==0 and taunts==0 and retries==1,'empty silo never reserves a phantom launch')
reset() M28Orders.bDontConsiderCombinedArmy=false launch(launcher)
check(launches==0 and taunts==0,'AUTO ownership rejects unselected launcher')
reset() M28Orders.bDontConsiderCombinedArmy=false launcher.M28Active=true launch(launcher)
check(launches==1,'selected AUTO launcher can fire')
local function frontUnit(x,z,cost,hash)
 local u={UnitId='front',visible=true,x=x,z=z,health=10000,cost=cost or 1280,
  hash=hash or {MOBILE=true,LAND=true},progress=1,layer=sea and 'Water' or 'Land'}
 local function legal()assert(u.visible,'hidden battlefield entity read') frontReads=frontReads+1 end
 function u:GetBlueprint()legal()
  local bp={CategoriesHash=self.hash,Economy={BuildCostMass=self.cost},
   Physics={MaxSpeed=self.maxSpeed or 3},Weapon={{MaxRadius=self.range or 25}}}
  if self.noPhysics then bp.Physics=nil bp.Air={MaxAirspeed=20} end
  return bp
 end
 function u:GetPosition()legal()return {self.x,0,self.z}end
 function u:GetCurrentLayer()legal()return self.layer end
 function u:GetFractionComplete()legal()return self.progress end
 function u:GetHealth()legal()return self.health end
 function u:GetVelocity()return self.vx or 0,0,self.vz or 0 end
 function u:IsUnitState(s)legal()return s=='Moving' and self.moving or s=='Attacking' and self.attacking end
 return u
end
local function frontCase()
 reset() initialValue=0 candidates={}
 finalValue=function(p,mobile)return p[1]>400 and (mobile and 0.9 or 0.45)*25600 or 0 end
 state.ClosestFB={200,0,0}
 for i=1,20 do frontArmy[i*3]=frontUnit(450+math.mod(i,4)-2,math.mod(i,5)-2) end
 -- Ordinary defenders just outside both the blast/approach corridor and
 -- screening reach. This is a real defended front, not an empty half map.
 allies={frontUnit(240,0,1280),frontUnit(230,10,1280)}
 blocked=function(p)return p[1]<400 end
end
frontCase() launch(launcher)
check(launches==1 and launcher.M28OrdersLastOrders[1][2][1]>400,
 'stationary ordinary T3 push with nearby safe allied defenders is fired on through tracked orders')
check(frontAllies==2 and frontQueries<=7 and dwellTime==6,'two confirmations before fresh allied review')
frontCase() onDwell=function()for _,u in frontArmy do u.moving=true end end launch(launcher)
check(launches==0 and dwellTime==3,'reject a brief traffic stop at first recheck')
frontCase() onDwell=function()for _,u in frontArmy do u.x=u.x+1.5 end end launch(launcher)
check(launches==0 and dwellTime==6,'creep is measured from original positions')
frontCase() onDwell=function()for i,u in frontArmy do frontArmy[i]=frontUnit(u.x,u.z) end end launch(launcher)
check(launches==0,'replacement units cannot falsely confirm a stationary engagement')
frontCase() onDwell=function(t)if t==6 then for _,u in frontArmy do u.visible=false end end end launch(launcher)
check(launches==0,'lost sight invalidates a stationary strike')
frontCase() onDwell=function()launcher.Dead=true end launch(launcher)
check(launches==0 and dwellTime==3,'launcher loss while monitoring')
launcher.Dead=nil
frontCase() onDwell=function(t)if t==6 then data[M28Team.subrefNukeLaunchLocations]={[now-1]={450,0,0}} end end launch(launcher)
check(launches==0,'other silo fired during the dwell')
data[M28Team.subrefNukeLaunchLocations]=nil
reset() launch(launcher)
check(launches==1 and dwellTime==0,'strategic shots do not wait for a battlefield dwell')
frontCase() for _,u in frontArmy do u.attacking=true end launch(launcher)
check(launches==1,'stopped engaged army remains eligible')
frontCase() for _,u in frontArmy do u.moving=true end launch(launcher)
check(launches==0,'moving column is not extrapolated across a long flight')
frontCase() for _,u in frontArmy do u.speed=0.3 end launch(launcher)
check(launches==0,'actual motion is rejected even without Moving state')
frontCase() for _,u in frontArmy do u.visible=false end launch(launcher)
check(launches==0 and frontReads==0,'hidden units never supply live battlefield data')
frontCase() for _,u in frontArmy do u.cost=400 end launch(launcher)
check(launches==0,'low mass formation cannot consume an ordinary missile')
frontCase() for k,u in frontArmy do if k>15 then frontArmy[k]=nil else u.cost=10000 end end launch(launcher)
check(launches==0,'five expensive units do not satisfy concentration count')
frontCase() for _,u in frontArmy do u.health=100000 end launch(launcher)
check(launches==0,'expected damage discounts high health rather than crediting full mass')
frontCase() finalValue=1000 launch(launcher)
check(launches==0,'positive but inadequate net payoff is rejected')
frontCase() finalValue=function()return nil end launch(launcher)
check(launches==0,'missing fresh damage score is rejected')
frontCase() for k,u in frontArmy do u.x=450+k*10 end launch(launcher)
check(launches==0,'spread out army does not aggregate mass across blast footprints')
frontCase() for _,u in frontArmy do u.hash.EXPERIMENTAL=true end launch(launcher)
check(launches==0,'fallback adds no experimental target policy')
frontCase() for _,u in frontArmy do u.progress=0.8 end launch(launcher)
check(launches==0,'unfinished units are not an incoming army')
frontCase() state.ClosestFB=nil launch(launcher)
check(launches==0,'missing friendly front mapping fails closed')
frontCase() state.ClosestFB={-100,0,0} launch(launcher)
check(launches==0,'army far from an allied base is not a defensive fallback')
frontCase() blocked=true launch(launcher)
check(launches==0,'covered front or corridor is rejected')
frontCase() allies={frontUnit(440,0)} launch(launcher)
check(launches==0,'any allied blast exposure vetoes the shot')
frontCase() local approach=frontUnit(260,0) approach.vx=0.3 allies={approach} launch(launcher)
check(launches==0,'allied direct approach is protected outside the current blast')
frontCase() local defender=frontUnit(280,0) defender.range=100 allies={defender} launch(launcher)
check(launches==0,'longer range allied screening units veto outside the ordinary envelope')
frontCase() local acu=frontUnit(300,0) acu.hash.COMMAND=true allies={acu} launch(launcher)
check(launches==0,'allied ACU receives additional safety margin')
frontCase() local air=frontUnit(220,0) air.hash={MOBILE=true,AIR=true} air.maxSpeed=10 air.vx=1 allies={air} launch(launcher)
check(launches==0,'allied air approach is protected too')
frontCase() local air=frontUnit(220,200) air.hash={MOBILE=true,AIR=true} air.noPhysics=true air.vz=2
allies[7]=air launch(launcher)
check(launches==1,'defended front with a nearby tangential air patrol remains usable')
frontCase() frontAllyHook=function(n)if n==2 then allies={frontUnit(450,0)} end end launch(launcher)
check(launches==0 and retries==1 and taunts==0,'new allied exposure cancels at the last launch boundary')
frontCase() frontAllyHook=function(n)if n==2 then blocked=true end end launch(launcher)
check(launches==0 and retries==1,'new corridor coverage cancels at the last launch boundary')
frontCase() frontAllyHook=function(n)if n==2 then for _,u in frontArmy do u.moving=true end end end launch(launcher)
check(launches==0 and retries==1,'formation movement invalidates selection before issuing')
frontCase() reject=true launcher.M28OrdersLastOrders={{24,{450,0,0}}} launch(launcher)
check(launches==0 and taunts==0 and retries==1,'rejected battlefield order creates no accepted launch')
frontCase() launcher.ammo=0 launch(launcher)
check(launches==0 and taunts==0,'empty battlefield silo cannot accept a shot')
frontCase() launcher.M28BuildTMLTmLstFir=now launch(launcher)
check(launches==0 and frontQueries==0,'native silo cooldown remains ahead of fallback scans')
frontCase() data[M28Team.subrefNukeLaunchLocations]={[now-1]={450,0,0}} launch(launcher)
check(launches==0,'recent team target prevents duplicate battlefield launch')
data[M28Team.subrefNukeLaunchLocations]=nil
frontCase() sea=true
for _,u in frontArmy do u.hash={MOBILE=true,NAVAL=true} u.layer='Water' end
launch(launcher)
check(launches==1,'surface naval formation uses the same conservative fallback')
frontCase() for _,u in frontArmy do u.layer='Seabed' end launch(launcher)
check(launches==0,'submerged formation is excluded')
frontCase() sea=true launch(launcher)
check(launches==0,'land mass is not credited across a water aim point')
frontCase() launcher.UnitId='yolona' launch(launcher)
check(frontQueries==0,'experimental launcher never invokes battlefield fallback')
frontCase() candidates={target} initialValue=90000 blocked=false finalValue=90000 launch(launcher)
check(launches==1 and frontQueries==0 and launcher.M28OrdersLastOrders[1][2][1]==100,
 'worthwhile conventional target retains priority without battlefield scans')
frontCase() allies={}
frontArmy={}
for i=1,400 do frontArmy[i*2]=frontUnit(450+i*2,0,400) end
launch(launcher)
check(launches==0 and frontQueries<=13 and frontReads<2000,'large sparse candidate set has bounded scoring work')

""")



# Experimental combat: execute the emitted callback in both installed layouts.
experimental = (mod / 'lua/AI/NemesisExperimental.lua').read_text()
for layout in (ai, hook):
    emitted = (layout / 'M28Air.lua').read_text()
    start = emitted.rindex('function GetNovaxTarget(')
    target = emitted[start:emitted.index('\nend\n', start)] + '\nend\n'
    # section's first terminator is the function end (inner ends are indented).
    fixture = r"""
local brain={NemesisAI=true,NemesisPersonality='nemesisai',M28Team=1,M28AirSubteam=1}
function brain:GetArmyIndex() return 1 end
local owned=true
local Strategy={LandOwner=function() return owned and brain end}
local Intel
local function import(path)
    if string.find(path,'NemesisStrategy') then return Strategy end
    if string.find(path,'NemesisIntel') then return Intel end
    return Experimental
end
Intel={Visible=function(brain,u)
    local b=u and not u.Dead and u:GetBlip(brain:GetArmyIndex())
    return b and not b:IsKnownFake() and b:IsSeenNow()
end}
local categories={COMMAND=2,TECH3=8,MOBILE=16,VOLATILE=32,STRUCTURE=64,LAND=128,SUBCOMMANDER=256}
local function EntityCategoryContains(c,id)
    return (c==2 and id=='acu') or (c==512 and id=='exp')
        or (c==1024 and id=='shield') or (c==2048 and id=='pd')
end
local function GetGameTimeSeconds() return 100 end
local M28Profiler={refProfilerStart=1,refProfilerEnd=2,FunctionProfiler=function() end}
local M28Overseer={}
local water=false
local area={Subteam={{}},PWZTeam={{}},LZAdjWZ={}}
local M28Map={iMapSize=256,subrefLZTeamData='Subteam',subrefWZTeamData='PWZTeam',
    subrefPlateauLandZones='M28PlateauLandZones',subrefPondWaterZones='PondWZ',subrefAdjacentWaterZones='LZAdjWZ',
    tiPondByWaterZone={1},tAllPlateaus={{M28PlateauLandZones={area}}},tPondDetails={{PondWZ={area}}},
    subrefThreatEnemyShield='EShTot',subrefoNearbyEnemyLongRangeDFThreats='NrEnLRU',refPathingTypeAmphibious='Amphibious',
    GetClosestPlateauOrZeroAndZoneToPosition=function() return water and 0 or 1,1 end,
    IsUnderwater=function() return false end}
local team={M28SFlArt={},M28FatB={},M28TeamELandE={},acus={}}
local M28Team={tTeamData={team,{M28TAsACU=true}},tAirSubteamData={{M28ASTOurGShip=0}},
    refbAssassinationOrSimilar='M28TAsACU',subrefiOurGunshipThreat='M28ASTOurGShip',
    reftEnemyShieldsFailedToArti='M28SFlArt',reftoVulnerableFatboys='M28FatB',reftEnemyLandExperimentals='M28TeamELandE'}
local NavUtils={GetLabel=function() return 1 end}
local function GetTerrainHeight() return 0 end
local M28Utilities={MoveInDirection=function(p,a,d) return {d,0,a} end,IsTableEmpty=function(t) return not t or not next(t) end,
    GetDistanceBetweenPositions=function(a,b) return math.abs(a[1]-b[1]) end}
local M28Orders={bDontConsiderCombinedArmy=true,reftiLastOrders='orders',subrefiOrderType=1,
    subrefoOrderUnitTarget=3,refiOrderIssueAttack=2}
local M28Logic={IsTargetUnderShield=function() return false end,
    IsShotBlocked=function(_,target) return target.blocked end}
local M28Conditions={IsTableOfUnitsStillValid=function(t) return t and next(t) end}
local M28UnitInfo={refCategoryMobileLand=1,refCategoryNavalSurface=0,refCategoryStructure=0,
    refCategoryFixedShield=1024,refCategoryShieldBoat=0,refCategoryMobileLandShield=0,refCategoryFatboy=0,
    refCategorySatellite=4096,refCategoryT1Mex=0,refCategoryT2Mex=0,refCategoryT3Mex=0,
    refCategoryVolatile=0,refCategoryEngineer=0,refCategoryGroundAA=0,refCategoryAllShieldUnits=0,
    refCategoryEnergyStorage=0,refCategoryMobileDFLand=1,refCategoryT3PD=2048,
    refCategoryLandExperimental=512,refCategoryFixedT3Arti=0,refCategoryGameEnder=0,refCategoryMex=0,
    refiDFRange='range',refbSpecialMicroActive='micro',refbLastShotBlocked='shotBlocked',
    IsUnitValid=function(u) return u and not u.Dead end,
    GetCurrentAndMaximumShield=function(u) return u.shield or 0,u.shield or 0 end,
    IsUnitUnderwater=function(u) return u.underwater end,
    IsUnitShieldEnabled=function() return false end,
    GetUnitMassCost=function(u) return u.mass or 1000 end,
    GetUnitHealthPercent=function(u) return u.hp/u.maxhp end,
    GetACUShieldRegenRate=function(u) return u.shieldregen or 0 end,
    GetUnitHealthRegenRate=function(u) return u.regen or 0 end}
local ScenarioInfo={Options={Victory='demoralization'}}
local refoPriorityTargetOverride,refiTimeOfLastOverride,refoNovaxLastTarget='M28NvxTOvrd','M28TimLastOvrd','M28NovLastTarget'
local refiStrikeDamageAssigned='strike'
local function enemy(id,x,hp,serial)
    local u={UnitId=id,pos={x,0,0},hp=hp,maxhp=hp,visible=true,mass=1000,serial=serial or 1}
    function u:GetAIBrain() return {M28Team=2} end
    function u:GetPosition() assert(self.visible,'read hidden position') return self.pos end
    function u:GetHealth() assert(self.visible,'read hidden health') return self.hp end
    function u:GetMaxHealth() return self.maxhp end
    function u:GetFractionComplete() return self.complete or 1 end
    function u:IsUnitState() return self.attached end
    function u:GetEntityId() return self.serial end
    function u:GetBlueprint() return {Defense={Shield={},RegenRate=self.regen},Physics={MaxSpeed=2}} end
    function u:GetBlip() return {IsKnownFake=function() return self.fake end,IsSeenNow=function() return self.visible end} end
    return u
end
local novax={pos={0,0,0}}
function novax:GetPosition() return self.pos end
function novax:GetBlueprint() return {Weapon={{MaxRadius=32}},Physics={MaxSpeed=5}} end
local candidates={}
function brain:GetUnitsAroundPoint(category,position,radius,alliance)
    if alliance=='Ally' then return {novax} end
    if category==1 or category==512+2+1024+2048+8 then return candidates end
    return {}
end
local function GetEnemyUnitsInCurrentAndAdjacentZonesOfCategory() return team.acus end
"""
    exercise(('standalone ' if layout == ai else 'mixed ') + 'experimental focus', fixture + experimental + r"""
Experimental={Allowed=Allowed,Seen=Seen,MonkeyTarget=MonkeyTarget}
local delegated=0
local function standardNovaxTarget() delegated=delegated+1 return 'stock' end
""" + target + r"""
brain.Human=true
check(GetNovaxTarget(brain,novax)=='stock' and delegated==1,'human delegates to inherited selector')
brain.Human=nil owned=false
check(GetNovaxTarget(brain,novax)=='stock' and delegated==2,'shared team delegates to inherited selector')
owned=true
local acu=enemy('acu',12,3000)
local tank=enemy('tank',10,1000,2)
candidates={tank,acu}
check(GetNovaxTarget(brain,novax)==acu,'nearby killable ACU beats picket')
water=true
check(GetNovaxTarget(brain,novax)==acu,'water zone uses water team data')
water=false
local reserve=enemy('tank',12,2000,3)
novax[refoPriorityTargetOverride]=reserve novax[refiTimeOfLastOverride]=100 team.acus={acu}
check(GetNovaxTarget(brain,novax)==acu,'priority loop recognizes net-positive damage')
acu.regen=300
check(GetNovaxTarget(brain,novax)==reserve,'regeneration exceeds satellite damage')
acu.regen=0
novax[refoPriorityTargetOverride]=nil
acu.visible=false
check(GetNovaxTarget(brain,novax)==tank,'hidden ACU cannot reveal health or position')
acu.visible=true acu.fake=true
check(GetNovaxTarget(brain,novax)==tank,'known fake ACU excluded')
acu.fake=nil
novax[refoNovaxLastTarget]=acu acu.visible=false
check(GetNovaxTarget(brain,novax)==tank,'last target needs current contact')
acu.visible=true novax[refoNovaxLastTarget]=nil
local weak,charged,hidden,missing=enemy('shield',7,500),enemy('shield',8,500),enemy('shield',9,500),enemy('exp',7,500)
weak.MyShield={GetHealth=function()return 2999 end}
charged.MyShield={GetHealth=function()return 3000 end}
hidden.visible=false
hidden.MyShield={GetHealth=function()error('read hidden shield')end}
team.M28SFlArt={weak,charged,hidden}
team.M28FatB={missing,charged,weak}
GetNovaxTarget(brain,novax)
check(table.getn(team.M28SFlArt)==2 and team.M28SFlArt[1]==weak and team.M28SFlArt[2]==hidden,
    'keep weak and unseen shields in order')
check(table.getn(team.M28FatB)==2 and team.M28FatB[1]==missing and team.M28FatB[2]==weak,
    'shield pruning contaminated the independent Fatboy list')
local monkey={UnitId='url0402',range=30,orders={}}
function monkey:GetAIBrain() return brain end
function monkey:GetPosition() return {0,0,0} end
function monkey:IsUnitState() return false end
local function focus() return MonkeyTarget(monkey,M28Team,M28Map,M28Overseer,M28UnitInfo,M28Orders,M28Utilities,M28Logic) end
local pd=enemy('pd',20,4000,4)
candidates={tank,pd,acu}
check(focus()==acu,'laser prioritizes nearby commander')
acu.visible=false
check(focus()==pd,'laser prefers T3 point defence to picket')
pd.pos[1]=29
check(focus()==tank,'no movement invitation outside laser envelope')
pd.pos[1]=20 pd.blocked=true
check(focus()==tank,'blocked target stays with normal policy')
pd.blocked=nil
monkey.micro=true check(not focus(),'special micro retains authority') monkey.micro=nil
for _,flag in {'Human','M28Easy','NemesisRetired','NemesisFallback','M28IsDefeated'} do
    brain[flag]=true check(not focus(),'inactive or nonstandard owner') brain[flag]=nil
end
owned=false check(not focus(),'mixed team keeps stock targeting') owned=true
brain.NemesisPersonality='nemesisaiturtle' check(not focus(),'other personality retains policy') brain.NemesisPersonality='nemesisai'
-- Near-equal targets retain the attack already tracking the laser.
local second=enemy('pd',18,3800,5)
candidates={pd,second}
monkey.orders={{[1]=2,[3]=pd}}
check(focus()==pd,'stable current target avoids laser traversal')
second.hp=100
check(focus()==second,'large improvement can change focus')
""")


# Run the actual emitted insertion condition and target filter in both layouts.
for layout in (ai, hook):
    air = (layout / 'M28Air.lua').read_text()
    start = air.index('ManageGunships = function(iTeam, iAirSubteam)')
    end = air.index('\n    local policy =', start)
    manager = air[start:end]
    first = manager.index('                                                if (bConsiderIgnoringEnemiesInLowValueZones and')
    last = manager.index('\n\n                                                iHighestEnemyValueZone', first)
    preferred = manager[first:last]
    first = manager.index('                tRevisedEnemyGroundTargets = {}', manager.index('--Revise list of enemy targets'))
    last = manager.index('\n', manager.index('if M28Utilities.IsTableEmpty(tRevisedEnemyGroundTargets) then tRevisedEnemyGroundTargets = tEnemyGroundOrGunshipTargets end', first))
    selected = manager[first:last]
    guard = manager[:manager.index('    local sFunctionRef =')]
    exercise(('standalone ' if layout == ai else 'mixed ') + 'gunship preferred zones', r"""
local brain={NemesisAI=true}
local other={M28AI=true}
local data={M28Brains={brain}}
local M28Team={tAirSubteamData={data},subreftoFriendlyM28Brains='M28Brains'}
""" + section(layout / 'M28Air.lua', '    local function DedicatedWing', '\n    -- Generated preferred-zone') + r"""
local delegated=0
local function standardGunships(team,sub)
 check(team==1 and sub==1,'delegate exact arguments') delegated=delegated+1 return 'stock'
end
""" + guard + r"""
 return 'nemesis'
end
check(ManageGunships(1,1)=='nemesis' and delegated==0,'dedicated wing uses correction')
data.M28Brains={other} check(ManageGunships(1,1)=='stock','M28 wing remains inherited')
data.M28Brains={brain,other} check(ManageGunships(1,1)=='stock','mixed wing remains inherited')
data.M28Brains={brain}
brain.Human=true check(ManageGunships(1,1)=='stock','human wing remains inherited') brain.Human=nil
brain.M28Easy=true check(ManageGunships(1,1)=='stock','easy wing remains inherited') brain.M28Easy=nil
data.M28Brains={} check(ManageGunships(1,1)=='stock','empty wing remains inherited')
M28UnitInfo={reftAssignedPlateauAndLandZoneByTeam='M28UnitPlateauAndZone',reftAssignedWaterZoneByTeam='M28UnitWaterZone'}
M28Utilities={IsTableEmpty=function(t)return not next(t)end}
local iTeam=1
local bDebugMessages=false
local sFunctionRef='fixture'
local bConsiderIgnoringEnemiesInLowValueZones=false
local iLowValueZoneThreshold,iHighestEnemyValueZone,iOurGunshipThreat=2000,0,20000
local tCurEnemyTeamData={}
M28Map={subrefLZSValue='ZBVal',subrefLZTThreatAllyCombatTotal='ACTotal'}
local tiPlateauAndZoneForEnemiesToBeIn={}
local iCurEnemyPlateauOrZero,iCurEnemyZone,iMassValueOfTargets
local function prefer(plateau,zone,value)
 iCurEnemyPlateauOrZero,iCurEnemyZone,iMassValueOfTargets=plateau,zone,value
""" + preferred + r"""
end
local function target(id,p,z,w)
 return {id=id,M28UnitPlateauAndZone=p and {{p,z}} or nil,M28UnitWaterZone=w and {w} or nil}
end
local tEnemyGroundOrGunshipTargets,tRevisedEnemyGroundTargets
local function choose(targets)
 tEnemyGroundOrGunshipTargets=targets
""" + selected + r"""
 return tRevisedEnemyGroundTargets
end
local valuable=target('base',1,7)
local picket=target('picket',1,1)
prefer(1,7,6000)
check(table.getn(tiPlateauAndZoneForEnemiesToBeIn)==1 and tiPlateauAndZoneForEnemiesToBeIn[1][2]==7,'record actual land zone')
local found=choose({picket,valuable})
check(table.getn(found)==1 and found[1]==valuable,'valuable land zone beats incorrect same-number nuisance zone')
tiPlateauAndZoneForEnemiesToBeIn={} bConsiderIgnoringEnemiesInLowValueZones=false
prefer(0,9,6000)
local sea=target('sea',nil,nil,9)
local elsewhere=target('other sea',nil,nil,8)
found=choose({sea,elsewhere,valuable})
check(table.getn(found)==1 and found[1]==sea,'water preference uses water assignment without a land table')
tiPlateauAndZoneForEnemiesToBeIn={} bConsiderIgnoringEnemiesInLowValueZones=false
prefer(1,1,6000)
found=choose({picket,valuable}) check(table.getn(found)==1 and found[1]==picket,'equal zone and plateau remains unchanged')
tiPlateauAndZoneForEnemiesToBeIn={} bConsiderIgnoringEnemiesInLowValueZones=true iHighestEnemyValueZone=100
prefer(2,11,2500)
local farther=target('valuable second opponent',2,11)
found=choose({picket,farther}) check(table.getn(found)==1 and found[1]==farther,'higher value second enemy zone follows low value first zone')
local pool={picket,valuable,sea}
found=choose(pool) check(found==pool,'no matching units retains inherited fallback')
tiPlateauAndZoneForEnemiesToBeIn={} bConsiderIgnoringEnemiesInLowValueZones=false iOurGunshipThreat=10000
prefer(1,7,1000) check(table.getn(tiPlateauAndZoneForEnemiesToBeIn)==0,'small force and low value leave preference empty')
""")

if failed:
    sys.exit('Failed suites ' + ', '.join(failed))
