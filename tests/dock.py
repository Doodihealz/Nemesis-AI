"""Exercise the naval engineer policy in both emitted FA Lua layouts."""
from pathlib import Path
import os
import subprocess
import sys

SETUP = """
local now,issued,cleared=10,0,0
local brain={NemesisAI=true,NemesisPersonality='nemesisai'}
local owner=brain
local function LandOwner()return owner end
local function GetGameTimeSeconds()return now end
local function import()return {Visible=function(b,u)return u.seen end} end
local categories={TECH1=1,DIRECTFIRE=10,INDIRECTFIRE=20,GROUNDATTACK=30,BOMBER=40}
local groundEngineers=5
local M28UnitInfo={refCategorySubmarine=2,refCategoryTorpedoLauncher=3,refCategoryNavalFactory=4,
    refbSpecialMicroActive='M28UnitSpecialMicroActive',IsUnitValid=function(u)return u and not u.dead end}
local M28Map={subreftoLZOrWZAlliedUnits='Allies',subrefWZThreatEnemySubmersible='EnSub',
    subrefbDangerousEnemiesInAdjacentWZ='WZNearEnemies',refiEnemyAirToGroundThreat='EnA2GT'}
local M28Conditions={IsTargetNearActiveNukeTarget=function()return brain.nuke end}
local M28Utilities={GetDistanceBetweenPositions=function(a,b)return math.abs(a[1]-b[1]) end}
local refiAssignedAction='M28EngAssignedAction'
local refActionBuildT1TorpLauncher,refActionAssistNavalFactory,refActionNavalSpareAction,refActionRepairUnit=73,50,51,69
local M28Orders={refiOrderCount='M28OrdersCount',reftiLastOrders='M28OrdersLastOrders',
    refiOrderIssueRepair=8,subrefiOrderType=1,subrefoOrderUnitTarget=3}
local function EntityCategoryContains(c,id)return c==id end
local function EntityCategoryFilterDown(c,all)
    local out={}
    for _,v in all do if v.UnitId==c then table.insert(out,v) end end
    return out
end
local function unit(id)
    local u={UnitId=id,M28Active=true,own=brain,hp=100,pct=1,x=0,queue={}}
    function u:GetAIBrain()return self.own end
    function u:GetHealth()return self.hp end
    function u:GetMaxHealth()return 100 end
    function u:GetPosition()return {self.x,0,0} end
    function u:GetFractionComplete()return self.pct end
    function u:GetBlueprint()return {Economy={MaxBuildDistance=5}} end
    function u:GetCommandQueue()return self.queue end
    function u:GetFocusUnit()return self.focus end
    function u:IsUnitState(s)return self.state==s end
    function u:IsIdleState()return not self.state end
    function u:IsPaused()return self.paused end
    return u
end
local sub,gun,yard,worker=unit(2),unit(3),unit(4),unit(5)
sub.seen=true sub.x=30 gun.hp=65
local state={Allies={gun,yard},EnSub=360}
local enemies={sub}
function brain:GetUnitsAroundPoint(c,p,r,side)
    if side=='Enemy' then return enemies end
    assert(c==4 and side=='Ally')
    return {yard}
end
function M28Orders.IssueTrackedRepair(u,t,append,reason,override)
    assert(t==gun and not append and not override)
    issued=issued+1
    u.state='Repairing' u.focus=t u.queue={8}
    u.M28OrdersLastOrders={{8,false,t}} u.M28OrdersCount=1
end
local function TrackEngineerAction(u,a,primary,prio)
    assert(a==69 and not primary and prio==1)
    u[refiAssignedAction]=a
end
function M28Orders.IssueTrackedClearCommands(u)
    cleared=cleared+1
    u.state=nil u.focus=nil u.queue={} u.M28OrdersLastOrders=nil u.M28OrdersCount=0 u[refiAssignedAction]=nil
end
"""

CASES = """
local function pick()return dockCrew({worker},state,1) end
local function decline(obj,key,value)
    local old=obj[key] obj[key]=value
    assert(not pick(),key)
    obj[key]=old
end
owner=nil assert(not pick()) owner=brain
decline(brain,'NemesisFallback',true)
decline(brain,'NemesisPersonality','other')
decline(brain,'nuke',true)
decline(state,'EnSub',0)
decline(state,'EnA2GT',1)
decline(sub,'seen',false)
decline(sub,'x',45)
local surface=unit(10) surface.seen=true
enemies={sub,surface} assert(not pick()) enemies={sub}
for _,u in {gun,yard,worker} do
    decline(u,'dead',true)
    decline(u,'own',{})
    decline(u,'pct',0.9)
end
decline(gun,'state','Upgrading')
decline(worker,'paused',true)
decline(worker,'M28Active',false)
decline(worker,'M28UnitSpecialMicroActive',true)
decline(worker,'state','Attached')
decline(worker,'state','Reclaiming')
decline(worker,'hp',65)
decline(worker,'x',25)
decline(worker,'queue',{1,2})
decline(worker,'M28OrdersCount',2)
assert(issued==0)
gun.hp=100 now=30
assert(pick() and issued==0)
now=35 assert(pick())
now=39 assert(not pick())
now=55 assert(pick() and issued==0)
gun.hp=60
local second=unit(3)
worker.state='Building' worker.focus=second worker[refiAssignedAction]=73
second.pct=0.6 assert(not pick())
second.pct=0.2
decline(second,'own',{})
decline(second,'UnitId',4)
decline(worker,refiAssignedAction,49)
local rest,crew=pick()
assert(crew[1]==worker and not rest[1] and issued==1)
assert(pick() and issued==1)
state.EnSub=0
worker.queue={8,1} pick() assert(cleared==0)
worker.queue={8} state.EnSub=360 assert(pick())
worker.focus=second releaseDockRepair(worker) assert(cleared==0)
worker.focus=gun releaseDockRepair(worker) assert(cleared==1)
assert(pick() and issued==2)
state.EnSub=0 worker.paused=true pick() assert(cleared==1)
worker.paused=false pick() assert(cleared==2)
state.EnSub=1000
local many={}
for i=1,9 do many[i]=unit(5) end
enemies={sub,sub,sub,sub}
rest,crew=dockCrew(many,state,1)
assert(table.getn(rest)==3 and table.getn(crew)==6)
print('Passed dock repair, follow-up construction, visibility, queue and release')
"""

for layout in ('lua/AI', 'hook/mods/m28-variant/lua/AI'):
    source = (Path(sys.argv[1]) / layout / 'M28Engineer.lua').read_text()
    start = source.index("    local visible = import('/mods/nemesis-ai/lua/AI/NemesisIntel.lua').Visible")
    block = source[start:source.index('    local filter = FilterToAvailableEngineersByTech', start)]
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=SETUP+block+CASES, text=True, check=True, timeout=20)
