"""Check perimeter placement, opening power and hydro storage in FA Lua."""
from pathlib import Path
import os
import subprocess
import sys

mod = Path(sys.argv[1])
source = (mod / 'hook/mods/m28-variant/lua/AI/M28Engineer.lua').read_text()
start = source.index('    local hydroRequest')
body = source[start:source.index('    ConsiderActionToAssign = function(',start)]
if not (mod/'LEAN_COPY.txt').exists():
    assert body in (mod/'lua/AI/M28Engineer.lua').read_text()

setup = """
local function refs(t) return setmetatable(t or {},{__index=function(_,k)return k end}) end
local b={NemesisAI=true,M28Team=1,refiGrossMassBaseIncome=9,mass=900,power=0.75}
local queue={}
local eco={subrefiTeamNetEnergy=100}
local area={subrefHydroLocations={{10,0,10}}}
local base={subrefQueuedBuildings=queue}
local blocked, factories, stores, now, owner, actions={}, {}, {}, 600, b, 0
local engineer={M28Active=true}
local plant={x=10,z=10,skirt=6}
local units={plant}
base.subreftoLZOrWZAlliedUnits=units
M28Map=refs({GetPlateauAndLandZoneReferenceFromPosition=function(p)return 1,1 end,
    GetLandOrWaterZoneData=function(p)return area,base end})
M28Economy=refs()
M28Team=refs({tTeamData={eco}})
M28Overseer=refs()
M28UnitInfo={refbSpecialMicroActive="micro",refCategoryEnergyStorage=3, refCategoryHydro=4,
    IsUnitValid=function(u)return u and not u.dead end,
    GetBuildingSize=function(id)return id=='tank' and 2 or 6 end}
M28Building={iLowestEnergyStorageTechAvailable=1}
M28Factory={GetBlueprintThatCanBuildOfCategory=function()if not engineer.restricted then return 'tank' end end}
M28Orders={}
M28Utilities={GetDistanceBetweenPositions=function(a,p)local x,z=a[1]-p[1],a[3]-p[3] return math.sqrt(x*x+z*z) end}
M28Conditions={IsLocationInPlayableArea=function()return true end,
    IsTargetNearActiveNukeTarget=function()return base.nuke end}
__blueprints={tank={Physics={SkirtSizeX=2,SkirtSizeZ=2}}}
categories={TECH1=2}
refActionBuildEnergyStorage=6
tiLastBuildingSizeFromActionForTeam={{[6]=2}}
function EntityCategoryFilterDown(c,list) return list end
function EntityCategoryContains(c,id)return id=='tank' end
function LandOwner()return owner end
function GetGameTimeSeconds()return now end
function GetSurfaceHeight()return 0 end
function IsBuildLocationBlockedByResources(data,r,site,keep)return base.resources end
local function key(p)return p[1]*100+p[3] end
function CanBuildAtLocation(brain,id,p)
    assert(brain==b and id=='tank')
    return not blocked[key(p)]
end
function BuildReach()return 0 end
function b:GetEconomyStored()return self.mass end
function b:GetEconomyStoredRatio()return self.power end
function b:GetUnitsAroundPoint()return factories end
function plant:GetAIBrain()return self.owner or b end
function plant:GetPosition()return {self.x,0,self.z} end
function plant:GetBlueprint()return {Physics={SkirtSizeX=self.skirt,SkirtSizeZ=self.skirt}} end
function plant:GetFractionComplete()return self.completion or 1 end
function plant:IsUnitState()return self.upgrading end
function engineer:IsUnitState()return false end
function engineer:GetAIBrain()return b end
function engineer:GetPosition()return self.pos or {10,0,1} end
function engineer:CanPathTo()return not self.trapped end
local assign
"""
cases = """
local function choose()
    local id,site=StorageSite(b,engineer,area,base,40)
    assert(not id or id=='tank')
    return site
end
local checks=0
local function reject(o,k,v)
    local prior=o[k] o[k]=v
    assert(not choose(),k) checks=checks+1
    o[k]=prior
end
reject(b,'NemesisAI',false)
reject(base,'subrefLZbSharedHumanBase',true)
reject(base,'subrefbDangerousEnemiesInThisLZ',true)
reject(base,'refiEnemyAirToGroundThreat',2)
reject(base,'nuke',true)
reject(base,'resources',true)
reject(plant,'dead',true)
reject(plant,'completion',0.99)
reject(plant,'owner',{})
reject(plant,'skirt',8)
reject(plant,'upgrading',true)
reject(engineer,'restricted',true)
reject(engineer,'trapped',true)
reject(engineer,'M28Active',false)
reject(__blueprints.tank.Physics,'SkirtSizeX',3)
owner=nil assert(not choose()) owner=b
local first=choose()
queue[1]={subrefBuildingID='tank', subrefBuildingLocation=first, subrefPrimaryBuilder=engineer}
assert(key(choose())~=key(first))
queue[1]=nil
factories={{RollOffPoint=first}}
assert(M28Utilities.GetDistanceBetweenPositions(choose(),first)>=3.5)
factories={}
for i=1,12 do
    local site=choose()
    assert(site and not blocked[key(site)])
    local x,z=math.abs(site[1]-10),math.abs(site[3]-10)
    assert((x==4 and (z==2 or z==0)) or (z==4 and (x==2 or x==0)))
    blocked[key(site)]=true
end
assert(not choose())
blocked[key(first)]=nil
assert(key(choose())==key(first))
assign=function(a,tech,bp,extra,skip,add,priority,d,s,team,pl,zone,free,busy)
    assert(a==6 and tech==1 and bp==5 and skip and not add)
    assert(hydroRequest==s and s==base and tiLastBuildingSizeFromActionForTeam[1][6]==nil)
    assert(free[1][1]==engineer and not free[1][2])
    table.insert(busy,table.remove(free[1],1))
    actions=actions+1
end
local function budget()
    local far={M28Active=true, GetAIBrain=engineer.GetAIBrain, IsUnitState=engineer.IsUnitState,
        GetPosition=function()return {100,0,100} end}
    local free,busy={{far,engineer},{},{}},{}
    FillHydro(1,area,base,1,1,1,free,busy)
    assert(free[1][1]==far and ((busy[1]==engineer and not free[1][2]) or (not busy[1] and free[1][2]==engineer)))
    assert(not hydroRequest and tiLastBuildingSizeFromActionForTeam[1][6]==2)
end
local function hold(o,k,v)
    local prior=o[k] o[k]=v base.NemesisStorageCheck=nil
    budget() assert(actions==0,k) checks=checks+1 o[k]=prior
end
now=450 budget() assert(actions==0)
now=600
hold(b,'mass',200)
hold(b,'power',0.3)
hold(b,'refbCloseToUnitCap',true)
hold(eco,'subrefbTeamIsStallingMass',true)
hold(eco,'subrefbTeamIsStallingEnergy',true)
hold(eco,'subrefiTeamNetEnergy',-1)
hold(base,'subrefbDangerousEnemiesInThisLZ',true)
hold(engineer,'micro',true)
hold(queue,1,{subrefBuildingID='tank',subrefPrimaryBuilder=engineer})
now=650 budget() budget() assert(actions==1)
now=666 budget() assert(actions==1)
now=680 budget() assert(actions==2)
print('Passed hydro policy',checks,'safety gates, twelve slots, blocked sites, queue, repair and retry')
"""
subprocess.run([os.environ['VM'], '/dev/stdin'],input=setup+body+cases,text=True,check=True)

# Use the native queue and area keys because the standalone runtime inlines them.
opening = """
M28Map.subrefLZbCoreBase='ZCore'
M28Map.subrefLZbSharedHumanBase='SHmCr'
M28Map.subrefbDangerousEnemiesInThisLZ='HasDangEnemy'
M28Map.subrefbEnemiesInThisOrAdjacentLZ='NearbyEnemies'
M28Map.subrefbLZWantsDFSupport='LZWantsDFSupport'
M28Map.refiEnemyAirToGroundThreat='EnA2GT'
M28Map.subrefbPacifistArea='PacAre'
M28Map.subreftoAllNearbyEnemyT2ArtiUnits='NrEnT2A'
M28Map.subrefQueuedBuildings='QBByBP'
M28Map.subrefBuildingID=2
M28Map.subrefBuildingLocation=3
M28Map.subrefPrimaryBuilder=5
base.ZCore=true
base.QBByBP=queue
now=90
b.NemesisPersonality='nemesisai'
M28Utilities.IsTableEmpty=function(t)return not t or not t[1] end
M28UnitInfo.refCategoryT1Power=5
M28UnitInfo.refCategoryLandFactory=10
M28UnitInfo.refCategoryAirFactory=20
M28UnitInfo.refCategoryMex=40
categories.COMMAND=6
refActionBuildPower=4
refActionBuildSecondPower=10
function EntityCategoryContains(c,id)
    return c==5 and id=='tank' or c==6 and id=='acu' or c==10 and id=='land'
end
plant.UnitId='land'
plant.skirt=8
function plant:IsPaused()return self.paused end
function b:GetUnitsAroundPoint(c)
    if c==30 then return {plant} end
    assert(c==10)
    return factories
end
function b:GetNumUnitsAroundPoint(c,o,r)
    assert(c==5 and o==engineer.pos and r==4)
    return base.nearbyPower or 0
end
function BuildReach()return engineer.reach or 6 end
__blueprints.tank.Adjacency='T1PowerGeneratorAdjacencyBuffs'
engineer.UnitId='eng'
function Rect(x1,z1,x2,z2)return {x1,z1,x2,z2} end
function M28Conditions.AreMobileLandUnitsInRect(rect)return base.occupied end
local fallback={15,0,1}
function GetBlueprintAndLocationToBuild()return 'tank',fallback end
"""

opening_cases = """
local function pick(action,by,origin,queued,neighbour,nested,override)
    local id,p=GetBlueprintAndLocationToBuild(b,engineer,action,5,24,by,origin,queued,neighbour,nil,nil,
        area,base,nested,override)
    assert(id=='tank')
    return p
end
local function ordinary()return pick(4,1)end
local first=ordinary()
assert(first~=fallback and first[3]==5 and math.abs(first[1]-10)==1)
assert(pick(10,1)~=fallback and pick(8)==fallback)
assert(pick(4,nil,first)==fallback and pick(4,nil,nil,true)==fallback)
assert(pick(4,nil,nil,false,plant)==fallback and pick(4,nil,nil,nil,nil,true)==fallback)
assert(pick(4,nil,nil,nil,nil,nil,'tank')==fallback)
now=300 assert(ordinary()==fallback) now=299
local function decline(t,k,temp)
    local old=t[k] t[k]=temp assert(ordinary()==fallback,k) t[k]=old
end
decline(b,'NemesisAI',false)
decline(b,'NemesisFallback',true)
decline(b,'NemesisPersonality','other')
decline(b,'NemesisScreenUntil',350)
decline(base,'ZCore',false)
decline(base,'NearbyEnemies',true)
decline(base,'NrEnT2A',{1})
decline(base,'SHmCr',true)
decline(base,'HasDangEnemy',true)
decline(base,'nuke',true)
decline(base,'occupied',true)
decline(base,'resources',true)
decline(plant,'owner',{})
decline(plant,'completion',0.04)
plant.completion=0.05 assert(ordinary()~=fallback) plant.completion=nil
decline(plant,'paused',true)
decline(plant,'upgrading',true)
decline(plant,'skirt',6)
decline(engineer,'M28Active',false)
decline(__blueprints.tank,'Adjacency',nil)
decline(__blueprints.tank,'Adjacency','OtherFamily')
decline(engineer,'dead',true)
decline(__blueprints.tank.Physics,'SkirtSizeX',4)
owner=nil assert(ordinary()==fallback) owner=b
queue[1]={[2]='tank',[3]=first,[5]=engineer}
assert(key(ordinary())~=key(first))
queue[1]=nil
factories={plant}
plant.RollOffPoint={10,0,7}
local other=ordinary()
assert(other==fallback or M28Utilities.GetDistanceBetweenPositions(other,plant.RollOffPoint)>=4.5)
plant.RollOffPoint=nil
engineer.pos={8,0,10}
assert(ordinary()~=fallback)
decline(base,'nearbyPower',1)
engineer.pos=nil
factories={}
decline(engineer,'reach',2)
-- Two in-range sites cost the same walk, even on a short front.
fallback[1]=11
assert(ordinary()~=fallback)
fallback[1]=15
M28Overseer.refiDistanceToNearestEnemyBase='M28ODistToNearestEnemyBase'
b.M28ODistToNearestEnemyBase=250
assert(ordinary()~=fallback)
b.M28ODistToNearestEnemyBase=nil
-- The commander can get a generic site even with adjacency requested.
engineer.UnitId='acu'
assert(pick(nil,1)~=fallback and pick(nil)~=fallback)
fallback={13,0,5}
assert(pick(nil,1)==fallback and pick(nil)==fallback)
fallback={15,0,5}
assert(pick(nil,1)~=fallback)
fallback={15,0,1}
engineer.reach=3
assert(pick(nil,1)~=fallback)
engineer.trapped=true assert(pick(nil,1)==fallback) engineer.trapped=false
engineer.reach=2 assert(pick(nil,1)==fallback)
engineer.UnitId='eng'
engineer.reach=3 assert(ordinary()~=fallback)
decline(engineer,'trapped',true)
fallback[1]=29
engineer.reach=18
function engineer:GetBlueprint()return {Economy={MaxBuildDistance=5}}end
function engineer:IsUnitState(state)return self[state] or false end
-- A native adjacency site must pass the same lane test as an alternative.
-- All four factions use this common 8x8 land-factory skirt.
factories={plant}
for _, offset in {-5,5} do
    fallback={plant.x+offset,0,plant.z}
    now=99 assert(ordinary()==fallback,'preserve first power sequence')
    now=100
    decline(engineer,'Moving',true)
    decline(engineer,'reach',3)
    local p=ordinary()
    assert(p~=fallback and math.abs(p[3]-plant.z)>=2.5,'native factory exit')
    assert(M28Utilities.GetDistanceBetweenPositions(engineer:GetPosition(),p)<6.99,'immediate build only')
    now=299
end
fallback={plant.x+5,0,plant.z+3}
assert(ordinary()==fallback,'safe native shared edge')
plant.RollOffPoint={fallback[1],0,fallback[3]}
assert(ordinary()~=fallback,'active native roll-off point')
plant.RollOffPoint=nil
plant.UnitId='air'
fallback={plant.x+5,0,plant.z}
assert(ordinary()==fallback,'air factory has no land roll-off lane')
plant.UnitId='land'
fallback={29,0,1}
-- Preserve both possible roll-off lanes, even before a rally point exists.
factories={plant}
for i=1,12 do
    local p=ordinary()
    assert(p~=fallback and math.abs(p[3]-10)>=3)
    blocked[key(p)]=true
end
assert(ordinary()==fallback)
blocked={}
factories={}
for i=1,16 do
    local p=ordinary()
    assert(p~=fallback and not blocked[key(p)])
    local x,z=math.abs(p[1]-10),math.abs(p[3]-10)
    assert((x==5 and (z==1 or z==3)) or (z==5 and (x==1 or x==3)))
    blocked[key(p)]=true
end
assert(ordinary()==fallback)
print('Passed opening power, factory edges, lanes, ownership, orders and fallback')
"""
for layout in ('lua/AI','hook/mods/m28-variant/lua/AI'):
    emitted=(mod/layout/'M28Engineer.lua').read_text()
    start=emitted.index('    local hydroRequest')
    placement=emitted[start:emitted.index('    local function StorageSite',start)]
    start=emitted.index('    local industrySite = GetBlueprintAndLocationToBuild', start)
    wrapper=emitted[start:emitted.index('    local highValue = HighValueReclaimOrder',start)]
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=setup+opening+placement+wrapper+opening_cases,
                   text=True,check=True,timeout=20)
