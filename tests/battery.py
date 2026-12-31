"""Exercise the emitted engineer policy under FA Lua, including allocator re-entry."""
import os
from pathlib import Path
import subprocess
import sys

mod = Path(sys.argv[1])
source = (mod/'hook/mods/m28-variant/lua/AI/M28Engineer.lua').read_text()
block = source[source.index('    local yolonaZone'):source.index('    local function FirstBattery')]
standalone = (mod/"lua/AI/M28Engineer.lua").read_text()
if not (mod / "LEAN_COPY.txt").is_file():
    assert block in standalone  # Lean constant substitution is covered by parity.py.
setup = """
local function refs(t) return setmetatable(t or {}, {__index=function(_, k) return k end}) end
local now, assigned, duelOK, restricted = 2100, 0, true, false
local eco, state, data = {}, {}, {}
local b = {NemesisAI=true, M28Team=1, faction=4, refiGrossMassBaseIncome=90,
    refiGrossEnergyBaseIncome=2400, refiDistanceToNearestEnemyBase=816,
    energy=1, stored=18000, mobile=4, silos=0, guns={}, contacts={}}
function b:GetFactionIndex() return self.faction end
function b:GetArmyIndex() return 1 end
function b:GetEconomyStored() return self.stored end
function b:GetEconomyStoredRatio() return self.energy end
function b:GetCurrentUnits(category)
    if category == M28UnitInfo.refCategorySML * categories.STRUCTURE then return self.silos end
    return self.mobile
end
function b:GetListOfUnits() return self.guns end
function b:GetUnitsAroundPoint() return self.contacts end
local builder = {M28Active=true, faction=4, can=true}
function builder:GetAIBrain() return b end
function builder:GetPosition() return {0,0,0} end
function builder:CanBuild(id) return id=='xsb2302' and self.can end
local available = {[3]={builder}}
local function structure(range, visible)
    local unit={range=range, complete=1, shown=visible}
    function unit:GetPosition() assert(self.shown) return {self.range,0,0} end
    function unit:GetFractionComplete() return self.complete end
    function unit:GetBlueprint() return {Economy={BuildCostMass=1100}} end
    function unit:GetBlip() return self end
    function unit:IsSeenNow() return self.shown end
    function unit:IsKnownFake() return self.fake end
    return unit
end
local x, y, z=structure(180,true),structure(450,true),structure(825,true)
b.contacts={x,y,z}
local function assign(action,tech,bp,unused,start,spare,priority,d,s,team,plateau,zone)
    assert(action==refActionBuildGameEnder and tech==3 and start and not spare)
    local wanted, faction=GetCategoryToBuildOrAssistFromAction(action,tech,b,{},d,s,plateau,zone)
    assert(wanted==categories.xsb2302 and faction==4)
    assert(GetCategoryToBuildOrAssistFromAction(action,tech,b,{},d,{})=='original')
    assert(GetCategoryToBuildOrAssistFromAction('other',tech,b,{},d,s)=='original')
    assigned=assigned+1
end
function GetCategoryToBuildOrAssistFromAction()return 'original' end
refActionBuildGameEnder='build'
function GetGameTimeSeconds() return now end
function import() return {LandDuel=function()return duelOK end} end
M28Map, M28Economy, M28Overseer=refs(),refs(),refs()
M28Team=refs({tTeamData={eco}})
M28Orders={}
M28Utilities={GetDistanceBetweenPositions=function(a,b)return math.abs(a[1]-b[1]) end}
M28UnitInfo={refCategoryT2Mex=2,refCategoryT3Mex=3,refCategoryT3Power=4,refCategoryMassFab=5,
    refCategorySML=12,refCategoryParagon=6,refCategoryFixedT3Arti=10,refFactionSeraphim=4,
    GetUnitFaction=function(u)return u.faction end,IsUnitValid=function(u)return u and not u.dead end,
    IsUnitRestricted=function()return restricted end,IsUnitUnderwater=function()return false end}
M28Conditions={IsTargetNearActiveNukeTarget=function(p)return p[1]==777 end}
function EntityCategoryContains(guns,id)return id=='xsb2302' end
categories={xsb2302=7,xsb2401=8,EXPERIMENTAL=2,MOBILE=3,STRUCTURE=11,xsa0402=11}
__blueprints={xsb2302={Weapon={{WeaponCategory='Artillery',Damage=5800,MinRadius=150,MaxRadius=825}}}}
"""
cases = """
local function request()
    return RequestBattery(1,data,state,1,1,1,available,{})
end
local checks=0
local function blocked()
    state.NemesisNextBattery=nil
    assert(not request() and assigned==0)
    checks=checks+1
end
local function reject(obj,field,temporary)
    local original=obj[field]
    obj[field]=temporary
    blocked()
    obj[field]=original
end
now=1100 blocked() now=2100
duelOK=false blocked() duelOK=true
restricted=true blocked() restricted=false
reject(b,'NemesisAI',false)
reject(b,'faction',3)
reject(b,'M28Team',2)
reject(builder,'M28Active',false)
reject(builder,'faction',2)
reject(builder,'can',false)
reject(data,'subrefbPacifistArea',true)
reject(state,'subrefLZbSharedHumanBase',true)
reject(state,'subrefbDangerousEnemiesInThisLZ',true)
reject(state,'subrefbLZWantsDFSupport',true)
reject(state,'refiEnemyAirToGroundThreat',1)
reject(eco,'subrefbTeamIsStallingEnergy',true)
reject(eco,'subrefbTeamIsStallingMass',true)
reject(eco,'refbUnableToBuildArtiOrGameEnders',true)
reject(b,'energy',0.1)
reject(b,'stored',100)
reject(b,'mobile',0)
reject(b,'refiGrossEnergyBaseIncome',5)
reject(b,'refiGrossMassBaseIncome',5)
x.complete=0.6 reject(b,'guns',{x}) x.complete=1
reject(b,'guns',{x,x,x,x,x,x,x,x})
reject(state,'subrefQueuedBuildings',{{subrefBuildingID='xsb2302',subrefPrimaryBuilder=builder}})
"""
visible = """
reject(b,'silos',1)
reject(z,'shown',false)
reject(z,'fake',true)
reject(z,'range',826)
reject(z,'range',149)
reject(z,'range',777)
"""
end = """
state.NemesisNextBattery=nil
assert(not b.NemesisBatteryFirst)
assert(request() and assigned==1 and b.NemesisBatteryFirst)
b.silos=1
assert(GetCategoryToBuildOrAssistFromAction('build',3,b,{},data,state)=='original')
assert(not request() and assigned==1)
now=now+45
assert(request() and assigned==2)
print('Passed',checks,'battery exclusions plus scoped assignment, cooldown and retry')
"""
subprocess.run([os.environ['VM'], '/dev/stdin'], text=True, check=True,
               input=setup+block+cases+visible+end)
