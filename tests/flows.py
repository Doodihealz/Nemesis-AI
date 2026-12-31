"""Exercise the opening, station allocator and spare factory queue in both emitted layouts."""
from pathlib import Path
import os
import subprocess
import sys

root = Path(sys.argv[1])
ai = root / 'lua/AI'


def block(path, start, stop=None):
    text = path.read_text()
    index = text.index(start)
    return text[index:text.index(stop, index) if stop else None]


setup = """
-- Lean builds inline these storage keys. Use the same keys for readable code.
local keys={
    refiGrossMassBaseIncome='M28MassGrossIncome',
    refiGrossEnergyBaseIncome='M28EnergyGrossIncome',
    refiExpectedRemainingCap='M28OUnitCap',
    refbCanPathToEnemyBaseWithLand='M28MapCanPathToEnemyWithLand',
    reftiClosestFriendlyM28BrainIndex='ClsM28Br',
    subrefLZbCoreBase='ZCore',
    reftClosestEnemyBase='ClosestEB',
    subrefbDangerousEnemiesInThisLZ='HasDangEnemy',
    subrefHydroLocations='HydroLoc',
    subrefbTeamIsStallingMass='M28TeamStallingMass',
    refiOrderCount='M28OrdersCount',
}
local function refs(t) return setmetatable(t or {},{__index=function(_,k) return keys[k] or k end}) end
local brain = {NemesisAI=true,M28Team=1,M28MassGrossIncome=7,M28EnergyGrossIncome=90,
    M28OUnitCap=200,M28MapCanPathToEnemyWithLand=true}
local bank, income, demand, trend = {MASS=2000,ENERGY=10000},{MASS=7,ENERGY=90},{MASS=7,ENERGY=90},{MASS=0,ENERGY=0}
local id, faction, now, tick, normal, enhance, placed, tracked = 'uel0303',3,1300,13000,nil,false,nil,0
local state={ClsM28Br=1,ZCore=true,ClosestEB=true}
local data, eco={},{}
local function zero() return 0 end
local function yes() return true end
local function no() return false end
local function pos() return {0,0,0} end
local function owner() return brain end
local function one() return 1 end
local function unit(rate)
    return {UnitId='factory',GetAIBrain=owner,GetPosition=pos,CanBuild=yes,IsPaused=no,
        GetBuildRate=function() return rate end,GetFractionComplete=one,
        IsUnitState=function(self,k) return k=='Building' end}
end
local factory, worker, owned=unit(90), unit(32.5), {}
function brain:GetCurrentUnits() return 0 end
function brain:GetEconomyStored(k) return bank[k] end
function brain:GetEconomyStoredRatio() return 0.85 end
function brain:GetEconomyIncome(k) return income[k] end
function brain:GetEconomyRequested(k) return demand[k] end
function brain:GetEconomyTrend(k) return trend[k] end
function brain:GetArmyIndex() return 1 end
function brain:GetFactionIndex() return faction end
function brain:GetListOfUnits() return owned end
function brain:GetUnitsAroundPoint() return {factory} end
function factory:GetGuards() return {} end
function GetGameTimeSeconds() return now end
function GetGameTick() return tick end
function EntityCategoryContains(c) return c~=11 end
function GetBlueprintThatCanBuildOfCategory() return id end
function AdjustBlueprintForOverrides(b,f,bp) return bp end
function DetermineWhatToBuild() return normal, enhance end
function UpdateLastBuiltTracker() tracked=tracked+1 end
function GetBlueprintAndLocationToBuild() return nil,pos() end
function GetLocationToMoveForConstruction() return nil end
function TrackEngineerAction() end
local M28Team=refs({tTeamData={eco}})
local M28Map=refs({iMapSize=1024,GetLandOrWaterZoneData=function() return data,state end,
    GetPlayerStartPosition=pos})
local M28Overseer,M28Economy=refs(),refs()
local M28UnitInfo=refs({IsUnitRestricted=no,IsUnitValid=yes,GetUnitTechLevel=one,refFactionCybran=3,
    refFactionUEF=1,refCategoryAirFactory=11,refCategoryLandFactory=12,refCategoryNavalFactory=13,refCategoryMAA=14})
local M28Conditions={IsTargetNearActiveNukeTarget=no}
local M28Utilities={GetDistanceBetweenPositions=zero,GetTravelDistanceBetweenPositions=zero}
local M28Orders=refs({IssueTrackedUpgrade=function(s,bp) placed=bp end,
    IssueTrackedBuild=function(w,p,bp) placed=bp w.M28OrdersCount=1 end})
local NavUtils={GetLabel=one}
local ArmyBrains={brain}
local categories={TECH3=3,FACTORY=10,STRUCTURE=100,xrb0104=1,xeb0104=2}
local refiTotalBuildCount,refsFactoryNextBlueprintOverride='M28FacTotBC','M28FaOvrd'
local refActionBuildHive,refiAssignedAction='hive','job'
local online,LandOwner,LandDuel=no,owner,yes
local stations,production,reclaimers,lineUnit=1,2,3,4
local __blueprints={}
local function profile(key,m,e,work)
    __blueprints[key]={Economy={BuildCostMass=m,BuildCostEnergy=e,BuildTime=work}}
end
profile('xrb0104',350,2100,880)
profile('xrb0204',700,4200,1000)
profile('xrb0304',1050,6300,1120)
profile('xeb0104',525,2625,1000)
profile('xeb0204',1050,5250,2000)
profile('uel0303',480,5250,2400)
profile('uea0304',1750,180000,12000)
"""

station = """
local function attempt()
    state.NemesisStationCheck,brain.NemesisStationAfter,placed=nil,nil,nil
    local available={{},{},{worker}}
    supportProduction(data,state,1,available,{})
    return placed
end
bank.MASS,bank.ENERGY=700,1800
local hive=unit(37)
function hive:GetBlueprint() return {Economy={MaxBuildDistance=20},General={UpgradesTo='xrb0304'}} end
owned={hive}
assert(not attempt(), 'cash alone misses the Hive upgrade power drain')
bank.ENERGY=9000
assert(attempt()=='xrb0304', 'funded Hive upgrade')
demand.MASS=10
assert(not attempt(), 'respect reserved mass despite flat trend')
demand.MASS=7
owned={} faction=1
bank.ENERGY=1800 trend.ENERGY=-3
assert(not attempt(), 'declining energy defers new Kennel')
trend.ENERGY=0
assert(attempt()=='xeb0104', 'healthy Kennel')
eco.M28TeamStallingMass=true
assert(not attempt(), 'existing stall veto')
eco.M28TeamStallingMass=false
bank.MASS,bank.ENERGY=2000,10000
"""
queue = """
local function pick() return DetermineWhatToBuild(brain,factory) end
assert(pick()==id and pick()==id and not brain.NemesisNextReserveBuild, 'probes leave slots open')
UpdateLastBuiltTracker(factory,'other')
assert(not brain.NemesisNextReserveBuild, 'substituted order')
assert(pick()==id)
tick=tick+1
UpdateLastBuiltTracker(factory,id)
assert(not brain.NemesisNextReserveBuild, 'expired probe')
assert(pick()==id)
local other=unit(90)
assert(DetermineWhatToBuild(brain,other)==id,'another factory may still order')
normal='urgent'
assert(pick()==normal)
UpdateLastBuiltTracker(factory,id)
assert(not brain.NemesisNextReserveBuild, 'normal planner invalidates old probe')
normal=nil
assert(pick()==id)
UpdateLastBuiltTracker(factory,id)
assert(brain.NemesisNextReserveBuild==1308 and tracked==4 and not pick(), 'tracked order consumes one slot')
now=1308
assert(pick()==id,'cooldown expires')
factory.M28FaOvrd='explicit'
assert(not pick())
factory.M28FaOvrd=nil enhance=true
local bp,upgrade=pick()
assert(not bp and upgrade, 'upgrade has priority')
enhance=false id='uea0304'
assert(not pick(),'reject unaffordable high energy reserve')
income.ENERGY,trend.ENERGY=230,140
assert(pick()==id,'surplus can finance the same order')
brain.M28OUnitCap=70
assert(not pick(),'low cap')
assert(not canFund(brain,unit(0),id,8,500,3000),'builder cannot contribute')
assert(not canFund(brain,factory,'unknown',8,500,3000),'unknown costs')
profile('quick',200,500,45)
bank.MASS=701
assert(canFund(brain,factory,'quick',8,500,3000),'stop projecting after completion')
"""

opening = """
local acu=unit(10)
local queue,counts={}, {refCategoryMex=2,[M28UnitInfo.refCategoryLandFactory]=1}
function brain:GetCurrentUnits(c) return counts[c] or 0 end
function acu:IsIdleState() return true end
function acu:GetCommandQueue() return queue end
function ACUBuildUnit(b,u,bp,near,far,adjacency)
    assert(b==brain and u==acu and bp==M28UnitInfo.refCategoryT1Power)
    assert(adjacency==M28UnitInfo.refCategoryLandFactory)
    queue[1]=bp
end
M28Utilities.GetTravelDistanceBetweenPositions=function(home,site) return site end
now=49
data.HydroLoc={82,28}
assert(not bridgeHydro(brain,acu),'nearest hydro takes precedence')
data.HydroLoc={}
assert(not bridgeHydro(brain,acu),'no hydro')
data.HydroLoc={100}
assert(not bridgeHydro(brain,acu),'outside opening range')
data.HydroLoc={82}
queue[1]='urgent'
assert(not bridgeHydro(brain,acu) and queue[1]=='urgent','preserve existing order')
queue[1]=nil
state.HasDangEnemy=true
assert(not bridgeHydro(brain,acu),'unsafe base')
state.HasDangEnemy=nil
bank.ENERGY=800
assert(not bridgeHydro(brain,acu),'insufficient starting bank')
bank.ENERGY=1800
counts.refCategoryMex=1
assert(not bridgeHydro(brain,acu),'two extractors first')
counts.refCategoryMex=2
assert(bridgeHydro(brain,acu)=='refCategoryT1Power','one generator during hydro trip')
queue[1]=nil
assert(not bridgeHydro(brain,acu),'no repeated orders')
"""


def program(layout):
    bridge = block(layout / 'M28ACU.lua', 'local function bridgeHydro', 'local initial = GetACUEarlyGameOrders')
    budget = block(ai / 'NemesisStrategy.lua', 'function CanFundOptionalBuild')
    allocator = block(layout / 'M28Engineer.lua', 'local function supportProduction', 'local filter = FilterToAvailableEngineersByTech')
    factories = block(layout / 'M28Factory.lua', 'local function SpareProduction', 'local t1Engineers =')
    return '\n'.join([setup, budget, 'local canFund = CanFundOptionalBuild', allocator,
                      'local choose = DetermineWhatToBuild', factories, station, queue, bridge, opening])


for layout in (ai, root / 'hook/mods/m28-variant/lua/AI'):
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=program(layout),
                   text=True, check=True, timeout=20)
print('PASS production flow and budget checks in standalone and mixed AI')
