"""Exercise defender state, radar-only fighter contacts and ordinary damage costs in FA Lua."""
import os
from pathlib import Path
import subprocess
import sys


root = Path(sys.argv[1])
VM = os.environ['VM']

COMMON = r'''
local checks = 0
local function check(ok, label) checks=checks+1 assert(ok,label) end
local definitions,mt = {},{}
local function category(fn) return setmetatable({fn=fn},mt) end
mt.__add=function(a,b)return category(function(d)return a.fn(d) or b.fn(d)end)end
mt.__mul=function(a,b)return category(function(d)return a.fn(d) and b.fn(d)end)end
mt.__sub=function(a,b)return category(function(d)return a.fn(d) and not b.fn(d)end)end
local categories=setmetatable({},{__index=function(t,k)
    local c=category(function(d)return d[k]end)rawset(t,k,c)return c
end})
local function EntityCategoryContains(c,id)return c.fn(definitions[type(id)=='table' and id.UnitId or id] or {})end
local function EntityCategoryFilterDown(c,units)
    local result={} for _,u in units do if EntityCategoryContains(c,u.UnitId)then table.insert(result,u)end end return result
end
local function refs(t)return setmetatable(t or {},{__index=function(_,k)return k end})end
local function GetGameTimeSeconds()return 100 end
local function IsDestroyed(u)return not u or u.Dead end
local M28Profiler=refs({FunctionProfiler=function()end})
'''

DODGE = r'''
local ScenarioInfo={Options={}}
local attempts=0
local M28UnitInfo=refs({refCategoryLandScout=categories.SCOUT,refCategoryEngineer=categories.ENGINEER,
    refCategoryIndirect=categories.INDIRECTFIRE,refCategoryLightAttackBot=categories.BOT,
    refCategoryLandExperimental=categories.LAND*categories.EXPERIMENTAL,refCategoryYthotha=categories.YTHOTHA,
    refCategorySkirmisher=categories.SKIRMISHER,
    IsUnitValid=function(u)return u and not u.Dead end,GetUnitMassCost=function()return 1000 end,
    IsUnitUnderwater=function()return false end,GetUnitSpeed=function()return 0 end})
local M28Utilities={IsTableEmpty=function(t)return not t or not next(t)end,
    GetDistanceBetweenPositions=function(a,b)return math.abs(a[1]-b[1])end}
local M28Orders=refs({reftiLastOrders='M28OrdersLastOrders',refiOrderCount='M28OrdersCount',subrefiOrderType=1,
    subreftOrderPosition=2,subrefoOrderUnitTarget=3,refiOrderIssueAttack=3,refiOrderIssueMove=1})
local M28ACU,M28Map,M28Economy,M28Conditions=refs(),refs(),refs(),refs()
local function DodgeShot()attempts=attempts+1 end
local AltDodgeShot=DodgeShot
local refiMaxUnitsToDodgeMicroAtOnce,refiCurUnitsDodging='maxDodge','curDodge'
local brain={M28AI=true,NemesisAI=true}
local function unit(id,x)
    local u={UnitId=id,pos={x,0,0},M28OrdersCount=1,M28OrdersLastOrders={{1,{100,0,0}}}}
    function u:GetAIBrain()return brain end
    function u:GetPosition()return self.pos end
    function u:GetHealth()return 10000 end
    function u:GetFractionComplete()return 1 end
    function u:IsUnitState()return false end
    function u:GetBlueprint()return {SizeX=0.5,SizeZ=0.5,Physics={MaxSpeed=4},Defense={Shield={ShieldSize=5}}}end
    return u
end
definitions.gun={LAND=true,MOBILE=true}
definitions.tank={LAND=true,MOBILE=true}
definitions.shield={LAND=true,MOBILE=true,SHIELD=true}
definitions.exp={LAND=true,MOBILE=true,EXPERIMENTAL=true}
definitions.command={COMMAND=true}
local attacker=unit('gun',0)
attacker.M28OrdersCount=nil attacker.M28OrdersLastOrders=nil
setmetatable(attacker,{__index=function(_,k)
    if k=='MyShield' or k=='M28OrdersCount' then error('attacker state used to evaluate defender: '..k)end
end})
local target,area
local function GetUnitsInRect()return area end
local function Rect()return {}end
local weapon={Blueprint={WeaponCategory='Direct Fire',Damage=500,DamageRadius=0,MuzzleVelocity=25}}
function weapon:GetCurrentTarget()return target end
function weapon:GetCurrentTargetPos()return target.pos end
function weapon:BeenDestroyed()return false end
local function shield(hp)return {GetHealth=function()return hp end}end
local function attempt(id,ownShield,aoe)
    target=unit(id,100) target.MyShield=ownShield
    area={target} weapon.Blueprint.DamageRadius=aoe and 1 or 0
    weapon.Blueprint.FiringTolerance=aoe and 0.5 or 0
    attempts=0 ConsiderDodgingShot(attacker,weapon) return attempts
end
'''
DODGE_CASES = r'''
check(attempt('shield',shield(10),false)==0,'active target shield suppresses dodge without reading attacker')
check(attempt('shield',shield(0),false)==1,'depleted target shield permits dodge')
check(attempt('shield',nil,false)==1,'missing target shield permits dodge')
check(attempt('tank',nil,false)==1,'ordinary unshielded target dodges')
check(attempt('tank',shield(10),true)==0,'area target uses own active shield')
check(attempt('tank',shield(0),true)==1,'area target depleted shield permits dodge')
check(attempt('tank',nil,true)==1,'area target missing shield permits dodge')
local opponent=unit('command',0)
local function orders(M28OrdersLastOrders,M28OrdersCount)
    target=unit('exp',100) target.M28OrdersLastOrders,target.M28OrdersCount=M28OrdersLastOrders,M28OrdersCount
    weapon.Blueprint.DamageRadius=0 attempts=0
    ConsiderDodgingShot(attacker,weapon) return attempts
end
check(orders({{1,{100,0,0}},{3,nil,opponent}},2)==0,'defender final attack order protects engagement')
check(orders({{3,nil,opponent},{1,{100,0,0}}},2)==1,'defender final move order permits dodge')
check(orders({},2)==1,'missing defender final record is safe')
print('Passed',checks,'defender-state checks')
'''

DAMAGE = r'''
local contacts,reports,originalHits,originalShields,categoryChecks=0,0,0,0,0
local entityContains=EntityCategoryContains
EntityCategoryContains=function(c,id)categoryChecks=categoryChecks+1 return entityContains(c,id)end
local M28UnitInfo={refCategoryFixedT3Arti=categories.ARTILLERY,refCategoryExperimentalArti=categories.EXPERIMENTAL,
    refCategoryFixedT2Arti=categories.TECH2,refCategoryT3MobileArtillery=categories.TECH3,refCategorySML=categories.NUKE}
local Strategy={BatteryContact=function(_,u)contacts=contacts+1 return u and u.visible end}
local M28Building={NemesisReportBattery=function()reports=reports+1 end}
local function import(path)
    if string.find(path,'NemesisStrategy')then return Strategy end
    return {RecoveryHull={}}
end
local function OnShieldBubbleDamaged()originalShields=originalShields+1 end
local function ProjectileCreated()end
local function OnDamaged()originalHits=originalHits+1 end
local brain={NemesisAI=true,GetArmyIndex=function()return 1 end}
local function unit(id)
    return {UnitId=id,GetAIBrain=function()return brain end,BeenDestroyed=function()return false end}
end
definitions.tank={} definitions.gun={ARTILLERY=true} definitions.nuke={NUKE=true,STRUCTURE=true}
local victim,ordinary,gun,nuke=unit('tank'),unit('tank'),unit('gun'),unit('nuke')
gun.visible=true nuke.visible=true
'''
DAMAGE_CASES = r'''
for i=1,10000 do OnDamaged(victim,ordinary)end
check(contacts==0 and reports==0 and originalHits==10000,'ordinary hits skip all visibility work and preserve callbacks')
check(categoryChecks==2,'ordinary blueprint classification cached')
for i=1,10000 do OnShieldBubbleDamaged({Owner=victim},ordinary)end
check(contacts==0 and originalShields==10000,'ordinary shield hits skip visibility work and preserve callbacks')
OnDamaged(victim,gun)check(contacts==1 and reports==1,'visible artillery still reported')
gun.visible=false OnDamaged(victim,gun)check(contacts==2 and reports==1,'hidden artillery still rejected')
OnDamaged(victim,{Launcher=nuke,BeenDestroyed=function()return false end})
check(contacts==3 and reports==2,'projectile launcher still resolved for nuclear hit')
OnDamaged(victim,{BeenDestroyed=function()return false end})
check(contacts==3 and reports==2,'missing launcher safe')
print('Passed',checks,'damage-dispatch checks; ordinary hits=10000 visibility checks=0')
'''

RADAR = r'''
local callbacks,healthReads,cargoReads,blueprintCalls=0,0,0,0
local function import()return {}end
local brain={GetArmyIndex=function()return 1 end}
definitions.fighter={AIR=true,ANTIAIR=true}
definitions.transport={AIR=true,TRANSPORTATION=true}
local function unit(id,enemy)
    local u={UnitId=id,EntityId=enemy and 2 or 1,pos={0,0,0},seen=true,hp=100,cargo={true}}
    function u:GetAIBrain()return brain end
    function u:GetPosition()return self.pos end
    function u:BeenDestroyed()return false end
    function u:GetBlip()
        local owner=self
        return {IsKnownFake=function()return owner.fake end,IsMaybeDead=function()return false end,
            IsSeenNow=function()return owner.seen end,IsOnRadar=function()return owner.radar end}
    end
    function u:GetHealth()assert(self.seen,'radar hull read')healthReads=healthReads+1 return self.hp end
    function u:GetCargo()assert(self.seen,'radar cargo read')cargoReads=cargoReads+1 return self.cargo end
    return u
end
local target=unit('transport',true)
local info={IsUnitValid=function(u)return u and not u.Dead end,refCategoryCzar=categories.CZAR,
    refCategoryAirAA=categories.ANTIAIR,refCategoryAntiAir=categories.ANTIAIR,refCategoryTransport=categories.TRANSPORTATION}
function info.GetAirThreatLevel(units,enemy,air,ground,toGround,nonCombat,torps,blueprint)
    if not enemy then return 100 end
    if blueprint then blueprintCalls=blueprintCalls+1 return 100 end
    local t=units[1] t:GetHealth() t:GetCargo() return t.hp
end
local utils={IsTableEmpty=function(t)return not t or not next(t)end,
    GetDistanceBetweenPositions=function(a,b)return math.abs(a[1]-b[1])end,
    SortTableByValue=function(t)return t end}
local team={tTeamData={{threat=0}},refiEnemyAirToGroundThreat='threat',reftAirAsfSupportPoint='start',
    tAirSubteamData={{start={0,0,0}}}}
local function targetWithFighter()callbacks=callbacks+1 end
'''
RADAR_CASES = r'''
local assign=Bind(utils,info,team,{}, {}, {}, {}, {},M28Profiler,targetWithFighter)
local function run(seen,radar,cargo,hp)
    target.seen,target.radar,target.cargo,target.hp=seen,radar,cargo,hp
    callbacks,healthReads,cargoReads,blueprintCalls=0,0,0,0
    local pool={}for i=1,20 do pool[i]=unit('fighter')end
    assign(pool,{target},1,1,{},false,false)
    return callbacks
end
check(run(false,true,{true},1)==1,'radar transport uses blueprint threat without cargo preference')
check(healthReads==0 and cargoReads==0 and blueprintCalls==1,'no radar health or cargo getter called')
check(run(false,true,{},10000)==1,'radar result independent of hidden hull and cargo')
check(run(true,true,{},100)==1 and healthReads==1,'visible empty transport uses live hull')
check(run(true,true,{true},100)==11 and healthReads==1,'visible loaded transport retains reinforcement passes with one strength read')
check(run(false,false,{true},100)==0 and healthReads==0 and cargoReads==0,'lost contact ignored')
print('Passed',checks,'fighter radar-intel checks')
'''

BLUEPRINT = r'''
local M28Map={refPathingTypeAir='Air'}
local M28Utilities={}
local refCategoryAirAA,refCategoryBomber,refCategoryGunship=categories.ANTIAIR,categories.BOMBER,categories.GROUNDATTACK
local refCategoryAirScout=categories.SCOUT
local __blueprints={transport={BlueprintId='transport',Physics={MotionType='RULEUMT_Air'},Economy={BuildCostMass=100}}}
definitions.transport={AIR=true,TRANSPORTATION=true}
local target=setmetatable({UnitId='transport'},{__index=function(_,key)
    error('blueprint-only threat inspected live target '..key)
end})
'''

for layout in ('lua/AI', 'hook/mods/m28-variant/lua/AI'):
    micro=(root/layout/'M28Micro.lua').read_text()
    start=micro.index('function ConsiderDodgingShot(')
    end=micro.find('\nfunction ',start+10)
    if end < 0:
        end=micro.index('\n-- Same',start) if '\n-- Same' in micro[start:] else len(micro)
    # Shared parts can be followed by comments and a lexical do block.
    end=min(end,micro.find('\n-- Match the adjacent',start) if '\n-- Match the adjacent' in micro[start:] else end)
    if layout.startswith('hook'):
        start=micro.index('local inheritedShot = ConsiderDodgingShot')
        block='function ConsiderDodgingShot() return 177 end\n'+micro[start:end]+r'''
brain.NemesisAI=false
target=unit('tank',100)
check(ConsiderDodgingShot(attacker,weapon)==177,'original callback for ordinary M28 defender')
target=nil
check(ConsiderDodgingShot(attacker,weapon)==177,'original callback for untargeted mixed fire')
brain.NemesisAI=true
'''
    else:
        block=micro[start:end]
    events=(root/layout/'M28Events.lua').read_text()
    start=events.index("    local Strategy = import('/mods/nemesis-ai/lua/AI/NemesisStrategy.lua')",events.index('local function hostile'))
    damage=events[events.rfind('\ndo\n',0,start):]
    print('Intel safety:',layout,flush=True)
    for script in (COMMON+DODGE+block+DODGE_CASES,COMMON+DAMAGE+damage+DAMAGE_CASES):
        subprocess.run([VM,'/dev/stdin'],input=script,text=True,check=True,timeout=20)

air=(root/'lua/AI/NemesisAir.lua').read_text()
subprocess.run([VM,'/dev/stdin'],input=COMMON+RADAR+air+RADAR_CASES,text=True,check=True,timeout=20)
info=(root/'lua/AI/M28UnitInfo.lua').read_text()
def function(name):
    start=info.index('function '+name+'(')
    return info[start:info.index('\nfunction ',start+10)]
subprocess.run([VM,'/dev/stdin'],input=COMMON+BLUEPRINT+function('GetUnitPathingType')+
               function('GetAirThreatLevel')+r'''
check(GetAirThreatLevel({target},true,true,false,true,true,true,true)==100,
    'actual blueprint threat API reads no dynamic target state')
print('Passed',checks,'native blueprint threat checks')
''',text=True,check=True,timeout=20)
