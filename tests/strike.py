"""VM=/path/to/native/vm python3 -B tests/strike.py /absolute/nemesis-ai [--baseline].

Compiles the complete shared air module in native FA Lua; engine inputs and order
sinks are mocked. Baseline mode asserts independently reproduced defects.
"""
from pathlib import Path
import argparse
import os
import subprocess

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('mod',type=Path)
parser.add_argument('--baseline',action='store_true')
args=parser.parse_args()
setup=r'''
local n=0
local function check(x,name) assert(x,name) n=n+1 end
local catmeta={}
local function cat(t) return setmetatable(t or {},catmeta) end
function catmeta.__add(a,b) local t=cat() for id in a do t[id]=true end for id in b do t[id]=true end return t end
function catmeta.__sub(a,b) local t=cat() for id in a do if not b[id] then t[id]=true end end return t end
function catmeta.__mul(a,b) local t=cat() for id in a do if b[id] then t[id]=true end end return t end
categories=setmetatable({},{__index=function(t,k) local c=cat() t[k]=c return c end})
categories.ALLUNITS=cat({bomber=true,torp=true,fighter=true,target=true,ship=true})
categories.STRUCTURE=cat({target=true}) categories.MOBILE=cat({bomber=true,torp=true,fighter=true,target=true,ship=true})
categories.LAND=cat({target=true}) categories.AIR=cat({bomber=true,torp=true,fighter=true})
categories.TECH3=cat({fighter=true}) categories.TECH1=cat({bomber=true})
function IsDestroyed(o)return o.destroyed or false end
function EntityCategoryContains(c,id) return c and c[id] or false end
function EntityCategoryFilterDown(c,list) local out={} for _,u in list do if c[u.UnitId] then table.insert(out,u) end end return out end
function ParseEntityCategory(expression)
    if string.find(expression,'UNKNOWN',1,true) then error('unknown category') end
    local out=cat()
    -- Match the runtime's union of comma-separated intersections.
    for group in string.gfind(expression,'[^,]+') do
        local selected
        for name in string.gfind(group,'[^ ]+') do
            local value=rawget(categories,name)
            if value then selected=selected and selected*value or value end
        end
        if selected then out=out+selected end
    end
    return out
end
local now=500
function GetGameTimeSeconds() return now end
function GetTerrainHeight() return -10 end
local function distance(a,b) return math.max(math.abs(a[1]-b[1]),math.abs(a[3]-b[3])) end
local Utils={IsTableEmpty=function(t) return not t or not next(t) end, GetDistanceBetweenPositions=distance,
 GetAngleFromAToB=function() return 0 end, GetAngleDifference=function() return 0 end,
 MoveInDirection=function(p,a,d) return {p[1]+d,0,p[3]} end, ErrorHandler=function() end}
function Utils.SortTableByValue(t,desc)
 local keys={} for k in t do table.insert(keys,k) end
 table.sort(keys,function(a,b) if t[a]==t[b] then return a<b end return t[a]<t[b] end)
 local i=0 return function() i=i+1 local k=keys[i] if k then return k,t[k] end end
end
local Info=setmetatable({refCategoryBomber=cat({bomber=true}),refCategoryTorpBomber=cat({torp=true}),
 refCategoryAirAA=cat({fighter=true}),refCategoryLandFactory=cat(),refCategoryCruiserCarrier=cat(),
 refCategoryStructureAA=cat(),refCategoryGroundAA=cat(),refCategoryAntiAir=cat(),refCategoryTransport=cat(),
 refCategoryCzar=cat(),refCategoryGunship=cat(),refCategoryLandCombat=cat(),
 IsUnitValid=function(u) return u and not u.Dead end, GetUnitHealthPercent=function(u) return u.hp/u.max end,
 GetUnitLifetimeCount=function() return 1 end, GetUnitMassCost=function(u)return u.bp.Economy.BuildCostMass end,
 GetAirThreatLevel=function(wing) return table.getn(wing)*1000 end},
 {__index=function(t,k) local v=string.sub(k,1,11)=='refCategory' and cat() or k t[k]=v return v end})
local Orders={bDontConsiderCombinedArmy=true,reftiLastOrders='q',subrefiOrderType='kind',subrefoOrderUnitTarget='target',
 subreftOrderPosition='pos',refiOrderIssueAttack=3,refiOrderIssueMove=1,refiOrderIssueAggressiveMove=4,refiOrderIssueGroundAttack=13}
local attacks, homes, assigned=0,0,0
local function issue(kind)
 return function(u,target)
  if u.reject then return end
  u.q={{kind=kind,target=kind==3 and target or nil,pos=kind~=3 and target or nil}}
  if kind==3 then attacks=attacks+1 else homes=homes+1 end
 end
end
Orders.IssueTrackedAttack=issue(3) Orders.IssueTrackedMove=issue(1)
Orders.IssueTrackedAggressiveMove=issue(4) Orders.IssueTrackedGroundAttack=issue(13)
local brain={NemesisAI=true,M28AI=true,BrainType='AI',M28Team=1}
function brain:GetArmyIndex()return 1 end
local ground={}
function brain:GetUnitsAroundPoint()return ground end
local function contact(u)
 return {IsSeenNow=function()return not u.hidden and not u.radar end,IsKnownFake=function()return u.fake end,
 IsOnRadar=function()return u.radar end,IsOnOmni=function()return false end,IsOnSonar=function()return false end}
end
local function unit(id,x,hp)
 local u={UnitId=id,pos={x or 0,0,0},hp=hp or 100,max=hp or 100,refiStrikeDamage=200,
  bp={Economy={BuildCostMass=100},Defense={RegenRate=0},CategoriesHash={},Air={MaxAirspeed=10},
  Weapon={{Damage=200,RateOfFire=1,MuzzleSalvoSize=1,WeaponCategory='Bomb',FireTargetLayerCapsTable={Air='Land|Water|Seabed'}}}}}
 function u:GetAIBrain()return brain end
 function u:GetPosition()if self.noPosition then error('unobserved/dead position inspected') end return self.pos end
 function u:GetBlueprint()return self.bp end
 function u:GetHealth()if self.noHealth then error('hidden current hull inspected') end return self.hp end
 function u:GetMaxHealth()return self.max end
 function u:GetCurrentLayer()return self.UnitId=='ship' and 'Water' or (self.UnitId=='fighter' and 'Air' or 'Land') end
 function u:GetBlip()return contact(self) end
 function u:GetFractionComplete()return 1 end
 function u:IsUnitState()return false end
 function u:GetFuelRatio()return 1 end
 return u
end
local function reset()
 attacks,homes,assigned=0,0,0 ground={}
 brain.NemesisBatteries=nil brain.NemesisAirUntil=nil
end
local Team=setmetatable({tAirSubteamData={},tTeamData={{}}},{__index=function(t,k)t[k]=k return k end})
local data={}
Team.tAirSubteamData[1]=data data[Team.reftAirRallyPoint]={0,0,0} data[Team.reftAirAsfSupportPoint]={0,0,0}
data[Team.reftoActiveBomberTargets]={} data[Team.refbFarBehindOnAir]=false
local Map=setmetatable({iMapWaterHeight=0},{__index=function(t,k)t[k]=k return k end}) Map.bIsCampaignMap=false
local intel={}
function Map.GetClosestPlateauOrZeroAndZoneToPosition(p)return 1,p[1]>50 and 2 or 1 end
function Map.GetLandOrWaterZoneData(p)return {},{[Map.refiEnemyTorpDefenceCount]=p[1]>50 and 0 or 10} end
function Map.GetPlayerStartPosition()return {0,0,0}end
local Logic={IsTargetUnderShield=function()return 0 end}
local Conditions={IsLocationInPlayableArea=function()return true end,IsTargetNearActiveNukeTarget=function()return false end}
local Overseer={bNoRushActive=false,bPacifistModeActive=false}
local Profiler={FunctionProfiler=function()end}
local Strategy={Active=function()return false end,Vampirism=function()return false end,LandOwner=function()return brain end}
function import()return Strategy end
local function AddAssigned(target,bomber)
 target.assigned=(target.assigned or 0)+bomber.refiStrikeDamage assigned=assigned+1
end
local function AirTarget(b,u,role)
 if not Info.IsUnitValid(u) or u.fake then return false end
 if role=='fighter' then return u.UnitId=='fighter' end
 return true
end
__active_mods={{uid='6b59d216-57bd-4332-ab08-323a0e459e04'}}
'''
module=(args.mod/'lua/AI/NemesisAir.lua').read_text()
load='\nlocal Bind=(function()\n'+module+'\nreturn Bind\nend)()\n'
bind=r'''
local intercept,strike,sortie=Bind(Utils,Info,Team,Map,Orders,Logic,Conditions,Overseer,Profiler,
 function(u,t)u.intercept=t end,AddAssigned,function()return nil,nil end,AirTarget,'assigned',
 function()return false end,function()return false end,function()return {} end,function()return true end)
'''
baseline=r'''
reset() local b=unit('bomber') b.reject=true local t=unit('target',20,100) local wing={b}
strike(wing,{t},1,false,false)
check(not wing[1] and t.assigned==200,'baseline rejected order consumes aircraft and reserves nonexistent damage')
reset() local b=unit('bomber') local t=unit('target',20,100) t.hidden=true local wing={b}
strike(wing,{t},1,false,false)
check(t.assigned==200,'baseline undetected unit can receive strike')
reset() local b=unit('bomber') local t=unit('target',20,100) b.bp.Weapon[1].FireTargetLayerCapsTable.Air='Air' local wing={b}
strike(wing,{t},1,false,false)
check(t.assigned==200,'baseline incompatible weapon still receives ground strike assignment')
'''
fixed=r'''
do
 reset()
 local big,group,reads=unit('target',250,25600),{},0
 for i=1,128 do
  local u=unit('bomber',i)
  function u:GetBlueprint()reads=reads+1 return self.bp end
  group[i]=u
 end
 strike(group,{big},1,false,false)
 print('128 aircraft, bomber blueprint lookups',reads,'accepted',assigned)
 check(assigned==128 and not group[1] and big.assigned==25600,'dense wing reserves only accepted damage')
 check(reads==128,'one weapon lookup per bomber for a single target')
 reset()
 local far,near,tie,rejected=unit('bomber',60),unit('bomber',48),unit('bomber',52),unit('bomber',49)
 rejected.reject=true
 group={far,near,rejected,tie}
 strike(group,{unit('target',50,200)},1,false,false)
 check(assigned==1 and near.q and not tie.q and group[1]==far and group[2]==rejected and group[3]==tie and not group[4],
       'stable distance ties, rejected closer bomber and original unused wing order')
 reset()
 local close,blocked,backup=unit('bomber',5),unit('bomber',4),unit('bomber',3)
 blocked.bp.Weapon[1].FireTargetLayerCapsTable.Air='Air'
 group={close,blocked,backup}
 strike(group,{unit('target',5,400)},1,false,false)
 check(assigned==2 and group[1]==blocked and not group[2] and backup.q,'incompatible bomber remains available')
end

reset() local b=unit('bomber') local t=unit('target',20,100) local wing={b}
strike(wing,{t},1,false,false)
check(not wing[1] and t.assigned==200 and attacks==1,'accepted compatible bomber strike retains standard accounting')
reset() local b=unit('bomber') b.reject=true local t=unit('target',20,100) local wing={b}
strike(wing,{t},1,false,false)
check(wing[1]==b and not t.assigned and attacks==0,'rejected order preserves aircraft and damage budget')
reset() local b=unit('bomber') local t=unit('target',20,100) t.hidden=true t.noPosition=true local wing={b}
strike(wing,{t},1,false,false)
check(wing[1]==b and not t.assigned,'undetected target properties never accessed')
reset() local b=unit('bomber') local t=unit('target',20,100) t.Dead=true t.noPosition=true local wing={b}
strike(wing,{t},1,false,false)
check(wing[1]==b,'dead target properties never accessed')
reset() local b=unit('bomber') b.Dead=true b.noPosition=true local t=unit('target',20,100) local wing={b}
strike(wing,{t},1,false,false) check(not wing[1] and not t.assigned,'dead aircraft safely removed')
reset() local b=unit('bomber') local t=unit('target',20,100) t.fake=true t.noPosition=true local wing={b}
strike(wing,{t},1,false,false) check(wing[1]==b,'fake contact rejected before properties')
reset() local b=unit('bomber') local t=unit('target',20,100) t.radar=true t.noHealth=true local wing={b}
strike(wing,{t},1,false,false) check(not wing[1],'radar strike uses maximum hull rather than hidden current health')
reset() local b=unit('bomber') local t=unit('target',20,100) b.bp.Weapon[1].FireTargetLayerCapsTable.Air='Air' local wing={b}
strike(wing,{t},1,false,false) check(wing[1]==b and not t.assigned,'incompatible target layer preserves bomber')
for _,flag in {'ManualFire','DummyWeapon','FireOnDeath','EnabledByEnhancement','CannotAttackGround'} do
 reset() local b=unit('bomber') b.bp.Weapon[1][flag]=true local t=unit('target',20,100) local wing={b}
 strike(wing,{t},1,false,false) check(wing[1]==b and not t.assigned,'nonautonomous weapon rejected '..flag)
end
reset() local b=unit('bomber') b.bp.Weapon[1].TargetRestrictOnlyAllow='AIR' local t=unit('target',20,100) local wing={b}
strike(wing,{t},1,false,false) check(wing[1]==b,'only-allow restriction respected')
reset() local b=unit('bomber') b.bp.Weapon[1].TargetRestrictDisallow='LAND' local t=unit('target',20,100) local wing={b}
strike(wing,{t},1,false,false) check(wing[1]==b,'disallow restriction respected')
reset() local b=unit('bomber') b.bp.Weapon[1].TargetRestrictDisallow='UNKNOWN' local t=unit('target',20,100) local wing={b}
strike(wing,{t},1,false,false) check(wing[1]==b,'unparseable restriction fails conservatively')
reset() local b=unit('bomber') local t=unit('target',20,100) t.MyShield={GetMaxHealth=true} local wing={b}
strike(wing,{t},1,false,false) check(not wing[1],'incomplete shield interface is safe')
reset() local b=unit('bomber') local t=unit('target',20,100) t.MyShield={GetMaxHealth=function()return 1000 end,GetHealth=function()return 0 end} local wing={b}
strike(wing,{t},1,false,false) check(not wing[1] and attacks==1,'depleted visible shield does not demand nonexistent durability')
reset() local b1,b2=unit('bomber'),unit('bomber',1) local t=unit('target',20,100) local wing={b1,b2}
strike(wing,{t},1,false,false) check(table.getn(wing)==1 and assigned==1,'minimum sufficient bomber allocation avoids overkill')
reset() local b1,b2=unit('bomber'),unit('bomber',1) b1.reject=true local t=unit('target',20,100) local wing={b1,b2}
strike(wing,{t},1,false,false) check(wing[1]==b1 and assigned==1,'one rejected aircraft does not block another accepted aircraft')
reset() local b=unit('bomber') local t=unit('target',20,100) t.assigned=100 local wing={b}
strike(wing,{t},1,false,false) check(wing[1]==b and assigned==0,'existing expected lethal damage prevents reinforcements')
reset() local bs={} for i=1,8 do bs[i]=unit('torp',i) end
local near,far=unit('ship',20,100),unit('ship',100,100)
strike(bs,{near,far},1,false,false)
check(near.assigned==400 and far.assigned==200,'torpedo-defense budget is recomputed for each target zone')
reset() local b=unit('bomber') local t=unit('target',20,100) t.radar=true t.noHealth=true
 t.MyShield={GetMaxHealth=function()return 50 end,GetHealth=function()error('hidden shield charge inspected')end}
local wing={b} strike(wing,{t},1,false,false) check(not wing[1],'radar target uses maximum shield capacity without hidden charge')
reset() local b=unit('bomber') local near,valuable=unit('target',20,100),unit('target',30,100)
valuable.bp.Economy.BuildCostMass=1000 local wing={b} strike(wing,{near,valuable},1,false,false)
check(valuable.assigned==200 and not near.assigned,'effective visible strategic value can outrank small distance advantage')
reset() local b1,b2=unit('bomber'),unit('bomber',1) local t=unit('target',200,100) t.max=1000 t.bp.Defense.RegenRate=10
local wing={b1,b2} strike(wing,{t},1,false,false)
check(assigned==2,'expected regeneration during flight is budgeted')
reset() local b=unit('bomber') local t=unit('target',20,100) t.hidden=true t.noPosition=true
local wing={b} intercept(wing,{t},1,1,{},false,false)
check(wing[1]==b and not b.intercept,'interceptor cache rejects unobserved target before position access')
reset() local b=unit('bomber') b.Dead=true b.noPosition=true local t=unit('fighter',20,100)
local wing={b} intercept(wing,{t},1,1,{},false,false)
check(not wing[1],'interceptor cache drops dead fighter before position caching')
reset() local bs={} for i=1,10 do bs[i]=unit('fighter',i) bs[i].bp.Weapon[1]={Damage=50,RateOfFire=1,WeaponCategory='Anti Air',CannotAttackGround=false,
 FireTargetLayerCapsTable={Air='Air|Land'},TargetRestrictOnlyAllow='AIR,LAND,STRUCTURE'} end
for i=1,3 do ground[i]=unit('target',30+i,100) end
Map.GetLandOrWaterZoneData=function()return {},{} end
sortie(1,1,'fighter',bs)
check(attacks==3 and homes==4,'actual weapon output stops ground strafe once three targets are covered and preserves home reserve')
reset() local bs={} for i=1,10 do bs[i]=unit('fighter',i) end
data.FARemAirSorties={fighter={point={30,0,0},targets={},recheck=999,lanes={}}}
sortie(1,1,'fighter',bs)
check(attacks==0,'empty cached lanes safely release sortie rather than divide by zero')
-- Rebind after adding light target categories. The ordinary strafe policy
-- above protects the home reserve and still has a separate flight budget.
categories.SCOUT.scout=true categories.LAND.scout=true categories.MOBILE.scout=true
categories.MASSEXTRACTION.mex=true
Map.iMapSize=1024
brain.NemesisPersonality='nemesisai'
brain.NemesisSweepAt=0
Strategy.LandDuel=function()return not brain.other end
local dangerous=false
local function bindPatrol()
 local _,_,fn=Bind(Utils,Info,Team,Map,Orders,Logic,Conditions,Overseer,Profiler,
 function() end,AddAssigned,function()return nil,nil end,AirTarget,'assigned',
 function()return false end,function()return dangerous end,function()return {} end,function()return true end)
 return fn
end
local sweep=bindPatrol()
local function patrol(target,change)
 reset()
 brain.NemesisPatrol=nil
 data.FARemAirSorties=nil
 ground={target}
 local f=unit('fighter',1)
 f.bp.Weapon[1]={Damage=45,RateOfFire=2,WeaponCategory='Anti Air',CannotAttackGround=false,
    FireTargetLayerCapsTable={Air='Air|Land'}}
 if change then change(f) end
 local rest=sweep(1,1,'fighter',{f})
 return attacks,table.getn(rest)
end
categories.TECH3.fighter=nil
local testTarget=unit('scout',75,35)
check(patrol(testTarget,function(f)f.bp.Weapon[1].TargetRestrictOnlyAllow='AIR,LAND,STRUCTURE' end)==1,'comma-separated weapon eligibility')
check(patrol(testTarget,function(f)f.bp.Weapon[1].TargetRestrictOnlyAllow='LAND STRUCTURE' end)==0,'intersect tags within a single alternative')
check(patrol(testTarget,function(f)f.bp.Weapon[1].TargetRestrictDisallow='NAVAL,SCOUT,STRUCTURE' end)==0,'comma-separated exclusions')
local fired,left=patrol(unit('scout',102,30))
check(fired==1 and left==0,'single spare interceptor can finish scouted target')
check(patrol(unit('mex',248,290))==1,'unprotected extractor')
for _,flag in {'hidden','radar','fake','Dead'} do
 local u=unit('scout',100,35) u[flag]=true u.noPosition=true u.noHealth=true
 check(patrol(u)==0,'no illicit target '..flag)
end
for _,flag in {'ManualFire','DummyWeapon','CannotAttackGround','FireOnDeath'} do
 check(patrol(unit('scout',34),function(f)f.bp.Weapon[1][flag]=true end)==0,'blocked weapon '..flag)
end
for _,flag in {'refbProjectilesMeanShouldRefuel','refbSpecialMicroActive'} do
 check(patrol(unit('scout',34),function(f)f[Info[flag]]=true end)==0,'worker busy '..flag)
end
check(patrol(unit('scout',100),function(f) f.bp.Weapon[1].FireTargetLayerCapsTable.Air='Air' end)==0,'no land damage')
dangerous=true check(patrol(unit('scout',12))==0,'unsafe flight') dangerous=false
brain.other=true check(patrol(unit('scout',12))==0,'outside duel') brain.other=nil
local count,freed=patrol(unit('scout',12),function(f) f.reject=true end)
check(count==0 and freed==1,'rejected attack releases fighter')
-- An unsafe group may hide a reachable target behind it in the ranking.
reset()
brain.NemesisPatrol=nil data.FARemAirSorties=nil
local safe=unit('scout',256,35)
for i=1,6 do
 local protected=unit('scout',i,35)
 protected.MyShield={GetMaxHealth=function()return 300 end}
 table.insert(ground,protected)
end
table.insert(ground,safe)
local far,near=unit('fighter',2),unit('fighter',231)
for _,u in {far,near} do
 u.bp.Weapon[1]={Damage=50,RateOfFire=2,WeaponCategory='Anti Air',FireTargetLayerCapsTable={Air='Air|Land'}}
end
local reserve=sweep(1,1,'fighter',{far,near})
check(attacks==1 and near.q and near.q[1].target==safe,'seventh safe target and nearest fighter')
check(reserve[1]==far and not reserve[2],'preserve distant reserve')
-- Before ACU death, only the uncommitted interceptors in a long duel
-- can peel off to harass a confirmed T1 target.
brain.NemesisSweepAt=nil
Overseer.refiDistanceToNearestEnemyBase='separation'
brain.separation=816
Info.refCategoryAirAA.inty=true
categories.TECH1.inty=true
for _,id in {'bot','builder','flak','scout','mex'} do
 categories.TECH1[id]=true categories.LAND[id]=true categories.MOBILE[id]=true
end
categories.ANTIAIR.flak=true categories.ENGINEER.builder=true
data[Team.refbHaveAirControl]=true
sweep=bindPatrol()
local function harass(n,edit)
 reset()
 data.FARemAirSorties=nil brain.NemesisPatrol=nil
 local first=unit('bot',73,800)
 ground={first}
 local flight={}
 for i=1,n do
  local plane=unit('inty',i)
  plane.bp.Weapon[1]={Damage=40,RateOfFire=1,WeaponCategory='Anti Air',CannotAttackGround=false,
      FireTargetLayerCapsTable={Air='Air|Land'}}
  flight[i]=plane
 end
 if edit then edit(first,flight) end
 local rest=sweep(1,1,'fighter',flight)
 return attacks,table.getn(rest),flight[1].q and flight[1].q[1].target
end
local hits,left,chosen=harass(4)
check(hits==4 and left==0 and chosen.UnitId=='bot','four idle T1 interceptors')
local cachedWing
harass(4,function(target,flight)cachedWing=flight end)
ground[1].MyShield={GetMaxHealth=function()return 1000 end}
local oldHits=attacks
local rest=sweep(1,1,'fighter',cachedWing)
check(attacks==oldHits and table.getn(rest)==4,'newly shielded cached target skipped')
check(harass(3)==0,'keep a small reserve')
check(harass(7)==4,'no more than four')
check(harass(4,function(u)u.hp=45 end)==1,'one pass covers weak target')
check(harass(4,function(u)u.assigned=801 end)==0,'already covered')
check(harass(4,function(u)u.fake=true end)==0,'reject fake')
check(harass(4,function(u)u.hidden=true u.noHealth=true u.noPosition=true end)==0,'reject stale contact')
check(harass(4,function(u)u.radar=true u.noHealth=true end)==0,'reject radar only')
check(harass(4,function(u)u.UnitId='flak' end)==0,'reject AA')
check(harass(4,function(u)u.UnitId='exp' end)==0,'reject other tech')
check(harass(4,function(u)u.MyShield={GetMaxHealth=function()return 1000 end} end)==0,'reject shielded')
check(harass(4,function(u,f)f[1].hp=10 end)==0,'preserve damaged fighter')
check(harass(4,function(u,f)f[1].GetFuelRatio=function()return 0.1 end end)==0,'preserve fuel reserve')
check(harass(4,function(u,f)for _,a in f do a.bp.Weapon[1].CannotAttackGround=true end end)==0,'no land capability')
hits,left,chosen=harass(4,function(u)ground[2]=unit('builder',90,800)end)
check(chosen and chosen.UnitId=='builder','prefer exposed engineer')
hits,left=harass(4,function(u,f)for _,a in f do a.reject=true end end)
check(hits==0 and left==4,'release rejected interceptor orders')
brain.separation=410 check(harass(4)==0,'close start') brain.separation=816
brain.other=true check(harass(4)==0,'other ownership') brain.other=nil
dangerous=true check(harass(4)==0,'unsafe path') dangerous=false
data[Team.refbHaveAirControl]=false check(harass(4)==2,'preserve two when contested')
data[Team.refbFarBehindOnAir]=true check(harass(4)==0,'preserve air defense') data[Team.refbFarBehindOnAir]=false
check(harass(4,function()data.FARemAirSorties={fighter={targets={unit('fighter',66)}}} end)==0,'active air contact takes priority')
__active_mods={} sweep=bindPatrol()
check(harass(4)==0,'no modded fighter weapons')
brain.NemesisSweepAt=0

check(patrol(unit('scout',12))==0,'HitEverything absent')
'''
program=setup+load+bind+(baseline if args.baseline else fixed)+"\nprint('Passed',n,'strike checks')\n"
subprocess.run([os.environ['VM'],'/dev/stdin'],input=program,text=True,check=True)
