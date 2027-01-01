"""Run the actual tactical missile selection branch with deterministic contacts."""
import os
import subprocess
import sys
from pathlib import Path

mod = Path(sys.argv[1])
# Use the engine field names because release builds inline these constants.
FIXTURES = r'''
M28UnitInfo={refiManualRange='M28UManR',refiIndirectAOE='M28AOEIn',
    refCategoryMex=2,refCategoryPower=4,refCategorySMD=8,refCategorySML=16,refCategoryStructure=32,
    reftRecentUnitPositions='M28RcUnP',reftLastKnownPositionByTeam='M28UnitLastPos'}
M28Team={tTeamData={{}},reftEnemyACUs='M28EnemyACUs'}
M28Map={bIsCampaignMap=false}
M28Air={refiStrikeDamageAssigned='M28SDAss'}
M28Conditions={IsLocationInPlayableArea=function(p)return p[1]>=0 end}
categories={MOBILE=1}
reftUnprotectedUnitTargetsForThisTML='M28BuildTargetsInRangeOfTML'
reftoShieldsProvidingCoverage='M28BuildShieldsCoveringUnit'
tbExpectMissileBlockedByCliff='cliff'
reftTerrainBlockedTargets='M28BuildTerrainBLock'
refbProtectedByTerrain='M28BuildUnitBlockByTer'
refiTMLShotsFired='M28BuildTMLShtFird'
refiTMLShotsHit='M28TMLSnipeShtHt'
refiTimeOfLastLaunch='M28BuildTMLTimLstLnch'
refoLastTMLTarget='M28BuildTMLLstTrg'
refiLastTMLMassKills='M28BuildTMLMssKil'
refbRecheckTMLAndTMDWhenConstructedByTeam='M28BuildRechckTMDTML'
refoLastTMLLauncher='M28BuildTMLLastLnch'
reftTMDCoveringThisUnit='M28BuildTMDCoveringUnit'
iTMLMissileRange=256
iTeam=1
aiBrain={}
entities={}
M28Utilities={bFAFActive=false,bSteamActive=false}
M28Utilities.IsTableEmpty=function(t)return not t or not next(t) end
M28Utilities.GetDistanceBetweenPositions=function(a,b)
    local x,z=a[1]-b[1],a[3]-b[3]
    return math.sqrt(x*x+z*z)
end
M28Utilities.ConvertLocationToReference=function()return 'origin' end
M28Utilities.GetAngleFromAToB=function()return 0 end
M28Utilities.MoveInDirection=function()return {31,0,0} end
M28UnitInfo.IsUnitValid=function(u)return u and not u.Dead end
M28UnitInfo.GetUnitTechLevel=function()return 2 end
M28UnitInfo.GetCurrentAndMaximumShield=function()return 0,0 end
M28Logic={}
M28Logic.GetDamageFromBomb=function(b,p)
    return p.value
end
M28Logic.IsLineBlocked=function(b,origin,p)
    assert(origin[1]==31 and origin[2]==60,'production trajectory offset')
    return p.blocked or false
end
NemesisIntel={Visible=function(b,u)return not u.Dead and not u.hidden end}
function EntityCategoryContains(cat,id)
    local flags=entities[id].flags
    while cat>0 do
        if math.mod(cat,2)==1 and math.mod(flags,2)==1 then return true end
        cat=math.floor(cat/2) flags=math.floor(flags/2)
    end
    return false
end
function GetGameTimeSeconds()return 100 end
function GetSurfaceHeight()return 0 end
function RecordTMLAndTMDForEnemyUnitTargetJustDetected(u,team)u[refbRecheckTMLAndTMDWhenConstructedByTeam][team]=false end
defenses={}
function NemesisKnownInterceptors()return defenses end
function IsTMDProtectingUnitFromTML(d,u) return d.blocks==u end
function ForkThread() end
function MonitorUnitRecentPositions() end
M28Map.subreftoEnemyTMD='LZEnemyTMD'
M28Map.GetLandOrWaterZoneData=function()return {},{LZEnemyTMD=defenses} end
M28Map.IsUnderwater=function()return false end
function RecordIfUnitIsProtectedFromTMLByTMD()end
recorded=nil
function RecordTMLMissileTarget(launcher,u)recorded=u end
function unit(id,value,mobile)
    local u={UnitId=id,pos={100,0,0,value=value},cliff={origin=false},[refbRecheckTMLAndTMDWhenConstructedByTeam]={},flags=mobile and 1 or 32,complete=1,health=10000}
    entities[id]=u
    function u:GetPosition()return self.pos end
    function u:GetFractionComplete()return self.complete end
    function u:GetBlueprint()return {Physics={SkirtSizeX=2,SkirtSizeZ=2},Defense={}} end
    function u:GetHealth()return self.health end
    function u:IsUnitState()return self.moving end
    function u:GetMaxHealth()return self.health end
    return u
end
local function scenario(candidates)
    -- Production validation reverses the input list before scoring it.
    local oLauncher={UnitId='launcher',[reftUnprotectedUnitTargetsForThisTML]=candidates,Sync={}}
    function oLauncher:GetPosition()return {0,0,0} end
    local iAOE,iDamage,iMinRange=2,6000,25
    local bDontCheckPlayableArea=false
    local bDebugMessages=false
    local iSecondsToWaitIfNoTarget=10
    local iBestTargetValue,iCurTargetValue=0,0
    local tTarget
    recorded=nil
__PRODUCTION__
    return recorded and recorded.UnitId or 'none',iBestTargetValue
end
local total=0
local function check(name,inputs,want,wantScore)
    total=total+1
    local got,score=scenario(inputs)
    assert(got==want and score==wantScore,name..' selected '..got..' with '..tostring(score))
end
'''

CASES = r'''
-- Input order reversed so labels describe actual scoring traversal.
check('structure then mobile',{unit('mobile',1000,true),unit('structure',300)},'structure',300)
check('mobile then structure',{unit('structure',300),unit('mobile',1000,true)},'structure',300)
check('strong mobile then structure',{unit('structure',300),unit('mobile',2000,true)},'mobile',400)
check('structure then strong mobile',{unit('mobile',2000,true),unit('structure',300)},'mobile',400)
check('floor mobile then structure',{unit('structure',124),unit('mobile',121,true)},'mobile',125)
check('structure then floor mobile',{unit('mobile',121,true),unit('structure',124)},'mobile',125)
check('minimum stationary excluded',{unit('structure',120)},'none',120)
check('minimum stationary included',{unit('structure',121)},'structure',121)
local u=unit('freshCliff',300) u.cliff=nil
check('fresh missing cliff table',{u},'freshCliff',300)
u=unit('freshRecheck',300) u[refbRecheckTMLAndTMDWhenConstructedByTeam]=nil
check('fresh missing recheck table',{u},'freshRecheck',300)
u=unit('firedRecheck',300) u[refbRecheckTMLAndTMDWhenConstructedByTeam]=nil u[refiTMLShotsFired]=2
check('fired missing recheck table',{u},'firedRecheck',300)
u=unit('newCliffKey',300) u.cliff={}
check('new cliff key initialises',{u},'newCliffKey',300)
u=unit('cliffBlocked',1000) u.cliff={} u.pos.blocked=true
check('cliff blocked penalty',{u},'cliffBlocked',200)
u=unit('protected',1000) u[refbProtectedByTerrain]=true
check('terrain blacklist excludes',{u},'none',120)
u=unit('shielded',1000) u[reftoShieldsProvidingCoverage]={true}
check('shield coverage excludes',{u},'none',120)
u=unit('hidden',1000) u.hidden=true
check('not visible excludes',{u},'none',0)
u=unit('outside',1000) u.pos[1]=270
check('outside range excludes',{u},'none',0)
u=unit('outsideMap',1000) u.pos[1]=-100
check('outside playable excludes',{u},'none',0)
u=unit('earlyBuild',1000) u.complete=0.4
check('early construction excludes',{u},'none',120)
u=unit('bombed',1000) u[M28Air.refiStrikeDamageAssigned]=11000
check('assigned bomber damage discount',{u},'none',120)
u=unit('mex',200) u.flags=34
check('economy structure bonus',{u},'mex',300)
u=unit('too close',800) u.pos[1]=24
check('inside dead zone',{unit('legal',300),u},'legal',300)
u.pos[1]=25
check('minimum range',{u},'too close',800)
u.pos[1]=258
check('outer splash',{u},'too close',800)
u=unit('mobile',600,true) u[refbProtectedByTerrain]=true
check('never promote blocked mobile',{u},'none',120)
u=unit('mobile',1500,true) u.pos.blocked=true
check('recompute moved target trajectory',{u},'none',120)
u=unit('valuable',1000)
defenses={{blocks=u}}
check('new defense changes winner',{unit('open',250),u},'open',250)
check('conserve when covered',{u},'none',120)
local acu=unit('commander',1500,true)
M28Team.tTeamData[1][M28Team.reftEnemyACUs]={acu}
M28Utilities.bFAFActive=true
acu[M28UnitInfo.reftRecentUnitPositions]={[2]=acu.pos}
acu[M28UnitInfo.reftLastKnownPositionByTeam]={acu.pos}
check('unrelated defense in zone',{},'commander',300)
defenses={{blocks=acu}}
check('intercepted commander',{},'none',120)
defenses={{hidden=true}}
check('uncertain defense',{},'none',0)
defenses={}
acu.moving=true
check('moving commander',{},'none',0)
acu.moving=false
acu[M28UnitInfo.reftLastKnownPositionByTeam]=nil
check('fresh commander without a track',{},'none',0)
print('Passed',total,'tactical missile targeting scenarios')
'''

for layout in ('lua/AI', 'hook/mods/m28-variant/lua/AI'):
    source = (mod / layout / 'M28Building.lua').read_text()
    start = source.index('--DEALING WITH TML')
    stop = source.index('else --SML - work out', start)
    program = FIXTURES.replace('__PRODUCTION__', source[start:stop]) + CASES
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=program, text=True, check=True)
