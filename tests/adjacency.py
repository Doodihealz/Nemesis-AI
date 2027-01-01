"""Exercise the actual adjacency hooks in a small FA Lua fixture."""
from pathlib import Path
import os
import subprocess
import sys

mod = Path(sys.argv[1])
src = (mod/'hook/mods/m28-variant/lua/AI/M28Engineer.lua').read_text()
start = src.index('    local function Benefits(family, id)')
end = src.index('\nend\n',src.index('    GetPotentialAdjacencyLocations = function(',start))
body = src[start:end]
if not (mod/'LEAN_COPY.txt').exists():
    assert body in (mod/'lua/AI/M28Engineer.lua').read_text()

setup = r"""
local function number(t,k)
    local n = math.pow(2,t.count)
    t.count=t.count+1
    t[k]=n
    return n
end
categories=setmetatable({count=0},{__index=number})
local units={}
function EntityCategoryContains(mask,id)
    for _, bit in units[id] or {} do
        if math.mod(math.floor(mask/bit),2)==1 then return true end
    end
    return false
end
local c=categories
local factory = c.FACTORY
local power, mex, gun, mass, air, active = c.GENERATOR,c.MEX,c.ARTILLERY,c.MASSFABRICATION,c.AIR,true
units.factory={factory,c.SIZE16} units.pgen={power,c.SIZE12} units.mex={mex,c.SIZE4}
units.hydro={c.HYDROCARBON,c.SIZE12} units.radar={c.RADAR,c.SIZE4}
units.silo={c.SILO,c.SIZE12} units.gun={gun,c.SIZE4} units.turret={c.SIZE4}
units.shield={c.SHIELD,c.SIZE12} units.tank={c.SIZE4}
units.fabricator={mass,c.SIZE4} units.air={air,factory,c.SIZE16}
M28UnitInfo={refCategoryT1Mex=mex,refCategoryMex=mex,refCategoryLandFactory=factory,
 refCategoryAirFactory=air,refCategoryHydro=c.HYDROCARBON,refCategoryPower=power,
 refCategoryMassFab=mass,refCategoryEnergyStorage=c.ENERGYSTORAGE,refCategoryFixedT3Arti=gun,
 IsUnitValid=function(u)return u and not u.dead end,GetBuildingSize=function()return 2 end}
M28Orders={bDontConsiderCombinedArmy=true}
refActionBuildSecondLandFactory=4 refActionBuildTML=5 refActionBuildEnergyStorage=6
M28UnitInfo.refCategoryT3Power=power M28UnitInfo.refCategoryT2Power=c.T2POWER
local function bp(family,eco,weapons) return {Adjacency=family, Economy=eco or {}, Weapon=weapons} end
__blueprints={
 factory=bp(nil,{BuildableCategory={true}}),silo=bp(),gun=bp(nil,nil,{{EnergyRequired=100}}),
 turret=bp(nil,nil,{{}}),radar=bp(nil,{MaintenanceConsumptionPerSecondEnergy=20}),
 shield=bp(nil,{MaintenanceConsumptionPerSecondEnergy=120}),tank=bp('Storage'),
 pgen=bp('Power',{ProductionPerSecondEnergy=500}),hydro=bp('Hydro',{ProductionPerSecondEnergy=100}),
 mex=bp('Mex',{ProductionPerSecondMass=6}),fabricator=bp('Fab',{ProductionPerSecondMass=1}),
 air=bp(nil,{BuildableCategory={true}})
}
Buffs={}
local list={}
local function add(family,key,size,weight)
 local name=family..key..'Size'..size
 Buffs[name]={Affects={[key]={Add=weight}}}
 list[family]=list[family] or {}
 table.insert(list[family],name)
end
for _, family in {'Hydro','Power'} do
 for _, n in {4,12,16} do
  add(family,'EnergyActive',n,-.125)
  add(family,'EnergyMaintenance',n,-.125)
  add(family,'EnergyWeapon',n,-.05)
  add(family,'RateOfFire',n,-.0625)
 end
end
add('Mex','MassActive',16,-.1)
add('Fab','MassActive',16,-.0125)
add('Storage','EnergyProduction',12,.083334)
add('Cap','MassProduction',4,.125)
local imports=0
local function import(s)assert(s=='/lua/sim/adjacencybuffs.lua') imports=imports+1 return list end
local cache={}
local families
local function distance(p,q)local x,z=p[1]-q[1],p[3]-q[3] return math.sqrt(x*x+z*z) end
local brain={NemesisAI=true,M28Team=1}
local now=900
function GetGameTimeSeconds()return now end
local owner=brain
local function LandOwner()return owner end
local ref={__index=function(t,k)return k end}
local a,s={},{subrefLZbCoreBase=true}
local zoneQueries=0
M28Map=setmetatable({GetLandOrWaterZoneData=function(p)zoneQueries=zoneQueries+1 return a,s end},ref)
M28Utilities={GetDistanceBetweenPositions=distance,IsTableEmpty=function(t)return not t end}
M28Conditions={IsTargetNearActiveNukeTarget=function()return s.nuke end}
local function IsBuildLocationBlockedByResources()return s.block end
local function make(id,x)
 local o={UnitId=id,ConsumptionActive=true,site={x,0,2}}
 function o:GetAIBrain()return self.owner or brain end
 function o:GetFractionComplete()return self.done or 1 end
 function o:IsUnitState()return self.upgrading end
 function o:IsPaused()return self.paused end
 function o:GetPosition()return {x,0,1} end
 function o:GetBlueprint()return __blueprints[id] end
 function o:GetWeaponByLabel()return {AdjRoFMod=self.reload or 1} end
 return o
end
local pg,g,fac,m=make('pgen',4),make('gun',6),make('factory',3),make('mex',2)
local neighbours={fac,g}
function brain:GetUnitsAroundPoint(cat,pos,range,team)
 if cat==factory then return {fac} end
 return neighbours
end
local fallback={0,0,0}
function GetPotentialAdjacencyLocations(b,id,pos,radius,cat,explicit,first)
 if cat then return {fallback} end
 if explicit.blocked then return {} end
 return explicit.sites or {explicit.site}
end
function GetBlueprintAndLocationToBuild(b,u,action,category,radius,adjacent) return adjacent end
"""
cases = r"""
local function near(a,b) assert(math.abs(a-b)<0.00001,tostring(a)..' v '..b) end
near(Benefits('Power','factory'),.1875)
near(Benefits('Hydro','air'),.1875)
near(Benefits('Mex','factory'),.3)
near(Benefits('Fab','factory'),.0375)
near(Benefits('Power','silo'),.1875)
near(Benefits('Power','gun'),.55)
near(Benefits('Power','turret'),0)
near(Benefits('Storage','pgen'),.083334)
near(Benefits('Storage','hydro'),.0166668)
near(Benefits('Cap','mex'),.125)
near(Benefits('Power','radar'),.025)
near(Benefits('Power','shield'),.15)
near(Benefits('Unknown','factory'),0)
near(Benefits('Cap','silo'),0)
assert(imports==1)
local function pick(id,explicit,first)
 return GetPotentialAdjacencyLocations(brain,id or 'pgen',{1,0,1},32,32,explicit,first)[1]
end
assert(pick()==g.site)
-- Beyond-bound anchor sites must not trigger land-zone lookups.
zoneQueries=0
assert(pick()==g.site)
local nearbyQueries=zoneQueries
g.sites={{1000,0,1000},g.site}
zoneQueries=0
assert(pick()==g.site and zoneQueries==nearbyQueries)
g.sites=nil
g.blocked=true assert(pick()==fac.site) g.blocked=false
local checks=0
local function gate(t,k,v,expected)
 local saved=t[k] t[k]=v assert(pick()==expected,k) t[k]=saved checks=checks+1
end
gate(g,'reload',.6,fac.site)
gate(g,'paused',true,fac.site)
gate(g,'done',.8,fac.site)
gate(g,'upgrading',true,fac.site)
gate(g,'dead',true,fac.site)
gate(g,'owner',{},fac.site)
gate(brain,'NemesisAI',false,fallback)
gate(brain,'Human',true,fallback)
gate(brain,'NemesisFallback',true,fallback)
gate(brain,'NemesisSeaUntil',1,fallback)
gate(s,'subrefLZbSharedHumanBase',true,fallback)
gate(s,'subrefLZbCoreBase',false,fallback)
gate(s,'subrefbDangerousEnemiesInThisLZ',true,fallback)
gate(s,'subrefbEnemiesInThisOrAdjacentLZ',true,fallback)
gate(s,'subreftoAllNearbyEnemyT2ArtiUnits',{1},fallback)
gate(s,'refiEnemyAirToGroundThreat',2,fallback)
gate(a,'subrefbPacifistArea',true,fallback)
gate(brain,'NemesisScreenUntil',1100,fallback)
gate(s,'nuke',true,fallback)
gate(s,'block',true,fallback)
gate(fac,'RollOffPoint',{4.5,0,2},fallback)
owner=nil assert(pick()==fallback) owner=brain
now=30 assert(pick()==fallback) now=900
assert(pick('pgen',g)==fallback and pick('pgen',nil,true)==fallback)
neighbours={pg,m}
assert(pick('factory')==m.site)
m.ConsumptionActive=false assert(pick('factory')==pg.site)
local function newcategory(action,adj,origin,explicit,nested)
 return GetBlueprintAndLocationToBuild(brain,{},action,1,22,adj,origin,nil,explicit,nil,nil,a,s,nested)
end
assert(newcategory(4) and newcategory(5) and newcategory(6))
assert(newcategory(4,85)==85 and not newcategory(7))
assert(not newcategory(4,nil,{1,0,1}) and not newcategory(4,nil,nil,m) and not newcategory(4,nil,nil,nil,true))
local pair={{4,0,0},{0,0,4}}
local anchor={GetBlueprint=function()return {Physics={SkirtSizeX=2,SkirtSizeZ=2}}end,GetPosition=function()return {0,0,6} end}
local origin={0,0,0}
local dist=distance
assert(SharedFace(pair,origin,1,anchor,dist)[1]==pair[2])
assert(SharedFace(pair,{2,0,0},1,anchor,dist)==pair)
anchor.GetPosition=function()return {2,0,6}end
assert(SharedFace(pair,origin,1,anchor,dist)==pair)
print('Passed adjacency weights, rankings and gates',checks)
"""
subprocess.run([os.environ['VM'],'/dev/stdin'], input=setup+body+cases, text=True,check=True)
