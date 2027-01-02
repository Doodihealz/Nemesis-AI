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
