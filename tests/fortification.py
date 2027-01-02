"""Exercise emitted placement, target rotation and protected collection in the FA VM."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

mod = Path(sys.argv[1])
hook = mod / 'hook/mods/m28-variant/lua/AI'
engineer = (hook / 'M28Engineer.lua').read_text()
acu = (hook / 'M28ACU.lua').read_text()


def section(text, start, end):
    i = text.index(start)
    return text[i:text.index(end, i)]


def check(code):
    with tempfile.TemporaryDirectory() as tmp:
        script = Path(tmp) / 'check.lua'
        script.write_text(code)
        subprocess.run([os.environ['VM'], script], check=True, timeout=20)


geometry = section(engineer, '    local function inside(spec', '    -- An unfinished')
placement = section(engineer, '    local function domes(', '    local function EmergencyOnly')
check(r"""
local brain={NemesisAI=true,M28Team=1}
local shield={ShieldSize=40,ShieldVerticalOffset=-3}
local function unit(x)
    local u={p={x,0,0},UnitId='fixed'}
    function u:GetPosition()return self.p end
    function u:GetBlueprint()return {Defense={Shield=shield}}end
    return u
end
local a,b=unit(0),unit(65)
local left,right=unit(-30),unit(36)
local state={requests={a,b},marker=7}
local nearby,assets={left},{a}
local owner=brain
local function LandOwner()return owner end
local function WorthShielding()return true end
local valuable='asset'
local M28Map={reftoLZUnitWantingFixedShield='requests',
    GetLandOrWaterZoneData=function()return {},state end,
    GetPlateauAndLandZoneReferenceFromPosition=function()return 1,1 end}
local M28UnitInfo={refCategoryFixedShield='fixed',IsUnitValid=function(u)return not u.dead end}
local categories={AIRSTAGINGPLATFORM='staging'}
local function EntityCategoryContains(cat,id)return cat==id end
function brain:GetUnitsAroundPoint(cat)
    if cat=='fixed' then return nearby end
    assert(cat==valuable)
    return assets
end
local __blueprints={fixed={Defense={Shield=shield}}}
function brain:CanBuildStructureAt(id,p)return not p.blocked end
local builder=unit(1)
function builder:GetAIBrain()return brain end
local function CanBuildAtLocation(brain,id,p,plateau,zone)
    assert(plateau==1 and zone==1)
    return not p.reserved
end
local M28Conditions={IsLocationInPlayableArea=function()return true end}
local NavUtils={CanPathTo=function(_,origin,p)return not p.isolated end}
local function GetSurfaceHeight(x,z)return 0 end
local function GetBestBuildLocationForTarget(builder,id,t,options)return options[1] end
local function GetBPMinTechAndUnitForFixedShields(data,view)
    assert(view.marker==7)
    return 10,3,view.requests[1]
end
""" + geometry + placement + r"""
local stock,safe={-6,0,0},{12,0,0}
local options={stock,safe}
local function pick(exact)return GetBestBuildLocationForTarget(builder,'fixed',a.p,options,20,false,exact)end
assert(pick()==safe and options[1]==stock,'separate while preserving native array')
assert(pick(true)==stock,'exact site')
for _,key in {'blocked','reserved','isolated'} do
    safe[key]=true
    assert(pick()==stock,key)
    safe[key]=nil
end
nearby={left,right}
assert(pick()==stock,'no gain when a link is unavoidable')
nearby={left}
assets={a,unit(-19)}
assert(pick()==stock,'retain coverage of second asset')
assets={a}
owner=nil
assert(pick()==stock,'foreign team')
owner=brain
local function nextTarget(second)
    local _,_,target=GetBPMinTechAndUnitForFixedShields({},state,1,true,false,false,second,1,1)
    return target
end
left.p[1]=-12
assert(nextTarget(false)==b and state.requests[1]==a,'already covered anchor cannot starve next asset')
assert(nextTarget(true)==a,'one backup for critical asset')
right.p[1]=12
nearby={left,right}
assert(nextTarget(true)==b,'third generator skipped')
right.dead=true
assert(nextTarget(true)==a,'replace destroyed shield')
left.MyShield={ShieldType='Personal',Size=40}
assert(nextTarget(false)==a,'personal shield excluded')
left.MyShield={Size=16}
assert(nextTarget(false)==a,'live radius takes precedence')
assert(links({{0,3,0,5}},{0,0,0},13,5)==0,'tangency is not overlap')
assert(links({{0,3,0,5}},{0,0,0},12.9,5)==1,'vertical overlap')
print('PASS shield placement and target rotation')
""")

work = engineer[engineer.index('-- Only the allocator'):]
block = section(work, '    local LandOwner = ', '    local function project(')
nearby = (mod / 'lua/AI/NemesisReclaim.lua').read_text()
setup=r'''
local function refs(t)return setmetatable(t or {},{__index=function(_,k)return k end})end
local function distance(a,b)return math.sqrt((a[1]-b[1])*(a[1]-b[1])+(a[3]-b[3])*(a[3]-b[3]))end
local M28UnitInfo=refs({refCategoryPD=2,IsUnitValid=function(u)return u and not u.dead end,GetUnitHealthPercent=function(u)return u.health or 1 end})
local M28Map=refs({bReclaimManagerActive=true,GetPlayerStartPosition=function()return {0,0,0} end,GetReclaimSegmentsFromLocation=function()return 1,1 end})
local M28Utilities={GetDistanceBetweenPositions=distance,IsTableEmpty=function(t)return not t or not next(t)end}
local M28Team,M28Overseer=refs(),refs()
local categories={TECH2=1}
local M28Conditions={IsTargetNearActiveNukeTarget=function(p)return p.nuke end,IsLocationInPlayableArea=function(p)return not p.outside end}
local exposed
local function NemesisBuilderExposed(brain,p)return exposed and (exposed=='all' or p==exposed) end
local workers=3
local refiAssignedAction,refiLastReclaimTargetValue,reftUnitsReclaimingUs,refActionReclaimArea='action','value','claim','reclaim'
local owner=true
local brain={NemesisCloseFront=true,NemesisAI=true,NemesisPersonality='nemesisai',mass=0.4,power=1000}
local b=brain
function b:GetEconomyStoredRatio()return self.mass end
function b:GetEconomyStored()return self.power end
local gun={p={50,0,0},complete=1}
function gun:GetAIBrain()return self.foreign or brain end
function gun:GetFractionComplete()return self.complete end
function gun:GetPosition()return self.p end
function b:GetUnitsAroundPoint()return {gun}end
local u={p={38,0,0},bp={Economy={MaxBuildDistance=5},Intel={VisionRadius=26}},path=true}
function u:GetPosition()return self.p end
function u:GetBlueprint()return self.bp end
function u:CanPathTo()return self.path end
function u:IsIdleState()return not self.busy end
local issued,tracked=0,0
local M28Orders=refs({IssueTrackedReclaim=function(unit,target)
    issued=issued+1
    if not unit.reject then unit.orders={{target=target}} end
end})
M28Orders.reftiLastOrders='orders'; M28Orders.subrefoOrderUnitTarget='target'
local collector={}
function b:GetListOfUnits()return {u,collector}end
local function TrackEngineerAction(unit,action,_,priority)
    assert(action==refActionReclaimArea and priority==1)
    tracked=tracked+1;unit.action=action
end
local prop={CachePosition={44,0,0},MaxMassReclaim=25}
function prop:BeenDestroyed()return self.dead end
local props={prop}
function GetReclaimablesInRect()return props end
function Rect(a,b,c,d)return {a,b,c,d}end
local ScenarioInfo={}
'''
end=r'''
local n=0
local function test(ok,label)assert(ok,label);n=n+1 end
local function reset()
    brain.NemesisFortReclaimAfter=nil;issued=0;tracked=0;u.orders=nil;u.NemesisFortReclaimTarget=nil;u.action=nil
end
local function attempt()reset();return protectedReclaim(brain,u,1,300)end
test(attempt() and issued==1 and tracked==1,'short safe travel dispatches')
test(u.value==25 and u.NemesisFortReclaimTarget==prop,'tracked mass target')
prop.CachePosition={40,0,0};u.path=false
test(attempt(),'within reach needs no path')
prop.CachePosition={44,0,0}
test(not attempt() and issued==0,'blocked travel')
test(not brain.NemesisFortReclaimAfter,'failed search leaves next spare eligible')
u.path=true
for _,key in {'foreign','dead'} do gun[key]=true;test(not attempt(),key..' gun rejected');gun[key]=nil end
gun.complete=0.99;test(not attempt(),'unfinished gun');gun.complete=1
gun.health=0.79;test(not attempt(),'damaged gun');gun.health=1
prop.CachePosition={55,0,0};test(not attempt(),'enemy side of gun');prop.CachePosition={44,0,0}
prop.CachePosition={43,0,13};test(not attempt(),'outside corridor');prop.CachePosition={44,0,0}
prop.CachePosition={25,0,0};test(not attempt(),'outside short radius');prop.CachePosition={44,0,0}
prop.CachePosition.outside=true;test(not attempt(),'outside playable area');prop.CachePosition.outside=nil
prop.CachePosition.nuke=true;test(not attempt(),'target nuke');prop.CachePosition.nuke=nil
u.p.nuke=true;test(not attempt(),'origin nuke');u.p.nuke=nil
exposed='all';test(not attempt(),'exposed origin');exposed=prop.CachePosition;test(not attempt(),'exposed target');exposed=nil
prop.claim={true};test(not attempt(),'reserved prop');prop.claim=nil
prop.MaxMassReclaim=3;test(not attempt(),'insignificant mass');prop.MaxMassReclaim=25
prop.dead=true;test(not attempt(),'destroyed prop');prop.dead=nil
brain.mass=0.85;test(not attempt(),'mass storage cutoff');brain.mass=0.4
brain.power=159;test(not attempt(),'energy reserve');brain.power=1000
owner=false;test(not attempt(),'mixed ownership');owner=true
brain.NemesisPersonality='nemesisaiturtle';test(not attempt(),'other personality');brain.NemesisPersonality='nemesisai'
brain.NemesisSeaUntil=350;test(not attempt(),'sea plan');brain.NemesisSeaUntil=nil
u.bp.Intel.VisionRadius=3;test(not attempt(),'outside engineer vision');u.bp.Intel.VisionRadius=26
u.reject=true;test(not attempt() and tracked==0,'rejected order never tracked');u.reject=nil
collector.busy=true
function collector:IsIdleState()return not self.busy end
collector.NemesisFortReclaimTarget=prop;collector.orders={{target=prop}}
test(not attempt(),'one active collector cap')
collector.busy=false;test(attempt(),'finished collector releases cap')
reset();brain.NemesisFortReclaimAfter=301;test(not protectedReclaim(brain,u,1,300) and issued==0,'brain cooldown')
print('PASS protected reclaim',n)
'''
script=setup+nearby+"\nlocal function import(path)if string.find(path,'Strategy') then return {LandOwner=function()return owner and brain end}end return {Nearby=Nearby}end\n"+block+end
check(script)

start=acu.index('            local aim = M28Utilities.MoveInDirection(node, forward + postAngles[count + 1], 9')
aim=acu[start:acu.index('            ACUBuildUnit(',start)]+'\nreturn aim\n'
check(r'''
local home,node,pos={0,0,0},{50,0,0},{30,0,0}
local forward,count,id,armyIndex=0,0,'urb2301',1
local acu={UnitId='url0001'}
local brain={NemesisPersonality='nemesisai',M28Team=1}
local team={enemies={1,2,3,4}}
local M28Team={subreftoEnemyBrains='enemies'}
local categories={COMMAND=1}
local response=2
local threats=6
local inspected=0
local function seen(v)inspected=inspected+1;return v.visible end
function brain:GetUnitsAroundPoint(category,point,radius,side)
    assert(category==3 and point==home and radius==80 and side=='Enemy')
    local t={}
    for i=1,12 do t[i]={visible=i<=threats} end
    return t
end
local function distance(a,b)return math.abs(a[1]-b[1])end
local M28Utilities={MoveInDirection=function(p,angle,radius)return {p[1]-radius,0,p[3]}end}
local NavUtils={CanPathTo=function(layer,a,b)return not b.blocked and (not blockInside or b[1]~=34)end}
local M28Conditions={IsTargetNearActiveNukeTarget=function(p)return nuke and p[1]==34 end}
local postAngles={180,90,-90,0}
local function choose()
''' + aim + r'''
end
local n=0
local function test(value,label)assert(value,label);n=n+1 end
test(choose()[1]==34 and inspected==6,'first Cybran interior aim and six-unit cap')
threats=5;test(choose()[1]==41,'five threats retain original aim');threats=6
count=1;test(choose()[1]==41,'later gun retains original aim');count=0
acu.UnitId='ual0001';test(choose()[1]==41,'non-Cybran');acu.UnitId='url0001'
id='urb2304';test(choose()[1]==41,'different gun');id='urb2301'
brain.NemesisPersonality='nemesisaiturtle';test(choose()[1]==41,'other personality');brain.NemesisPersonality='nemesisai'
team.enemies[4]=nil;test(choose()[1]==41,'three opponents');team.enemies[4]=4
node[1]=42;test(choose()[1]==33,'near node');node[1]=50
pos[1]=51;test(choose()[1]==41,'beyond node');pos[1]=0;test(choose()[1]==41,'inside beyond build travel');pos[1]=30
blockInside=true;test(choose()[1]==41,'blocked inside fallback');blockInside=false
nuke=true;test(choose()[1]==41,'inside nuke fallback');nuke=false
print('PASS first Cerberus aim',n)
''')
