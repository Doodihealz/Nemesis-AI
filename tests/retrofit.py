"""Exercise the emitted Nemesis gun retrofit with the FA Lua VM.

Usage: VM=/path/to/FA-lua python retrofit.py /path/to/nemesis-ai [another-copy ...]
"""
from pathlib import Path
import os
import subprocess
import sys

if len(sys.argv) < 2:
    raise SystemExit(__doc__)
setup = r'''
local function refs(t) return setmetatable(t or {},{__index=function(_,k)return k end}) end
local b={NemesisAI=true,M28Team=1,refiGrossMassBaseIncome=9,mass=900,power=.75}
local eco={subrefiTeamNetEnergy=100}
local area={}
local state={subrefLZbCoreBase=true,subrefQueuedBuildings={}}
local owner,now=b,1000
local blocked, factories = {},{}
local engineer={M28Active=true,UnitId='engineer'}
local gun={x=10,z=10,skirt=8,UnitId='t3',weapon={AdjRoFMod=1}}
state.subreftoLZOrWZAlliedUnits={gun}
M28Map=refs({GetPlateauAndLandZoneReferenceFromPosition=function(p)return 1,1 end,
 GetLandOrWaterZoneData=function(p)return area,state end})
M28Economy=refs() M28Team=refs({tTeamData={eco}}) M28Overseer=refs({bUnitRestrictionsArePresent=false})
M28UnitInfo={refbSpecialMicroActive='micro',refCategoryEnergyStorage=4,refCategoryHydro=8,
 refCategoryT1Power=16,refCategoryPower=16,refCategoryFixedT3Arti=32,refCategoryFixedT2Arti=64,
 refCategoryLandFactory=128,IsUnitValid=function(u)return u and not u.dead end,
 GetBuildingSize=function(id)return 2 end}
M28Building=refs({iLowestEnergyStorageTechAvailable=1})
M28Factory={GetBlueprintThatCanBuildOfCategory=function(brain,cat,u)
 assert(cat==16) if not u.restricted then return 'cell' end end}
M28Orders={} M28Utilities={IsTableEmpty=function(t)return t==nil end,GetDistanceBetweenPositions=function(a,p)
 local x,z=a[1]-p[1],a[3]-p[3] return math.sqrt(x*x+z*z) end}
M28Conditions={IsLocationInPlayableArea=function()return not state.outside end,
 IsTargetNearActiveNukeTarget=function()return state.nuke end}
__blueprints={cell={Physics={SkirtSizeX=2,SkirtSizeZ=2}}}
categories={TECH1=2} refActionBuildPower=5 refActionBuildEnergyStorage=6
local sizes={[5]=7,[6]=2} tiLastBuildingSizeFromActionForTeam={sizes}
function EntityCategoryContains(c,id) return c==16 and id=='cell' end
function EntityCategoryFilterDown(c,list)
 local r={} for _,u in list do if u.UnitId=='t3' or u.UnitId=='t2' then table.insert(r,u) end end return r end
function LandOwner()return owner end function GetGameTimeSeconds()return now end
function GetSurfaceHeight()return 0 end
function IsBuildLocationBlockedByResources()return state.resources end
local function key(p)return p[1]*100+p[3] end
function CanBuildAtLocation(brain,id,p) return not blocked[key(p)] end
function BuildReach()return 0 end
function b:GetEconomyStored()return self.mass end function b:GetEconomyStoredRatio()return self.power end
function b:GetUnitsAroundPoint()return factories end
function gun:GetAIBrain()return self.owner or b end function gun:GetPosition()return {self.x,0,self.z} end
function gun:GetBlueprint()return {Physics={SkirtSizeX=self.skirt,SkirtSizeZ=self.skirt}} end
function gun:GetFractionComplete()return self.completion or 1 end
function gun:IsUnitState()return self.upgrading end function gun:IsPaused()return self.paused end
function gun:GetWeaponByLabel(label)assert(label=='MainGun') return self.weapon end
function engineer:IsUnitState()return self.attached end function engineer:GetAIBrain()return b end
function engineer:GetPosition()return {10,0,1} end function engineer:CanPathTo()return not self.trapped end
local assign
'''
cases = r'''
local checks=0
local function choose()return PerimeterSite(b,engineer,area,state,48,gun) end
local function reject(o,k,v)
 local previous=o[k] o[k]=v assert(not choose(),k) o[k]=previous checks=checks+1
end
reject(b,'NemesisAI',false) reject(b,'NemesisFallback',true)
reject(state,'subrefLZbSharedHumanBase',true) reject(state,'subrefbDangerousEnemiesInThisLZ',true)
reject(state,'subrefbLZWantsDFSupport',true) reject(state,'refiEnemyAirToGroundThreat',1)
reject(state,'resources',true) reject(state,'nuke',true) reject(state,'outside',true)
reject(gun,'dead',true) reject(gun,'completion',.9) reject(gun,'owner',{})
reject(gun,'upgrading',true) reject(gun,'skirt',6) reject(engineer,'restricted',true)
reject(engineer,'trapped',true) reject(engineer,'M28Active',false)
reject(__blueprints.cell.Physics,'SkirtSizeX',3)
owner=nil assert(not choose()) owner=b
local id,first=choose() assert(id=='cell' and first)
local function valid(p,size)
 local x,z=math.abs(p[1]-10),math.abs(p[3]-10) local e=size/2+1
 return (x==e and z<=e-2) or (z==e and x<=e-2)
end
for i=1,16 do
 local bp,p=choose() assert(bp=='cell' and p and valid(p,8))
 assert(math.mod(p[1],2)==1 and math.mod(p[3],2)==1)
 blocked[key(p)]=true
end
assert(not choose()) blocked={}
gun.reftArtiTemplateRefs=true
for i=1,4 do local _,p=choose() assert(p and p[3]==5) blocked[key(p)]=true end
assert(not choose()) blocked={} gun.reftArtiTemplateRefs=nil
gun.skirt=2 gun.UnitId='t2'
for i=1,4 do local _,p=choose() assert(p and valid(p,2)) blocked[key(p)]=true end
assert(not choose()) blocked={} gun.skirt=8 gun.UnitId='t3'
state.subrefQueuedBuildings[1]={subrefBuildingID='cell',subrefBuildingLocation=first,subrefPrimaryBuilder=engineer}
local _,next=choose() assert(key(next)~=key(first)) state.subrefQueuedBuildings[1]=nil
factories={{RollOffPoint=first}} local _,next2=choose()
assert(M28Utilities.GetDistanceBetweenPositions(next2,first)>=3.5) factories={}
local actions, move, issued = 0, false, nil
function GetLocationToMoveForConstruction(w,p,id)
 assert(w==engineer and valid(p,8) and id=='cell')
 if move then return {2,0,2} end
end
function M28Orders.IssueTrackedBuild(w,p,id,append,tag)
 assert(not move and w==engineer and id=='cell' and not append and tag=='NemArti')
 issued=p
end
function M28Orders.IssueTrackedMoveAndBuild(w,p,id,to,r,append,tag)
 assert(move and w==engineer and id=='cell' and not append and to[1]==2 and r==1 and tag=='NemArti')
 issued=p
end
function TrackEngineerAction(w,a,primary,priority)
 assert(w==engineer and a==5 and primary and priority==1 and issued)
 actions=actions+1
end
local function supply()
 local free,busy={{engineer},{},{}},{}
 SupplyBattery(1,area,state,1,1,1,free,busy)
 assert(sizes[5]==7 and hydroRequest==nil)
 assert((busy[1]==engineer and not free[1][1]) or (not busy[1] and free[1][1]==engineer))
 return busy[1]
end
local function hold(o,k,v)
 local prior=o[k] o[k]=v state.NemesisPowerCheck=nil b.NemesisBatteryAfter=nil
 local before=actions assert(not supply() and actions==before,k) o[k]=prior checks=checks+1
end
now=899 assert(not supply()) now=1000
hold(state,'subrefLZbCoreBase',false) hold(state,'subrefbEnemiesInThisOrAdjacentLZ',true)
hold(state,'refiEnemyAirToGroundThreat',1) hold(M28Overseer,'bUnitRestrictionsArePresent',true)
hold(b,'refbCloseToUnitCap',true) hold(b,'refiGrossMassBaseIncome',4)
hold(b,'mass',899) hold(b,'power',.64) hold(eco,'subrefbTeamIsStallingMass',true)
hold(eco,'subrefbTeamIsStallingEnergy',true) hold(eco,'subrefiTeamNetEnergy',0)
hold(gun,'paused',true) hold(gun.weapon,'AdjRoFMod',.8)
hold(engineer,'micro',true) hold(engineer,'attached',true)
hold(state.subrefQueuedBuildings,1,{subrefBuildingID='cell',subrefPrimaryBuilder=engineer})
state.NemesisPowerCheck=nil b.NemesisBatteryAfter=nil move=true
now=now+12 assert(supply() and actions==1)
move=false state.NemesisPowerCheck=nil now=now+11 assert(not supply() and actions==1)
now=now+1 state.NemesisPowerCheck=nil assert(supply() and actions==2)
-- A previously blocked site is reconsidered once the probe cooldown expires.
blocked={} for i=1,16 do local _,p=choose() blocked[key(p)]=true end
state.NemesisPowerCheck=nil b.NemesisBatteryAfter=nil now=now+12 assert(not supply())
blocked[key(first)]=nil now=now+11 assert(not supply()) now=now+1 assert(supply())
print('Passed gun retrofit:',checks,'gates, T3/T2 slots, reservations, tracked orders, accounting and retry')
'''
for name in sys.argv[1:]:
    mod = Path(name)
    source = (mod / 'hook/mods/m28-variant/lua/AI/M28Engineer.lua').read_text()
    start = source.index('    local hydroRequest')
    body = source[start:source.index('    ConsiderActionToAssign = function(', start)]
    # Direct tracked orders do not change temporary power action state.
    print(f'Testing {mod}', flush=True)
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=setup+body+cases,
                   text=True, check=True)
