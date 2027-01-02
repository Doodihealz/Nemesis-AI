"""Exercise the emitted Paragon policy using FA Lua in both layouts."""
from pathlib import Path
import os
import subprocess
import sys

mod = Path(sys.argv[1])
source = (mod/'hook/mods/m28-variant/lua/AI/M28Engineer.lua').read_text()
sites = source.index('-- Separate live Paragons')
cap = source.index('-- NemesisCapRecovery417',sites)
end = source.index('\nend\n',cap) + 5

def execute(setup, policy, cases):
    if not (mod/'LEAN_COPY.txt').exists():
        assert policy in (mod/'lua/AI/M28Engineer.lua').read_text()
    subprocess.run([os.environ['VM'],'/dev/stdin'],input=setup+policy+cases,text=True,check=True)

setup = """
local function refs(t) return setmetatable(t or {},{__index=function(_,k) return k end}) end
local b={NemesisAI=true,M28Team=1}
local u={M28Active=true}
function u:GetAIBrain() return b end
function u:GetPosition() return {0,0,0} end
function u:CanPathTo() return true end
local generators,workers={}, {u}
local function pos(x,z) return {x,0,z or 0} end
function b:GetListOfUnits(cat) if cat=='xab1401' then return generators end return workers end
function b:CanBuildStructureAt() return true end
local owner=b
function import() return {LandOwner=function() return owner end} end
categories=refs({STRUCTURE=1})
M28UnitInfo={IsUnitValid=function(o)return o and not o.Dead end,GetBuildingSize=function()return 10 end,refCategoryExperimentalArti=2}
M28Orders={}
M28Team=refs({tTeamData={{subreftoFriendlyActiveM28Brains={b}}}})
M28Map=refs()
M28Conditions={IsTargetNearActiveNukeTarget=function()return false end}
M28Factory={GetBlueprintThatCanBuildOfCategory=function()return 'xab2307' end}
M28Utilities={GetDistanceBetweenPositions=function(a,p)return math.abs(a[1]-p[1])end}
reftQueuedBuildings='queue'
subrefBuildingID=2
subrefBuildingLocation=3
function EntityCategoryContains(cat,id) return cat==id end
local state={refiLastGameEnderTemplateCategory='xab1401'}
function M28Map.GetPlateauAndLandZoneReferenceFromPosition() return 1,1 end
function M28Map.GetLandOrWaterZoneData() return {},state end
function GetBlueprintAndLocationToBuild()return 'xab1401',pos(15)end
function GetPotentialBuildLocationsNearLocation()return {pos(14),pos(75)}end
function IsBuildLocationBlockedByResources()return false end
function GetBestBuildLocationForTarget(a,b,c,p)return p[1]end
function NemesisBuilderExposed()return false end
local called,chosen
function GETemplateStartBuildingArtiOrGameEnder(a,b,d,s,p,z,t,layout)
    called=layout.subrefGEArtiLocations[1][1]
    chosen=s.refiLastGameEnderTemplateCategory
    return true
end
"""
cases = """
assert(NemesisParagonSite(u,pos(0)))
generators[1]={GetPosition=function()return pos(0)end}
assert(not NemesisParagonSite(u,pos(71.99)))
assert(NemesisParagonSite(u,pos(72)))
assert(NemesisParagonSite(u,pos(60,40)))
assert(not NemesisParagonSite(u,pos(50,50)))
local id,p=GetBlueprintAndLocationToBuild(b,u,nil,nil,82)
assert(id=='xab1401' and p[1]==75)
assert(not GetBlueprintAndLocationToBuild(b,u,nil,nil,65))
local function template(pads)
    local t={subrefGEArtiLocations=pads}
    assert(GETemplateStartBuildingArtiOrGameEnder({},{},{},state,1,1,1,t,1,u))
    assert(t.subrefGEArtiLocations==pads and state.refiLastGameEnderTemplateCategory=='xab1401')
end
template({pos(15),pos(80)})
assert(called==80 and chosen=='xab1401')
template({pos(15)})
assert(called==15 and chosen=='xab2307')
generators[1].Dead=true
assert(NemesisParagonSite(u,pos(10)))
workers[2]={queue={{1,'xab1401',pos(86)}}}
assert(not NemesisParagonSite(u,pos(86)))
workers[2].Dead=true
u.queue={{1,'xab1401',pos(100)}}
assert(NemesisParagonSite(u,pos(100)) and not NemesisParagonSite(u,pos(115)))
owner=nil
assert(NemesisParagonSite(u,pos(115)))
print('Passed Paragon spacing, origin bounds, template restoration, queues and delegation')
"""
execute(setup,source[sites:cap],cases)

# An approach inside build range still requires a path and local safety.
approach = """
local now=100
function GetGameTimeSeconds()return now end
M28Economy=refs()
b.refbBuiltParagon=true
refActionBuildAirExperimental='air'
state.subrefLZbCoreBase=true
local intel={}
local area={subrefLZTeamData={intel}}
M28Map.tAllPlateaus={{subrefPlateauLandZones={area}}}
local core={subrefLZAdjacentLandZones={1}}
local spot=pos(48)
function GetBlueprintAndLocationToBuild()return 'uaa0310',nil end
function GetPotentialBuildLocationsNearLocation()return {spot} end
local route=pos(38)
function GetLocationToMoveForConstruction(worker,p,id,offset)
    assert(worker==u and p==spot and not id and offset==-1)
    return route
end
local path=true
function u:CanPathTo(p)return p==route and path end
local exposed,nuke
function NemesisBuilderExposed(_,p)return p==exposed end
function M28Conditions.IsTargetNearActiveNukeTarget(p)return p==nuke end
"""
paths = """
local function attempt()
    now=now+10
    local id,p=GetBlueprintAndLocationToBuild(b,u,'air',nil,100,nil,nil,nil,nil,nil,nil,core,state)
    assert(id=='uaa0310')
    return p
end
assert(attempt()==spot)
path=false assert(not attempt())
path=true exposed=route assert(not attempt())
exposed=nil nuke=spot assert(not attempt())
nuke=route assert(not attempt())
nuke=nil intel.subrefbEnemiesInThisOrAdjacentLZ=true assert(not attempt())
intel.subrefbEnemiesInThisOrAdjacentLZ=false route=nil assert(not attempt())
print('Passed Czar construction range, path, danger and blast guards')
"""
execute(setup+approach,source[sites:cap],paths)


# These two guards cover failures seen during the post-Paragon surge.
watch = source[source.index('-- Rapid reassignment can leave'):sites]
execute(setup+"""
function HaveSameTargetAndNotStartedBuilding() return true end
""",watch,"""
assert(not HaveSameTargetAndNotStartedBuilding(u,6,1,'',{}))
assert(HaveSameTargetAndNotStartedBuilding(u,6,1,'uab1101',pos(0)))
b.NemesisAI=false
assert(HaveSameTargetAndNotStartedBuilding(u,6,1,'',{}))
""")
team = (mod/'hook/mods/m28-variant/lua/AI/M28Team.lua').read_text()
zone = team.index('-- A shore crossing')
subprocess.run([os.environ['VM'],'/dev/stdin'],input=setup+"""
function AddUnitToLandZoneForBrain(observer,unit,plateau,z,air) return z end
function IsDestroyed(unit) return unit.destroyed end
function M28Map.NemesisZoneTeam(team,p,z)
    if team==2 and p==124 and z==1 then return {} end
end
M28UnitInfo.reftLastKnownPositionByTeam='seen'
u.seen={[2]=pos(22)}
function u:GetPosition() error('live position read') end
function M28Map.GetClosestPlateauOrZeroAndZoneToPosition(p)
    assert(p==u.seen[2])
    return 124,1
end
"""+team[zone:team.index('\nend\n',zone)+5]+"""
local observer={M28Team=2}
assert(AddUnitToLandZoneForBrain(observer,u,124,7,false)==1)
assert(AddUnitToLandZoneForBrain(observer,u,124,7,true)==7)
b.NemesisAI=false
assert(AddUnitToLandZoneForBrain(observer,u,124,7,false)==7)
b.NemesisAI=true
u.seen=nil
assert(AddUnitToLandZoneForBrain(observer,u,124,7,false)==7)
print('Passed stale order and shoreline registration checks')
""",text=True,check=True)

priority = r"""
M28Overseer={bNoRushActive=false,bPacifistModeActive=false,refbCloseToUnitCap="refbCloseToUnitCap"}
M28Map.bIsCampaignMap=false
M28Economy=refs()
M28Map.rMapPlayableArea={8,4,1032,1028}
M28UnitInfo.refFactionAeon=2
M28Utilities.IsTableEmpty=function(t) return not t or next(t)==nil end
ArmyBrains={b}
__blueprints={xab1401={Economy={BuildTime=325000,BuildCostMass=250200,BuildCostEnergy=7506000}}}
state.reftiClosestFriendlyM28BrainIndex=1
b.NemesisPersonality='nemesisai'
b.refiGrossMassBaseIncome=40
local now,faction,blocked,busy=1800,2,false,false
local demand={MASS=10,ENERGY=1000}
local income={MASS=40,ENERGY=2000}
local stored={MASS=0.8,ENERGY=0.8}
local roster=M28Team.tTeamData[1].subreftoFriendlyActiveM28Brains
function GetGameTimeSeconds() return now end
function b:GetFactionIndex() return faction end
function b:GetArmyIndex() return 1 end
function b:GetEconomyIncome(r) return income[r] end
function b:GetEconomyStoredRatio(r) return stored[r] end
function b:GetEconomyRequested(r) return demand[r] end
function u:CanBuild(id) return id=='xab1401' end
function M28UnitInfo.IsUnitRestricted() return blocked end
function M28UnitInfo.GetUnitFaction() return 2 end
function M28Conditions.HaveActiveGameEnderTemplateLogic() return busy end
local function request()
    now=now+5
    return NemesisParagonBudget(1,{},state,1,workers)
end
assert(request()==233)
assert(not NemesisParagonBudget(1,{},state,1,workers))
for _,span in {{512,512},{1024,512},{512,2048},{1023,1024}} do
    M28Map.rMapPlayableArea={0,0,span[1],span[2]}
    assert(not request())
end
M28Map.rMapPlayableArea={0,0,2048,2048}
assert(request()==233)
demand.MASS=35
assert(request()==51)
demand.MASS=10
demand.ENERGY=1500
assert(not request())
demand.ENERGY=1000
b.refiGrossMassBaseIncome=18
assert(not request()) -- one tick of reclaim
b.refiGrossMassBaseIncome=40
for _,o in {{b,'Human'},{b,'NemesisFallback'},{b,'refbCloseToUnitCap'},
    {b,'refbBuiltParagon'},{state,'subrefLZbSharedHumanBase'},{state,'subrefbEnemiesInThisOrAdjacentLZ'},
    {M28Overseer,'bNoRushActive'},{M28Map,'bIsCampaignMap'},{M28Team.tTeamData[1],'subrefbTeamIsStallingEnergy'}} do
    local old=o[1][o[2]]
    o[1][o[2]]=true
    assert(not request(),o[2])
    o[1][o[2]]=old
end
for _,f in {1,3,4} do faction=f assert(not request()) end
faction=2
b.NemesisSMDPlan={threat=3,ready=2}
assert(not request())
b.NemesisSMDPlan.ready=3
assert(request())
blocked=true
assert(not request())
blocked=false
busy=true
assert(not request())
busy=false
roster[2]={NemesisAI=false}
assert(not request())
roster[2]=nil
workers[2]={GetAIBrain=function() return {} end,M28Active=true}
assert(not request())
workers[2]=nil
u.queue={{1,'xab1401',pos(99)}}
local unexpected=setmetatable({},{__index=function()error('scanned past first reserved Paragon')end})
workers[2]={GetAIBrain=u.GetAIBrain,M28Active=true,CanBuild=u.CanBuild,queue={unexpected}}
assert(not request())
workers[2]=nil
u.queue=nil
local site={fraction=0.3,GetPosition=function()return pos(10)end}
function site:GetFractionComplete() return self.fraction end
function site:IsPaused() return self.paused end
generators[1]=site
local bp,target=request()
assert(bp==233 and target==site)
site.paused=true
assert(not request())
site.paused=false
site.fraction=1
assert(not request())
generators[1]=nil
assert(request()==233)
print('Passed first Paragon priority, spending, defense, ownership and project checks')
"""
execute(setup,source[sites:cap],priority)

# A Czar request must never change a simultaneous ordinary project.
begin = source.index('    local yolonaZone')
finish = source.index('    local function FirstBattery',begin)
surge = """
local healthy,restricted=true,false
local requests={}
local online=function()return healthy end
local now=1800
function GetGameTimeSeconds() return now end
M28UnitInfo.refFactionAeon=2
M28UnitInfo.GetUnitFaction=function()return 2 end
M28UnitInfo.IsUnitRestricted=function()return restricted end
M28Overseer={}
M28Map.refbCanPathToEnemyBaseWithLand='path'
b.path=true
b.NemesisNextSiege=9999
function b:GetArmyIndex()return 1 end
function u:CanBuild(id)return id=='uaa0310' end
refActionBuildAirExperimental='air'
tiLastBuildingSizeFromActionForTeam={{air=24,land=16}}
local segments={[24]=1}
refActionBuildLandExperimental='land'
refActionBuildGameEnder='ender'
function GetCategoryToBuildOrAssistFromAction()return 'ordinary' end
local function assign(action,tech,bp,target,skip,add,priority,data,zone)
    local category,faction=GetCategoryToBuildOrAssistFromAction(action,tech,b,nil,data,zone)
    assert(GetCategoryToBuildOrAssistFromAction(action,tech,b,nil,data,{})=='ordinary')
    local sizes=tiLastBuildingSizeFromActionForTeam[1]
    table.insert(requests,{category,faction,bp,sizes.air})
    assert(sizes.land==16)
end
"""
checks = """
local function run()
    now=now+3
    requests={}
    ParagonSurge(b,1,{subrefBuildLocationSegmentCountBySize=segments},state,1,1,1,{[3]={u}},{})
    assert(tiLastBuildingSizeFromActionForTeam[1].air==24,'lost size hint')
    assert(GetCategoryToBuildOrAssistFromAction('air',3,b,nil,{},state)=='ordinary')
    return requests[1] and requests[1][1]
end
assert(run()=='uaa0310' and requests[1][2]==2 and requests[1][3]>240)
assert(requests[2][1]=='ordinary' and requests[1][4]==24)
segments[24]=0
assert(run()=='uaa0310' and not requests[1][4] and requests[2][4]==24,'no nearby pad search')
state.NemesisNextCzarPad=now+10
assert(run()=='uaa0310' and requests[1][4]==24,'pad search cooldown bypassed')
segments[24]=1
b.path=false
assert(run()=='uaa0310' and not requests[2])
restricted=true
assert(run()=='ordinary')
restricted=false
healthy=false
assert(not run())
healthy=true
b.NemesisSMDPlan={threat=3,ready=1}
assert(not run())
b.NemesisSMDPlan.ready=3
assert(run()=='uaa0310')
print('Passed post-Paragon Czar preference, scope, fallback and defense checks')
"""
execute(setup+surge,source[begin:finish],checks)

setup=r'''
local category={}
setmetatable(category,{__add=function() return category end,__sub=function() return category end,__mul=function() return category end})
categories=setmetatable({},{__index=function()return category end})
M28UnitInfo={refFactionAeon=2,refCategoryParagon='paragon',refCategoryT3Power='power',refCategoryT1Power='t1',refiAssignedAction='action',refbSpecialMicroActive='micro'}
M28Map=setmetatable({},{__index=function(t,k) rawset(t,k,k);return k end})
M28Overseer={}
M28Economy={}
M28Team=setmetatable({tTeamData={[1]={}}},{__index=function(t,k)rawset(t,k,k);return k end})
M28Utilities={GetDistanceBetweenPositions=function() return 2 end,IsTableEmpty=function(t) return not t or next(t)==nil end}
M28Conditions={IsTargetNearActiveNukeTarget=function() return false end}
refiAssignedAction='action';reftUnitsReclaimingUs='reclaimers';refbPrimaryBuilder='primary'; reftQueuedBuildings='queue'; refActionReclaimFriendlyUnit=22
local called,issued=0,0
local now=2000
GetGameTimeSeconds=function()return now end
GetArmyUnitCap=function()return 1000 end
local used=1000
GetArmyUnitCostTotal=function()return used end
EntityCategoryContains=function()return true end
ConsiderActionToAssign=function() called=called+1 end
TrackEngineerAction=function(u,a) u.action=a end;ClearEngineerTracking=function()end
local thread
ForkThread=function(f,a,b,c,d,e,g) thread=function() f(a,b,c,d,e,g) end end
local b={NemesisAI=true,M28Team=1}
local state={[M28Map.subrefLZbCoreBase]=true}
local health=1
local function unit()
 local u={UnitId='unit',M28Active=true}
 function u:BeenDestroyed()return false end
 function u:GetReclaimCosts()return 6 end
 function u:GetAIBrain()return b end
 function u:GetFractionComplete()return 1 end
 function u:GetHealth()return health end
 function u:GetMaxHealth()return 1 end
 function u:IsPaused()return false end
 function u:IsUnitState()return false end
 function u:IsIdleState()return true end
 function u:GetPosition()return {0,0,0}end
 function u:GetGuards()return {}end
 function u:GetBlueprint()return {Economy={ProductionPerSecondEnergy=3000,MaxBuildDistance=10}}end
 return u
end
local target=unit();local paragon=unit();local worker=unit()
local powers={} for i=1,8 do powers[i]=unit()end
function b:GetFactionIndex()return 2 end
function b:GetEconomyStoredRatio()return 1 end
function b:GetEconomyTrend()return 1 end
function b:GetEconomyRequested()return 1000 end
function b:GetArmyIndex()return 1 end
function b:GetListOfUnits(cat)if cat=='paragon' then return {paragon}end return powers end
local adjacent=false
function b:GetUnitsAroundPoint(cat)if cat=='t1' then return {target}end return adjacent and {target,powers[2]} or {target}end
M28UnitInfo.IsUnitValid=function(u)return u and not u.Dead end
import=function()return {LandOwner=function()return b end}end
M28Orders={reftiLastOrders='orders',refiOrderCount='count',subrefiOrderType='type',refiOrderIssueReclaim=5,subrefoOrderUnitTarget='target'}
M28Orders.IssueTrackedReclaim=function(w,t) issued=issued+1;w.orders={{type=5,target=t}};w.count=1 end
local cleared=0
M28Orders.IssueTrackedClearCommands=function()cleared=cleared+1 end
'''
tests=r'''
local function run()
 b.NemesisCapAfter417=0
 ConsiderActionToAssign(1,1,0,nil,false,false,1,{},state,1,1,1,{{worker},{},{}},{},false,nil,false,true)
end
used=950;run();assert(issued==0,'actual cap guard')
used=1000;health=0.98;run();assert(issued==0,'Paragon health guard')
health=1;state[M28Map.subrefLZbSharedHumanBase]=true;run();assert(issued==0,'shared base guard')
state[M28Map.subrefLZbSharedHumanBase]=nil
adjacent=true;run();assert(issued==0,'adjacency guard')
adjacent=false;powers[8]=nil;run();assert(issued==0,'reserve guard')
powers[8]=unit();b.NemesisCapBudget417=8;run();assert(issued==0,'finite budget')
b.NemesisCapBudget417=0;run();assert(issued==1 and thread,'eligible reclaimed and monitored')
health=0.98
thread();assert(cleared==1,'damage aborts reclaim')
assert(b.NemesisCapBudget417==1,'attempt budget is never refunded')
'''
execute(setup,source[cap:end],tests+"print('Passed cap, Paragon health, adjacency, reserve, budget, reclaim and abort')")
