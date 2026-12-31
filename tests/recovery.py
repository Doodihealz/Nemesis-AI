"""Exercise emitted recovery policy, witnessed loss matching and crew ownership in FA Lua."""
import os
from pathlib import Path
import subprocess
import sys

mod = Path(sys.argv[1])
ai = mod / 'lua/AI'
policy = (ai/'NemesisExperimental.lua').read_text()
hulls = policy[policy.index('RecoveryHull = '):]
for layout in (ai, mod / 'hook/mods/m28-variant/lua/AI'):
    source = (layout/'M28Events.lua').read_text()
    snap = source[source.index('    local function Snapshot(pos, mass, prop, settled)'):source.index('    local created = OnCreateWreck')]
    crew = (layout/'M28Engineer.lua').read_text()
    release = crew[crew.rindex('    local function valid(u)',0,crew.index('    function NemesisReleaseCrew')):crew.index('    local function assign(brain,u,job,worker,recycle)')]
    program = hulls + """
local bp={CategoriesHash={MOBILE=true,LAND=true,EXPERIMENTAL=true},Wreckage={},Weapon={}}
local u={GetBlueprint=function()return bp end}
for _,id in {'url0402','ual0401','xrl0403','uel0401','bal0401','bal0402','bsl0401'} do
    u.UnitId=id
    assert(Conventional(u))
end
for _,id in {'xsl0401','brl0401','unknown'} do
    u.UnitId=id
    assert(not Conventional(u))
end
u.UnitId='url0402'
for _,weapon in {{NukeWeapon=true},{DamageType='Nuke'},{NukeOuterRingRadius=1},{Label='DeathNukeWeapon'},
    {WeaponCategory='Death',DamageRadius=15}} do
    bp.Weapon[1]=weapon
    assert(not Conventional(u))
end
bp.Weapon[1]={WeaponCategory='Death',DamageRadius=6}
assert(Conventional(u))
bp.CategoriesHash.NUKE=true
assert(not Conventional(u))
local pending={}
function GetGameTimeSeconds()return 11 end
M28Engineer={}
""" + snap + """
local function check(id,observed,mass,accept)
    local witness={}
    pending={{id=id,x=20,z=21,time=10,witnesses={witness}}}
    Snapshot({20,0,21},0,{AssociatedBP=observed,IsWreckage=true,MaxMassReclaim=mass},true)
    local records=witness.NemesisObservedWrecks
    if accept then assert(records and records[1].mass==mass) else assert(not records) end
end
check('url0402','url0402',7290,true)
check('url0402','url0402',5999,false)
check('url0402','uel0401',7290,false)
check('uel0401','uel0401',7290,false)
check('uel0401','uel0401',8100,true)
M28UnitInfo={IsUnitValid=function()return true end}
local cleared=0
M28Orders={reftiLastOrders='M28OrdersLastOrders',bDontConsiderCombinedArmy=true,IssueTrackedClearCommands=function()cleared=cleared+1 end}
refiAssignedAction='M28EngAssignedAction'
function ClearEngineerTracking(w)w.M28EngAssignedAction=nil end
""" + release + """
local b,order={},{}
local w={M28EngAssignedAction=4,M28OrdersLastOrders={order},BeenDestroyed=function()return false end,GetAIBrain=function()return b end}
local function cancel(brain)
    local job={crew={{worker=w,order=order,action=4}}}
    NemesisReleaseCrew(brain,job)
    assert(not job.crew)
end
cancel({})
w.M28EngAssignedAction=8
cancel(b)
w.M28EngAssignedAction=4
w.M28OrdersLastOrders[1]={}
cancel(b)
assert(cleared==0 and w.M28EngAssignedAction==4)
w.M28OrdersLastOrders[1]=order
cancel(b)
assert(cleared==1 and not w.M28EngAssignedAction)
print('PASS recovery hulls, matching and reassignment')
"""
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=program, text=True, check=True, timeout=20)
