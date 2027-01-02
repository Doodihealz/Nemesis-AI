"""Exercise bounded home-battery relief, tracked-order ownership and release in FA Lua."""
import argparse
import os
from pathlib import Path
import subprocess


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('mod', type=Path)
parser.add_argument('--lean', action='store_true')
args = parser.parse_args()
root = args.mod
intel = (root / 'lua/AI/NemesisIntel.lua').read_text()
visibility = intel[intel.index('local function seen('):intel.index('function Confirmed(')]
strategy = (root / 'lua/AI/NemesisStrategy.lua').read_text()
ownership = strategy[:strategy.index('-- Default to an ordinary connected land duel.')]
batteries = strategy[strategy.index('-- Live contacts always require current sight.'):
                     strategy.index('function RememberedBattery(')]

setup = r'''
local checks,now,moves,clears,queries,hiddenReads=0,100,0,0,0,0
local function test(value,label)checks=checks+1 assert(value,label)end
local function category(fn)
    local meta={}
    meta.__add=function(a,b)return category(function(v)return a.fn(v) or b.fn(v)end)end
    meta.__mul=function(a,b)return category(function(v)return a.fn(v) and b.fn(v)end)end
    meta.__sub=function(a,b)return category(function(v)return a.fn(v) and not b.fn(v)end)end
    return setmetatable({fn=fn},meta)
end
local categories=setmetatable({},{__index=function(t,k)
    local value=category(function(v)return v[k]end)rawset(t,k,value)return value
end})
local definitions={
    tank={LAND=true,MOBILE=true,DIRECTFIRE=true,TECH2=true},
    t1={LAND=true,MOBILE=true,DIRECTFIRE=true,TECH1=true},
    scout={LAND=true,MOBILE=true,DIRECTFIRE=true,TECH2=true,SKIRMISHER=true},
    worker={LAND=true,MOBILE=true,DIRECTFIRE=true,TECH3=true,ENGINEER=true},
    support={LAND=true,MOBILE=true,DIRECTFIRE=true,TECH3=true,SUBCOMMANDER=true},
    gun={STRUCTURE=true,PD=true,ARTILLERY=true},
    airgun={AIR=true,MOBILE=true,ARTILLERY=true},
    pd={STRUCTURE=true,PD=true},
    acu={LAND=true,MOBILE=true,DIRECTFIRE=true,COMMAND=true},
    ual0401={LAND=true,MOBILE=true,DIRECTFIRE=true,EXPERIMENTAL=true},
    uel0401={LAND=true,MOBILE=true,DIRECTFIRE=true,EXPERIMENTAL=true},
}
local function EntityCategoryContains(c,id)return c.fn(definitions[id] or {})end
local brain,allies,enemies,all,tanks,other,gun,home,wet
local M28Team={subreftoFriendlyActiveM28Brains='active',subreftoFriendlyHumanAndAIBrains='all',tTeamData={}}
local M28Map={GetPlayerStartPosition=function()return home end}
local M28Overseer={}
local M28UnitInfo={refCategoryMobileDFLand=categories.MOBILE*categories.LAND*categories.DIRECTFIRE,
    refCategorySkirmisher=categories.SKIRMISHER,refCategoryPD=categories.PD,
    refCategoryAbsolver=categories.ABSOLVER,refbSpecialMicroActive='M28UnitSpecialMicroActive',
    refiTimeLastTriedRetreating='M28UnitTimeLstRetr',refiDFRange='M28UDFR',refiIndirectRange='M28UIR'}
local M28Orders={bDontConsiderCombinedArmy=true,reftiLastOrders='M28OrdersLastOrders',
    subrefiOrderType=1,subreftOrderPosition=2,subrefoOrderUnitTarget=3,
    refiOrderIssueMove=1,refiOrderIssueAggressiveMove=4,refiOrderIssueAttack=3}
local refoAssignedUnitToGuard,refiRaidingTargetZone='M28LAMAAToG','M28LRdTr'
local M28Utilities={GetDistanceBetweenPositions=function(a,b)
    return math.abs(a[1]-b[1])
end}
local M28Conditions={IsTargetNearActiveNukeTarget=function()return brain.nuke end}
local function GetTerrainHeight()return wet and -1 or 0 end
local function GetSurfaceHeight()return 0 end
local function GetGameTimeSeconds()return now end
local function IsDestroyed(u)return not u or u.Dead end
local function IsEnemy(a,b)return a~=b end
local function readable(u)
    if u.enemy and not u.visible then hiddenReads=hiddenReads+1 error('hidden current state read')end
end
local function make(id,x,enemy)
    local u={UnitId=id,pos={x,0,0},hp=750,max=1000,mass=1000,complete=1,visible=true,
        enemy=enemy,army=enemy and 2 or 1,M28Active=true,M28OrdersLastOrders={{4,{x+50,0,0}}}}
    function u:GetAIBrain()return self.owner or brain end
    function u:GetPosition()readable(self)return self.pos end
    function u:GetHealth()readable(self)return self.hp end
    function u:GetMaxHealth()readable(self)return self.max end
    function u:GetFractionComplete()readable(self)return self.complete end
    function u:GetBlueprint()readable(self)return {Economy={BuildCostMass=self.mass},CategoriesHash=definitions[self.UnitId]}end
    function u:IsUnitState(state)readable(self)return self[state]end
    function u:CanPathTo()return not self.blocked end
    function u:GetBlip()return self end
    function u:IsSeenNow()return self.visible end
    function u:IsKnownFake()return self.fake end
    function u:IsMaybeDead()return self.maybeDead end
    function u:BeenDestroyed()return self.Dead end
    function u:GetArmy()readable(self)return self.army end
    return u
end
function M28UnitInfo.IsUnitValid(u)return u and not u.Dead end
function M28Orders.IssueTrackedAggressiveMove(u,point,tolerance,queued,label,override)
    test(tolerance==3 and not queued and label=='NemRelief' and not override,'ordinary tracked move with no override')
    moves=moves+1
    if u.reject then return end
    local old=u.M28OrdersLastOrders and u.M28OrdersLastOrders[1]
    if old and old[1]==4 and old[2] and M28Utilities.GetDistanceBetweenPositions(old[2],point)<=3 then return end
    u.M28OrdersLastOrders={{u.wrongKind and 7 or 4,{point[1],point[2],point[3]}}}
end
function M28Orders.IssueTrackedClearCommands(u)
    clears=clears+1 u.M28OrdersLastOrders=nil
end
local Strategy
local function import(path)
    if string.find(path,'NemesisIntel')then return {Visible=Visible}end
    return Strategy
end
'''

cases = r'''
local function reset()
    now=100 wet=false moves=0 clears=0 queries=0 hiddenReads=0
    brain={NemesisAI=true,M28Team=1,NemesisHomeFireUntil=now+20}
    function brain:GetArmyIndex()return 1 end
    home={0,0,0}
    gun=make('gun',110,true)gun.mass=300
    brain.NemesisBatteries={{unit=gun,blip=gun,homeUntil=now+20,expires=now+30,time=now,critical=0,weight=3}}
    tanks={}
    for i=1,6 do tanks[i]=make('tank',i,false)end
    other=make('scout',-10,false)
    all={other}
    for _,u in tanks do table.insert(all,u)end
    allies={}
    for _,u in all do table.insert(allies,u)end
    enemies={gun}
    M28Team.tTeamData[1]={active={brain},all={brain}}
    M28Map.bIsCampaignMap=nil M28Overseer.bNoRushActive=nil M28Overseer.bPacifistModeActive=nil
    M28Orders.bDontConsiderCombinedArmy=true
    function brain:GetUnitsAroundPoint(cat,point,radius,alliance)
        queries=queries+1
        test((alliance=='Enemy' and radius==65) or (alliance=='Ally' and radius==145),'bounded local scans only')
        local result={}
        for _,u in (alliance=='Enemy' and enemies or allies)do
            -- The engine's spatial/category index is safe for hidden units;
            -- getters remain forbidden until the actual visibility gate.
            if EntityCategoryContains(cat,u.UnitId) and M28Utilities.GetDistanceBetweenPositions(point,u.pos)<=radius then
                table.insert(result,u)
            end
        end
        return result
    end
end
local function run(units)return NemesisScreenRelief(1,units or all,now)end
local function untouched(label)
    local first=other.M28OrdersLastOrders[1]
    local rest=run()
    test(rest==all and moves==0 and clears==0 and other.M28OrdersLastOrders[1]==first,label)
end
local function excludes(change,label)
    reset()local u=tanks[1]change(u)
    local orders=u.M28OrdersLastOrders
    local rest=run()
    test(rest[1]==other and rest[2]==u and not rest[3],label..' remains available to its existing controller')
    test(u.M28OrdersLastOrders==orders and not u.NemesisReliefOrder,label..' orders not claimed')
end

reset()
local rest=run()
test(rest~=all and rest[1]==other and not rest[2],'only accepted local armor filtered')
test(moves==6 and clears==0,'one initial movement per assigned unit')
for _,u in tanks do
    test(u.NemesisReliefOrder==u.M28OrdersLastOrders[1] and u.M28OrdersLastOrders[1][2][1]==110,
        'accepted exact move record owns the relief lease')
end
local first=tanks[1].M28OrdersLastOrders[1]
local oldMoves,oldQueries=moves,queries
now=now+1 rest=run()
test(moves==oldMoves and queries==oldQueries and tanks[1].M28OrdersLastOrders[1]==first,'unchanged relief has no repeat order or scan')
now=now+3 rest=run()
test(moves==oldMoves and queries==oldQueries+2 and tanks[1].M28OrdersLastOrders[1]==first,
    'scheduled safety refresh retains accepted movement without repeats')

reset()brain.NemesisHomeFireUntil=nil untouched('healthy army without home pressure follows normal control')
reset()brain.NemesisHomeFireUntil=now untouched('expired pressure cannot start relief')
for _,flag in {'Human','M28Easy','M28IsDefeated','NemesisRetired'}do
    reset()brain[flag]=true untouched(flag..' owner excluded')
end
reset()brain.NemesisAI=false untouched('ordinary M28 army retains control')
reset()M28Team.tTeamData[1].all[2]={Human=true}untouched('mixed human team retains control')
reset()M28Team.tTeamData[1].active[2]={NemesisAI=false}untouched('mixed M28 team retains control')
reset()M28Map.bIsCampaignMap=true untouched('scripted campaign retains control')
reset()M28Overseer.bNoRushActive=true untouched('no-rush retains control')
reset()M28Overseer.bPacifistModeActive=true untouched('pacifist retains control')

for _,flag in {'NemesisRecovery','NemesisBattery','M28UnitSpecialMicroActive','M28LAMAAToG','M28LRdTr','Attached'}do
    excludes(function(u)u[flag]=true end,flag)
end
excludes(function(u)u.owner={}end,'captured or transferred unit')
excludes(function(u)u.complete=0.9 end,'incomplete unit')
excludes(function(u)u.hp=499 end,'wounded unit needing recovery')
excludes(function(u)u.blocked=true end,'unreachable firing position')
excludes(function(u)u.pos={-100,0,0}end,'unit too far from firing position')
excludes(function(u)u.pos={-146,0,0}end,'unit outside home search')
excludes(function(u)u.M28Active=false M28Orders.bDontConsiderCombinedArmy=false end,'inactive combined-army unit')
for _,id in {'t1','worker','support','scout','acu','uel0401'}do
    excludes(function(u)u.UnitId=id end,id..' outside conventional relief roster')
end
for _,q in {{{7}},{{3,nil,{}}},{{4},{1}},{{4,iM28AdvanceUntil=120}},{{1,NemesisEscortUntil=120}}}do
    excludes(function(u)u.M28OrdersLastOrders=q end,'unrelated delegated order')
end
reset()M28Orders.bDontConsiderCombinedArmy=false
test(run()[1]==other and moves==6,'own active combined-army units may answer pressure')
reset()tanks[1].M28OrdersLastOrders=nil test(run()[1]==other,'idle available armor may join')
reset()tanks[1].M28OrdersLastOrders={{4,{110,0,0}}}first=tanks[1].M28OrdersLastOrders[1]
rest=run()
test(rest[2]==tanks[1] and tanks[1].M28OrdersLastOrders[1]==first and not tanks[1].NemesisReliefOrder,
    'preexisting ordinary identical move is never claimed')
reset()tanks[1].reject=true rest=run()
test(rest[1]==other and rest[2]==tanks[1] and not rest[3] and not tanks[1].NemesisReliefOrder,'rejected tracked move reserves nothing')
reset()tanks[1].wrongKind=true rest=run()
test(rest[2]==tanks[1] and not tanks[1].NemesisReliefOrder,'different accepted order kind is not relief ownership')
reset()for _,u in tanks do u.reject=true end
test(run()==all,'all rejected orders preserve original input roster')

reset()gun.visible=false untouched('invisible artillery cannot trigger commitment')test(hiddenReads==0,'hidden artillery state never read')
reset()gun.fake=true untouched('fake artillery cannot trigger commitment')
reset()gun.maybeDead=true untouched('uncertain dead contact cannot trigger commitment')
reset()gun.Dead=true untouched('destroyed artillery cannot trigger commitment')
reset()gun.pos={141,0,0}untouched('distant battery cannot trigger a cross-map chase')
reset()brain.NemesisBatteries[1].firedFrom={65,0,0}untouched('departed battery cannot draw defenders out')
reset()gun.UnitId='airgun'untouched('air contact cannot trigger land relief')
reset()brain.NemesisBatteries[1].homeUntil=now untouched('battery must have recent evidence of firing into home')
reset()brain.NemesisBatteries[1].expires=now untouched('expired battery evidence rejected')
reset()wet=true untouched('underwater firing position rejected')
reset()brain.nuke=true untouched('active nuke area rejected')
reset()enemies[2]=make('pd',105,true)enemies[2].mass=9000 untouched('overwhelming local opposition rejected')
for _,id in {'acu','ual0401'}do
    reset()enemies[2]=make(id,105,true)untouched(id..' protects firing position from unsupported commitment')
end
reset()enemies[2]=make('ual0401',105,true)enemies[2].visible=false
test(run()[1]==other and hiddenReads==0,'hidden enemy cannot leak live strength or block visible plan')
reset()enemies[2]=make('pd',105,true)enemies[2].mass=9000 enemies[2].complete=0.7
test(run()[1]==other,'unfinished enemy shell does not count as a functioning defense')
reset()enemies[2]=make('pd',105,true)enemies[2].mass=9000 enemies[2].Attached=true
test(run()[1]==other,'attached opposition excluded')
reset()allies={tanks[1],tanks[2],tanks[3],tanks[4]}
untouched('undersized healthy force retains ordinary range control')
reset()local assault=make('ual0401',0,false)assault.mass=20000 assault.hp=15000 assault.max=20000 allies={assault}all={other,assault}
test(run()[1]==other and moves==1,'one approved assault hull can answer a weak local battery')
reset()for i=7,22 do allies[i+1]=make('tank',i,false)table.insert(all,allies[i+1])end
rest=run()test(moves==16 and table.getn(rest)==7,'response is bounded to sixteen conventional units')

-- Clearing a relief lease must never erase another controller's work.
local function release_case(change,preserve,label)
    reset()run()local u=tanks[1]change(u)
    local orders=u.M28OrdersLastOrders
    gun.visible=false now=now+3
    rest=run()
    test(rest==all and not u.NemesisReliefOrder,label..' lease released')
    if preserve then test(u.M28OrdersLastOrders==orders,label..' work preserved')
    else test(not u.M28OrdersLastOrders,label..' custom move cleared')end
    test(hiddenReads==0,label..' has no hidden live-state reads')
end
release_case(function()end,false,'lost visible battery')
release_case(function(u)u.M28OrdersLastOrders={{7}}end,true,'replacement guard')
release_case(function(u)u.M28OrdersLastOrders[2]={9}end,true,'appended delegated work')
release_case(function(u)u.M28OrdersLastOrders[1].iM28AdvanceUntil=130 end,true,'new advance lease')
release_case(function(u)u.M28UnitSpecialMicroActive=true end,true,'special micro')
release_case(function(u)u.NemesisRecovery=true end,true,'recovery crew')
release_case(function(u)u.owner={}end,true,'captured unit')
reset()run()now=brain.NemesisHomeFireUntil rest=run()
test(rest==all and clears==6 and not brain.NemesisRelief,'expired pressure releases custom movement')
for _,u in tanks do test(not u.NemesisReliefOrder,'expiry drops unit lease')end
reset()run()brain.nuke=true now=now+3 rest=run()
test(rest==all and clears==6,'new nuclear danger releases existing commitment')
reset()run()gun.pos={141,0,0}now=now+3 rest=run()
test(rest==all and clears==6,'departing battery releases commitment instead of starting a chase')
reset()run()brain.Human=true now=now+3 rest=run()
test(rest==all and clears==6 and not brain.NemesisRelief,'owner loss releases only custom movement')
'''

integration = r'''
local control=function()error('unexpected ordinary controller')end
local NemesisConvergeCommander=function(team,units)return units end
local NemesisScreenRecovery=function(units)return units end
local NemesisScreenBattery=function(state,team,units)return units end
local function downstream(units)
    test(units[1]==other and not units[2],'later land tactics see only unassigned ordinary units')
    return units
end
local sendBatteryHunters=function(team,units)return downstream(units)end
local shellFactory=function(team,units)return downstream(units)end
local screenMex=function(state,team,units)return downstream(units)end
local regroup=function(state,team,units)return downstream(units)end
local FormColumn=function(state,team,plateau,zone,units)return downstream(units)end
local SplitWing=function(data,state,team,plateau,zone,units)return downstream(units)end
local NemesisManageCombatUnitsInLandZone=function(data,state,team,plateau,zone,units)return downstream(units)end
'''

for layout in ('lua/AI', 'hook/mods/m28-variant/lua/AI'):
    source = (root / layout / 'M28Land.lua').read_text()
    start = source.index('-- A battery firing into home')
    policy = source[start:source.index('-- Synchronize an immediate finishing shot.', start)]
    start = source.index('    ManageCombatUnitsInLandZone = function(')
    wrapper = source[start:source.index('    -- Paths store zone numbers.', start)]
    assert wrapper.count('units=NemesisScreenRelief(team,units,now)') == 1
    code = (setup + visibility + ownership + batteries +
            '\nStrategy={LandOwner=LandOwner,BatteryTarget=BatteryTarget,BatteryContact=BatteryContact}\n' +
            policy + cases + integration + wrapper + r'''
reset()
local routed=ManageCombatUnitsInLandZone({}, {},1,1,1,all,nil,nil,false,{},false,{})
test(routed[1]==other and not routed[2] and moves==6,'actual zone wrapper reserves accepted relief units')
print('Passed',checks,'home-battery relief checks')
''')
    print('Relief:', layout, flush=True)
    subprocess.run([os.environ['VM'], '/dev/stdin'], input=code, text=True, check=True, timeout=20)
