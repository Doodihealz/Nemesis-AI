"""Check command ownership and local weapon envelopes in both FA Lua layouts."""
import os
from pathlib import Path
import subprocess
import sys

mod = Path(sys.argv[1])
for layout in (mod/'lua/AI', mod/'hook/mods/m28-variant/lua/AI'):
    source = (layout/'M28Land.lua').read_text()
    def extract(first, after):
        start = source.index('    local function accepted(cmd,target,point,impact,aim)')
        pos = source.index(first, source.rindex('    local reach = {}', 0, start))
        return source[pos:source.index(after, pos)]
    program = """
local count=0
M28Orders={bDontConsiderCombinedArmy=true,IssueTrackedClearCommands=function(u)count=count+1 end}
M28UnitInfo={refbSpecialMicroActive='M28UnitSpecialMicroActive',refiDFRange='M28UDFR'}
local function order(u)return u.first end
""" + extract('    local reach = {}', '    local function scan(brain,origin,now,old)') + extract(
    '    local function safe(front,p)', '    local function usable(brain,p)') + extract(
    '    local function accepted(cmd,target,point,impact,aim)', '    local function handle(front,u,now)') + """
local w={FireTargetLayerCapsTable={Land='Air'},MaxRadius=60,Damage=100}
local bp={Weapon={w,{Damage=900,MaxRadius=130,WeaponCategory='Death',FireTargetLayerCapsTable={Land='Land'}}}}
local unit={UnitId='aironly',GetBlueprint=function()return bp end}
assert(groundRange(unit)==0)
unit.UnitId='dualmode'
w.FireTargetLayerCapsTable.Land='Land|Air'
assert(groundRange(unit)==60)
unit.M28UDFR=70
assert(groundRange(unit)==70)
unit.UnitId='url0304'
w.RangeCategory='UWRC_IndirectFire'
w.MaxRadius=90
w.MinRadius=15
assert(cannon(unit).max==90 and cannon(unit).min==15)
unit.UnitId='brl0307'
w.RangeCategory='UWRC_DirectFire'
w.Label='MissileRack'
w.MaxRadius=70
w.MinRadius=nil
assert(cannon(unit).rocket and cannon(unit).min==10)
local f={danger={{p={0,0,0},r=65},{p={100,0,0},r=75}}}
assert(not safe(f,{64,0,0}) and not safe(f,{80,0,0}) and safe(f,{0,0,79}))
local p={20,0,30}
local move={commandType=2,x=20,z=30}
local shot={commandType=10,x=20,z=30}
local fixed={id=77}
local attack={commandType=10,targetId=77}
assert(accepted(move,fixed,p,nil,p) and accepted(attack,fixed,nil,nil,p))
assert(not accepted(shot,fixed,p,nil,p) and not accepted(shot,fixed,nil,nil,p))
assert(accepted(shot,{mobile=true},nil,nil,p) and accepted(shot,fixed,nil,p,p))
assert(not accepted(move,fixed,{23,0,30},nil,p))
assert(not accepted(attack,{id=9},nil,nil,p) and not accepted(nil,fixed,p,nil,p))
local u={first={},brain={},list={move},M28Active=true,GetAIBrain=function(self)return self.brain end,
    GetCommandQueue=function(self)return self.list end,BeenDestroyed=function()return false end}
local job={order=u.first,brain=u.brain,x=20,z=30,kind=2}
local function relinquish()
    u.NemesisBattery=job
    release(u)
    assert(not u.NemesisBattery)
end
assert(owns(u,job))
u.list[2]=shot
relinquish()
u.list={shot}
relinquish()
u.list={{commandType=2,x=18,z=30}}
relinquish()
u.list={move}
u.brain={}
relinquish()
u.brain=job.brain
u.first={}
relinquish()
u.first=job.order
u.M28UnitSpecialMicroActive=true
relinquish()
assert(count==0)
u.M28UnitSpecialMicroActive=false
relinquish()
assert(count==1)
u.NemesisPauseUntil=20
assert(not pause(u,15))
u.first=nil
assert(not pause(u,15))
u.list={}
assert(pause(u,15) and not pause(u,21))
print('PASS battery order handoff, firing limits and threat envelopes')
"""
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=program, text=True, check=True, timeout=20)

    # Run the actual regroup decision with visible and hidden threats, then
    # let the engine replace or finish the accepted move.
    column = extract('    local function rallyPoint(', '    function NemesisScreenBattery(')
    rally = """
local brain={M28Team=2}
local allowedHere=true
local policy={Allowed=function(b) return b==brain and allowedHere end,
    Seen=function(b,u) return b==brain and not u.hidden end}
local function allowed(b,u) return not u.disabled end
local function distance(a,b) return math.abs(a[1]-b[1]) end
local function order(u) return u.first end
local function groundRange(u) return u.range end
local function usable(b,p) return b==brain and p[1]~=99 end
local function GetTerrainHeight()return 1 end
local function GetSurfaceHeight()return 0 end
local badPath=false
local NavUtils={PathTo=function(layer,p,q)
    if badPath then return {{150,1,0},q},2,48 end
    return {q},1,distance(p,q)
end}
local M28UnitInfo={refCategoryMobileDFLand=10,refCategoryT3PD=100,
    refiTimeLastTriedRetreating='M28UnitTimeLstRetr',GetUnitPathingType=function()return 'Land' end}
local categories={TECH3=3,EXPERIMENTAL=1}
local moves=0
local M28Orders={subrefiOrderType=1,refiOrderIssueMove=1,
    IssueTrackedMove=function(u,goal)
        assert(goal[1]==100)
        u.first={1}
        u.queue={{commandType=2,x=goal[1],z=goal[3]}}
        moves=moves+1
    end}
local function unit(x)
    local v={x=x,UnitId='xrl0403',queue={},brain=brain}
    function v:GetPosition() assert(not self.hidden) return {self.x,1,0} end
    function v:GetAIBrain() return self.brain end
    function v:GetFractionComplete()return 1 end
    function v:IsUnitState()return false end
    function v:IsIdleState()return false end
    function v:BeenDestroyed()return false end
    function v:GetCommandQueue()return self.queue end
    function v:CanPathTo()return not self.blocked end
    return v
end
local tower=unit(190)
tower.range=70
local allies,enemies={},{}
for i=1,10 do enemies[i]=unit(170) allies[i]=unit(100) end
function brain:GetUnitsAroundPoint(cat,p,r,side)
    if cat==100 then return {tower} end
    assert(cat==29)
    if side=='Enemy' then return enemies end
    return allies
end
""" + extract('    local function accepted(cmd,target,point,impact,aim)', '    local function owns(') + column + """
local function reject(field,value)
    local u=unit(140)
    if field then u[field]=value end
    assert(not regroup(u,2,10) and moves==0)
end
reject('UnitId','url0402')
reject('NemesisRecovery',true)
reject('disabled',true)
reject('blocked',true)
reject('M28UnitTimeLstRetr',8)
reject('queue',{{},{}})
allowedHere=false reject() allowedHere=true
badPath=true reject() badPath=false
tower.hidden=true reject() tower.hidden=false
tower.range=50 reject() tower.range=70
enemies[1].hidden=true reject() enemies[1].hidden=false
for _,a in allies do a.x=135 end
reject()
for _,a in allies do a.x=100 a.brain={} end
reject()
for _,a in allies do a.brain=brain end
local u=unit(140)
assert(regroup(u,2,10) and moves==1)
assert(regroup(u,2,16) and moves==1)
u.queue[1].x=101
assert(not regroup(u,2,17))
u.queue[1].x=100
assert(not regroup(u,2,25) and moves==1)
assert(regroup(u,2,46) and moves==2)
print('PASS siege approach, visibility, timing, routes and command ownership')
"""
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=rally, text=True, check=True, timeout=20)

    conditions = (layout/'M28Conditions.lua').read_text()
    fallback = conditions[conditions.index('-- The inherited planner discards both zone lookups'):]
    reserve = """
local tower={UnitId='tower',M28UDFR=70}
local fatboy={UnitId='fatboy',M28UDFR=90,GetFractionComplete=function()return 1 end}
local shared={M28LREUn={tower},ActiveM28Count=1,M28ConstructedExpCount=1}
local M28Team={tTeamData={shared},reftoLongRangeEnemyDFUnits='M28LREUn',
    refiConstructedExperimentalCount='M28ConstructedExpCount',subrefiActiveM28BrainCount='ActiveM28Count'}
local neighbor={NrEnLRT=1,NrEnLRU={tower}}
local state={NrEnLRT=0}
local data={AdjLZ={2}}
local M28Map={subrefiNearbyEnemyLongRangeDFThreat='NrEnLRT',subrefoNearbyEnemyLongRangeDFThreats='NrEnLRU',
    subrefPlateauLandZones='M28PlateauLandZones',subrefLZAdjacentLandZones='AdjLZ',subrefLZTeamData='Subteam',
    refbBaseInSafePosition='ZSafCr',tAllPlateaus={{M28PlateauLandZones={[2]={Subteam={neighbor}}}}}}
local M28UnitInfo={refiDFRange='M28UDFR',refCategoryPD='tower',refCategoryLandExperimental='fatboy',refCategoryIndirect=10}
local M28Overseer={}
local M28Utilities={IsTableEmpty=function(t)return not t or not t[1] end}
local categories={TECH3=3}
local friendly,built,existing=true,1,false
local function EntityCategoryContains(cat,id)return cat==id end
local function GetTeamLifetimeBuildCount(team,units)assert(units==30)return built end
local function import()return {LandOwner=function()return friendly end}end
local function SaveMassForMMLOrMobileT3ArtiForFirebase()return existing,false end
""" + fallback + """
local function check(want,low)
    local save,t3=SaveMassForMMLOrMobileT3ArtiForFirebase(data,state,1,1,low~=false)
    assert(save==(existing or want) and t3==want)
end
check(true)
check(false,false)
existing=true check(false) existing=false
friendly=false check(false) friendly=true
tower.Dead=true check(false) tower.Dead=nil
tower.M28UDFR=50 check(false) tower.M28UDFR=70
shared.M28LREUn[2]=fatboy check(false) shared.M28LREUn[2]=nil
shared.M28ConstructedExpCount=2 check(false) shared.M28ConstructedExpCount=0
shared.ActiveM28Count=3 state.ZSafCr=true check(false)
shared.ActiveM28Count=1 state.ZSafCr=false
built=20 check(false)
built=0 M28Overseer.bUnitRestrictionsArePresent=true check(false)
M28Overseer.bUnitRestrictionsArePresent=false
data.AdjLZ={3} check(false)
state.NrEnLRT=1 state.NrEnLRU={tower} check(true)
print('PASS local and adjacent Ravager response and protected exceptions')
"""
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=reserve, text=True, check=True, timeout=20)

    scan = extract('    local function scan(brain,origin,now,old)', '    local function safe(front,p)')
    targeting = """
local AA,positions,hazards=1,2,3
local policy={Seen=function(b,u)return not u.hidden end}
local function EntityCategoryContains(cat,id)return cat==AA and id=='aa' end
local function groundRange(u)return u.reach end
local function distance(a,b)return math.abs(a[1]-b[1]) end
local function unit(id,x,reach,c)
    local u={UnitId=id,reach=reach}
    function u:GetPosition()assert(not self.hidden) return {x,0,0} end
    function u:GetEntityId()return x end
    function u:GetBlueprint()return {CategoriesHash=c} end
    function u:GetBlip()return self end
    function u:GetFractionComplete()return 1 end
    function u:IsUnitState()return false end
    return u
end
local point=unit('pd',88,70,{STRUCTURE=true,DIRECTFIRE=true})
local shield=unit('shield',84,0,{STRUCTURE=true,SHIELD=true})
local b={GetArmyIndex=function()return 1 end}
function b:GetUnitsAroundPoint(cat,p,r,side)
    assert(side=='Enemy')
    if cat==positions then return {point} end
    assert(cat==hazards)
    return {shield,point}
end
""" + scan + """
local function look()return scan(b,{0,0,0},10) end
point.hidden=true assert(not look().active) point.hidden=false
point.reach=45 assert(not look().active)
for _,r in {48,50,70} do
    point.reach=r
    local f=look()
    assert(f.active and f.targets[1].u==point and f.count==0 and not b.NemesisFlakLine)
end
print('PASS visible point defense selection without phantom flak')
"""
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=targeting, text=True, check=True, timeout=20)
