"""Exercise bounded high-cap surplus assistance in the FA VM."""
from pathlib import Path
import os
import subprocess
import sys

mod = Path(sys.argv[1])
setup = r"""
M28UnitInfo={refCategoryExperimentalLevel=1,IsUnitValid=function(u)return u and not u.Dead end}
M28Utilities={GetDistanceBetweenPositions=function(a,b)return math.abs(a[1]-b[1])end}
M28Conditions={IsTargetNearActiveNukeTarget=function(p)return p.nuke end,
    IsLocationInPlayableArea=function(p)return not p.outside end}
M28Orders={toUnitsOrderedToRepairThis='M28OrderRepairing',reftiLastOrders='M28OrdersLastOrders',subrefiOrderType=1,subrefoOrderUnitTarget=3,refiOrderIssueRepair=8}
M28Building={refoGameEnderBeingShielded='M28BuildSpecShdlTarg'}
refbDontIncludeAsPartCompleteBuildingForConstruction='M28EngActiveShdD' refActionRepairUnit=69
local brain,u,t,spares,owner,funded,cap,used,issued,refused
function LandOwner()return owner end
function BuildReach()return 10 end
function NemesisBuilderExposed(b,p)return p.exposed end
function GetArmyUnitCap()return cap end
function GetArmyUnitCostTotal()return used end
function import()return {CanFundOptionalBuild=function(b,w,id,sec,m,e)
    assert(b==brain and w==u and id=='experimental' and sec==12 and m==350 and e==1700)
    return funded
end}end
function eligible(w,b)return w==u and not w.busy end
function TrackEngineerAction(w,a,p,priority,x,y,spare)
    assert(w==u and a==69 and p==false and priority==100 and spare==true)
    w.tracked=true
end
function M28Orders.IssueTrackedRepair(w,target)
    issued=issued+1
    if refused then return end
    w.M28OrdersLastOrders={{8,nil,target}} w.queue={1}
end
local function unit()
    local v={UnitId='experimental',fraction=.5,pos={0,0,0},guards={},queue={}}
    function v:GetAIBrain()return self.brain or brain end
    function v:GetFractionComplete()return self.fraction end
    function v:GetPosition()return self.pos end
    function v:GetGuards()return self.guards end
    function v:IsPaused()return self.paused end
    function v:IsIdleState()return self.idle end
    function v:IsUnitState(s)return self[s]end
    function v:GetCommandQueue()return self.queue end
    return v
end
local function reset()
    brain={mass=.99,energy=.99,trend=0}
    function brain:GetEconomyStoredRatio(r)return r=='MASS' and self.mass or self.energy end
    function brain:GetEconomyTrend()return self.trend end
    function brain:GetArmyIndex()return 1 end
    function brain:GetUnitsAroundPoint(category,p,r,alliance)
        assert(category==1 and r==36 and alliance=='Ally') return {t}
    end
    u,t=unit(),unit() u.pos={5,0,0}
    spares={{},{},{u}} owner=brain funded=true cap=3000 used=2879 issued=0 refused=false
end
"""
cases = r"""
reset()
assert(surplus(brain,1,{},spares,1500) and u.tracked and issued==1,'funded late project')
assert(not surplus(brain,1,{},spares,1501) and issued==1,'bounded cadence')
local function reject(change,why)
    reset() change() assert(not surplus(brain,1,{},spares,1500) and issued==0,why)
end
reject(function()brain.mass=.89 end,'mass reserve')
reject(function()brain.energy=.89 end,'energy reserve')
reject(function()brain.trend=-1 end,'draining storage')
reject(function()used=2600 end,'cap pressure')
reject(function()cap=0 end,'invalid cap')
reject(function()owner={} end,'ownership')
reject(function()u.busy=true end,'native task')
reject(function()spares={{u},{},{}} end,'preserve T1')
reject(function()u.pos={20,0,0} end,'no travel')
reject(function()t.pos.exposed=true end,'exposure')
reject(function()t.pos.nuke=true end,'nuke')
reject(function()u.pos.exposed=true end,'worker safety')
reject(function()t.fraction=1 end,'complete project')
reject(function()t.brain={} end,'allied project')
reject(function()t.Upgrading=true end,'upgrade')
reject(function()t.M28BuildSpecShdlTarg=true end,'shielded project')
reject(function()funded=false end,'forecast budget')
reject(function()for n=1,4 do t.guards[n]=unit()end end,'helper cap')
reject(function()t.M28OrderRepairing={unit(),unit(),unit(),unit()} end,'tracked helper limit')
reset()
local state={}
spares[3]={unit(),unit(),unit(),unit(),u}
assert(not surplus(brain,1,state,spares,1500) and issued==0,'bounded scan')
assert(surplus(brain,1,state,spares,1504) and issued==1,'rotation finds later worker')
reset() t.guards={unit(),unit(),unit()} t.Repairers=t.guards
assert(surplus(brain,1,{},spares,1500),'deduplicate engine guard and repairer lists')
reset() refused=true
assert(not surplus(brain,1,{},spares,1500) and not u.tracked and not brain.NemesisSurplusAfter,'rejected order')
reset() assert(not surplus(brain,1,{},spares,1100),'late game only')
print('PASS surplus: existing project, capped helpers, funding, safety, accepted orders')
"""
for layout in (mod/'hook/mods/m28-variant/lua/AI', mod/'lua/AI'):
    source = (layout/'M28Engineer.lua').read_text()
    start = source.index('    local function surplus(')
    end = source.index('    local function project(', start)
    program = setup + source[start:end] + cases
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=program, text=True, check=True, timeout=20)
