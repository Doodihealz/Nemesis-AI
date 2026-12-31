"""Exercise the actual defense callbacks, including legacy oversized bases."""
import os
from pathlib import Path
import subprocess
import sys

hooks = Path(sys.argv[1]) / 'hook/mods/m28-variant/lua/AI'
conditions = (hooks / 'M28Conditions.lua').read_text()
engineer = (hooks / 'M28Engineer.lua').read_text()
conditions = conditions[conditions.rindex('do\n    local owner =', 0, conditions.index('-- Count launch capacity')):]
engineer = engineer[engineer.rindex('do\n    local coreReview ='):]
setup = r'''
local now,income,owned=400,400,true
local guns,home={},{}
local b={NemesisAI=true,NemesisPersonality='nemesisai',M28Team=1,
    GetArmyIndex=function()return 1 end,GetEconomyIncome=function()return income/10 end,
    GetListOfUnits=function()return guns end}
local data={allies={b},foes={2,3,4,5,6,7,8},silos={}}
M28Team={tTeamData={data},subreftoFriendlyActiveM28Brains='allies',subreftoEnemyBrains='foes',
    reftEnemyNukeLaunchers='silos'}
M28Map={subrefGESMDLocation='point',subrefGESMDUnit='smd',GetPlayerStartPosition=function()return {0,0,0} end,
    GetLandOrWaterZoneData=function()return {},home end,refiTimeOfLastSMDPrioritisationRequest='wanted',
    reftObjectiveLocation='objective',subreftoLZOrWZAlliedUnits='allied'}
M28Utilities={IsTableEmpty=function(t)return not next(t) end}
M28Orders={bDontConsiderCombinedArmy=true}
M28Building={CheckIfWantToBuildAnotherMissile=function(u)u.checked=true end}
M28UnitInfo={refCategorySMD=21,IsUnitValid=function(u)return u and not u.dead end,
    GetMissileCount=function(u)return u.ready end,
    PauseOrUnpauseUnitWithoutTracking=function(u,v)u.paused=v end,
    SetUnitMissileAutoBuildStatus=function(u,v)u.auto=v end}
M28Conditions={GetCurrentM28UnitsOfCategoryInTeam=function()return table.getn(guns) end}
function GetGameTimeSeconds()return now end
function VDist2Sq(x,z,a,c)return (x-a)*(x-a)+(z-c)*(z-c) end
function IsDestroyed(v)return v.destroyed end
function IsEnemy(a,c)return a~=c end
function IsAlly(a,c)return a>1 and c>1 end
function import(path)
    if string.find(path,'NemesisIntel') then
        return {Visible=function(_,u)return u.visible end,Observe=function()end}
    end
    return {LandOwner=function()return owned and b end}
end
function WantToPauseSMD()return 'stock' end
function GETemplateConsiderDefences(a,b,c,d,e,t)
    t.shield=1
    return t.point[1]
end
function GetBPToAssignToSMD()return 67,true end
function ConsiderCoreBaseLandZoneEngineerAssignment()return 'review' end
local idReads=0
local function unit(i,x)
    return {ready=0,frac=1,visible=true,GetWorkProgress=function()return 1/i end,GetEntityId=function()idReads=idReads+1 return i end,
        GetAIBrain=function()return b end,GetArmy=function()return 2 end,
        GetPosition=function()return {x or 0,0,0} end,
        GetFractionComplete=function(u)return u.frac end,IsPaused=function(u)return u.paused end,
        GetBlip=function(u)return u.blip end,blip={IsSeenEver=function()return true end},
        GetBlueprint=function(u)assert(u.visible,'read hidden blueprint')
            return {CategoriesHash={STRUCTURE=true,SILO=true,NUKE=true,EXPERIMENTAL=u.exp}} end}
end
'''
cases = r'''
M28Conditions.NemesisDefense=NemesisDefense
local function plan()
    now=now+6
    return NemesisDefense(1)
end
local function request()return GetBPToAssignToSMD(1,1,1,home,true) end
assert(plan().count==0,'speculative construction')
for i=1,120 do guns[i]=unit(i) end
local p=plan()
assert(idReads==120,'repeated launcher ID reads while sorting')
assert(p.stock<=4 and p.count==0)
assert(ConsiderCoreBaseLandZoneEngineerAssignment(home,1)=='review')
assert(guns[120].checked and guns[120].paused and not guns[120].auto)
for i=1,7 do data.silos[i]=unit(i+500) end
p=plan()
local active,stock=0,0
for _,n in p.quota do
    if n>0 then active=active+1 stock=stock+n end
end
local template={point={12,0,5}}
assert(not GETemplateConsiderDefences(nil,nil,home,1,1,template,1,1))
assert(template.shield==1 and template.point[1]==12,'template mutated')
template.point[1]=170
assert(GETemplateConsiderDefences(nil,nil,home,1,1,template,1,1)==170)
assert(active==7 and stock==11,'oversized base')
assert(WantToPauseSMD(guns[120],false) and not WantToPauseSMD(guns[1],true))
guns[1].ready=1
assert(WantToPauseSMD(guns[1],true) and not WantToPauseSMD(guns[1],false),'event ammo timing')
guns[1].ready=0
guns={unit(1),unit(2)}
p=plan()
local bp,assist=request()
assert(p.count==7 and bp>0 and not assist,'all engineers assisting empty launchers')
for i=3,7 do guns[i]=unit(i) end
guns[7].frac=0.6
p=plan()
local bp,assist,shield,finish=request()
assert(bp>0 and not assist and not shield and finish==guns[7],'abandoned last foundation')
guns[7].frac=1 plan() assert(NemesisFirstRound(home,1)==guns[7])
guns[7].frac=1
data.silos[1].exp=true
assert(plan().threat==8,'experimental payload')
for _,s in data.silos do s.visible=false end
assert(plan().threat==8,'forgot sighting')
data.silos[1].blip.destroyed=true
assert(plan().threat==6,'stale blip')
now=now+610
assert(plan().threat==0,'expired capacity')
income=45
data.silos[2].visible=true
guns={unit(10),unit(20),unit(30,101),unit(40,110)}
guns[1].frac=0.4 guns[3].frac=0.5
p=plan()
assert(p.count==1 and not p.finish and p.complete==1)
assert(p.quota[10]==0 and p.quota[20]>0 and not WantToPauseSMD(guns[2],false),'foundation stole first round')
assert(p.quota[30]==0 and p.quota[40]==1,'remote foundation displaced operational site')
local site=b.NemesisLaunchSites[502]
local previous=site.expires
plan()
assert(b.NemesisLaunchSites[502]==site and site.expires>previous,'stable sighting was replaced or stale')
guns[2].dead=true
assert(plan().finish==guns[1],'last launcher lost')
guns[2].dead=false
-- Only independent, contemporaneous allied sightings warrant a surge.
income=500
data.silos[3].GetArmy=function()return 3 end
data.silos[3].visible=true
p=plan()
assert(p.count==7 and p.stock==7,'coordinated first wave')
now=now+361
assert(plan().count==4,'temporary surge lingered')
data.allies[2]={}
assert(not plan() and WantToPauseSMD(guns[1],true)=='stock')
data.allies[2]=nil owned=false
assert(request()==67 and not plan(),'changed foreign team')
print('Passed defensive production, load limits, intel expiry and ownership')
'''
subprocess.run([os.environ['VM'], '/dev/stdin'],
               input='\n'.join((setup,conditions,engineer,cases)), text=True, check=True)
