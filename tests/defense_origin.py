"""Check emergency point-defense search origins using both emitted policies."""
from pathlib import Path
import os
import subprocess
import sys

root = Path(sys.argv[1])
setup = """
local allowed=true
local function import()
    return {LandOwner=function(team) if allowed and team==3 then return {} end end}
end
local function at(x) return {x,0,0} end
local original,mid,enemy=at(72),at(0),at(180)
local state={NrEnLRT=0}
local cell={Subteam={[3]=state}}
local M28Team,M28Overseer={},{}
local route,calls,connected={at(160),at(105),at(70),mid},0,true
local layer,wet,blocked=5,false,false
local nav={}
function nav.DetailedPathTo(kind,start,goal)
    assert(kind=='Land' and start==enemy and goal==mid)
    calls=calls+1
    return route
end
function nav.CanPathTo(kind,start,goal)
    assert(kind=='Land' and start==mid)
    return connected and not (blocked and goal[1]>65)
end
local M28Utilities={NavUtils=nav}
function M28Utilities.GetDistanceBetweenPositions(a,b)return math.abs(a[1]-b[1]) end
function M28Utilities.IsTableEmpty(t)return not t or next(t)==nil end
local M28Map={refPathingTypeLand='Land',subrefLZTeamData='Subteam',
    subrefiNearbyEnemyLongRangeDFThreat='NrEnLRT',subreftoAllNearbyEnemyT2ArtiUnits='NrEnT2A'}
function M28Map.GetPlateauAndLandZoneReferenceFromPosition(point)
    if point[1]>70 then return 5,4 end
    return layer,2
end
local function GetTerrainHeight(x,z)return 0 end
local function GetSurfaceHeight(x,z)if wet and x>65 then return 1 end return 0 end
local function GetStartSearchPositionForEmergencyPD(e,m,p,z,c,s,tech)
    assert(e==enemy and m==mid and c==cell and s==state and p==5 and z==2)
    return original
end
"""
checks = """
local function run(tier)
    return GetStartSearchPositionForEmergencyPD(enemy,mid,5,2,cell,state,tier or 2)
end
assert(run()[1]==70 and calls==1,'use the correct side of the boundary')
assert(table.getn(route)==4 and route[1][1]==160 and route[4]==mid,'leave navigation data intact')
wet=true assert(run()[1]<=65,'skip water') wet=false
blocked=true assert(run()[1]<=65,'skip unreachable positions') blocked=false
layer=6 assert(run()==original,'same zone number on a different plateau') layer=5
route={at(160),at(105),at(70)}
assert(run()[1]==70,'path without an explicit destination')
route=nil
assert(run()[1]<=70,'connected map with no detailed nodes')
connected=false assert(run()==original,'no crossing disconnected terrain') connected=true
local before=calls
state.NrEnLRT=1 assert(run()==original) state.NrEnLRT=0
state.NrEnT2A={{}} assert(run()==original) state.NrEnT2A=nil
allowed=false assert(run()==original) allowed=true
cell.Subteam={[3]={}} assert(run()==original) cell.Subteam={[3]=state}
enemy=at(69) assert(run()==original)
enemy=at(44) assert(run(1)==original)
enemy=at(180) original=at(60) assert(run()==original)
assert(calls==before,'skip valid, protected, close and foreign assignments')
original=at(72) enemy=at(45)
assert(run(1)[1]<=15,'T1 threshold')
enemy=at(70) assert(run(2)[1]<=28,'T2 threshold')
"""
for folder in ('lua/AI', 'hook/mods/m28-variant/lua/AI'):
    code = (root/folder/'M28Engineer.lua').read_text()
    start = code.index('-- A coarse path endpoint can be in the defended zone')
    policy = code[start:code.index('\nend\n', start)+5]
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=setup+policy+checks,
                   text=True, check=True, timeout=15)
    print('Passed emergency defense origin checks in', folder)
