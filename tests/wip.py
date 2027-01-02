"""Exercise neglected-foundation repair and bounded local travel in the FA VM."""
from pathlib import Path
import os
import subprocess
import sys

mod = Path(sys.argv[1])
setup = """
M28Map={subreftoLZOrWZAlliedUnits='Allies',subrefbDangerousEnemiesInThisLZ='HasDangEnemy',refiEnemyAirToGroundThreat='EnA2GT',subrefMexUnbuiltLocations='MexAvailLoc',subrefLZbSharedHumanBase='SHmCr',subrefbPacifistArea='PacAre'}
M28UnitInfo={refbSpecialMicroActive='M28UnitSpecialMicroActive',refiTimeLastTriedRetreating='M28UnitTimeLstRetr',
    IsUnitValid=function(u)return u and not u.Dead end,GetUnitPathingType=function()return 'Land' end}
M28Orders={bDontConsiderCombinedArmy=true,reftiLastOrders='M28OrdersLastOrders',subrefoOrderUnitTarget=3,
    subrefiOrderType=1,refiOrderIssueRepair=8,refiOrderIssueGuard=7,refiOrderIssueBuild=9,subrefsOrderBlueprint=4,subreftOrderPosition=2}
M28Building={refoGameEnderBeingShielded='M28BuildSpecShdlTarg'}
M28Team,M28Overseer={},{}
refiAssignedAction='M28EngAssignedAction' refbPrimaryBuilder='M28EngPrimaryBuilder'
refiPlateauAndZoneTravelingBeforeTempReclaimOrder='M28EngTrZT'
refbDontIncludeAsPartCompleteBuildingForConstruction='M28EngActiveShdD' refActionRepairUnit=69
categories={STRUCTURE=100,NAVAL=10,EXPERIMENTAL=1}
local workers=1
local availablePool
function FilterToAvailableEngineersByTech()return availablePool,{} end
function EntityCategoryContains(c,id)return c==1 and id=='eng' or c==89 and id=='building' end
local now,issued,rejected,owner,blocked,detour,exposed=0,0,false,true,false,false,false
local brain={NemesisAI=true,M28Team=1}
function brain:GetEconomyStored(r)return 1000 end
local state={}
function LandOwner()return owner and brain end
function BuildReach()return 10 end
function GetGameTimeSeconds()return now end
function NemesisBuilderExposed(b,p)return exposed or p[1]==13 end
M28Utilities={GetDistanceBetweenPositions=function(a,b)return math.abs(a[1]-b[1]) end}
M28Conditions={IsLocationInPlayableArea=function()return true end,
    IsTargetNearActiveNukeTarget=function()return state.nuke end}
M28Map.GetLandOrWaterZoneData=function(p,include,team) assert(include and team==1) return {},state end
NavUtils={PathTo=function(layer,a,b)
    if blocked then return end
    return {a,{(a[1]+b[1])/2,0,0},b},3,detour and 99 or math.abs(a[1]-b[1])
end}
local function unit(id,x)
    local u={UnitId=id,pos={x,0,0},fraction=id=='eng' and 1 or .1,idle=true,queue={}}
    function u:GetAIBrain()return self.brain or brain end
    function u:GetFractionComplete()return self.fraction end
    function u:GetPosition()return self.pos end
    function u:IsIdleState()return self.idle end
    function u:IsPaused()return self.paused end
    function u:IsUnitState(s)return self[s] end
    function u:GetFocusUnit()return self.focus end
    function u:GetCommandQueue()return self.queue end
    function u:GetGuards()return self.guards end
    function u:CanPathTo()return not self.noPath end
    return u
end
function M28Orders.IssueTrackedRepair(u,t)
    if rejected then return end
    issued=issued+1 u.M28OrdersLastOrders={{8,nil,t}} u.queue={1} u.idle=false
end
function TrackEngineerAction(u,a,primary,priority,p,v,spare)
    assert(a==69 and not primary and priority==2 and not spare)
    u.M28EngAssignedAction=a
end
"""
cases = """
local function fresh(x)
    brain.NemesisWIPAfter=nil state.NemesisWIPCheck=nil state.NemesisWIPIndex=nil
    local u,t=unit('eng',0),unit('building',x or 6)
    state.Allies={t}
    return u,t
end
local function step(u,t,at,crew)
    now=at resumeWIP(brain,{{u},{},{}},state,1,crew or {u},now)
end
local u,t=fresh()
step(u,t,0) step(u,t,8) assert(issued==0)
step(u,t,12) assert(issued==1 and u.M28EngAssignedAction==69)
step(u,t,24) assert(issued==1,'no duplicate repair')
local function rejects(change,undo,reason)
    local u,t=fresh()
    change(u,t)
    local count=issued
    step(u,t,100) step(u,t,112)
    assert(issued==count,reason)
    undo(u,t)
end
local function noop()end
rejects(function(u)u.M28EngTrZT=true end,noop,'expansion travel')
rejects(function(u)u.M28UnitSpecialMicroActive=true end,noop,'M28UnitSpecialMicroActive')
rejects(function(u)u.queue={1} end,noop,'queued work')
rejects(function(u)u.M28EngAssignedAction=4 end,noop,'assigned work')
rejects(function()state.HasDangEnemy=true end,function()state.HasDangEnemy=nil end,'dangerous zone')
rejects(function()state.EnA2GT=1 end,function()state.EnA2GT=nil end,'air attack')
rejects(function()state.nuke=true end,function()state.nuke=nil end,'nuke')
rejects(function()owner=false end,function()owner=true end,'ownership')
rejects(function(u,t)t.brain={} end,noop,'allied foundation')
rejects(function(u,t)t.M28EngActiveShdD=true end,noop,'deliberately excluded work')
rejects(function(u,t)t.BeingUpgraded=true end,noop,'upgrade')
rejects(function(u,t)t.pos[1]=40 end,noop,'long journey')
rejects(function(u,t)t.pos[1]=20 blocked=true end,function()blocked=false end,'no route')
rejects(function(u,t)t.pos[1]=20 detour=true end,function()detour=false end,'long detour')
rejects(function(u,t)u.pos[1]=6 t.pos[1]=20 end,noop,'unsafe midpoint')
rejects(function(u,t)t.pos[1]=20 u.noPath=true end,noop,'worker cannot path')
rejects(function()rejected=true end,function()rejected=false end,'command rejected')
for _,mode in {'dead','idle','moved','active'} do
    local u,t=fresh()
    local builder=unit('eng',0)
    builder.M28EngPrimaryBuilder=true builder.focus=t builder.Building=true builder.idle=false
    if mode=='dead' then builder.Dead=true elseif mode=='idle' then builder.idle=true
    elseif mode=='moved' then builder.focus=nil builder.Building=false end
    t.guards={builder} t.Repairers={builder}
    local count=issued
    step(u,t,200,{u,builder}) step(u,t,212,{u,builder})
    assert(issued==count+(mode=='active' and 0 or 1),mode)
end
u,t=fresh()
step(u,t,300) t.fraction=.4 step(u,t,308) step(u,t,316)
local count=issued assert(not u.M28EngAssignedAction,'progress postpones recovery')
step(u,t,320) assert(issued==count+1)
u,t=fresh()
step(u,t,350) t.fraction=.09 step(u,t,355) t.fraction=.08 step(u,t,362)
assert(u.M28EngAssignedAction==69,'decay must not restart the timer')
u,t=fresh(20)
step(u,t,400) step(u,t,412) assert(u.M28EngAssignedAction==69,'short safe route')
u,t=fresh()
t.fraction=.25
local dead=unit('eng',0) dead.Dead=true t.guards={dead}
local count=issued
step(u,t,500,{u,dead}) assert(issued==count+1,'substantial orphan resumes immediately')
u,t=fresh()
local builder=unit('eng',0) builder.idle=false builder.queue={1} builder.M28EngPrimaryBuilder=true
builder.M28OrdersLastOrders={{9,t.pos,nil,'building'}}
step(u,t,520,{u,builder}) step(u,t,532,{u,builder}) assert(not u.M28EngAssignedAction,'pending primary construction')
for _,event in {'killed','idle'} do
    u,t=fresh()
    t.fraction=.25
    local primary=unit('eng',1)
    primary.focus=t primary.Building=true primary.idle=false
    resumeWIP(brain,nil,state,1,{primary},540)
    assert(t.NemesisWIP.builder==primary,'track productive builder')
    if event=='killed' then primary.Dead=true else primary.idle=true end
    t.fraction=.28
    step(u,t,542,{u,primary})
    assert(u.M28EngAssignedAction==69,'replace interrupted builder on the next pass')
    t.fraction=1
    step(u,t,547)
    assert(not t.NemesisWIP,'completed building releases builder history')
end
u,t=fresh()
now=550 resumeWIP(brain,nil,state,1,{u},now)
now=562 resumeWIP(brain,nil,state,1,{u},now)
step(u,t,566) assert(u.M28EngAssignedAction==69,'observe without available workers')
u,t=fresh()
t.fraction=.25 availablePool={{},{},{u}} now=600
local free,assigned=FilterToAvailableEngineersByTech({u},true,{},state,1,1,1,false)
assert(not free and assigned[1]==u and u.M28EngAssignedAction==69,'assign before native pool empties')
u,t=fresh()
t.fraction=.25 availablePool={{u},{},{}} now=620
free,assigned=FilterToAvailableEngineersByTech({u},true,{[M28Map.subrefMexUnbuiltLocations]={{30,0,0}}},state,1,1,1,false)
assert(free[1][1]==u and not assigned[1],'reserve lone T1 for expansion')
print('PASS WIP recovery, available-pool integration, pending builders, decay and safe travel')
"""
# Exercise both layouts, including the standalone optimizer's inlined keys.
for layout in (mod/'hook/mods/m28-variant/lua/AI', mod/'lua/AI'):
    source = (layout/'M28Engineer.lua').read_text()
    start = source.index('    local foundations = ')
    end = source.index('    local function project(', start)
    eligible_start = source.rindex('    local function eligible(', 0, start)
    eligible_end = source.index('    local LandOwner = ', eligible_start)
    program = setup + source[eligible_start:eligible_end] + source[start:end] + cases
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=program, text=True, check=True, timeout=20)
