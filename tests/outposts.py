"""Exercise the emitted outpost air-factory helper in the FA VM, without a match."""
from pathlib import Path
import os
import subprocess
import sys

mod = Path(sys.argv[1])
setup = r"""
local categoryMeta={}
local function category(test)return setmetatable({test=test},categoryMeta) end
categoryMeta.__mul=function(a,b)return category(function(v)return a.test(v) and b.test(v) end) end
categoryMeta.__add=function(a,b)return category(function(v)return a.test(v) or b.test(v) end) end
categoryMeta.__sub=function(a,b)return category(function(v)return a.test(v) and not b.test(v) end) end
local tags={engineer={engineer=true,t1=true,land=true},engineer2={engineer=true,land=true},
    pod={engineer=true,t1=true,land=true,pod=true},airengineer={engineer=true,t1=true},
    mex={mex=true},factory={t1=true},factory2={},
    fighter={fighter=true,t1=true},scout={scout=true,t1=true},transport={transport=true,t1=true}}
local function tag(name)return category(function(id)return tags[id] and tags[id][name] end) end
categories={TECH1=tag('t1'),LAND=tag('land'),POD=tag('pod')}
function EntityCategoryContains(cat,id)return not not cat.test(id) end
M28UnitInfo={refCategoryEngineer=tag('engineer'),refCategoryAirAA=tag('fighter'),refCategoryMex=tag('mex'),
    refbSpecialMicroActive='M28UnitSpecialMicroActive',
    IsUnitValid=function(u)return u and not u.Dead end}
M28Map={subrefPlateauLandZones='M28PlateauLandZones',subrefPlateauIslandMexCount='M28IslandMexCount',
    subrefLZIslandRef='Island',subrefLZTeamData='Subteam',subrefLZbCoreBase='ZCore',
    subrefMexUnbuiltLocations='MexAvailLoc',subrefHydroUnbuiltLocations='HydroAvailLoc',
    subrefbPacifistArea='PacAre',subrefLZbSharedHumanBase='SHmCr',subrefbDangerousEnemiesInThisLZ='HasDangEnemy'}
M28Team,M28Overseer={tAirSubteamData={}},{}
M28Map.subrefTotalSignificantMassReclaim='RecSigM'
M28Utilities={IsTableEmpty=function(t)return not t or next(t)==nil end}
local brain,factory,crew,area,state,region,owner,replacement,canBuild,restricted,requests
function M28Map.GetClosestPlateauOrZeroAndZoneToPosition(pos)return pos.pl,pos.z or 1 end
function M28Map.GetPlayerStartPosition(b)return b.start end
function LandOwner()return owner end
refbWantNextUnitToBeEngineer,refbWantMoreEngineersBeforeUpgrading,refsFactoryNextBlueprintOverride='M28FacNxtUEng','M28FWnE','M28FaOvrd'
local function raidOrder(b,f,bp)return f.raid end
function GetBlueprintToBuildForAirFactory(b,f)
    f.M28FacNxtUEng=f.lateNext
    f.M28FWnE=f.M28FWnE or f.lateUpgrade
    return 'engineer',f.upgrade or false
end
function GetBlueprintThatCanBuildOfCategory(b,cat,f)
    assert(b==brain and f==factory and EntityCategoryContains(cat,'fighter'),'replacement query')
    requests=requests+1
    return replacement
end
function M28UnitInfo.IsUnitRestricted(id,army)
    assert(id==replacement and army==7,'restriction query')
    return restricted
end
local function worker(id)
    local u={UnitId=id or 'engineer',owner=brain,pos={pl=2},fraction=1}
    function u:GetAIBrain()return self.owner end
    function u:GetPosition()return self.pos end
    function u:GetFractionComplete()return self.fraction end
    function u:IsPaused()return self.paused end
    function u:IsUnitState(s)return s=='Attached' and self.attached end
    return u
end
local function reset()
    brain={NemesisAI=true,NemesisPersonality='nemesisai',M28Team=1,start={pl=1}}
    function brain:GetArmyIndex()return 7 end
    function brain:GetUnitsAroundPoint(cat,pos,radius,alliance)
        assert(EntityCategoryContains(cat,'engineer') and EntityCategoryContains(cat,'mex')
            and not EntityCategoryContains(cat,'engineer2') and not EntityCategoryContains(cat,'pod')
            and not EntityCategoryContains(cat,'airengineer'),'land T1 crew and mex filter')
        assert(pos==factory.pos and radius==55 and alliance=='Ally','local crew query')
        local found={}
        for _,u in crew do
            if EntityCategoryContains(cat,u.UnitId) then table.insert(found,u) end
        end
        return found
    end
    factory={pos={pl=2},UnitId='factory'}
    function factory:GetPosition()return self.pos end
    function factory:CanBuild(id)assert(id==replacement,'build query')return canBuild end
    state={}
    function brain:GetCurrentUnits(cat)
        assert(cat==M28UnitInfo.refCategoryAirAA)
        return self.fighters or 2
    end
    function brain:GetEconomyStored(resource)
        assert(resource=='ENERGY')
        return self.stored or 2500
    end
    area={Island=1,Subteam={[1]=state},MexAvailLoc={},HydroAvailLoc={}}
    region={M28PlateauLandZones={area},M28IslandMexCount={2}}
    M28Map.tAllPlateaus={[2]=region}
    owner,replacement,canBuild,restricted,requests=brain,'fighter',true,false,0
    crew={worker(),worker(),worker('mex'),worker('mex')}
end
"""
cases = r"""
local checks=0
local function expect(name,change,wanted,bp)
    reset()
    if change then change() end
    local got=crewPlane(brain,factory,bp or 'engineer')
    assert(got==wanted,name..': expected '..tostring(wanted)..', got '..tostring(got))
    checks=checks+1
end
expect('healthy crew of two on capped two-mex outpost',nil,'fighter')
expect('healthy crew of three',function()crew[5]=worker() end,'fighter')
expect('one-mex outpost',function()region.M28IslandMexCount[1]=1 crew[4]=nil end,'fighter')
expect('nonengineer fighter',nil,nil,'fighter')
expect('nonengineer scout',nil,nil,'scout')
expect('nonengineer transport',nil,nil,'transport')
expect('higher-tier engineer',nil,nil,'engineer2')
expect('other personality',function()brain.NemesisPersonality='m28' end)
expect('fallback personality',function()brain.NemesisFallback=true end)
expect('higher-tier factory',function()factory.UnitId='factory2' end)
reset() assert(crewPlane(brain,factory,nil)==nil,'missing blueprint') checks=checks+1
expect('one healthy worker',function()crew[2]=nil end)
expect('empty crew',function()crew={} end)
expect('dead worker',function()crew[2].Dead=true end)
expect('invalid worker without unit methods',function()crew[2]={Dead=true,UnitId='engineer'} end)
expect('unfinished worker',function()crew[2].fraction=0.99 end)
expect('attached worker',function()crew[2].attached=true end)
expect('paused worker',function()crew[2].paused=true end)
expect('worker under special micro',function()crew[2].M28UnitSpecialMicroActive=true end)
expect('engineer pod',function()crew[2].UnitId='pod' end)
expect('air engineer',function()crew[2].UnitId='airengineer' end)
expect('allied foreign worker',function()crew[2].owner={} end)
expect('worker on another plateau',function()crew[2].pos.pl=3 end)
expect('invalid workers do not hide two healthy workers',function()
    crew[5]={Dead=true,UnitId='engineer'}
end,'fighter')
expect('starting plateau',function()brain.start.pl=2 end)
expect('core zone',function()state.ZCore=true end)
expect('shared human base',function()state.SHmCr=true end)
expect('dangerous enemies',function()state.HasDangEnemy=true end)
expect('pacifist area',function()area.PacAre=true end)
expect('unclaimed mex',function()area.MexAvailLoc={{10,0,20}} end)
expect('unclaimed hydro',function()area.HydroAvailLoc={{10,0,20}} end)
expect('three-mex island',function()region.M28IslandMexCount[1]=3 end)
expect('large island',function()region.M28IslandMexCount[1]=7 end)
expect('zero-mex island',function()region.M28IslandMexCount[1]=0 end)
expect('multiple land zones',function()region.M28PlateauLandZones[2]={} end)
expect('different land owner',function()owner={} end)
expect('missing land owner',function()owner=nil end)
expect('missing plateau',function()M28Map.tAllPlateaus[2]=nil end)
expect('missing zones',function()region.M28PlateauLandZones=nil end)
expect('missing area',function()factory.pos.z=2 end)
expect('missing team data',function()area.Subteam=nil end)
expect('missing team state',function()area.Subteam[1]=nil end)
expect('another team state',function()area.Subteam={[2]=state} end)
expect('missing deposit counts',function()region.M28IslandMexCount=nil end)
expect('missing island deposit count',function()region.M28IslandMexCount[1]=nil end)
expect('no completed mexes',function()crew[3]=nil crew[4]=nil end)
expect('one of two mexes missing',function()crew[4]=nil end)
expect('unfinished mex',function()crew[4].fraction=0.9 end)
expect('dead mex',function()crew[4].Dead=true end)
expect('paused mex',function()crew[4].paused=true end)
expect('foreign mex',function()crew[4].owner={} end)
expect('mex on adjacent plateau',function()crew[4].pos.pl=3 end)
expect('rich reclaim field',function()area.RecSigM=2000 end)
expect('full air screen',function()brain.fighters=8 end)
expect('low energy',function()brain.stored=899 end)
expect('still eligible at reserve',function()brain.stored=900 brain.fighters=7 area.RecSigM=1999 end,'fighter')
expect('restricted replacement',function()restricted=true end)
expect('factory cannot build replacement',function()canBuild=false end)
expect('replacement unavailable',function()replacement=nil end)
reset() crew[2]=nil
assert(crewPlane(brain,factory,'engineer')==nil and requests==0,'insufficient crew never requests replacement')
checks=checks+1
reset()
assert(crewPlane(brain,factory,'engineer')=='fighter' and requests==1,'replacement queried once')
checks=checks+1
for _,key in {'M28FacNxtUEng','M28FWnE','M28FaOvrd','upgrade','raid','stock','regular','lateNext','lateUpgrade'} do
    reset()
    if key=='stock' then brain.NemesisAI=false
    elseif key=='raid' then factory.raid='bomber'
    else factory[key]=true end
    local id,upgrade=GetBlueprintToBuildForAirFactory(brain,factory)
    local expected=key=='regular' and 'fighter' or key=='raid' and 'bomber' or 'engineer'
    assert(id==expected and upgrade==(key=='upgrade'),'air order precedence '..key)
    checks=checks+1
end
print('PASS '..checks..' outpost crew and replacement guardrails')
"""

for layout in (mod / 'hook/mods/m28-variant/lua/AI', mod / 'lua/AI'):
    source = (layout / 'M28Factory.lua').read_text()
    start = source.index('    local function crewPlane(')
    end = source.index('\nend\n', start)
    subprocess.run(
        [os.environ['VM'], '/dev/stdin'],
        input=setup + source[start:end] + cases,
        text=True,
        check=True,
        timeout=20,
    )
