"""Check single-update focused fire and ordinary-controller ownership in FA Lua."""
import os
from pathlib import Path
import subprocess
import sys

root=Path(sys.argv[1])
for layout in ('lua/AI','hook/mods/m28-variant/lua/AI'):
    source=(root/layout/'M28Land.lua').read_text()
    start=source.index('-- Synchronize an immediate finishing shot.')
    policy=source[start:source.index('-- Nemesis strategy, shared by standalone and mixed skirmishes.',start)]
    start=source.index('    ManageCombatUnitsInLandZone = function(')
    wrapper=source[start:source.index('    -- Paths store zone numbers.',start)]
    assert wrapper.count('units=NemesisConvergeCommander(team,units,now)')==1
    code=r'''
local checks,now,attacks,clears,queries,reads=0,100,0,0,0,0
local function test(v,label)checks=checks+1 assert(v,label)end
local function cat(fn)
 local c={fn=fn}return setmetatable(c,{__sub=function(a,b)return cat(function(x)return a.fn(x) and not b.fn(x)end)end})
end
local categories=setmetatable({},{__index=function(t,k)local c=cat(function(x)return x[k]end)rawset(t,k,c)return c end})
local defs={tank={DIRECTFIRE=true,TECH2=true},acu={COMMAND=true},t3={DIRECTFIRE=true,TECH3=true},
 exp={DIRECTFIRE=true,EXPERIMENTAL=true},worker={DIRECTFIRE=true,ENGINEER=true},scout={DIRECTFIRE=true,SKIRMISHER=true}}
local function EntityCategoryContains(c,id)return c.fn(defs[id] or {})end
local brain={NemesisAI=true,M28AI=true,BrainType='AI',NemesisPersonality='nemesisai',M28Team=1}
local owner=brain
local M28Map,M28Overseer={},{}
local roster={}
local M28Team={tTeamData={{M28EnemyACUs=roster}},reftEnemyACUs='M28EnemyACUs'}
local M28UnitInfo={refCategoryMobileDFLand=categories.DIRECTFIRE,refCategorySkirmisher=categories.SKIRMISHER,
 refCategoryAbsolver=categories.ABSOLVER,refbSpecialMicroActive='M28UnitSpecialMicroActive',
 refiTimeLastTriedRetreating='M28UnitTimeLstRetr',refiDFRange='M28UDFR',refiIndirectRange='M28UIR'}
local M28Orders={bDontConsiderCombinedArmy=true,reftiLastOrders='M28OrdersLastOrders',subrefiOrderType=1,
 subrefoOrderUnitTarget=3,refiOrderIssueMove=1,refiOrderIssueAggressiveMove=4,refiOrderIssueAttack=3}
local refoAssignedUnitToGuard,refiRaidingTargetZone='M28LAMAAToG','M28LRdTr'
local M28Utilities={GetDistanceBetweenPositions=function(a,b)return math.abs(a[1]-b[1])end}
local M28Conditions={IsTargetNearActiveNukeTarget=function()return brain.nuke end}
local M28Logic={IsShotBlocked=function(u,t)return u.blocked end}
local function readable(u)if u.enemy and not u.visible then reads=reads+1 error('hidden current state')end end
local function make(id,hp,x,enemy)
 local u={UnitId=id,hp=hp,max=enemy and 12000 or hp,pos={x,0,0},enemy=enemy,visible=true,M28UDFR=23,M28OrdersLastOrders={{4,{x+50,0,0}}}}
 function u:GetAIBrain()return self.owner or brain end
 function u:GetPosition()readable(self)return self.pos end
 function u:GetHealth()readable(self)return self.hp end
 function u:GetMaxHealth()return self.max end
 function u:GetFractionComplete()return self.complete or 1 end
 function u:IsUnitState(s)readable(self)return self[s]end
 return u
end
local a,b,c=make('tank',1500,0,false),make('tank',1500,1,false),make('tank',1500,-60,false)
local target=make('acu',1400,20,true)
roster[1]=target
local decoy=make('acu',10000,18,true)
roster[3]=decoy
function M28UnitInfo.IsUnitValid(u)return u and not u.Dead end
function M28UnitInfo.IsUnitUnderwater(u)readable(u)return u.underwater end
function M28UnitInfo.GetCurrentAndMaximumShield(u)readable(u)return u.shield or 0,0 end
function M28UnitInfo.GetDeathWeaponDamageAOEAndTable(u)readable(u)return 12000,u.radius or 15,{NukeOuterRingRadius=25}end
function brain:GetUnitsAroundPoint(c,p,r,alliance)
 queries=queries+1 test(c==categories.COMMAND and p==target.pos and r==27 and alliance=='Ally','one allied blast query, no enemy scan')
 return self.friendly and {self.friendly} or {}
end
function M28Orders.IssueTrackedAttack(u,t,q,label,override)
 test(t==target and not q and label=='NemConvergeACU' and not override,'ordinary tracked focus only')
 attacks=attacks+1
 if u.reject then return end
 local current=u.M28OrdersLastOrders and u.M28OrdersLastOrders[1]
 if not current or current[1]~=3 or current[3]~=t then u.M28OrdersLastOrders={{3,nil,t}}end
end
function M28Orders.IssueTrackedClearCommands(u)clears=clears+1 u.M28OrdersLastOrders=nil end
local function GetGameTimeSeconds()return now end
local function import(path)
 if string.find(path,'Strategy')then return {LandOwner=function()if not brain.Human and not brain.M28Easy and not brain.M28IsDefeated and not M28Map.bIsCampaignMap and not M28Overseer.bNoRushActive and not M28Overseer.bPacifistModeActive then return owner end end}end
 return {Visible=function(b,u)return u and u.visible and not u.fake and u.enemy and not u.Dead end}
end
''' + policy+r'''
local all={a,b,c}
local function run(units)return NemesisConvergeCommander(1,units or all,now)end
local function reset()
 a.M28OrdersLastOrders={{4,{50,0,0}}}b.M28OrdersLastOrders={{1,{50,0,0}}}c.M28OrdersLastOrders={{4,{50,0,0}}}
 a.hp=1500 b.hp=1500 a.pos={0,0,0}b.pos={1,0,0}c.pos={-60,0,0}
 target.hp=1400 target.pos={20,0,0}target.shield=nil target.visible=true
end
local rest=run()
test(rest~=all and rest[1]==c and not rest[2],'only accepted in-range pair screened from ordinary controller')
test(a.M28OrdersLastOrders[1][3]==target and b.M28OrdersLastOrders[1][3]==target,'synchronized target')
test(a.M28OrdersLastOrders[1].NemesisConverge==brain,'exact accepted order marked')
local held=a.M28OrdersLastOrders[1]target.hp=1900 rest=run()
test(rest[1]==c and a.M28OrdersLastOrders[1]==held,'firing pair continues through small regen without order churn')
target.hp=2600 local before=clears rest=run()
test(rest==all and clears==before+2 and not a.M28OrdersLastOrders and not b.M28OrdersLastOrders,'next update ends focus without a timer or pursuit')
reset()run()target.visible=false before=clears run()
test(clears==before+2 and reads==0,'visibility loss clears only custom attacks without hidden reads')
reset()run()local replacement={7,nil,{}}a.M28OrdersLastOrders={replacement}target.visible=false before=clears run()
test(a.M28OrdersLastOrders[1]==replacement and clears==before+1,'replacement guard untouched')
reset()run()local first=a.M28OrdersLastOrders[1]a.M28OrdersLastOrders[2]={9}target.visible=false before=clears run()
test(a.M28OrdersLastOrders[1]==first and a.M28OrdersLastOrders[2] and clears==before+1,'appended delegated work untouched')
reset()run()first=a.M28OrdersLastOrders[1]first.iM28AdvanceUntil=now+30 target.visible=false before=clears run()
test(a.M28OrdersLastOrders[1]==first and clears==before+1,'new advance lease untouched')
reset()run()first=a.M28OrdersLastOrders[1]a.M28UnitSpecialMicroActive=true target.visible=false before=clears run()
test(a.M28OrdersLastOrders[1]==first and clears==before+1,'special micro owns replacement phase')a.M28UnitSpecialMicroActive=nil
reset()run()first=a.M28OrdersLastOrders[1]a.owner={}target.visible=false before=clears run()
test(a.M28OrdersLastOrders[1]==first and clears==before+1,'captured or transferred unit untouched')a.owner=nil
reset()a.M28OrdersLastOrders={{3,nil,target}}first=a.M28OrdersLastOrders[1]run()
test(not first.NemesisConverge,'preexisting baseline attack is not claimed')target.visible=false before=clears run()
test(a.M28OrdersLastOrders[1]==first and clears==before+1,'baseline attack is not cancelled by cleanup')
local function reject(o,k,v)
 reset()local old=o[k]o[k]=v local oldAttacks,oldQueries=attacks,queries
 test(run()==all and attacks==oldAttacks,k)o[k]=old
end
for _,k in {'Human','M28Easy','M28IsDefeated','NemesisFallback','NemesisSeaUntil','nuke'}do reject(brain,k,true)end
reject(brain,'NemesisAI',false)reject(brain,'M28AI',false)reject(brain,'BrainType','Human')reject(brain,'NemesisPersonality','nemesisaiturtle')
for _,k in {'bNoRushActive','bPacifistModeActive'}do reject(M28Overseer,k,true)end
reject(M28Map,'bIsCampaignMap',true)
reject(target,'visible',false)reject(target,'fake',true)reject(target,'Attached',true)reject(target,'underwater',true)
reject(target,'hp',1801)reject(target,'max',6000)reject(target,'shield',1000)reject(target,'pos',{22.1,0,0})
for _,k in {'M28UnitSpecialMicroActive','NemesisRecovery','NemesisBattery','M28LAMAAToG','M28LRdTr','Attached'}do reject(a,k,true)end
reject(a,'complete',0.9)reject(a,'hp',974)reject(a,'M28UnitTimeLstRetr',now-7)reject(a,'blocked',true)
reject(a,'M28UDFR',20)reject(a,'M28OrdersLastOrders',{{7}})reject(a,'M28OrdersLastOrders',{{4},{1}})
reject(a,'M28OrdersLastOrders',{{4,iM28AdvanceUntil=now+20}})
for _,id in {'exp','t3','worker','scout','acu'}do reject(a,'UnitId',id)end
reset()roster[3]=nil test(run()==all,'lone commander retains normal range control')
roster[3]=decoy decoy.visible=false test(run()==all and reads==0,'unseen commander cannot trigger focus')
decoy.visible=true decoy.pos={94,0,0} test(run()==all,'other commander out of contact')
decoy.pos={18,0,0}
reset()owner={}test(run()==all,'another army owner')owner=brain
reset()brain.friendly={}test(run()==all,'allied ACU in death blast')brain.friendly=nil
reset()target.radius=0 test(run()==all,'unknown death footprint preserves baseline')target.radius=nil
reset()test(run({a})[1]==a,'no isolated one-tank commitment')
reset()a.reject=true before=clears rest=run()
test(rest==all and clears==before+1 and not b.M28OrdersLastOrders,'partial rejection cannot reserve one shooter')a.reject=nil
reset()a.reject=true b.reject=true local oldAttacks=attacks rest=run()
test(rest==all and attacks==oldAttacks+2,'rejected orders reserve nothing')a.reject=nil b.reject=nil
reset()M28Orders.bDontConsiderCombinedArmy=false test(run()==all,'inactive combined-army units never modified')
a.M28Active=true b.M28Active=true test(run()[1]==c,'own active ordinary AI units allowed')M28Orders.bDontConsiderCombinedArmy=true
reset()local hidden=make('acu',100,-20,true)hidden.visible=false roster[2]=hidden
test(run()[1]==c and reads==0,'hidden weaker contact cannot steal focus or leak state')roster[2]=nil
'''
    code += r'''
local control=function()error('unexpected legacy controller')end
local LandOwner=function()return brain end
local NemesisScreenRecovery=function(units)return units end
local NemesisScreenBattery=function(state,team,units)return units end
local NemesisScreenRelief=function(team,units)return units end
local sendBatteryHunters=function(team,units)return units end
local shellFactory=function(team,units)return units end
local function screenMex(state,team,units,t)
    test(units[1]==c and not units[2],'extractor guard cannot borrow the assigned commander hunters')
    return units
end
local regroup=function(state,team,units) test(units[1]==c and not units[2],'regroup cannot divert assigned shooters') return units end
local FormColumn=function(state,team,plateau,zone,units)return units end
local SplitWing=function(data,state,team,plateau,zone,units)return units end
local NemesisManageCombatUnitsInLandZone=function(data,state,team,plateau,zone,units)return units end
''' + wrapper+r'''
reset()local routed=ManageCombatUnitsInLandZone({}, {},1,1,1,all,nil,nil,false,{},false,{})
test(routed[1]==c and not routed[2],'actual zone wrapper retains unsynchronized units for normal tactics')
test(a.M28OrdersLastOrders[1][3]==target and b.M28OrdersLastOrders[1][3]==target,'actual zone wrapper synchronizes only pair already in range')
print('Passed',checks,'single-update commander convergence checks')
'''
    subprocess.run([os.environ['VM'],'/dev/stdin'],input=code,text=True,check=True,timeout=20)
