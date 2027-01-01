"""Validate quiet-gun ownership, enhancement slots, budget and accepted commands."""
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
 'active':('M28Team','subreftoFriendlyActiveM28Brains'),
 'friends':('M28Team','subreftoFriendlyHumanAndAIBrains'),
 'enemies':('M28Team','subreftoEnemyBrains'),
 'orders':('M28Orders','reftiLastOrders'),
 'kind':('M28Orders','subrefiOrderType'),
 'bp':('M28Orders','subrefsOrderBlueprint'),
 'move':('M28Orders','refiOrderIssueMove'),
 'enhance':('M28Orders','refiOrderEnhancement'),
 'micro':('M28UnitInfo','refbSpecialMicroActive'),
 'snipe':('M28ACU','refbACUSnipeModeActive'),
 'run':('M28ACU','refiTimeLastWantedToRun'),
 'danger':('M28Map','subrefbDangerousEnemiesInThisLZ'),
 'shared':('M28Map','subrefLZbSharedHumanBase'),
 'peace':('M28Map','subrefbPacifistArea'),
 'distance':('M28Overseer','refiDistanceToNearestEnemyBase'),
 'path':('M28Map','refbCanPathToEnemyBaseWithLand'),
}
fields={key:constant(*value) for key,value in spec.items()}
bindings='local C={'+','.join(key+'='+json.dumps(value) for key,value in fields.items())+'}\n'
strategy=(root/'lua/AI/NemesisStrategy.lua').read_text()
guard=strategy[strategy.index('local function living('):strategy.index('-- Default to an ordinary connected land duel.')]
for prefix in ('lua/AI','hook/mods/m28-variant/lua/AI'):
    source=(root/prefix/'M28ACU.lua').read_text()
    first=source.index('-- Fund the first gun in a quiet outnumbered opening.')
    policy=source[first:source.index('-- End quiet opening gun policy.',first)]
    setup=r'''
local checks,now,stock,issued,queries=0,200,0,0,0
local function test(v,s)checks=checks+1 assert(v,s)end
local mt={}
local function cat(f)return setmetatable({f=f},mt)end
mt.__add=function(a,b)return cat(function(u)return a.f(u) or b.f(u)end)end
mt.__mul=function(a,b)return cat(function(u)return a.f(u) and b.f(u)end)end
local categories={COMMAND=cat(function(u)return u.command end),LAND=cat(function()return true end)}
local tags={uel0001={command=true},ual0001={command=true},url0001={command=true},xsl0001={command=true}}
function EntityCategoryContains(c,id)return c.f(tags[id] or {})end
local brain={NemesisAI=true,NemesisPersonality='nemesisai',M28Team=1,NemesisCloseFront=false,[C.distance]=300,[C.path]=true}
function brain:GetArmyIndex()return 1 end
local firstEnemy={GetArmyIndex=function()return 2 end}
local secondEnemy={GetArmyIndex=function()return 3 end}
local thirdEnemy={GetArmyIndex=function()return 4 end}
local roster={[C.active]={brain},[C.friends]={brain},[C.enemies]={firstEnemy,secondEnemy}}
local M28Team={tTeamData={roster},subreftoFriendlyActiveM28Brains=C.active,
 subreftoFriendlyHumanAndAIBrains=C.friends,subreftoEnemyBrains=C.enemies}
local M28Map={subrefbDangerousEnemiesInThisLZ=C.danger,subrefLZbSharedHumanBase=C.shared,
 subrefbPacifistArea=C.peace,refbCanPathToEnemyBaseWithLand=C.path}
local M28Overseer={refiDistanceToNearestEnemyBase=C.distance}
local allied=true
function IsAlly()return allied end
local M28UnitInfo={refCategoryLandCombat=cat(function()return true end),refCategoryIndirect=cat(function()return true end),
 refCategoryPD=cat(function()return true end),refCategoryMex='mex',refCategoryLandFactory='factory',refbSpecialMicroActive=C.micro}
function M28UnitInfo.IsUnitValid(u)return u and not u.Dead end
function M28UnitInfo.GetUnitHealthPercent(u)return u.hp end
local M28Orders={bDontConsiderCombinedArmy=true,reftiLastOrders=C.orders,subrefiOrderType=C.kind,
 refiOrderIssueMove=C.move,refiOrderEnhancement=C.enhance,subrefsOrderBlueprint=C.bp}
local safe=true
local M28Conditions={SafeToUpgradeUnit=function()return safe end}
local gun={uel0001='HeavyAntiMatterCannon',ual0001='HeatSink',url0001='CoolingUpgrade',xsl0001='RateOfFire'}
local upgrade={Slot='RCH',BuildTime=100,BuildCostMass=100,BuildCostEnergy=1000}
local acu={UnitId='ual0001',hp=1,rate=10,entity=10}
function acu:GetAIBrain()assert(not self.Dead,'invalid own unit method')return self.owner or brain end
function acu:GetEntityId()return self.entity end
function acu:GetBlueprint()return {Enhancements={[gun[self.UnitId]]=upgrade}}end
function acu:GetBuildRate()return self.rate end
function acu:HasEnhancement(id)return self.has==id end
function acu:IsPaused()return self.paused end
function acu:IsUnitState(s)return self[s]end
function acu:GetPosition()return {0,0,0}end
local mex,factories=5,2
local income={MASS=2,ENERGY=20}
local stored={MASS=200,ENERGY=5000}
local ratio=0.8
function brain:GetCurrentUnits(c)return c=='mex' and mex or factories end
function brain:GetEconomyIncome(c)return income[c]end
function brain:GetEconomyStored(c)return stored[c]end
function brain:GetEconomyStoredRatio()return ratio end
local contacts={}
function brain:GetUnitsAroundPoint()queries=queries+1 return contacts end
local accepted,substitute,queued=true,false,false
function M28Orders.IssueTrackedEnhancement(u,id)
 issued=issued+1
 if accepted then u[C.orders]={{[C.kind]=C.enhance,[C.bp]=substitute and 'Other' or id}}end
 if queued then u[C.orders][2]={[C.kind]=C.move}end
end
local installed,restricted={},{}
local refbACUSnipeModeActive=C.snipe
local refiTimeLastWantedToRun=C.run
local function GetGameTimeSeconds()return now end
local function HaveTelesnipeAction()stock=stock+1 return 'stock' end
'''
    imports=r'''
local function import(path)
 if string.find(path,'Strategy')then return {LandOwner=LandOwner}end
 if string.find(path,'enhancementcommon')then return {
 GetEnhancements=function()return installed end,GetRestricted=function()return restricted end}end
 return {Visible=function(_,u)return u and u.seen and not u.Dead and not u.fake and not u.friendly end}
end
'''
    checks=r'''
local data,state={},{}
local contextTeam,plateau=1,1
local function run(unit)return HaveTelesnipeAction(unit or acu,data,state,brain,contextTeam,plateau,1)end
local function reset()
 acu[C.orders]=nil acu.NemesisGunCheck=nil acu.has=nil acu.hp=1 now=200
end
for _,id in {'uel0001','ual0001','url0001','xsl0001'}do
 reset()acu.UnitId=id
 test(run()==true,'native faction first gun')
 test(acu[C.orders][1][C.kind]==C.enhance and acu[C.orders][1][C.bp]==gun[id]
  and acu[C.orders][1].NemesisOpeningGun and acu.NemesisGunCheck==now+30,'accepted native gun and tracked tag')
end
reset()acu.has=gun[acu.UnitId]test(run()=='stock' and acu.NemesisGunCheck==421,'already installed')
for _,flag in {'Human','M28Easy','NemesisPass','NemesisFallback','NemesisSeaUntil','NemesisWithdraw','M28IsDefeated','NemesisRetired'}do
 reset()brain[flag]=true test(run()=='stock',flag)brain[flag]=nil
end
reset()brain.BrainType='Human'test(run()=='stock','player brain')brain.BrainType=nil
reset()brain.NemesisPersonality='nemesisaiturtle'test(run()=='stock','turtle')brain.NemesisPersonality='nemesisai'
reset()acu.Dead=true test(run()=='stock','invalid own handle before access')acu.Dead=nil
reset()acu.owner={}test(run()=='stock','foreign commander')acu.owner=nil
reset()M28Orders.bDontConsiderCombinedArmy=false test(run()=='stock','no delegated control')M28Orders.bDontConsiderCombinedArmy=true
for _,flag in {C.micro,C.snipe,'NemesisEngineering','NemesisEvacuation','paused',
 'Enhancing','Attached','Building','Upgrading','Teleporting','Reclaiming','Capturing','Repairing'}do
 reset()acu[flag]=true test(run()=='stock',flag)acu[flag]=nil
end
reset()acu.NemesisCrossfire={expires=now+5}test(run()=='stock','survival move lease')acu.NemesisCrossfire=nil
reset()brain.NemesisScreenUntil=now+5 test(run()=='stock','observed air alert')brain.NemesisScreenUntil=nil
reset()acu[C.run]=now-19 test(run()=='stock','recent withdrawal')acu[C.run]=nil
reset()acu[C.orders]={{[C.kind]=C.move},{[C.kind]=C.move}}test(run()=='stock','existing work queue')
reset()acu[C.orders]={{[C.kind]=3}}test(run()=='stock','existing attack')
reset()roster[C.friends][2]={NemesisAI=true}test(run()=='stock','pure allied Nemesis team')roster[C.friends][2]=nil
reset()roster[C.friends][4]={Human=true}test(run()=='stock','sparse human team')roster[C.friends][4]=nil
reset()roster[C.enemies][2]=nil test(run()=='stock','ordinary duel')roster[C.enemies][2]=secondEnemy
reset()allied=false test(run()=='stock','free for all')allied=true
reset()roster[C.enemies][3]=thirdEnemy test(run()==true,'triple')roster[C.enemies][3]=nil
reset()roster[C.enemies][2]=firstEnemy test(run()=='stock','duplicate rival army')roster[C.enemies][2]=secondEnemy
reset()secondEnemy.IsDefeated=function()return true end test(run()=='stock','defeated rival')secondEnemy.IsDefeated=nil
for _,flag in {'bNoRushActive','bPacifistModeActive'}do reset()M28Overseer[flag]=true test(run()=='stock',flag)M28Overseer[flag]=nil end
reset()M28Map.bIsCampaignMap=true test(run()=='stock','campaign')M28Map.bIsCampaignMap=nil
reset()data[C.peace]=true test(run()=='stock','pacifist context')data[C.peace]=nil
for _,flag in {C.danger,C.shared}do reset()state[flag]=true test(run()=='stock',flag)state[flag]=nil end
reset()contextTeam=2 test(run()=='stock','wrong team context')contextTeam=1
reset()plateau=0 test(run()=='stock','water context')plateau=1
reset()brain[C.path]=false test(run()=='stock','separated start')brain[C.path]=true
reset()brain[C.distance]=480 test(run()=='stock','long journey')brain[C.distance]=300
reset()acu.hp=.89 test(run()=='stock','injured commander')
reset()mex=4 test(run()=='stock','extractor floor')mex=5
reset()factories=1 test(run()=='stock','factory floor')factories=2
for _,field in {'BuildTime','BuildCostMass','BuildCostEnergy'}do
 reset()local old=upgrade[field]upgrade[field]=0 test(run()=='stock','invalid enhancement '..field)upgrade[field]=old
end
reset()acu.rate=0 test(run()=='stock','no build power')acu.rate=10
reset()upgrade.Prerequisite='Prior'test(run()=='stock','requires prerequisite')upgrade.Prerequisite=nil
reset()installed.RCH='Shield'test(run()=='stock','no slot dismantling')installed.RCH=nil
reset()restricted[gun[acu.UnitId]]=true test(run()=='stock','restricted gun')restricted[gun[acu.UnitId]]=nil
reset()safe=false test(run()=='stock','normal upgrade safety')safe=true
for _,field in {'MASS','ENERGY'}do
 reset()local old=income[field]income[field]=0 test(run()=='stock','income '..field)income[field]=old
 reset()old=stored[field]stored[field]=0 test(run()=='stock','reserve '..field)stored[field]=old
end
reset()ratio=.49 test(run()=='stock','energy storage ratio')ratio=.8
reset()contacts={{seen=true}}test(run()=='stock','visible approaching ground threat')
reset()contacts={{seen=false}}test(run()==true,'hidden current state not consumed')contacts={}
reset()accepted=false test(run()=='stock' and acu.NemesisGunCheck==now+3,'rejected command leaves normal controller')accepted=true
reset()substitute=true test(run()=='stock','substituted enhancement is not claimed')substitute=false
reset()queued=true test(run()=='stock','queued work is not claimed')queued=false
reset()local before=queries now=421 test(run()=='stock' and queries==before,'window early exit')now=200
print('Passed',checks,'quiet opening gun checks')
'''
    subprocess.run([os.environ['VM'],'/dev/stdin'],input=bindings+setup+guard+imports+policy+checks,text=True,check=True,timeout=15)
