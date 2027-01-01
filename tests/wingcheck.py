"""Check accepted wing quorum and exact partial-route cleanup in raw and lean FA Lua."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys

root=Path(sys.argv[1])

def constant(module,name):
    text=(root/'lua/AI'/(module+'.lua')).read_text()
    found=re.search(r'^\s*'+re.escape(name)+r"\s*=\s*('[^']*'|[0-9]+)\s*(?:--[^\n]*)?$",text,re.MULTILINE)
    assert found,(module,name)
    value=found[1]
    return value[1:-1] if value.startswith("'") else int(value)

spec={
 'orders':('M28Orders','reftiLastOrders'),'kind':('M28Orders','subrefiOrderType'),
 'point':('M28Orders','subreftOrderPosition'),'move':('M28Orders','refiOrderIssueMove'),
 'attackMove':('M28Orders','refiOrderIssueAggressiveMove'),
 'micro':('M28UnitInfo','refbSpecialMicroActive'),'stuck':('M28UnitInfo','refbUnitStuckAlternating'),
 'assigned':('M28UnitInfo','reftAssignedPlateauAndLandZoneByTeam'),
 'retreat':('M28UnitInfo','refiTimeLastTriedRetreating'),'shot':('M28UnitInfo','refiLastWeaponEvent'),
 'guard':('M28Land','refoAssignedUnitToGuard'),'raid':('M28Land','refiRaidingTargetZone'),
 'danger':('M28Map','subrefbDangerousEnemiesInThisLZ'),'waterDanger':('M28Map','subrefbDangerousEnemiesInAdjacentWZ'),
 'enemy':('M28Map','subrefTThreatEnemyCombatTotal'),'air':('M28Map','refiEnemyAirToGroundThreat'),
 'wanted':('M28Map','subrefLZDFThreatWanted'),'percent':('M28Map','refiModDistancePercent'),
 'support':('M28Map','subrefbLZWantsDFSupport'),'goal':('M28Map','reftClosestEnemyBase'),
 'land':('M28Map','refPathingTypeLand'),
}
fields={key:constant(*value) for key,value in spec.items()}
bindings='local C={'+','.join(key+'='+json.dumps(value) for key,value in fields.items())+'}\n'
for prefix in ('lua/AI','hook/mods/m28-variant/lua/AI'):
    source=(root/prefix/'M28Land.lua').read_text()
    start=source.index('    local function SplitWing(')
    policy=source[start:source.index('    local function KeepWing(',start)]
    assert 'acceptedCount < 3' in policy and 'acceptedRoutes' in policy
    setup=r'''
local checks,now,clears,moves,appends=0,300,0,0,0
local function test(v,msg)checks=checks+1 assert(v,msg)end
local brain={NemesisAI=true,NemesisPersonality='nemesisai',M28Team=1}
local other={NemesisAI=true,NemesisPersonality='nemesisai'}
local owner=brain
local shared={}
local M28Team={tTeamData={shared}}
local M28Overseer={}
local M28Map={refPathingTypeLand=C.land,subrefbDangerousEnemiesInThisLZ=C.danger,
 subrefbDangerousEnemiesInAdjacentWZ=C.waterDanger,subrefTThreatEnemyCombatTotal=C.enemy,
 refiEnemyAirToGroundThreat=C.air,subrefLZDFThreatWanted=C.wanted,refiModDistancePercent=C.percent,
 subrefbLZWantsDFSupport=C.support,reftClosestEnemyBase=C.goal}
local categories={EXPERIMENTAL=1,ENGINEER=1,COMMAND=1,SUBCOMMANDER=1,ARTILLERY=1}
local M28UnitInfo={refCategoryMobileDFLand=100,reftAssignedPlateauAndLandZoneByTeam=C.assigned,
 refbSpecialMicroActive=C.micro,refbUnitStuckAlternating=C.stuck,
 refiTimeLastTriedRetreating=C.retreat,refiLastWeaponEvent=C.shot}
function M28UnitInfo.IsUnitValid(u)return u and not u.Dead end
local M28Orders={bDontConsiderCombinedArmy=true,reftiLastOrders=C.orders,subrefiOrderType=C.kind,
 subreftOrderPosition=C.point,refiOrderIssueMove=C.move,refiOrderIssueAggressiveMove=C.attackMove}
local refoAssignedUnitToGuard,refiRaidingTargetZone=C.guard,C.raid
local screen=80
local function EntityCategoryContains(category,id)return id=='tank' end
local function distance(a,b)local x,z=a[1]-b[1],a[3]-b[3]return math.sqrt(x*x+z*z)end
local M28Utilities={GetDistanceBetweenPositions=distance}
local M28Conditions={IsLocationInPlayableArea=function()return true end,IsTargetNearActiveNukeTarget=function()return false end}
local NavUtils={GetLabel=function()return 1 end}
local Strategy={Veteran=function()return 0 end}
local function Ready()return false end -- preserve existing large-group timing
local function CanAdvanceFromZone()return true end
local function LandOwner()return owner end
local function ResourceRaidDuel()return false end
local threeLegs=true
local function PlanApproach()
 if threeLegs then return {{100,0,0},{150,0,0},{200,0,0},label=1,length=200,side=1}end
 return {{100,0,0},{150,0,0},label=1,length=150,side=1}
end
local function PlanResourceRaid()error('unexpected resource route')end
local function GetGameTimeSeconds()return now end
local function order(kind,point)return {[C.kind]=kind,[C.point]=point}end
local function unit(i)
 local u={UnitId='tank',number=i,[C.assigned]={{1,1}},[C.retreat]=now,[C.shot]=now}
 function u:GetAIBrain()return self.owner or brain end
 function u:GetPosition()return {0,0,self.number*0.1}end
 function u:GetHealth()return 100 end
 function u:GetMaxHealth()return 100 end
 function u:GetFractionComplete()return 1 end
 function u:IsUnitState(name)return self[name]end
 function u:GetBlueprint()return {Physics={MaxSpeed=2}}end
 return u
end
function M28Orders.IssueTrackedMove(u,p)
 moves=moves+1
 if u.mode=='rejectFirst'then return end
 local old=u[C.orders]and u[C.orders][1]
 if old and old[C.kind]==C.move and distance(old[C.point],p)<1 then return end
 u[C.orders]={order(C.move,p)}
end
function M28Orders.IssueTrackedAggressiveMove(u,p)
 appends=appends+1
 local q=u[C.orders]
 local i=table.getn(q)+1
 if u.mode=='rejectSecond'and i==2 or u.mode=='rejectThird'and i==3 then return end
 if u.mode=='replace'then u[C.orders]={{[C.kind]=7}}return end
 if u.mode=='micro'then u[C.micro]=true return end
 if u.mode=='capture'then u.owner=other return end
 if u.mode=='newLease'then q[1].iM28AdvanceUntil=now+20 return end
 table.insert(q,order(C.attackMove,p))
 if u.mode=='appendForeign'then table.insert(q,{[C.kind]=9})end
 if u.mode=='replacePrefix'then q[1]={[C.kind]=7}end
end
function M28Orders.IssueTrackedClearCommands(u)clears=clears+1 u[C.orders]=nil end
'''
    checks=r'''
local state,units
local function reset(n)
 state={[C.percent]=0.2,[C.goal]={500,0,0}}
 shared={}M28Team.tTeamData[1]=shared clears,moves,appends=0,0,0
 units={}for i=1,(n or 8)do units[i]=unit(i)end
end
local function run()return SplitWing({},state,1,1,1,units)end
local function marked()
 local count=0
 for _,u in units do
  local q=u[C.orders]
  if q and q[1].NemesisWing then
   count=count+1
   for _,o in q do test(o.NemesisWing and o.iM28AdvanceUntil>now,'full route lease')end
  end
 end
 return count
end
reset()local main=run()
test(table.getn(main)==5 and marked()==3,'three complete routes accepted')
test(shared.NemesisNextWing==now+32 and shared.NemesisLastWing==now,'unchanged successful cooldown')
test(clears==0 and not Ready(),'large native timing does not gain a Ready gate')
reset()threeLegs=false main=run()test(table.getn(main)==5 and marked()==3,'two-leg route quorum')threeLegs=true
for _,count in {0,1,2}do
 reset()
 for i=6,8-count do units[i].mode='rejectFirst'end
 main=run()
 test(main==units and marked()==0,'insufficient accepted quorum '..count)
 test(clears==count,'only complete owned routes rolled back '..count)
 test(not shared.NemesisWingUntil and not shared.NemesisLastWing and shared.NemesisNextWing==now+6,'no long cooldown without quorum')
end
reset()
for i=6,8 do units[i][C.orders]={order(C.move,{100,0,0})}end
main=run()
test(main==units and clears==0 and marked()==0,'deduplicated native first orders remain untouched')
for i=6,8 do test(units[i][C.orders][1][C.kind]==C.move,'native first order retained')end
for _,mode in {'rejectSecond','rejectThird'}do
 reset()units[8].mode=mode main=run()
 test(main==units and clears==3 and marked()==0,'partial prefix and missing quorum cleaned '..mode)
 test(not units[8][C.orders],'no untagged partial queue '..mode)
end
reset(12)units[12].mode='rejectThird'main=run()
test(table.getn(main)==9 and marked()==3 and clears==1,'three accepted routes survive one partial failure')
test(not units[12][C.orders]and shared.NemesisNextWing==now+32,'failed member stays with ordinary control')
for _,mode in {'replace','appendForeign','replacePrefix','micro','capture','newLease'}do
 reset()units[8].mode=mode main=run()
 test(main==units and clears==2 and marked()==0,'foreign or superseded partial queue preserved '..mode)
 test(units[8][C.orders]~=nil,'external command/control retained '..mode)
end
reset()owner=other main=run()test(main==units and moves==0,'foreign army is not dispatched')owner=brain
reset()M28Orders.bDontConsiderCombinedArmy=false main=run()test(main==units and moves==0,'inactive manual-control units untouched')M28Orders.bDontConsiderCombinedArmy=true
print('Passed',checks,'accepted-wing and partial-route checks')
'''
    subprocess.run([os.environ['VM'],'/dev/stdin'],input=bindings+setup+policy+checks,text=True,check=True,timeout=15)

# Standalone fallback must check the candidate zone, even if its nearer neighbor is blocked.
land=(root/'lua/AI/M28Land.lua').read_text()
start=land.index('for iLandZone, tAltLZData in ')
end=land.index('if not(iPossibleLZ) then',start)
setup="""
local iPossiblePlateau, iPossibleLZ, tAltLocation = 1, nil, {0,0,0}
local iClosestLZDist, iClosestUnpathableLZDist = 100000,100000
local iCurLZDist, iClosestUnpathableLZRef
local zones = {{Midpoint={5,0,0}}, {Midpoint={14,0,0}}, {Midpoint={9,0,0}}}
local M28Map={subrefPlateauLandZones='M28PlateauLandZones',subrefMidpoint='Midpoint',
              refPathingTypeLand='Land', tAllPlateaus={{M28PlateauLandZones=zones}}}
local M28Utilities={GetDistanceBetweenPositions=function(a,b) return b[1] end}
local NavUtils={CanPathTo=function(layer,a,b)
    assert(layer=='Land' and a==tAltLocation and b)
    return b[1]>5
end}
"""
checks="""
assert(iPossibleLZ==3 and iClosestLZDist==9)
print('Passed land zone midpoint routing check')
"""
subprocess.run([os.environ['VM'],'/dev/stdin'],input=setup+land[start:end]+checks,text=True,check=True,timeout=15)
