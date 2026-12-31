"""Bounded, vision-safe reconnaissance and stock-manager ownership guards."""
import os
from pathlib import Path
import subprocess
import sys

mod = Path(sys.argv[1])
intel = (mod / 'lua/AI/NemesisIntel.lua').read_text()
air = (mod / 'hook/mods/m28-variant/lua/AI/M28Air.lua').read_text()
begin = air.index('-- Rotate spare scouts')
hook = air[begin:air.index('-- A wide connected front', begin)]
setup = r'''
local now=300
function GetGameTimeSeconds()return now end
function IsEnemy(a,b)return a~=b end
function IsDestroyed(u)return u.destroyed or false end
local b={NemesisAI=true,M28Team=1,GetArmyIndex=function()return 1 end}
local starts={[2]={200,0,0},[3]={300,0,0},[4]={400,0,0}}
local shown=false
local hidden=setmetatable({},{__index=function(_,k)error('hidden read '..k)end})
local tag={static=true,production=true,tech=3,role='industry'}
b.NemesisIntel={rows={{id=1,unit=hidden,blip={IsSeenNow=function()return shown end},
    x=210,y=0,z=15,army=2,when=220,tag=tag}},index={[1]=1}}
'''
cases = r'''
local targets=ReconTargets(b,starts,now)
assert(targets[1].army==2 and targets[1].point[1]==210)
targets[1].point[1]=999
assert(b.NemesisIntel.rows[1].x==210,'position alias')
ReconAssigned(b,2,now,80)
targets=ReconTargets(b,starts,now)
assert(targets[1].army==3 and table.getn(targets)==2,'opponent rotation')
assert(b.NemesisRecon.assigned==1 and b.NemesisRecon.age==80)
now=500 targets=ReconTargets(b,starts,now)
assert(not b.NemesisIntel.rows[1] and targets[1].point[1]~=210,'expired evidence')
local Intel={ReconTargets=ReconTargets,ReconAssigned=ReconAssigned}
local owner=true
local Strategy={LandOwner=function()return owner and b end}
function import(path)return string.find(path,'NemesisIntel') and Intel or Strategy end
now=300 b.NemesisIntel=nil b.NemesisReconAttempts=nil
categories={COMMAND=1}
local state={visual=0}
local data={brains={b}}
M28Team={tAirSubteamData={data},subreftoFriendlyM28Brains='brains',refbFarBehindOnAir='behind',
    reftPriorityUnitsWantingAirScout='priority'}
M28Map={PlayerStartPoints=starts,subrefbDangerousEnemiesInThisLZ='danger',refiEnemyAirToGroundThreat='strike',
    refiRecentlyFailedScoutAttempts='failed',refiEnemyAirAAThreat='air',refiTimeLastHadVisual='visual',
    GetLandOrWaterZoneData=function()return {},state end,
    GetClosestPlateauOrZeroAndZoneToPosition=function(p)return 1,p[1]==90 and 2 or 1 end}
M28Overseer={}
M28Utilities={IsTableEmpty=function(t)return not t or next(t)==nil end,
    GetDistanceBetweenPositions=function(a,c)return math.abs(a[1]-c[1]) end}
M28UnitInfo={refCategoryAirScout=9,refbSpecialMicroActive='micro',IsUnitValid=function(u)return u~=nil end,
    GetUnitHealthPercent=function(u)return u.health or 1 end}
local acu={GetAIBrain=function()return b end,GetPosition=function()return {0,0,0}end}
function b:GetListOfUnits()return {acu} end
M28Conditions={IsLocationInPlayableArea=function()return true end,IsTargetNearActiveNukeTarget=function()return false end}
local risk=false
function IsThereAAInZone()return risk end
local paths,blocked=0,false
function DoesEnemyHaveAAThreatAlongPath(a,d,e,f,g,h,i,j,k,l,m,o,origin)
    paths=paths+1
    return blocked or e==2
end
local moves=0
M28Orders={bDontConsiderCombinedArmy=true,reftiLastOrders='orders',subreftOrderPosition='point',
    subrefiOrderType='kind',refiOrderIssueMove=10,
    IssueTrackedMove=function(u,p) moves=moves+1 u.orders={{point=p,kind=10}} end}
reftScoutAssignedPlateauAndZoneRef='zone'
local function scout(x)return {GetAIBrain=function()return b end,GetPosition=function()return {x or 0,0,0}end,
    GetFuelRatio=function()return 1 end,IsUnitState=function()return false end}end
local free={scout(),scout()}
function GetAvailableLowFuelAndInUseAirUnits()return free,{},{},{} end
'''
checks = r'''
local function reset()
    free={scout(),scout()} b.NemesisReconUntil=nil b.NemesisReconAttempts=nil
end
data.priority={acu} GetAvailableLowFuelAndInUseAirUnits(1,1,9) assert(moves==0,'priority stolen')
data.priority=nil risk=true GetAvailableLowFuelAndInUseAirUnits(1,1,9) assert(moves==0,'AA risk')
risk=false owner=false GetAvailableLowFuelAndInUseAirUnits(1,1,9) assert(moves==0,'mixed ownership')
owner=true acu.health=0.6 GetAvailableLowFuelAndInUseAirUnits(1,1,9) assert(moves==0,'hurt commander')
acu.health=1 local f,_,busy=GetAvailableLowFuelAndInUseAirUnits(1,1,9)
assert(moves==1 and table.getn(f)==1 and table.getn(busy)==1 and busy[1].zone,'spare scout reservation')
local active=busy[1]
free={active,scout()} f,_,busy=GetAvailableLowFuelAndInUseAirUnits(1,1,9)
assert(table.getn(f)==1 and busy[1]==active and moves==1,'active flight reassigned')
active.orders=nil free={active,scout()}
GetAvailableLowFuelAndInUseAirUnits(1,1,9) assert(not active.NemesisReconTrip,'changed orders retained')
reset() free[2]=nil GetAvailableLowFuelAndInUseAirUnits(1,1,9) assert(moves==1,'only scout stolen')
reset() state.visual=now paths=0 GetAvailableLowFuelAndInUseAirUnits(1,1,9)
assert(moves==1 and paths==0,'checked routes to a fresh area')
state.visual=0 b.NemesisScreenUntil=now+1 GetAvailableLowFuelAndInUseAirUnits(1,1,9)
assert(moves==1,'air emergency') b.NemesisScreenUntil=nil
reset() free[1].micro=true free[2].micro=true GetAvailableLowFuelAndInUseAirUnits(1,1,9)
assert(moves==1,'special micro stolen')
reset() paths=0
local best=scout(60)
free={scout(50),best,scout(60),scout(90),scout(90),scout(30)}
f,_,busy=GetAvailableLowFuelAndInUseAirUnits(1,1,9)
assert(busy[1]==best and paths==2,'unsafe, tied or farther candidate mishandled')
free={best,scout()} blocked=true
GetAvailableLowFuelAndInUseAirUnits(1,1,9)
assert(not best.NemesisReconTrip,'AA changes ignored in flight')
blocked=false moves=0
reset() now=23 state.visual=nil
M28Team.tTeamData={{foes={2,3,4,5,6,7,8}}}
M28Team.subreftoEnemyBrains='foes'
free={scout(),scout(),scout(),scout(),scout(),scout()}
f,_,busy=GetAvailableLowFuelAndInUseAirUnits(1,1,9)
assert(moves==2 and table.getn(f)==4 and table.getn(busy)==2,'large-team scouting budget')
assert(busy[1].orders[1].point[1]~=busy[2].orders[1].point[1],'duplicate scout trip')
print('Passed reconnaissance rotation, fog, cooldown and ownership guards')
'''
subprocess.run([os.environ['VM'], '/dev/stdin'], input=setup + intel + cases + hook + checks,
               text=True, check=True)
