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

# Test both the mixed hook and standalone (which inlines action and map keys).
opening = """
M28Map.subrefLZbSharedHumanBase='SHmCr'
M28Map.subrefbDangerousEnemiesInThisLZ='HasDangEnemy'
M28Map.subrefbPacifistArea='PacAre'
M28Map.subrefQueuedBuildings='QBByBP'
M28Map.subrefBuildingID=2
M28Map.subrefBuildingLocation=3
M28Map.subrefPrimaryBuilder=5
base.QBByBP=queue
now=90
b.NemesisPersonality='nemesisai'
M28UnitInfo.refCategoryT1Power=5
M28UnitInfo.refCategoryT2Power=6
M28UnitInfo.refCategoryLandFactory=10
M28UnitInfo.refCategoryAirFactory=20
M28UnitInfo.refCategoryMex=40
M28UnitInfo.refCategoryMassFab=50
categories={TECH1=2,COMMAND=8,STRUCTURE=1,SILO=1,SHIELD=1,ARTILLERY=1,TECH2=1,RADAR=1,OPTICS=1}
refActionBuildPower=4
refActionBuildSecondPower=10
refActionBuildThirdPower=20
refActionBuildSecondLandFactory=9
refActionBuildTML=12
function EntityCategoryContains(c,id)
    return c==11 and (id=='tank' or id=='two') or c==8 and id=='acu' or c==10 and id=='land'
        or c==30 and (id=='land' or id=='air') or c==40 and id=='mex'
        or c==categories.RADAR*categories.TECH1 and id=='radar'
        or c==M28UnitInfo.refCategoryLandFactory*categories.TECH1 and id=='land'
end
plant.UnitId='land'
plant.skirt=8
function b:GetUnitsAroundPoint()return units end
function b:GetEconomyStored()return self.energy or 500 end
function b:GetEconomyTrend()return self.trend or 1 end
function b:CanBuildStructureAt(id,p)return not blocked[key(p)] end
function M28Map.GetPlayerStartPosition()return {10,0,1} end
function BuildReach()return engineer.reach or 6 end
function CanBuildAtLocation(brain,id,p)return not base.blacklist end
function Benefits(family,id)
    if family=='storage' then return 0.1 end
    if family and (id=='land' or id=='air' or id=='mex' or id=='radar') then return 0.2 end
    return 0
end
__blueprints.tank.Adjacency='T1PowerGeneratorAdjacencyBuffs'
__blueprints.two={Adjacency='T2PowerGeneratorAdjacencyBuffs',Physics={SkirtSizeX=6,SkirtSizeZ=6}}
engineer.UnitId='eng'
function Rect(x1,z1,x2,z2)return {x1,z1,x2,z2} end
function M28Conditions.AreMobileLandUnitsInRect(rect)return base.occupied end
local id,fallback='tank',{15,0,1}
function GetBlueprintAndLocationToBuild()return id,fallback end
"""

opening_cases = """
local function pick(action,origin,queued,neighbour,nested,override)
    local bp,p=GetBlueprintAndLocationToBuild(b,engineer,action,5,24,nil,origin,queued,neighbour,nil,nil,
        area,base,nested,override)
    assert((bp==id and p) or (not bp and not p))
    return p
end
local function ordinary()return pick(4)end
local first=ordinary()
assert(first and first~=fallback and first[3]==5 and math.abs(first[1]-10)==1)
assert(pick(10)~=fallback and pick(20)~=fallback and pick(8)==fallback)
assert(pick(4,first)==fallback and pick(4,nil,true)==fallback and pick(4,nil,nil,plant)==fallback)
assert(pick(4,nil,nil,nil,true)==fallback and pick(4,nil,nil,nil,nil,'tank')==fallback)
for _,t in {99,100,299,300,500,600,1200} do now=t assert(ordinary()~=fallback) end
local function check(t,k,temp,want)
    local old=t[k] t[k]=temp assert(ordinary()==want,k) t[k]=old
end
check(b,'NemesisAI',false,fallback)
check(b,'Human',true,fallback)
check(b,'NemesisFallback',true,fallback)
check(b,'NemesisPersonality','other',fallback)
check(engineer,'M28Active',false,fallback)
check(engineer,'dead',true,fallback)
check(__blueprints.tank,'Adjacency',nil,fallback)
check(__blueprints.tank,'Adjacency','OtherFamily',fallback)
check(__blueprints.tank.Physics,'SkirtSizeX',4,fallback)
owner=nil assert(ordinary()==fallback) owner=b
id='three' assert(ordinary()==fallback) id='tank'
check(area,'PacAre',true)
check(base,'SHmCr',true)
check(base,'HasDangEnemy',true)
check(base,'nuke',true)
check(base,'occupied',true)
check(base,'resources',true)
check(base,'blacklist',true)
check(plant,'owner',{})
check(plant,'completion',0.95)
check(plant,'upgrading',true)
check(plant,'UnitId','generator')
check(plant,'skirt',7)
queue[1]={[2]='tank',[3]=first,[5]=engineer}
assert(key(ordinary())~=key(first))
queue[1]=nil
plant.RollOffPoint={10,0,7}
local other=ordinary()
assert(other and M28Utilities.GetDistanceBetweenPositions(other,plant.RollOffPoint)>=4.5)
plant.RollOffPoint=nil
engineer.UnitId='acu'
assert(pick(nil) and pick(nil)~=fallback)
engineer.pos={10,0,-20}
assert(pick(nil) and pick(nil)~=fallback,'beyond native commander radius')
check(engineer,'trapped',true)
engineer.pos={10,0,-90}
assert(not ordinary(),'leave a distant expansion worker in its own area')
engineer.pos=nil
engineer.UnitId='eng'
local function perimeter(kind,count)
    plant.UnitId=kind
    for i=1,count do
        local p=ordinary()
        assert(p and p~=fallback and not blocked[key(p)])
        local x,z=math.abs(p[1]-10),math.abs(p[3]-10)
        assert((x==5 and (z==1 or z==3)) or (z==5 and (x==1 or x==3)))
        assert(kind~='land' or z>=3)
        blocked[key(p)]=true
    end
    assert(not ordinary(),'all eligible faces filled')
    blocked={}
end
perimeter('land',12)
perimeter('air',16)
plant.UnitId='land'
id='two'
local p=ordinary()
assert(p and p~=fallback and p[3]==3,'6x6 generator on 8x8 factory')
blocked[key({9,0,3})]=true
blocked[key({11,0,3})]=true
assert(ordinary()[1]==10 and ordinary()[3]==3,'use the centre if both outer offsets are blocked')
blocked={}
check(plant,'UnitId','radar')
plant.upgrading=true
assert(ordinary(),'factory keeps its skirt during upgrades')
plant.upgrading=false
queue[1]={[2]='two',[3]=p,[5]=engineer}
local next=ordinary()
assert(next and math.abs(next[3]-p[3])>=6,'reserve the full T2 skirt')
queue[1]=nil
plant.skirt=2 plant.UnitId='mex'
assert(not ordinary(),'reserve mex caps from large generators')
id='tank' assert(ordinary()~=fallback and ordinary())
local spare=setmetatable({x=24,z=10},{__index=plant})
spare.AdjacentUnits={}
units={plant,spare}
assert(ordinary()[1]==10,'nearby extractor first')
plant.AdjacentUnits={{},{}}
assert(ordinary()[1]>=22,'leave room for mass storage')
plant.AdjacentUnits=nil units={plant}
plant.UnitId='storage'
function plant:GetBlueprint()return {Physics={SkirtSizeX=2,SkirtSizeZ=2},Adjacency='storage'} end
plant.ConsumptionActive=true assert(ordinary())
plant.ConsumptionActive=false assert(not ordinary())
b.energy=0 assert(not ordinary())
b.trend=-1 assert(ordinary()==fallback,'emergency power when the base has no viable anchor')
fallback={200,0,200} assert(not ordinary(),'no remote emergency order')
print('Passed T1/T2 power edges, recipient bonuses, ownership, lanes, reservations and T3 isolation')
"""
for layout in ('lua/AI','hook/mods/m28-variant/lua/AI'):
    emitted=(mod/layout/'M28Engineer.lua').read_text()
    start=emitted.index('    local function ClearPowerPad')
    placement=emitted[start:emitted.index('    local function NeighbourTypes',start)]
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=setup+opening+placement+opening_cases,
                   text=True,check=True,timeout=20)
