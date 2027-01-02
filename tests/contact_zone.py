"""Exercise the emitted contact-zone recovery in both FA Lua layouts."""
import os
from pathlib import Path
import subprocess
import sys

root = Path(sys.argv[1])
setup = r'''
local checks=0
local function check(ok,label) assert(ok,label) checks=checks+1 end
local p={0,10,0}
local known='M28UnitLastPos'
M28UnitInfo={reftLastKnownPositionByTeam=known}
M28Team={} M28Overseer={}
local eligible={[2]=true}
function import(path)
    assert(path=='/mods/nemesis-ai/lua/AI/NemesisStrategy.lua')
    return {LandOwner=function(team,teams,map,overseer)
        assert(teams==M28Team and overseer==M28Overseer)
        return eligible[team]
    end}
end
categories={LAND='land'}
function EntityCategoryContains(c,id) assert(c==categories.LAND) return id=='land' end
function LOG() error('unexpected recovery log') end
function VDist2(x,z,a,b) local dx,dz=x-a,z-b return math.sqrt(dx*dx+dz*dz) end
local terrain,land,hover=10,1,7
function GetTerrainHeight(x,z) assert(x==p[1] and z==p[3]) return terrain end
refPathingTypeHover,refPathingTypeLand='Hover','Land'
subrefPlateauLandZones,subrefMidpoint='M28PlateauLandZones','Midpoint'
iMapWaterHeight=0
local zones={[11]={[subrefMidpoint]={2,0,0}},[13]={[subrefMidpoint]={-2,0,0}},[17]={[subrefMidpoint]={1,0,0}}}
tAllPlateaus={[7]={[subrefPlateauLandZones]=zones}}
local pathable={[11]=true,[13]=true}
local pathCalls=0
NavUtils={GetLabel=function(layer,point)
    assert(point==p,'label must use queried contact position')
    if layer=='Hover' then return hover end
    assert(layer=='Land') return land
end,CanPathTo=function(layer,point,mid)
    assert(layer=='Land' and point==p,'path must start at queried contact position')
    pathCalls=pathCalls+1
    for id,data in zones do if rawequal(data[subrefMidpoint],mid) then return pathable[id] end end
    error('unknown midpoint')
end}
local nativePlateau,nativeZone=nil,nil
local nativeCalls=0
function GetPathingOverridePlateauAndLandZone(point,strict,u)
    assert(point==p and strict and u,'native lookup arguments preserved')
    nativeCalls=nativeCalls+1 return nativePlateau,nativeZone
end
'''
cases = r'''
local u={UnitId='land',[known]={[2]=p},GetPosition=function()error('hidden position read')end}
local globals={} for k,v in _G do globals[k]=v end
local function run() return GetPathingOverridePlateauAndLandZone(p,true,u) end
local function unchanged(label)
    local a,b=run() check(a==nativePlateau and b==nativeZone,label)
end
local a,b=run()
check(a==7 and b==11,'nearest reachable zone and lower ID tie break: '..tostring(a)..','..tostring(b))
pathable[11]=false a,b=run()
check(a==7 and b==13,'next reachable zone wins when nearer candidate is unreachable')
pathable={} unchanged('missing path preserves native result')
pathable={[11]=true,[13]=true}
eligible[2]=false unchanged('M28 observer excluded') eligible[2]=true
u[known][3]=p unchanged('aliased observers excluded') u[known][3]=nil
u[known][2]={0,10,0} unchanged('only the queried position identifies observer') u[known][2]=p
nativePlateau,nativeZone=19,23 local before=pathCalls
unchanged('valid native result unchanged') check(pathCalls==before,'valid native result avoids path query')
nativePlateau,nativeZone=nil,nil
u.UnitId='air' unchanged('airborne contact excluded') u.UnitId='land'
terrain=-1 unchanged('water terrain excluded') terrain=10
p[2]=-1 unchanged('water position excluded') p[2]=10
land=0 unchanged('invalid land label excluded') land=-1 unchanged('negative land label excluded') land=nil unchanged('missing land label excluded') land=1
hover=0 unchanged('invalid hover label excluded') hover=-1 unchanged('negative hover label excluded') hover=nil unchanged('missing hover label excluded') hover=7
local good=zones zones={[0]={[subrefMidpoint]={1,0,0}},[-1]={[subrefMidpoint]={2,0,0}}} tAllPlateaus[7][subrefPlateauLandZones]=zones
pathable={[0]=true,[-1]=true} unchanged('nonpositive zone keys excluded')
tAllPlateaus[7][subrefPlateauLandZones]=good zones=good
for k,v in _G do check(globals[k]==v,'global write: '..tostring(k)) end
for k,v in globals do check(_G[k]==v,'global removed: '..tostring(k)) end
check(tAllPlateaus[7][subrefPlateauLandZones]==good and good[11][subrefMidpoint][1]==2 and good[13][subrefMidpoint][1]==-2 and good[17][subrefMidpoint][1]==1,'shared path grid unchanged')
print('PASS contact-zone recovery',checks,'checks; native calls',nativeCalls)
'''
marker = '-- The pathing override can be recorded'
for layout in ('hook/mods/m28-variant/lua/AI', 'lua/AI'):
    source = (root / layout / 'M28Map.lua').read_text()
    start = source.index(marker)
    # The top-level do block ends at the first unindented end after the marker.
    end = source.index('\nend', start) + len('\nend')
    print('Contact zone:', layout, flush=True)
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=setup + source[start:end] + '\n' + cases,
                   text=True, check=True, timeout=20)

# Exercise the exact-origin mex repair separately from the strategic wrappers.
mex_setup = r'''
local checks=0
local function check(ok,label) assert(ok,label) checks=checks+1 end
local home={0,0,0}
local first={4,0,0}
local far={18,0,0}
local zone={MexAvailLoc={first,far}}
local brain={NemesisAI=true}
local unit={UnitId='acu',GetPosition=function()return home end,GetAIBrain=function()return brain end}
local blocked={}
function unit:CanPathTo(p)return not blocked[p] end
refActionBuildMex=1 refActionBuildHydro=2 refActionBuildMassStorage=3 refActionBuildShield=29
M28UnitInfo={refCategoryMex='mex'}
M28Utilities={GetDistanceBetweenPositions=function(a,b)return math.abs(a[1]-b[1]) end,
 DoesCategoryContainCategory=function(a,b,all)return b=='uef' or b=='aeon' or b=='cybran' or b=='sera' end}
local valid=false
M28Map={subrefMexUnbuiltLocations='MexAvailLoc',subrefPlateauLandZones='M28PlateauLandZones',subrefPondWaterZones='PondWZ',
 tAllPlateaus={[7]={M28PlateauLandZones={[11]=zone}}},tiPondByWaterZone={},tPondDetails={},
 GetPlateauAndLandZoneReferenceFromPosition=function(p)
  if p~=home or valid then return 7,11 end
 end,GetWaterZoneFromPosition=function()return nil end}
local calls=0
local result
function GetBlueprintAndLocationToBuild(b,u,a,c,r,adj,origin)
 calls=calls+1 return 'mex',result or origin or home
end
'''
mex_cases = r'''
local function run(category,origin,task)
 return GetBlueprintAndLocationToBuild(brain,unit,task,category,10,nil,origin,nil,nil,nil,nil,zone)
end
for _,faction in {'uef','aeon','cybran','sera'} do
 local id,p=run(faction) check(id=='mex' and p==first,'all-faction mex recovery: '..faction)
end
valid=true local before=calls local _,p=run('aeon')
check(p==home and calls==before+1,'valid origin preserved') valid=false
brain.NemesisAI=false _,p=run('aeon') check(p==home,'M28 preserved') brain.NemesisAI=true
_,p=run('power') check(p==home,'non-mex preserved')
_,p=run('aeon',far) check(p==far,'explicit origin preserved')
blocked[first]=true before=calls _,p=run('aeon')
check(p==nil and calls==before,'unreachable marker declined') blocked[first]=nil
result=far _,p=run('aeon') check(p==nil,'final site respects original radius')
result=first blocked[first]=true _,p=run('aeon') check(p==nil,'blocked resource declined') blocked[first]=nil
result=nil zone.MexAvailLoc={} _,p=run('aeon') check(p==nil,'no resources declined') zone.MexAvailLoc={first}
M28Map.tAllPlateaus={} _,p=run('aeon') check(p==nil,'absent land region declined')
M28Map.tAllPlateaus={[7]={}} _,p=run('aeon') check(p==nil,'absent land cell chain declined')
M28Map.GetPlateauAndLandZoneReferenceFromPosition=function()return nil,nil end
M28Map.GetWaterZoneFromPosition=function()return 5 end
M28Map.tiPondByWaterZone={[5]=2}
_,p=run('aeon') check(p==nil,'absent pond declined')
M28Map.tPondDetails={[2]={}} _,p=run('aeon') check(p==nil,'absent water cell chain declined')
M28Map.tPondDetails={[2]={PondWZ={[5]=zone}}} _,p=run('aeon') check(p==home,'valid water origin preserved')
print('PASS exact mex origin',checks,'checks')
'''
for layout in ('hook/mods/m28-variant/lua/AI', 'lua/AI'):
    source = (root / layout / 'M28Engineer.lua').read_text()
    start = source.index('    local function resourceZone(position)')
    end = source.index('    -- Keep ordinary production behind the pass.', start)
    body = source[start:end]
    print('Mex origin:', layout, flush=True)
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=mex_setup+body+mex_cases,
                   text=True, check=True, timeout=20)
