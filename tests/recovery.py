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

# Prolonged amphibious consolidation must end on reachable safe land, while
# productive crossings and combat remain under the native controller.
for layout in (ai, mod / 'hook/mods/m28-variant/lua/AI'):
    navy = (layout/'M28Navy.lua').read_text()
    shore = navy[navy.index('    local unassignedLand = MoveUnassignedLandUnits'):navy.index('    -- The stock quiet-water branch collects land raiders')]
    setup = """
-- Lean inlines these simulation keys. Use the same table layout in both builds.
M28Map={subrefPlateauLandZones='M28PlateauLandZones',subrefMidpoint='Midpoint',
    subrefLZbSharedHumanBase='SHmCr',subrefThreatEnemyDFStructures='ESDFTo',
    subrefbDangerousEnemiesInThisLZ='HasDangEnemy',reftClosestEnemyBase='ClosestEB',
    subrefPondWaterZones='PondWZ',subrefAdjacentLandZones='WZAdjLZ',subrefWPlatAndLZNumber=1,
    subrefWZThreatEnemyAntiNavy='EnANav',subreftoAmphibiousConsolInWater='WZACUni',
    subrefWZOtherWaterZones='WZOthWZ',subrefWZAWZRef=1,refiEnemyAirToGroundThreat='EnA2GT',
    subrefbPacifistArea='PacAre'}
M28UnitInfo={refbUnitStuckAlternating='M28UnitStckAlt',refbSpecialMicroActive='M28UnitSpecialMicroActive',
    refiAntiNavyRange='M28UANR',refCategoryAmphibious=7}
M28Orders={reftiLastOrders='M28OrdersLastOrders',refiOrderIssueMove=1,subrefiOrderType=1,subreftOrderPosition=2}
M28Conditions,M28Team,M28Overseer={},{},{}
categories={LAND=2,EXPERIMENTAL=3,MOBILE=5}
local now,owner,native,issued,pathCalls=0,true,0,0,0
local dry,blocked,detour,nuked,sameLabel,canPath=true,false,false,false,true,true
local refused=false
local mode='consolidate'
local b={NemesisAI=true,M28Team=1}
local safe={}
local land={[M28Map.subrefMidpoint]={100,0,0}}
local data={[M28Map.subrefAdjacentLandZones]={{[M28Map.subrefWPlatAndLZNumber]={1,1}}}}
local state={[M28Map.reftClosestEnemyBase]={200,0,0}}
M28Map.tAllPlateaus={{[M28Map.subrefPlateauLandZones]={land}}}
M28Map.tPondDetails={{[M28Map.subrefPondWaterZones]={data}}}
function M28Map.GetLandOrWaterZoneData(p)return land,safe end
function GetGameTimeSeconds()return now end
function GetTerrainHeight(x,z)return (dry and x>=80) and 1 or -10 end
function GetSurfaceHeight()return 0 end
function M28Conditions.IsLocationInPlayableArea()return true end
function M28Conditions.IsTargetNearActiveNukeTarget()return nuked end
function M28UtilitiesDistance(a,b)local x,z=a[1]-b[1],a[3]-b[3] return math.sqrt(x*x+z*z)end
M28Utilities={GetDistanceBetweenPositions=M28UtilitiesDistance}
function M28UnitInfo.IsUnitValid(u)return not u.Dead end
function M28UnitInfo.GetUnitPathingType()return 'Amphibious' end
function EntityCategoryContains(c,id)return id=='ual0401' end
NavUtils={GetLabel=function(layer,p)return sameLabel and 1 or (p[1]>80 and 2 or 1)end,
    PathTo=function(layer,start,p)
        pathCalls=pathCalls+1
        if blocked then return end
        return {start,p},2,detour and 999 or M28UtilitiesDistance(start,p)
    end}
function import()return {Allowed=function(brain)return owner and brain.NemesisAI end}end
M28Orders.bDontConsiderCombinedArmy=true
function M28Orders.IssueTrackedMove(u,p,reissue,append,desc,micro)
    assert(not append and not micro)
    if refused then return end
    issued=issued+1
    u.M28OrdersLastOrders={{[M28Orders.subrefiOrderType]=1,[M28Orders.subreftOrderPosition]=p}}
end
function MoveUnassignedLandUnits(d,s,pond,zone,team,units)
    native=native+1
    s[M28Map.subreftoAmphibiousConsolInWater]={}
    for _,u in units do
        if mode=='consolidate' then
            u.M28OrdersLastOrders={{[M28Orders.subrefiOrderType]=1,[M28Orders.subreftOrderPosition]={0,0,0}}}
            table.insert(s[M28Map.subreftoAmphibiousConsolInWater],u)
        end
    end
end
local function unit()
    local u={UnitId='ual0401',pos={0,0,0},hp=100,layer='Seabed',brain=b}
    function u:BeenDestroyed()return self.Dead end
    function u:GetAIBrain()return self.brain end
    function u:GetFractionComplete()return 1 end
    function u:GetHealth()return self.hp end
    function u:GetMaxHealth()return 100 end
    function u:GetPosition()return self.pos end
    function u:GetBlueprint()return {Physics={MaxSpeed=2}}end
    function u:GetCurrentLayer()return self.layer end
    function u:IsUnitState(s)return self[s]end
    function u:IsIdleState()return self.idle end
    function u:CanPathTo()return canPath end
    return u
end
"""
    cases = """
local function step(u,t)
    now=t
    MoveUnassignedLandUnits(data,state,1,1,1,{u})
end
local function wait(u,from)
    for t=from,from+30,6 do step(u,t)end
end
local u=unit()
wait(u,0)
assert(issued==1 and u.NemesisShore and u.NemesisShore.point[1]==100)
local firstNative=native
u.pos={20,0,0}
step(u,36)
assert(native==firstNative and issued==1,'preserve crossing instead of water rally')
u.pos={30,0,0}
step(u,42)
assert(u.NemesisShore.best==70)
step(u,61)
assert(not u.NemesisShore and native==firstNative+1,'stalled route returns control')
local function rejects(config,undo,reason)
    local v=unit()
    config(v)
    local count=issued
    wait(v,100)
    assert(issued==count and not v.NemesisShore,reason)
    undo(v)
end
rejects(function()owner=false end,function()owner=true end,'other controller')
rejects(function(v)v.brain={NemesisAI=true,M28Team=2}end,function()end,'other team')
rejects(function(v)v[M28UnitInfo.refiAntiNavyRange]=50 end,function()end,'productive naval weapon')
rejects(function(v)v.UnitId='ues0401'end,function()end,'naval experimental')
rejects(function(v)v.Attached=true end,function()end,'transported')
rejects(function(v)v[M28UnitInfo.refbSpecialMicroActive]=true end,function()end,'special micro')
rejects(function(v)v[M28UnitInfo.refbUnitStuckAlternating]=true end,function()end,'native stuck handler')
rejects(function(v)v.hp=20 end,function()end,'damaged hull')
rejects(function(v)v.layer='Land'end,function()end,'already dry')
rejects(function()mode='attack'end,function()mode='consolidate'end,'productive land attack')
rejects(function()state[M28Map.subrefWZThreatEnemyAntiNavy]=1 end,function()state[M28Map.subrefWZThreatEnemyAntiNavy]=nil end,'water combat')
rejects(function()safe[M28Map.subrefbDangerousEnemiesInThisLZ]=true end,function()safe[M28Map.subrefbDangerousEnemiesInThisLZ]=nil end,'defended shore')
rejects(function()safe[M28Map.subrefThreatEnemyDFStructures]=1 end,function()safe[M28Map.subrefThreatEnemyDFStructures]=nil end,'fixed defenses')
rejects(function()safe[M28Map.subrefLZbSharedHumanBase]=true end,function()safe[M28Map.subrefLZbSharedHumanBase]=nil end,'human base')
rejects(function()nuked=true end,function()nuked=false end,'nuke target')
rejects(function()dry=false end,function()dry=true end,'wet endpoint')
rejects(function()blocked=true end,function()blocked=false end,'path failure')
rejects(function()canPath=false end,function()canPath=true end,'hull path failure')
rejects(function()sameLabel=false end,function()sameLabel=true end,'disconnected shore')
rejects(function()detour=true end,function()detour=false end,'excessive route')
rejects(function()refused=true end,function()refused=false end,'rejected command')
rejects(function()data[M28Map.subrefAdjacentLandZones]={{},{[M28Map.subrefWPlatAndLZNumber]={2,99}}}end,
    function()data[M28Map.subrefAdjacentLandZones]={{[M28Map.subrefWPlatAndLZNumber]={1,1}}}end,'missing shoreline references')
rejects(function()data[M28Map.subrefAdjacentLandZones]={} data[M28Map.subrefWZOtherWaterZones]={{[M28Map.subrefWZAWZRef]=99}}end,
    function()data[M28Map.subrefAdjacentLandZones]={{[M28Map.subrefWPlatAndLZNumber]={1,1}}} data[M28Map.subrefWZOtherWaterZones]=nil end,'missing water zone')
local v=unit()
wait(v,200)
assert(v.NemesisShore)
v.M28OrdersLastOrders={{[M28Orders.subrefiOrderType]=99}}
step(v,236)
assert(not v.NemesisShore,'combat reassignment yields immediately')
local w=unit()
wait(w,300)
assert(w.NemesisShore)
w.layer='Land'
step(w,336)
assert(not w.NemesisShore,'landfall yields immediately')
local expired=unit()
wait(expired,350)
assert(expired.NemesisShore)
expired.NemesisShore.expires=381
step(expired,382)
assert(not expired.NemesisShore,'expired travel yields immediately')
local z=unit()
step(z,400)
step(z,430)
assert(not z.NemesisShore,'interrupted observations cannot mature')
M28Orders.bDontConsiderCombinedArmy=false
rejects(function()end,function()end,'inactive combined army unit')
print('PASS shore staging, crossing ownership, hazards and bounded retries')
"""
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=setup+shore+cases, text=True, check=True, timeout=20)
