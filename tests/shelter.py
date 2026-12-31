"""Exercise emitted optional shelter policy in FA's native Lua VM.

Usage: python3 -B shelter_test410.py /path/to/emitted/nemesis-ai
Set VM to override the existing local native interpreter. No game is launched.
"""
import os
from pathlib import Path
import subprocess
import sys
import tempfile


VM = os.environ['VM']
SETUP = r'''
local checks=0
function import(path)return {}end
local function check(x,why) assert(x,why) checks=checks+1 end
local db,mt={},{}
local function category(f) return setmetatable({test=f},mt) end
mt.__add=function(a,b)return category(function(id)return a.test(id) or b.test(id)end)end
mt.__mul=function(a,b)return category(function(id)return a.test(id) and b.test(id)end)end
mt.__sub=function(a,b)return category(function(id)return a.test(id) and not b.test(id)end)end
categories=setmetatable({},{__index=function(t,k)
    local c=category(function(id)return db[id] and db[id][k]end) rawset(t,k,c) return c end})
function EntityCategoryContains(c,id)return c.test(id)end
function IsDestroyed(u)return u.dead or false end
local now=200
function GetGameTimeSeconds()return now end
local function dist(a,b)local x,z=a[1]-b[1],a[3]-b[3] return math.sqrt(x*x+z*z)end
local brain={NemesisAI=true,M28Team=1,enemies={},guns={}}
function brain:GetArmyIndex()return 1 end
function brain:GetListOfUnits()return {self.acu}end
local queries=0
function brain:GetUnitsAroundPoint(c,p,r,side)
    queries=queries+1
    local result={}
    for _,u in (side=='Enemy' and self.enemies or self.guns) do
        if EntityCategoryContains(c,u.UnitId) and dist(p,u.p)<=r then table.insert(result,u)end
    end
    return result
end
local counter=0
local function unit(kind,x)
    counter=counter+1 local id=kind..counter
    db[id]={}
    for token in string.gfind(kind,'%S+')do db[id][token]=true end
    local u={UnitId=id,p={x or 0,0,0},brain=brain,states={},range=30,complete=1,seen=true}
    function u:GetPosition()assert(self.seen~=false or self.brain==brain,'hidden position read')return self.p end
    function u:GetAIBrain()return self.brain end
    function u:GetFractionComplete()return self.complete end
    function u:GetCurrentLayer()return 'Air'end
    function u:IsPaused()return self.paused end
    function u:IsUnitState(s)return self.states[s] or false end
    function u:CanPathTo(p)return not self.blocked end
    function u:GetCommandQueue()return self.queue or {}end
    function u:GetBlip()return {IsSeenNow=function()return self.seen end,
        IsKnownFake=function()return self.fake end,IsOnRadar=function()return self.radar end,
        IsOnOmni=function()return false end}end
    return u
end
M28UnitInfo={refCategoryAirAA=categories.AIR*categories.ANTIAIR,
    refCategoryMAA=categories.MOBILE*categories.LAND*categories.ANTIAIR,
    refCategoryStructureAA=categories.STRUCTURE*categories.ANTIAIR,
    refbSpecialMicroActive='micro',refiAARange='range',
    IsUnitValid=function(u)return u and not u.dead end,
    IsUnitUnderwater=function(u)return u.underwater end}
M28Map={subrefbDangerousEnemiesInThisLZ='danger',subrefTThreatEnemyCombatTotal='combat'}
M28Overseer={}
M28Team={tTeamData={{active={brain},all={brain},enemies={}}},
    subreftoFriendlyActiveM28Brains='active',subreftoFriendlyHumanAndAIBrains='all',subreftoEnemyBrains='enemies'}
M28Utilities={GetDistanceBetweenPositions=dist,GetAngleFromAToB=function(a,b)return b[1]>=a[1] and 0 or 180 end,
    MoveInDirection=function(p,angle,d)return {p[1]+(angle==0 and d or -d),0,p[3]}end}
local nuke,exposed,run,retreat=false,false,false,false
M28Conditions={IsTargetNearActiveNukeTarget=function(p)return nuke==true or (type(nuke)=='number' and p[1]==nuke)end,
    IsLocationInPlayableArea=function()return true end}
M28Engineer={NemesisBuilderExposed=function()return exposed end}
function DoesACUWantToRun()return run end
function DoesACUWantToReturnToCoreBase()return retreat end
local normalCalls,moves,landCalls=0,{},0
function HaveTelesnipeAction()normalCalls=normalCalls+1 return false end
function ManageMAAInLandZone(data,state,team,plateau,zone,free)landCalls=landCalls+1 return free end
M28Orders={bDontConsiderCombinedArmy=true,reftiLastOrders='orders',subrefiOrderType=1,subreftOrderPosition=2,
    refiOrderIssueMove=1,refiOrderEnhancement=16,refiOrderIssueTeleport=23}
function M28Orders.IssueTrackedMove(u,p,threshold,append,label,override)
    assert(not append and not override,'must preserve micro')
    table.insert(moves,{u=u,p=p,label=label}) u.orders={{1,p}} u.queue={{commandType=2,x=p[1],z=p[3]}}
end
refbACUSnipeModeActive='snipe'
reftoAssignedMAAGuards='guards' refoAssignedUnitToGuard='guarding'
__active_mods={{uid='6b59d216-57bd-4332-ab08-323a0e459e04'}}
local function reset()
    brain.NemesisFighterCover=nil brain.NemesisScreenUntil=nil
    brain.Human=nil brain.M28Easy=nil brain.NemesisFallback=nil brain.guns={}
    brain.acu=unit('COMMAND LAND',0) brain.enemies={}
    M28Team.tTeamData[1].all={brain} M28Team.tTeamData[1].enemies={}
    normalCalls=0 moves={} nuke=false exposed=false run=false retreat=false
    for i=1,6 do local u=unit('AIR MOBILE TECH1 ANTIAIR',40+i) u.brain={} table.insert(brain.enemies,u)end
    now=now+5
    return brain.acu
end
local function action(state)return HaveTelesnipeAction(brain.acu,{},state or {},brain,1,1,1)end
'''

CASES = r'''
local acu=reset()
brain.guns={unit('STRUCTURE ANTIAIR',22)}
check(action() and table.getn(moves)==1,'seen fighter wing moves ACU into real AA')
check(dist(acu.p,moves[1].p)<=18 and dist(moves[1].p,brain.guns[1].p)<=19.5,'short move ends within AA cover')
check(action() and table.getn(moves)==1,'same current shelter move is preserved')
acu.queue[1].x=100
check(not action() and table.getn(moves)==1,'untracked replacement move is not held')
acu.orders={{9,{5,0,0}}} acu.queue={{commandType=19}}
check(not action() and normalCalls==2,'foreign replacement is not held by shelter timer')

for _,state in {'Enhancing','Upgrading','Attached','Teleporting'}do
    acu=reset() brain.guns={unit('STRUCTURE ANTIAIR',22)} acu.states[state]=true
    check(not action() and table.getn(moves)==0,state..' retains priority')
end
for _,flag in {'micro','NemesisEvacuation','snipe'}do
    acu=reset() brain.guns={unit('STRUCTURE ANTIAIR',22)} acu[flag]=true
    check(not action() and table.getn(moves)==0,flag..' retains priority')
end
for _,kind in {16,23}do
    acu=reset() brain.guns={unit('STRUCTURE ANTIAIR',22)} acu.orders={{kind,'pending'}}
    check(not action() and table.getn(moves)==0,'queued critical order retains priority')
end
acu=reset() brain.guns={unit('STRUCTURE ANTIAIR',22)} run=true check(not action(),'native flee wins')
run=false retreat=true check(not action(),'native return wins')
retreat=false nuke=true check(not action(),'nuke at ACU wins')
nuke=17 check(not action(),'nuked destination rejected')
nuke=22 check(not action(),'nuked AA rejected')
nuke=false exposed=true check(not action(),'ground-exposed destination rejected')
exposed=false acu.blocked=true check(not action(),'unpathable AA rejected')
acu=reset() brain.guns={unit('STRUCTURE ANTIAIR',22)}
check(not action({combat=100}),'local combat defers to normal ACU controller')
acu=reset() brain.guns={unit('STRUCTURE ANTIAIR',5),unit('STRUCTURE ANTIAIR',22)}
check(not action() and table.getn(moves)==0,'already sheltered ACU does not oscillate')
for _,bad in {'complete','range','paused','underwater','dead'}do
    acu=reset() local g=unit('STRUCTURE ANTIAIR',22) brain.guns={g}
    if bad=='complete' then g.complete=0.5 elseif bad=='range' then g.range=0 else g[bad]=true end
    check(not action(),'nonfunctional AA rejected '..bad)
end
acu=reset() check(not action(),'no invented shelter without AA')
acu=reset() brain.guns={unit('STRUCTURE ANTIAIR',22)}
for _,u in brain.enemies do u.seen=false u.radar=true end
check(not action() and table.getn(moves)==0,'radar-only contacts cannot move ACU')
acu=reset() brain.guns={unit('STRUCTURE ANTIAIR',22)}
for _,u in brain.enemies do u.fake=true end
check(not action(),'known fakes cannot move ACU')
acu=reset() brain.guns={unit('STRUCTURE ANTIAIR',22)}
for _,u in brain.enemies do u.p[1]=120 end
check(not action(),'distant wing does not move ACU')
acu=reset() brain.guns={unit('STRUCTURE ANTIAIR',22)}
brain.enemies={brain.enemies[1],brain.enemies[2]}
check(not action(),'pair does not trigger mass shelter')

acu=reset() local free={}
for i=1,10 do table.insert(free,unit('MOBILE LAND ANTIAIR',20+i))end
local rest=ManageMAAInLandZone({},{},1,1,1,free)
check(table.getn(rest)==4 and table.getn(acu.guards)==6 and table.getn(moves)==6,'six available MAA rally and reserve via native guard tracking')
for _,m in moves do check(m.u.guarding==acu and m.label=='NemAirGuard','native guard follows commander')end
ManageMAAInLandZone({},{},1,1,1,rest)
check(table.getn(moves)==6 and table.getn(rest)==4,'existing guards count toward bounded escort')
acu=reset() free={}
for _,flag in {'micro','paused','blocked','guarding'}do local u=unit('MOBILE LAND ANTIAIR',25)u[flag]=true table.insert(free,u)end
local attached=unit('MOBILE LAND ANTIAIR',25)attached.states.Attached=true table.insert(free,attached)
local far=unit('MOBILE LAND ANTIAIR',80)table.insert(free,far)
local foreign=unit('MOBILE LAND ANTIAIR',25)foreign.brain={}table.insert(free,foreign)
rest=ManageMAAInLandZone({},{},1,1,1,free)
check(table.getn(rest)==7 and table.getn(moves)==0,'busy foreign distant or unpathable MAA untouched')
acu=reset() free={unit('MOBILE LAND ANTIAIR',25)} nuke=true
ManageMAAInLandZone({},{},1,1,1,free) check(table.getn(moves)==0,'MAA never rallies into nuke')
nuke=false
ManageMAAInLandZone({},{danger=true},1,1,1,free) check(table.getn(moves)==0,'native dangerous-zone response retains MAA')
exposed=true
ManageMAAInLandZone({},{},1,1,1,free) check(table.getn(moves)==0,'MAA is not pulled into known ground fire')
acu=reset() brain.Human=true brain.guns={unit('STRUCTURE ANTIAIR',22)}
check(not action(),'human AUTO excluded')
brain.Human=nil M28Team.tTeamData[1].all={brain,{Human=true}}
check(not action(),'shared human team excluded')

acu=reset() brain.enemies={}
local a,b,c={},{},{}
M28Team.tTeamData[1].enemies={[1]=a,[3]=b}
local p=FighterCover(brain,M28Team,M28Map,M28Overseer,M28UnitInfo,M28Utilities)
check(not p.risk,'sparse two-opponent roster is not three opponents')
now=now+3 M28Team.tTeamData[1].enemies={a,b,c,c}
p=FighterCover(brain,M28Team,M28Map,M28Overseer,M28UnitInfo,M28Utilities)
check(p.risk,'three live unique enemies enable proactive cover')
now=now+3 c.M28IsDefeated=true
p=FighterCover(brain,M28Team,M28Map,M28Overseer,M28UnitInfo,M28Utilities)
check(not p.risk,'defeated and duplicate enemies excluded')
acu=reset()
local first={NemesisAI=true}
M28Team.tTeamData[1].active={first,brain}
M28Team.tTeamData[1].all={first,brain}
local second=FighterCover(brain,M28Team,M28Map,M28Overseer,M28UnitInfo,M28Utilities)
check(second and second.acu==acu and second.alert,'second owner receives its own cover')
M28Team.tTeamData[1].active={first}
check(not FighterCover(brain,M28Team,M28Map,M28Overseer,M28UnitInfo,M28Utilities),'inactive brain cannot request cover')
print('PASS shelter410',checks)
'''


def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    mod = Path(sys.argv[1])
    strategy = (mod / 'lua/AI/NemesisStrategy.lua').read_text()
    hook = mod / 'hook/mods/m28-variant/lua/AI'
    marker = '-- Nemesis optional fighter shelter 410:'
    bodies = []
    for name in ('M28ACU.lua','M28Land.lua'):
        full = (hook / name).read_text()
        assert full.count(marker)==1, name
        body = marker + full.split(marker)[1]
        if not (mod/'LEAN_COPY.txt').is_file(): assert body in (mod / 'lua/AI' / name).read_text(), name+' standalone parity'
        bodies.append(body)
    binding = "\nlocal cover410=FighterCover\nfunction import(path)return {FighterCover=cover410}end\n"
    program = SETUP + strategy + binding + ''.join(bodies) + CASES
    with tempfile.TemporaryDirectory(prefix='shelter-test-') as temporary:
        path = Path(temporary) / 'test.lua'
        path.write_text(program)
        subprocess.run([VM,str(path)],check=True,timeout=20)
        absent = SETUP.replace("__active_mods={{uid='6b59d216-57bd-4332-ab08-323a0e459e04'}}",'__active_mods={}')
        absent += strategy + binding + ''.join(bodies) + r'''
local acu=reset() brain.guns={unit('STRUCTURE ANTIAIR',22)}
check(not action() and queries==0 and table.getn(moves)==0,'ordinary interceptors never trigger shelter')
print('PASS shelter410 optional-mod absence',checks)
'''
        path.write_text(absent)
        subprocess.run([VM,str(path)],check=True,timeout=20)


if __name__ == '__main__':
    main()
