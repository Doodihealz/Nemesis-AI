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
